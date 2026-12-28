#!/usr/bin/env bash
# yggdrasil-mantenimiento.sh — mantenimiento con apagado de un host: inventario, apagado, verificacion y
# actualizacion (HIG-364). Escrito para nidavellir. Lo lanza el operador, nunca un temporizador.
#
#   inventario             solo lectura: guarda en MANT_DIR como esta el host y avisa de lo que no volveria solo
#   apagar [--seco] [--reiniciar]
#                          cierra los contenedores, los de datos al final, y apaga (o reinicia)
#   verificar [inventario] solo lectura: compara el host con el inventario; sale con 1 si falta algo
#   actualizar [--seco]    lanza yggdrasil-actualizar, que no reinicia; dice si hace falta reiniciar
#
# Por que apagar no usa `docker stop`: con `unless-stopped`, un contenedor parado a mano no vuelve al
# arrancar, y Baldr tampoco lo toca. Tampoco basta `systemctl poweroff`: systemd manda SIGTERM a todos los
# procesos a la vez, sin orden y sin la senal que pide cada imagen (Postgres pide SIGINT). Aqui:
#   1. se para el demonio de Docker: con live-restore los contenedores siguen vivos;
#   2. cada proceso principal recibe la senal de su imagen: primero las aplicaciones, despues los datos;
#   3. se apaga. Para Docker murieron con el host, asi que al arrancar los levanta el.
# Un contenedor de datos que no cierra a tiempo no se mata: se cancela el apagado y Docker vuelve.
#
# Configuracion: /etc/default/yggdrasil-mantenimiento. MANT_HOST es obligatorio para apagar y actualizar:
# en midgard, un apagado por error dejaria la casa sin internet.
set -uo pipefail   # sin -e: cada paso decide

CONF=${MANT_CONF:-/etc/default/yggdrasil-mantenimiento}
# shellcheck disable=SC1090
[ -r "$CONF" ] && . "$CONF"

HOST_ESPERADO=${MANT_HOST:-}
DIR=${MANT_DIR:-/var/lib/yggdrasil-mantenimiento}
PROC=${MANT_PROC:-/proc}
FSTAB=${MANT_FSTAB:-/etc/fstab}
REINICIO=${MANT_REINICIO:-/run/reboot-required}
MAX_S=${MANT_MAX_S:-7200}                    # antiguedad maxima del inventario para apagar
ESPERA_S=${MANT_ESPERA_S:-600}               # verificar: margen para Baldr y los healthchecks
PLAZO_APP_S=${MANT_PLAZO_APP_S:-30}          # despues, SIGKILL, como docker stop
PLAZO_DATOS_S=${MANT_PLAZO_DATOS_S:-180}     # despues, se cancela el apagado
# Contenedores de datos, por nombre o imagen
DATOS=${MANT_DATOS:-postgres|timescale|redis|nats|rabbitmq|openbao|prometheus|loki|tempo|grafana/grafana}
# Unidades que no se pueden cortar a medias
OCUPADOS=${MANT_OCUPADOS:-respaldo|yggdrasil-actualizar|yggdrasil-baldr|^apt-daily|fafnir-escaneo|dpkg-db-backup}
ACT=${MANT_ACTUALIZAR:-/usr/local/sbin/yggdrasil-actualizar.sh}
ACT_CONF=${MANT_ACTUALIZAR_CONF:-/etc/default/yggdrasil-actualizar}
HOST=$(hostname -s)

faltas=(); avisos=(); info=()

log() { echo "$*"; }
muere() { echo "ERROR: $*" >&2; exit 2; }
lista() { local t=$1; shift; [ "$#" -gt 0 ] || return 0; echo "$t:"; printf -- '- %s\n' "$@"; }
uso() { sed -n '5,10s/^# \{0,1\}//p' "$0"; exit 2; }

# --- Foto del host -----------------------------------------------------------------------------
# Campos separados por |. Nunca variables de entorno, etiquetas ni argumentos de los contenedores.
foto_contenedores() {
    local ids
    ids=$(docker ps -aq) || return 1
    [ -n "$ids" ] || return 0
    # shellcheck disable=SC2086
    docker inspect --format '{{.Name}}|{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}-{{end}}|{{.HostConfig.RestartPolicy.Name}}|{{.Image}}|{{.Config.Image}}|{{with index .Config.Labels "com.docker.compose.project.config_files"}}{{.}}{{else}}-{{end}}' $ids \
        | sed 's,^/,,' | sort
}
foto_montajes() {   # por UUID: al anadir un disco, sda puede pasar a ser sdb
    findmnt --real -J -l -o TARGET,UUID,FSTYPE,FSROOT | jq -r '.filesystems[]
        | select(.fstype | test("^(squashfs|nsfs|overlay|nfs|fuse|autofs|efivarfs)") | not)
        | "\(.target)|\(.uuid // "-")|\(.fstype)|\(.fsroot // "/")"' | sort
}
foto_nas() {        # los del NAS se montan al usarlos: se mira si responden
    local p e
    awk '$1 !~ /^#/ && $3 ~ /^nfs/ {print $2}' "$FSTAB" | sort | while read -r p; do
        e=no
        timeout -k 5 20 ls "$p" >/dev/null 2>&1 && findmnt -rn -o FSTYPE "$p" 2>/dev/null | grep -q '^nfs' && e=si
        echo "$p|$e"
    done
}
foto_discos() {     # por numero de serie, por lo mismo
    lsblk -dnJ -o NAME,SERIAL,MODEL,SIZE,TYPE | jq -r '.blockdevices[] | select(.type == "disk")
        | select(.name | test("^(zram|loop|ram)") | not)
        | "\(.serial // .name)|\(.model // "-")|\(.size)|\(.name)"' | while IFS='|' read -r serie modelo tam nombre; do
        r=$(smartctl -H "/dev/$nombre" 2>/dev/null)
        case "$r" in
            *PASSED*|*"Health Status: OK"*) s=bien ;;
            *FAILED*|*"Health Status:"*) s=MAL ;;
            *) s=sin-dato ;;
        esac
        echo "$serie|$modelo|$tam|$s|$nombre"
    done | sort
}
foto_unidades() {   # solo las habilitadas: las demas arrancan bajo demanda y no dicen nada
    local activas
    activas=$({ systemctl list-units --type=service --state=running --plain --no-legend
                systemctl list-units --type=service --state=active --plain --no-legend '*-arranque.service'
                systemctl list-units --type=timer --state=active --plain --no-legend; } | awk '{print $1}')
    systemctl list-unit-files --state=enabled --no-legend | awk '{print $1}' | grep -Fx -f <(printf '%s\n' "$activas") | sort -u
}
foto() {            # foto <directorio>
    foto_contenedores > "$1/contenedores" || return 1
    foto_montajes > "$1/montajes" || return 1
    foto_nas > "$1/nas"
    foto_discos > "$1/discos" || return 1
    foto_unidades > "$1/unidades"
    systemctl list-units --failed --plain --no-legend | awk '{print $1}' | sort > "$1/fallidas"
    [ -s "$1/montajes" ] && [ -s "$1/discos" ] && [ -s "$1/unidades" ]
}
arranque_id() { cat "$PROC/sys/kernel/random/boot_id"; }
dato() { awk -v k="$2" '$1 == k {print $2; exit}' "$1/meta" 2>/dev/null; }

# --- inventario --------------------------------------------------------------------------------
inventario() {
    local d f pend n e s p
    umask 077
    mkdir -p "$DIR" && chmod 0700 "$DIR" || muere "no puedo escribir en $DIR"
    f=$(date -u +%Y%m%dT%H%M%SZ)
    d=$(mktemp -d "$DIR/.nuevo.XXXXXX") || muere "no puedo escribir en $DIR"
    foto "$d" || { rm -rf "$d"; muere "no pude leer el estado completo del host: no guardo el inventario"; }
    pend=$(apt-get -s dist-upgrade 2>/dev/null | grep -c '^Inst ')
    printf '%s\n' "fecha $(date -u +%s)" "arranque $(arranque_id)" "host $HOST" "nucleo $(uname -r)" "paquetes $pend" > "$d/meta"

    if grep -vE '^[[:space:]]*#' "$FSTAB" | grep -qiE 'pass(word)?='; then
        avisos+=("$FSTAB lleva una contrasena: no lo copio. Guarda tu una copia antes de tocarlo")
    else
        cp "$FSTAB" "$d/fstab"
    fi
    while IFS='|' read -r n e s p _; do
        if [ "$e" = running ]; then
            case "$p" in always|unless-stopped) ;; *) avisos+=("$n no volveria solo tras reiniciar (politica: ${p:-no})") ;; esac
        fi
        [ "$s" = unhealthy ] && avisos+=("$n esta unhealthy")
        case "$e" in restarting|paused|dead) avisos+=("$n esta en estado $e") ;; esac
    done < "$d/contenedores"
    while IFS='|' read -r _ p _ s n; do
        [ "$s" = MAL ] && avisos+=("SMART da por malo el disco $n ($p)")
        [ "$s" = sin-dato ] && avisos+=("el disco $n ($p) no da estado SMART")
    done < "$d/discos"
    while IFS='|' read -r n e; do [ "$e" = si ] || avisos+=("$n (NAS) no responde"); done < "$d/nas"
    while read -r n; do avisos+=("la unidad $n esta fallida"); done < "$d/fallidas"
    for n in docker.service containerd.service; do
        [ "$(systemctl is-enabled "$n" 2>/dev/null)" = enabled ] || avisos+=("$n no arranca con el host")
    done
    [ -e "$REINICIO" ] && info+=("hay un reinicio pendiente de una actualizacion anterior")
    printf '%s\n' "${avisos[@]}" > "$d/avisos"

    mv "$d" "$DIR/$f" && ln -sfn "$f" "$DIR/ultimo" || muere "no pude guardar $DIR/$f"
    log "Inventario de $HOST en $DIR/$f"
    log "$(grep -c '|running|' "$DIR/$f/contenedores") contenedores en marcha de $(wc -l < "$DIR/$f/contenedores"), $(wc -l < "$DIR/$f/montajes") montajes locales, $(wc -l < "$DIR/$f/nas") del NAS, $(wc -l < "$DIR/$f/discos") discos, $(wc -l < "$DIR/$f/unidades") unidades. Nucleo $(uname -r), $pend paquetes por actualizar."
    lista "Revisar" "${avisos[@]}"
    lista "Informacion" "${info[@]}"
    [ "${#avisos[@]}" -eq 0 ] && log "Nada que revisar."
    return 0
}

# --- Comparar con el inventario ----------------------------------------------------------------
comparar() {        # comparar <inventario> <foto de ahora>: llena faltas e info
    local a=$1 b=$2 n e s img fich l e2 s2 img2 u t r modelo tam nombre
    faltas=(); info=()
    while IFS='|' read -r n e s _ img _ fich; do
        l=$(grep -F "$n|" "$b/contenedores" | awk -F'|' -v n="$n" '$1 == n')
        if [ -z "$l" ]; then
            if [ "$e" = running ]; then
                faltas+=("contenedor $n: ya no existe (docker compose -f $fich up -d)")
            else info+=("contenedor $n, que estaba parado, ya no existe"); fi
            continue
        fi
        IFS='|' read -r _ e2 s2 _ img2 _ _ <<<"$l"
        if [ "$e" = running ] && [ "$e2" != running ]; then faltas+=("contenedor $n: $e2 (docker start $n)")
        elif [ "$s" = healthy ] && [ "$s2" != healthy ]; then faltas+=("contenedor $n: $s2, antes healthy (docker logs $n)"); fi
        [ "$img" = "$img2" ] || info+=("contenedor $n: ha cambiado de imagen")
    done < "$a/contenedores"
    while IFS='|' read -r t u r l; do
        grep -qFx "$t|$u|$r|$l" "$b/montajes" || faltas+=("montaje $t: no esta, o es otro sistema de ficheros")
    done < "$a/montajes"
    while IFS='|' read -r t e; do
        [ "$e" = si ] && ! grep -qFx "$t|si" "$b/nas" && faltas+=("montaje $t (NAS): no responde")
    done < "$a/nas"
    while IFS='|' read -r n modelo tam s nombre; do
        l=$(awk -F'|' -v n="$n" '$1 == n' "$b/discos")
        if [ -z "$l" ]; then faltas+=("disco $modelo de $tam ($nombre): no aparece"); continue; fi
        IFS='|' read -r _ _ _ s2 u <<<"$l"
        [ "$s2" = "$s" ] || [ "$s2" = bien ] || faltas+=("disco $modelo ($u): SMART $s2, antes $s")
        [ "$u" = "$nombre" ] || info+=("el disco $modelo se llama ahora $u, antes $nombre")
    done < "$a/discos"
    while IFS='|' read -r n modelo tam s nombre; do
        awk -F'|' -v n="$n" '$1 == n {f = 1} END {exit !f}' "$a/discos" && continue
        info+=("disco nuevo: $modelo de $tam ($nombre), SMART $s")
        [ "$s" = MAL ] && faltas+=("disco nuevo $nombre: SMART lo da por malo")
    done < "$b/discos"
    while read -r u; do
        grep -qFx "$u" "$b/unidades" || faltas+=("unidad $u: no esta activa (systemctl status $u)")
    done < "$a/unidades"
    while read -r u; do
        grep -qFx "$u" "$a/fallidas" || faltas+=("unidad $u: fallida (journalctl -u $u)")
    done < "$b/fallidas"
}
elegir_inventario() {
    inv=${1:-$DIR/ultimo}
    [ -d "$inv" ] || inv="$DIR/$inv"
    [ -r "$inv/meta" ] || muere "no hay inventario en $inv: lanza primero '$0 inventario'"
    inv=$(readlink -f "$inv")
    [ "$(dato "$inv" host)" = "$HOST" ] || muere "ese inventario es de $(dato "$inv" host), no de $HOST"
}
tmp=""
limpia() { [ -n "$tmp" ] && rm -rf "$tmp"; }
trap limpia EXIT
comparar_ahora() {
    [ -n "$tmp" ] || tmp=$(mktemp -d) || muere "no puedo crear un temporal"
    foto "$tmp" || muere "no pude leer el estado completo del host (Docker en marcha?)"
    comparar "$inv" "$tmp"
}

# --- verificar ---------------------------------------------------------------------------------
baldr_en_marcha() { systemctl show -p ActiveState,SubState yggdrasil-baldr.service 2>/dev/null | grep -qE '=(activating|running)$'; }
verificar() {
    local t=0 nucleo
    elegir_inventario "${1:-}"
    while :; do
        comparar_ahora
        [ "$t" -ge "$ESPERA_S" ] && break
        if ! baldr_en_marcha; then
            { [ "${#faltas[@]}" -gt 0 ] && grep -qE '[|](starting|restarting)[|]' "$tmp/contenedores"; } || break
        fi
        [ "$t" = 0 ] && log "Espero a Baldr y a los healthchecks (${ESPERA_S} s como mucho)"
        sleep 10; t=$((t + 10))
    done
    baldr_en_marcha && faltas+=("Baldr no ha terminado (journalctl -u yggdrasil-baldr -f)")
    log "$HOST frente al inventario $(basename "$inv")"
    if [ "$(dato "$inv" arranque)" = "$(arranque_id)" ]; then info+=("el host no se ha reiniciado desde el inventario"); fi
    nucleo=$(dato "$inv" nucleo)
    [ "$nucleo" = "$(uname -r)" ] || info+=("nucleo $(uname -r), antes $nucleo")
    [ -e "$REINICIO" ] && info+=("hay un reinicio pendiente")
    lista "Informacion" "${info[@]}"
    if [ "${#faltas[@]}" -gt 0 ]; then
        lista "FALTA" "${faltas[@]}"
        return 1
    fi
    log "Todo lo del inventario esta en su sitio."
}

# --- Guardas de apagar y actualizar ------------------------------------------------------------
comprobar_host() {
    [ -n "$HOST_ESPERADO" ] || muere "falta MANT_HOST en $CONF"
    [ "$HOST" = "$HOST_ESPERADO" ] || muere "este host es $HOST, no $HOST_ESPERADO"
}
ocupado() {         # imprime lo que esta a medias
    systemctl list-units --type=service --state=activating,active,reloading --plain --no-legend \
        | awk '$3 == "activating" || $3 == "reloading" || $4 == "running" {print $1}' | grep -E "$OCUPADOS"
    pgrep -x 'apt|apt-get|dpkg|aptitude' >/dev/null && echo "apt o dpkg"
    pgrep -f '^([^ ]*/)?docker(-compose| compose| build| buildx| pull) ' >/dev/null && echo "un despliegue de Docker"
    return 0
}
guardas() {
    local o
    o=$(ocupado | tr '\n' ' ')
    [ -z "$o" ] || muere "en marcha: ${o% }. Espera a que termine"
}

# --- apagar ------------------------------------------------------------------------------------
# Un PID puede reutilizarse (cd-socket-proxy lo para su propia unidad antes): solo cuenta si su cgroup es
# aun el del contenedor.
vivos() {           # vivos <fichero nombre|pid|senal|id>: los que siguen en marcha
    local n pid s id
    while IFS='|' read -r n pid s id; do
        grep -qF "$id" "$PROC/$pid/cgroup" 2>/dev/null && echo "$n|$pid|$s|$id"
    done < "$1"
    return 0
}
senalar() { local pid s; while IFS='|' read -r _ pid s _; do kill -s "${s#SIG}" "$pid" 2>/dev/null; done < <(vivos "$1"); return 0; }
esperar() {         # esperar <fichero> <segundos>: 0 si acaban todos
    local t=0
    while [ -n "$(vivos "$1")" ]; do
        [ "$t" -ge "$2" ] && return 1
        sleep 1; t=$((t + 1))
    done
}
volver() {          # deshace: Docker levanta lo que se paro, porque no consta como parado a mano
    trap '' INT TERM
    log "CANCELADO: $*. Vuelvo a arrancar Docker"
    systemctl unmask --runtime docker.service docker.socket >/dev/null 2>&1
    systemctl start docker.socket docker.service || log "Docker no arranca: journalctl -u docker"
    # shellcheck disable=SC2086
    [ -n "$dependientes" ] && systemctl start $dependientes
    log "El host NO se apaga. Comprueba con: $0 verificar"
    exit 1
}
apagar() {
    local seco=0 orden=poweroff verbo=apagar edad u resp dependientes="" n pid s id img
    while [ "$#" -gt 0 ]; do
        case "$1" in --seco) seco=1 ;; --reiniciar) orden=reboot; verbo=reiniciar ;; *) uso ;; esac; shift
    done
    comprobar_host
    elegir_inventario
    edad=$(( $(date -u +%s) - $(dato "$inv" fecha) ))
    [ "$edad" -le "$MAX_S" ] || muere "el inventario tiene $((edad / 60)) min: haz otro"
    [ "$(dato "$inv" arranque)" = "$(arranque_id)" ] || muere "el inventario es de antes del ultimo arranque: haz otro"
    guardas
    comparar_ahora
    if [ "${#faltas[@]}" -gt 0 ]; then
        lista "Ha cambiado desde el inventario" "${faltas[@]}"
        muere "arreglalo o haz otro inventario"
    fi
    [ "$(docker info --format '{{.LiveRestoreEnabled}}')" = true ] \
        || muere "Docker no tiene live-restore: al parar el demonio caerian todos a la vez"

    : > "$tmp/apps"; : > "$tmp/datos"
    # shellcheck disable=SC2046
    docker inspect --format '{{.Name}}|{{.State.Pid}}|{{.Config.StopSignal}}|{{.ID}}|{{.Config.Image}}' $(docker ps -q) | sed 's,^/,,' | sort > "$tmp/marcha" \
        || muere "no pude leer todos los contenedores en marcha"
    [ "$(wc -l < "$tmp/marcha")" -eq "$(docker ps -q | wc -l)" ] || muere "la lista de contenedores en marcha esta incompleta"
    while IFS='|' read -r n pid s id img; do
        grep -qF "$id" "$PROC/$pid/cgroup" 2>/dev/null || muere "no reconozco el proceso del contenedor $n (PID $pid)"
        [[ "$pid" =~ ^[1-9][0-9]+$ ]] || muere "el contenedor $n no tiene un PID valido ($pid)"
        if [[ "$n $img" =~ $DATOS ]]; then echo "$n|$pid|${s:-SIGTERM}|$id" >> "$tmp/datos"
        else echo "$n|$pid|${s:-SIGTERM}|$id" >> "$tmp/apps"; fi
    done < "$tmp/marcha"
    for u in $(systemctl show -p RequiredBy --value docker.service); do
        [ "$(systemctl is-active "$u" 2>/dev/null)" = active ] && dependientes+=" $u"
    done

    log "Plan para $verbo $HOST, con el inventario $(basename "$inv") de hace $((edad / 60)) min:"
    log "1. Parar Docker y lo que depende de el:${dependientes:- nada}"
    log "2. Cerrar $(wc -l < "$tmp/apps") aplicaciones, ${PLAZO_APP_S} s como mucho: $(cut -d'|' -f1 "$tmp/apps" | tr '\n' ' ')"
    log "3. Cerrar $(wc -l < "$tmp/datos") de datos, ${PLAZO_DATOS_S} s como mucho: $(awk -F'|' '{printf "%s(%s) ", $1, $3}' "$tmp/datos")"
    log "4. systemctl $orden"
    [ -s "$inv/avisos" ] && [ -n "$(tr -d '\n' < "$inv/avisos")" ] && { log "Avisos del inventario:"; sed 's/^/- /' "$inv/avisos"; }
    if [ "$seco" = 1 ]; then log "SECO: no he parado nada"; return 0; fi

    printf 'Escribe %s para %s: ' "$HOST" "$verbo"
    read -r resp || resp=""
    [ "$resp" = "$HOST" ] || { log "No confirmado: no he parado nada"; return 1; }
    guardas         # pudo empezar algo mientras se confirmaba

    # Desde aqui, perder la sesion ssh no lo deja a medias; Ctrl-C lo deshace
    trap '' HUP PIPE
    trap 'volver "interrumpido"' INT TERM
    log "== Paro Docker"
    systemctl stop docker.socket docker.service || volver "Docker no se paro"
    # Una tarea programada que necesite Docker lo arrancaria a mitad. La mascara se borra al reiniciar.
    systemctl mask --runtime docker.service docker.socket >/dev/null || volver "no pude impedir que Docker arranque"
    [ "$(systemctl is-active docker.service 2>/dev/null)" = active ] && volver "Docker sigue en marcha"
    log "== Cierro las aplicaciones"
    senalar "$tmp/apps"
    if ! esperar "$tmp/apps" "$PLAZO_APP_S"; then
        vivos "$tmp/apps" > "$tmp/lentas"
        log "No cerraron en ${PLAZO_APP_S} s y las corto: $(cut -d'|' -f1 "$tmp/lentas" | tr '\n' ' ')"
        awk -F'|' -v OFS='|' '{$3 = "KILL"; print}' "$tmp/lentas" > "$tmp/cortar"
        senalar "$tmp/cortar"
        esperar "$tmp/cortar" 15 || volver "hay aplicaciones que no mueren"
    fi
    log "== Cierro los datos"
    senalar "$tmp/datos"
    esperar "$tmp/datos" "$PLAZO_DATOS_S" \
        || volver "no cerraron en ${PLAZO_DATOS_S} s: $(vivos "$tmp/datos" | cut -d'|' -f1 | tr '\n' ' ')"
    sync
    log "== Todo cerrado. systemctl $orden. Al volver: sudo $0 verificar"
    trap '' INT TERM
    systemctl "$orden" || volver "systemctl $orden fallo"
}

# --- actualizar --------------------------------------------------------------------------------
actualizar() {
    local seco=0
    case "${1:-}" in --seco) seco=1 ;; "") ;; *) uso ;; esac
    comprobar_host
    [ -x "$ACT" ] || muere "no esta $ACT"
    elegir_inventario
    guardas
    comparar_ahora
    if [ "${#faltas[@]}" -gt 0 ]; then
        lista "FALTA" "${faltas[@]}"
        muere "no actualizo un host al que le falta algo"
    fi
    if [ "$seco" = 1 ]; then
        # shellcheck disable=SC1090
        ( set -a; [ -r "$ACT_CONF" ] && . "$ACT_CONF"; set +a; "$ACT" --seco ) || return 1
        return 0
    fi
    log "== systemctl start yggdrasil-actualizar.service (sigue en: journalctl -fu yggdrasil-actualizar)"
    systemctl start yggdrasil-actualizar.service || { log "La actualizacion fallo: journalctl -u yggdrasil-actualizar"; return 1; }
    if [ -e "$REINICIO" ]; then
        log "HACE FALTA REINICIAR. No lo hago yo: $0 verificar; $0 inventario; $0 apagar --reiniciar"
    else
        log "No hace falta reiniciar. Comprueba con: $0 verificar"
    fi
}

# --- Principal ---------------------------------------------------------------------------------
modo=${1:-}; [ "$#" -gt 0 ] && shift
case "$modo" in inventario|apagar|verificar|actualizar) ;; *) uso ;; esac
[ "$(id -u)" = 0 ] || muere "hace falta root (sudo)"
command -v jq >/dev/null || muere "falta jq"
"$modo" "$@"

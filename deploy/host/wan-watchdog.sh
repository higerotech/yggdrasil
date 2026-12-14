#!/usr/bin/env bash
# /usr/local/sbin/wan-watchdog.sh
#
# Guardian de la ruta real de la casa. Segunda capa, independiente de wan-balancer.
#
# POR QUE EXISTE
# wan-balancer sondea cada WAN con `ping -I <ip de la WAN>`, que entra por la regla
# "from <ip> lookup wanN" y nunca toca la tabla `main`. Eso es correcto para medir la salud
# del ENLACE, pero significa que las dos WAN pueden estar perfectas mientras `main` --por
# donde salen la LAN, dnsmasq y los contenedores-- esta rota.
#
# El 2026-09-12, de 06:20 a 13:25 UTC, `main` se quedo sin ruta utilizable (dockerd:
# "dial udp 1.1.1.1:53: connect: network is unreachable"). La casa estuvo 7 h sin internet,
# Heimdall reporto hogar:up = 1 todo el rato y no se disparo ninguna alerta. Se arreglo a mano
# con `systemctl restart dnsmasq wan-balancer`.
#
# La causa raiz --que apply_default solo corria al cambiar de estado-- esta corregida en
# wan-balancer.sh (ver main_default_ok). Este guardian cubre lo que ese arreglo NO puede:
#   - que la ruta EXISTA y apunte bien pero el trafico no pase igualmente;
#   - que el propio wan-balancer este colgado (systemd lo revive si muere, no si se cuelga);
#   - que dnsmasq deje de resolver, que es un punto unico de fallo compartido por ambas WAN.
#
# QUE HACE
#   1. Comprueba la ruta real: ping SIN -I, o sea por `main`, como sale la casa.
#   2. Comprueba la resolucion por dnsmasq (127.0.0.1).
#   3. Comprueba cada WAN por su tabla, igual que wan-balancer, solo para diagnosticar.
#   4. Si `main` esta rota y al menos una WAN responde -> reinicia wan-balancer y reverifica.
#      Si `main` va pero el DNS no -> reinicia dnsmasq y reverifica.
#      Si ambas WAN estan caidas -> NO toca nada: es un corte aguas arriba y reiniciar solo
#      mete ruido. Lo registra y sale.
#   5. Reconcilia las sondas de Heimdall: si la IP viva de una WAN ya no coincide con la que
#      blackbox.yml lleva escrita, re-renderiza y recarga. Este paso corre SIEMPRE, tambien
#      con todo sano, porque ese desfase se produce justo cuando la ruta y el DNS van bien.
#      Es opcional: si Yggdrasil no esta desplegado aqui, se salta en silencio.
#   6. Rescata los adaptadores USB colgados (HIG-262): si una WAN de WANS_USB cae con el enlace
#      arriba, no recibe NADA aunque se le hable a su gateway y el kernel registra Tx timeout de
#      esa interfaz, desautoriza y reautoriza su puerto USB (como desenchufar y enchufar) y avisa
#      por ntfy. Tambien corre siempre: con una WAN colgada, wan-balancer la saca y la casa sale
#      bien por la otra, asi que el camino feliz nunca lo alcanzaria.
#
# GUARDARRAILES
#   - flock: nunca dos ejecuciones a la vez.
#   - Reintentos internos antes de declarar el fallo: un blip no dispara un reinicio.
#   - Cooldown: como mucho MAX_REMEDIOS en VENTANA_REMEDIOS segundos. Si se supera, registra
#     critico y NO actua, para no entrar en un bucle de reinicios.
#   - Rescate USB: el adaptador tiene que seguir sordo en dos pasadas separadas ESPERA_SORDO s,
#     como mucho MAX_RESCATES_USB por adaptador y hora (cupo propio, no gasta el de remedios), y
#     nunca se toca un puerto que compartan las dos WAN. No recarga el driver: lo usan las dos.
#   - DRY_RUN=1 o --dry-run: diagnostica y dice que haria, sin tocar nada.
#
# USO
#   wan-watchdog.sh              una pasada (lo que ejecuta el timer)
#   wan-watchdog.sh --dry-run    diagnostica sin remediar
#   wan-watchdog.sh --estado     solo el diagnostico, nunca remedia, salida legible
#
# SALIDA
#   0 todo bien, o remediado con exito
#   1 problema detectado y NO resuelto
#   2 corte aguas arriba (ambas WAN caidas): no hay nada que remediar aqui
#   3 hacia falta remediar pero el cooldown lo impidio

set -uo pipefail

# --- Configuracion (debe cuadrar con wan-balancer.sh) -------------------------------------
WAN1_IF="wan1"; WAN2_IF="wan2"
OBJETIVOS_RUTA=("1.1.1.1" "8.8.8.8")   # se prueban por `main`; basta que responda uno
# Salud de cada WAN: mayoria de los MISMOS destinos que wan-balancer y Heimdall (wan:up)
CHECK_ICMP=()
CHECK_TLS=("https://www.gstatic.com/generate_204" "https://1.1.1.1/cdn-cgi/trace" "https://8.8.8.8/")
TIMEOUT_TLS=3
NOMBRE_DNS="www.gstatic.com"           # el mismo que sondea Heimdall
RESOLUTOR="127.0.0.1"

INTENTOS=3            # sondeos antes de declarar un fallo
ESPERA_INTENTO=4      # segundos entre sondeos
TIMEOUT_PING=2
TIMEOUT_DNS=3
ESPERA_TRAS_REMEDIO=8 # margen para que el servicio reinicie antes de reverificar

MAX_REMEDIOS=3
VENTANA_REMEDIOS=3600 # 3 remedios por hora como maximo

DIR_ESTADO="/var/lib/wan-watchdog"
FICHERO_ESTADO="$DIR_ESTADO/remedios"
DIR_BLOQUEO="/run/wan-watchdog"        # RuntimeDirectory de la unidad; se crea a mano si se lanza suelto
BLOQUEO="$DIR_BLOQUEO/lock"

# --- Reconciliacion de las sondas de Heimdall (opcional) ---
# Las sondas de blackbox llevan la IP de cada WAN FIJA en blackbox.yml, que solo se
# regenera al desplegar. Si DHCP le cambia la IP a una WAN entre despliegues, sus sondas
# quedan atadas a una IP que ya no existe y fallan con "bind: Cannot assign requested
# address" hasta el siguiente despliegue. El 2026-09-17 eso dejo `WanCaida{wan=wan2}`
# disparada 5 h 18 min siendo falso positivo, con wan2 perfectamente sana.
#
# Acoplamiento a proposito flojo: si estos ficheros no existen (appliance sin Yggdrasil),
# la reconciliacion se salta en silencio y el guardian sigue haciendo su trabajo de router.
BLACKBOX_YML="${BLACKBOX_YML:-/srv/apps/yggdrasil/deploy/blackbox/blackbox.yml}"
RENDER_SH="${RENDER_SH:-/srv/apps/yggdrasil/deploy/scripts/render.sh}"
RENDER_USER="${RENDER_USER:-deploy}"
BLACKBOX_RELOAD="${BLACKBOX_RELOAD:-http://172.17.0.1:9115/-/reload}"

# --- Rescate de adaptadores USB colgados (HIG-262) ---
# El 2026-12-14 el r8152 de wan2 en la tarjeta VL805 encadeno Tx timeout y 51 resets USB y a las
# 16:42 UTC se quedo sordo: enlace a 1 Gb/s, cero paquetes recibidos y el modem sin contestar al
# ARP. wan2 estuvo 47 min fuera hasta que se reautorizo el puerto USB a mano.
WANS_USB="${WANS_USB:-$WAN1_IF $WAN2_IF}"   # WAN que se pueden rescatar si van por USB
SYS_NET="${SYS_NET:-/sys/class/net}"
SYS_USB="${SYS_USB:-/sys/bus/usb/devices}"
ESPERA_SORDO=120        # sordo en dos pasadas separadas al menos esto antes de reconectar
VENTANA_TX=60           # minutos hacia atras en que buscar Tx timeout de la interfaz en el kernel
MAX_RESCATES_USB=2      # por adaptador en VENTANA_REMEDIOS
ESPERA_PUERTO=3         # segundos con el puerto desautorizado
ESPERA_VUELTA=60        # tope para que la interfaz vuelva con IPv4 tras reautorizar
AVISO_ENV="${AVISO_ENV:-/etc/yggdrasil-aviso.env}"   # AVISO_URL=<tema de ntfy>; es la credencial

DRY_RUN="${DRY_RUN:-0}"
SOLO_ESTADO=0
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        --estado)  SOLO_ESTADO=1; DRY_RUN=1 ;;
        -h|--help) sed -n '2,50p' "$0"; exit 0 ;;
        *) echo "opcion desconocida: $arg" >&2; exit 64 ;;
    esac
done

log()  { logger -t wan-watchdog -p "daemon.${2:-info}" -- "$1"; { [[ -t 1 || $SOLO_ESTADO -eq 1 || $DRY_RUN == 1 ]] && echo "$1"; } || true; }
crit() { log "$1" err; }

# --- Sondeos -----------------------------------------------------------------------------

# Por `main`: sin -I, exactamente como sale la casa. Es LA comprobacion que no hace nadie mas.
sondear_ruta() {
    local objetivo
    for objetivo in "${OBJETIVOS_RUTA[@]}"; do
        ping -c1 -W"$TIMEOUT_PING" -n "$objetivo" >/dev/null 2>&1 && return 0
    done
    return 1
}

# Por la tabla de la WAN: atado a su IP de origen, igual que hace wan-balancer.
sondear_wan() {  # sondear_wan <interfaz>: 0 si responde la MAYORIA (mismo criterio que wan-balancer)
    local ip d p ok=0 n=0
    local -a pids=()
    ip=$(ip -4 -o addr show dev "$1" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
    [[ -z "$ip" ]] && return 1
    for d in "${CHECK_ICMP[@]}"; do
        ping -c1 -W"$TIMEOUT_PING" -n -I "$ip" "$d" >/dev/null 2>&1 & pids+=($!)
    done
    for d in "${CHECK_TLS[@]}"; do
        curl -fsS -o /dev/null -m "$TIMEOUT_TLS" --interface "$ip" "$d" >/dev/null 2>&1 & pids+=($!)
    done
    for p in "${pids[@]}"; do n=$((n + 1)); wait "$p" && ok=$((ok + 1)); done
    (( ok * 2 > n ))
}

sondear_dns() {
    local r
    r=$(dig +short +time="$TIMEOUT_DNS" +tries=1 "@$RESOLUTOR" "$NOMBRE_DNS" A 2>/dev/null | head -n1)
    [[ -n "$r" ]]
}

# Repite un sondeo antes de darlo por fallido: un paquete perdido no justifica un reinicio.
confirmar_fallo() {  # confirmar_fallo <funcion> [args...]
    local i
    for ((i = 1; i <= INTENTOS; i++)); do
        if "$@"; then return 1; fi          # respondio: no hay fallo
        [[ $i -lt $INTENTOS ]] && sleep "$ESPERA_INTENTO"
    done
    return 0                                 # fallo confirmado
}

# --- Cooldown ----------------------------------------------------------------------------
# El fichero de estado guarda una marca de tiempo por remedio; se descartan las viejas.

remedios_recientes() {  # remedios_recientes [fichero]: por defecto, el cupo general
    local f="${1:-$FICHERO_ESTADO}" ahora corte n=0 ts
    ahora=$(date +%s); corte=$((ahora - VENTANA_REMEDIOS))
    [[ -f "$f" ]] || { echo 0; return; }
    while read -r ts; do
        [[ "$ts" =~ ^[0-9]+$ ]] && [[ $ts -ge $corte ]] && n=$((n + 1))
    done < "$f"
    echo "$n"
}

anotar_remedio() {  # anotar_remedio [fichero]
    local f="${1:-$FICHERO_ESTADO}" ahora corte tmp
    ahora=$(date +%s); corte=$((ahora - VENTANA_REMEDIOS))
    mkdir -p "$DIR_ESTADO"
    tmp=$(mktemp "$DIR_ESTADO/.remedios.XXXXXX") || return 0
    { [[ -f "$f" ]] && awk -v c="$corte" '/^[0-9]+$/ && $1 >= c' "$f"; echo "$ahora"; } > "$tmp"
    mv -f "$tmp" "$f"
}

hay_cupo() {
    local n; n=$(remedios_recientes)
    [[ $n -lt $MAX_REMEDIOS ]]
}

# --- Remediacion -------------------------------------------------------------------------

reiniciar() {  # reiniciar <servicio...>
    if [[ "$DRY_RUN" == 1 ]]; then
        log "DRY-RUN: reiniciaria $*"
        return 0
    fi
    anotar_remedio
    log "reiniciando $*" warning
    systemctl restart "$@"
}

# ip_en_blackbox <interfaz>
# Lee del blackbox.yml renderizado la IP a la que estan atadas las sondas de esa WAN.
# Mismo metodo que ip_anterior() de render.sh: primer source_ip_address tras "icmp_<wan>:".
ip_en_blackbox() {
    awk -v m="icmp_$1:" '$1==m{f=1} f&&/source_ip_address/{gsub(/"/,"",$2); print $2; exit}' \
        "$BLACKBOX_YML" 2>/dev/null
}

# reconciliar_sondas
# Compara la IP viva de cada WAN con la que tiene escrita blackbox.yml y, si difieren,
# re-renderiza y recarga blackbox.
#
# Es el unico chequeo del guardian que corre SIEMPRE, incluso con todo sano: precisamente
# este fallo ocurre con la ruta y el DNS perfectos, asi que la salida temprana del camino
# feliz nunca lo alcanzaria.
#
# No entra en bucle por construccion: tras re-renderizar las IP coinciden y no vuelve a
# actuar. Aun asi consume cupo de remedios, para que un render que falle una y otra vez
# acabe callandose y pidiendo intervencion en vez de reintentar cada minuto para siempre.
reconciliar_sondas() {
    [[ -f "$BLACKBOX_YML" && -r "$BLACKBOX_YML" ]] || return 0   # Yggdrasil no esta aqui
    [[ -f "$RENDER_SH" ]] || return 0

    local iface ip_viva ip_conf desfase=0
    for iface in "$WAN1_IF" "$WAN2_IF"; do
        ip_viva=$(ip -4 -o addr show dev "$iface" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
        ip_conf=$(ip_en_blackbox "$iface")
        [[ -z "$ip_viva" || -z "$ip_conf" ]] && continue          # WAN caida o modulo ausente
        if [[ "$ip_viva" != "$ip_conf" ]]; then
            crit "las sondas de $iface apuntan a $ip_conf pero su IP viva es $ip_viva"
            desfase=1
        fi
    done
    [[ $desfase -eq 0 ]] && return 0

    if [[ "$DRY_RUN" == 1 ]]; then
        log "DRY-RUN: re-renderizaria blackbox.yml con las IP vivas"
        return 0
    fi
    if ! hay_cupo; then
        crit "sondas desfasadas pero se agoto el cupo de remedios; NO se actua"
        return 1
    fi

    anotar_remedio
    log "re-renderizando las sondas con las IP vivas" warning
    # --sin-recarga: la recarga la hace el guardian justo debajo, y el usuario del render no
    # tiene por que tener acceso a Docker. La salida de render.sh solo lleva IPs y nombres de
    # receptor, asi que se registra si falla: el 2026-10-06 se tiraba a /dev/null y el motivo
    # ("Read-only file system") hubo que reproducirlo a mano.
    # setpriv y no `sudo -u`: la unidad tiene NoNewPrivileges, y la sudo de Ubuntu 26.04 se niega a correr
    # con esa marca aunque ya sea root. setpriv solo deja privilegios, sin setuid ni PAM, y con --reset-env
    # el render arranca con el entorno limpio del usuario, como con sudo.
    local salida
    if salida=$(setpriv --reuid="$RENDER_USER" --regid="$(id -g "$RENDER_USER")" --init-groups --reset-env \
            bash "$RENDER_SH" --sin-recarga 2>&1); then
        curl -fsS -m 10 -X POST "$BLACKBOX_RELOAD" >/dev/null 2>&1 || true
        local resto=""
        for iface in "$WAN1_IF" "$WAN2_IF"; do resto+="$iface=$(ip_en_blackbox "$iface") "; done
        log "sondas reconciliadas ($resto)" warning
    else
        crit "fallo el re-render de las sondas ($RENDER_SH): $(tail -n 2 <<<"$salida" | tr '\n' ' ')"
        return 1
    fi
    return 0
}

# --- Rescate de adaptadores USB colgados (HIG-262) ---------------------------------------

# puerto_usb <interfaz>: el puerto USB del que cuelga ("4-4", "1-1.4"); vacio si no es USB.
puerto_usb() {
    local d
    d=$(readlink -f "$SYS_NET/$1/device" 2>/dev/null) || return 0
    [[ "$d" == */usb* ]] || return 0
    basename "$(dirname "$d")"
}

# gateway_wan <interfaz>: el gateway de su tabla propia (wan-balancer la mantiene).
gateway_wan() {
    ip -4 route show table all dev "$1" 2>/dev/null \
        | awk '$1=="default"{for(i=2;i<NF;i++) if($i=="via"){print $(i+1); exit}}'
}

# recibe_trafico <interfaz> <gateway>: 0 si entra al menos un paquete mientras se le habla al gateway.
# Con el modem encendido, aunque el ISP este caido, el gateway contesta al ARP: un adaptador sano
# siempre recibe algo. Uno colgado no recibe nada.
recibe_trafico() {
    local antes despues
    antes=$(cat "$SYS_NET/$1/statistics/rx_packets" 2>/dev/null) || return 1
    ping -c3 -i0.5 -W1 -n -I "$1" "$2" >/dev/null 2>&1
    despues=$(cat "$SYS_NET/$1/statistics/rx_packets" 2>/dev/null) || return 1
    (( despues > antes ))
}

# tx_timeouts_recientes <interfaz>: cuantas veces el kernel la dio por colgada en VENTANA_TX min.
tx_timeouts_recientes() {
    journalctl -k -o cat --no-pager --since "-${VENTANA_TX}min" 2>/dev/null \
        | grep -cE "[[:space:]]$1: (Tx timeout|NETDEV WATCHDOG)" || true
}

# adaptador_sordo <interfaz>: 0 si el adaptador USB esta colgado: enlace arriba, nada entra y el
# kernel registra Tx timeout de esa interfaz. Un corte del ISP o un modem apagado no cumplen las tres.
adaptador_sordo() {
    local gw
    [[ -n "$(puerto_usb "$1")" ]] || return 1
    [[ "$(cat "$SYS_NET/$1/carrier" 2>/dev/null)" == 1 ]] || return 1
    gw=$(gateway_wan "$1"); [[ -n "$gw" ]] || return 1
    recibe_trafico "$1" "$gw" && return 1
    [[ $(tx_timeouts_recientes "$1") -gt 0 ]]
}

# autorizar_puerto <puerto> <0|1>: desautorizar y reautorizar re-enumera el adaptador, como
# desenchufarlo, sin recargar el driver que comparten las dos WAN.
autorizar_puerto() {
    echo "$2" > "$SYS_USB/$1/authorized"
}

# avisar <titulo> <prioridad> <etiquetas> <mensaje>: push por ntfy. El tema es la credencial: se
# carga en un subshell y nunca se registra ni se imprime.
avisar() {
    [[ -r "$AVISO_ENV" ]] || { log "sin $AVISO_ENV: no aviso"; return 0; }
    (
        # shellcheck disable=SC1090
        . "$AVISO_ENV"
        [[ -n "${AVISO_URL:-}" ]] || exit 0
        curl -fsS -m 15 --retry 2 --retry-delay 5 \
            -H "Title: $(hostname) - $1" -H "Priority: $2" -H "Tags: $3" \
            --data-binary "$4" "$AVISO_URL" >/dev/null 2>&1
    ) || log "fallo el aviso por ntfy" warning
}

wan_ok() {  # wan_ok <interfaz>: el resultado de sondear_wan de esta pasada
    case "$1" in
        "$WAN1_IF") [[ ${wan1_ok:-1} -eq 1 ]] ;;
        "$WAN2_IF") [[ ${wan2_ok:-1} -eq 1 ]] ;;
        *) return 0 ;;
    esac
}

# rescatar_usb <interfaz>: reconecta el puerto y comprueba que la interfaz vuelve y recibe.
rescatar_usb() {
    local iface="$1" puerto otro cupo i gw
    puerto=$(puerto_usb "$iface")
    cupo="$DIR_ESTADO/rescates-usb-$iface"
    for otro in "$WAN1_IF" "$WAN2_IF"; do
        if [[ "$otro" != "$iface" && "$(puerto_usb "$otro")" == "$puerto" ]]; then
            crit "$iface: su puerto USB $puerto es tambien el de $otro; NO se reconecta"
            return 1
        fi
    done
    if [[ ! -w "$SYS_USB/$puerto/authorized" ]]; then
        crit "$iface: no puedo escribir $SYS_USB/$puerto/authorized; NO se reconecta"
        return 1
    fi
    if [[ "$DRY_RUN" == 1 ]]; then
        log "DRY-RUN: reconectaria el puerto USB $puerto de $iface"
        return 0
    fi
    if [[ $(remedios_recientes "$cupo") -ge $MAX_RESCATES_USB ]]; then
        crit "$iface: adaptador USB $puerto colgado, pero ya se reconecto $MAX_RESCATES_USB veces en $((VENTANA_REMEDIOS / 60)) min; NO se actua. Revisar a mano o moverlo de puerto"
        return 3
    fi

    anotar_remedio "$cupo"
    rm -f "$DIR_BLOQUEO/sordo-$iface"
    crit "$iface: adaptador USB $puerto colgado (enlace arriba, no recibe nada, $(tx_timeouts_recientes "$iface") Tx timeout en ${VENTANA_TX} min): reconectando el puerto"
    autorizar_puerto "$puerto" 0
    sleep "$ESPERA_PUERTO"
    autorizar_puerto "$puerto" 1

    for ((i = 0; i < ESPERA_VUELTA; i += 2)); do
        [[ -n "$(ip -4 -o addr show dev "$iface" 2>/dev/null)" ]] && break
        sleep 2
    done
    gw=$(gateway_wan "$iface")
    if [[ -n "$gw" ]] && recibe_trafico "$iface" "$gw"; then
        log "$iface: el adaptador USB $puerto vuelve a recibir tras reconectarlo" warning
        avisar "$iface rescatada" default "electric_plug,white_check_mark" \
            "El adaptador USB de $iface (puerto $puerto) se colgo y se reconecto solo. wan-balancer la devuelve a la ruta cuando pase sus chequeos."
        return 0
    fi
    crit "$iface: sigue sin recibir tras reconectar el puerto USB $puerto. Revisar a mano: desenchufar el adaptador o moverlo de puerto"
    avisar "$iface sigue caida" high "warning,electric_plug" \
        "El adaptador USB de $iface (puerto $puerto) se colgo y reconectarlo no basto. Hay que desenchufarlo o moverlo de puerto."
    return 1
}

# rescatar_adaptadores: corre SIEMPRE. La primera pasada que ve un adaptador sordo deja una marca;
# solo se reconecta si sigue sordo ESPERA_SORDO s despues. Una WAN sana borra su marca.
rescatar_adaptadores() {
    local iface marca ahora primero salida=0 r
    for iface in $WANS_USB; do
        marca="$DIR_BLOQUEO/sordo-$iface"
        if wan_ok "$iface" || ! adaptador_sordo "$iface"; then
            rm -f "$marca"
            continue
        fi
        if [[ "$DRY_RUN" == 1 ]]; then
            rescatar_usb "$iface" || salida=1
            continue
        fi
        ahora=$(date +%s)
        if [[ ! -f "$marca" ]]; then
            echo "$ahora" > "$marca"
            crit "$iface: el adaptador USB $(puerto_usb "$iface") no recibe nada y el kernel registra Tx timeout; si sigue asi en ${ESPERA_SORDO} s, se reconecta"
            continue
        fi
        primero=$(cat "$marca" 2>/dev/null)
        [[ "$primero" =~ ^[0-9]+$ ]] || { echo "$ahora" > "$marca"; continue; }
        (( ahora - primero >= ESPERA_SORDO )) || continue
        rescatar_usb "$iface"; r=$?
        [[ $r -eq 0 ]] || salida=$r
    done
    return "$salida"
}

# Las pruebas (tests/prueba-quorum.sh) cargan las funciones sin diagnosticar ni remediar.
[[ "${WAN_WATCHDOG_SIN_PRINCIPAL:-0}" == 1 ]] && return 0

# --- Diagnostico -------------------------------------------------------------------------

ruta_ok=1; dns_ok=1; wan1_ok=1; wan2_ok=1
confirmar_fallo sondear_ruta                       && ruta_ok=0
confirmar_fallo sondear_dns                        && dns_ok=0
sondear_wan "$WAN1_IF"                             || wan1_ok=0
sondear_wan "$WAN2_IF"                             || wan2_ok=0

resumen="ruta_main=$ruta_ok dns=$dns_ok wan1=$wan1_ok wan2=$wan2_ok"

if [[ $SOLO_ESTADO -eq 1 ]]; then
    echo "$resumen"
    echo "ruta por defecto: $(ip -4 route show default | tr '\n' ' ')"
    echo "remedios en la ultima hora: $(remedios_recientes)/$MAX_REMEDIOS"
    for _i in $WANS_USB; do
        _p=$(puerto_usb "$_i")
        [[ -n "$_p" ]] || continue
        printf 'usb %s: puerto %s, enlace=%s, Tx timeout en %s min=%s, reconexiones en la ultima hora=%s/%s%s\n' \
            "$_i" "$_p" "$(cat "$SYS_NET/$_i/carrier" 2>/dev/null || echo ?)" "$VENTANA_TX" \
            "$(tx_timeouts_recientes "$_i")" "$(remedios_recientes "$DIR_ESTADO/rescates-usb-$_i")" \
            "$MAX_RESCATES_USB" "$([[ -f "$DIR_BLOQUEO/sordo-$_i" ]] && echo ', SORDO (marcado)')"
    done
    if [[ -r "$BLACKBOX_YML" ]]; then
        for _i in "$WAN1_IF" "$WAN2_IF"; do
            _viva=$(ip -4 -o addr show dev "$_i" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -n1)
            _conf=$(ip_en_blackbox "$_i")
            printf 'sondas %s: viva=%s config=%s %s\n' "$_i" "${_viva:-?}" "${_conf:-?}" \
                "$([[ "$_viva" == "$_conf" ]] && echo OK || echo DESFASADAS)"
        done
    fi
    [[ $ruta_ok -eq 1 && $dns_ok -eq 1 ]] && exit 0 || exit 1
fi

# Solo una instancia a la vez a partir de aqui. El bloqueo se toma ANTES de la salida del
# camino feliz porque reconciliar_sondas corre siempre y puede escribir ficheros.
mkdir -p "$DIR_BLOQUEO" 2>/dev/null || true
exec 9>"$BLOQUEO"
flock -n 9 || { log "otra ejecucion en curso, salgo"; exit 0; }

# Corre SIEMPRE, incluso con la ruta y el DNS perfectos: el desfase de IP de las sondas
# ocurre exactamente en ese escenario, asi que la salida temprana nunca lo alcanzaria.
salida_sondas=0
reconciliar_sondas || salida_sondas=1

# Tambien SIEMPRE: con un adaptador colgado, wan-balancer saca esa WAN y la casa sale bien por la
# otra, asi que la ruta y el DNS van perfectos justo cuando hace falta este rescate.
rescatar_adaptadores || { r=$?; [[ $salida_sondas -ne 0 ]] || salida_sondas=$r; }

# Todo bien: ni una linea en el journal, para que cuando aparezca algo signifique algo.
if [[ $ruta_ok -eq 1 && $dns_ok -eq 1 ]]; then
    exit "$salida_sondas"
fi

# Ambas WAN caidas: corte real aguas arriba. Reiniciar no arregla nada y ensucia el diagnostico.
if [[ $wan1_ok -eq 0 && $wan2_ok -eq 0 ]]; then
    crit "las dos WAN estan caidas ($resumen): corte aguas arriba, no se remedia"
    exit 2
fi

if ! hay_cupo; then
    crit "problema detectado ($resumen) pero se alcanzo el limite de $MAX_REMEDIOS remedios en $((VENTANA_REMEDIOS / 60)) min; NO se actua. Revisar a mano."
    exit 3
fi

salida=0

# Caso 1: la casa no sale aunque haya al menos una WAN sana. Es el fallo del 2026-09-12.
if [[ $ruta_ok -eq 0 ]]; then
    crit "la casa no sale por main aunque wan1=$wan1_ok wan2=$wan2_ok: reiniciando wan-balancer"
    reiniciar wan-balancer
    [[ "$DRY_RUN" == 1 ]] || sleep "$ESPERA_TRAS_REMEDIO"
    if [[ "$DRY_RUN" == 1 ]]; then
        :
    elif confirmar_fallo sondear_ruta; then
        crit "la ruta sigue rota tras reiniciar wan-balancer. Revisar a mano: ip route get 1.1.1.1; systemctl status wan-balancer"
        salida=1
    else
        log "ruta restablecida tras reiniciar wan-balancer" warning
        ruta_ok=1
        confirmar_fallo sondear_dns && dns_ok=0 || dns_ok=1
    fi
fi

# Caso 2: se sale a internet pero el resolutor no responde. dnsmasq atascado.
if [[ $ruta_ok -eq 1 && $dns_ok -eq 0 ]]; then
    if hay_cupo; then
        crit "la ruta funciona pero dnsmasq no resuelve $NOMBRE_DNS: reiniciando dnsmasq"
        reiniciar dnsmasq
        [[ "$DRY_RUN" == 1 ]] || sleep "$ESPERA_TRAS_REMEDIO"
        if [[ "$DRY_RUN" == 1 ]]; then
            :
        elif confirmar_fallo sondear_dns; then
            crit "dnsmasq sigue sin resolver tras reiniciarlo. Revisar a mano: systemctl status dnsmasq"
            salida=1
        else
            log "resolucion restablecida tras reiniciar dnsmasq" warning
        fi
    else
        crit "dnsmasq no resuelve pero se agoto el cupo de remedios; NO se actua"
        salida=3
    fi
fi

exit "$salida"

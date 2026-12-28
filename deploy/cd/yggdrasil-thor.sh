#!/usr/bin/env bash
# yggdrasil-thor.sh — Thor: metricas del host que solo existen fuera de los contenedores.
# Lo lanza yggdrasil-thor.timer cada minuto; el servicio `thor` del Compose lo sirve a Mimir.
#
#   - SMART del disco (THOR_DISCOS): atributos que anuncian su muerte. smartctl se ejecuta como
#     mucho cada THOR_SMART_CADA_S; entre medias se reutiliza la ultima lectura. De un NVMe, que no
#     tiene atributos ATA, su registro de salud: temperatura, desgaste, reserva y errores de medio.
#   - Espacio de los sistemas de ficheros (THOR_PUNTOS): sobre todo el share de respaldos del NAS.
#     `df` va con timeout: un NFS `hard` colgado bloquearia el proceso para siempre. Si el punto
#     no esta montado, df devuelve el sistema de ficheros padre: se detecta y se marca como no
#     montado en vez de publicar el espacio de `/` con la etiqueta del NAS.
#   - Que WAN tiene wan-balancer en la ruta por defecto: Heimdall lo compara con wan:up.
#   - Estado de los servicios (para Hlidskjalf, el tablero de pared): los contenedores
#     permanentes del Compose, sacados del inventario que mantiene el vigia de servicios, y las
#     unidades del host. Solo se publican; el aviso sigue siendo cosa del vigia, que no depende
#     de la cadena de alertas. Mas los contenedores de THOR_CONTENEDORES, de fuera del proyecto
#     (Andvari, Bifrost, Hermod): esos no los vigila nadie mas, y Mimir avisa por ellos.
#   - Si Andvari (THOR_ANDVARI, su contenedor) esta sellado: en marcha pero sin abrir ninguna clave.
#   - De cada tunel de Cloudflare de THOR_TUNELES: cuantas conexiones tiene y cuantas perdio en la ultima
#     hora (HIG-326).
#   - Momento del ultimo respaldo completado de cada respaldo de THOR_RESPALDOS (nombre=marca): el de
#     Yggdrasil (yggdrasil-respaldar.sh) y los de otros servicios del host, como Bifrost.
#   - De cada disco, si es mecanico o SSD, y cuantos errores del enlace SATA o de E/S registro el
#     kernel en los ultimos 15 min. smartctl no ve que un disco se caiga del bus: el SSD de datos
#     se cayo asi el 2026-10-19 con SMART limpio.
#   - Cuando caduca el certificado que sirve cada servicio de THOR_CERTIFICADOS (HIG-365).
#   - El tunel a PIA (ADR-0009), si pia-tunel.sh esta en marcha: si responde, si los equipos de
#     PIA_MACS salen por el, cuantos son, el ultimo handshake y la region.
#   - En una Raspberry Pi, si le falta tension (alarma de rpi_volt y caidas del kernel en 15 min) y si va con
#     la frecuencia limitada (vcgencmd get_throttled).
#   - Cuando arranco el host y la temperatura del procesador. Un reinicio que nadie pidio delata un
#     cuelgue: nidavellir se congelaba sin dejar rastro en el registro (2026-10-25) y ahora la
#     reinicia su watchdog.
#   - CPU, memoria y swap del host (HIG-345), de /proc: lo que cabe junto a los servicios que ya tiene.
#   - La ultima actualizacion semanal de paquetes (yggdrasil-actualizar.sh, HIG-267): cuando, si salio bien
#     y cuantos paquetes.
#   - Si hay corriente en la red (ADR-0014): si responden los equipos enchufados a la pared, fuera del UPS
#     (THOR_CORRIENTE_CANARIOS), y el equipo en el UPS por el que pasan (THOR_CORRIENTE_TESTIGO).
#
# La configuracion de cada host (discos, puntos, respaldos) va en /etc/default/yggdrasil-thor, que
# lee la unidad: este repositorio es publico y no debe llevar numeros de serie. THOR_DISCOS admite
# rutas estables (/dev/disk/by-id/...): la etiqueta `disco` es el nombre del kernel al que apuntan.
#
# Escritura atomica (fichero temporal en el MISMO directorio + mv). El directorio se monta entero
# en el contenedor: montar el fichero suelto dejaria al contenedor leyendo el inodo viejo tras cada
# mv (asi fallo blackbox el 2026-10-06).
set -uo pipefail

DIR=${THOR_DIR:-/var/lib/yggdrasil-thor}          # se sirve entero por HTTP: solo host.prom
CACHE=${THOR_CACHE:-/var/cache/yggdrasil-thor}    # salida de smartctl (lleva el n.o de serie): fuera de DIR
DISCOS=${THOR_DISCOS-/dev/sda}                    # vacia (no ausente): un host sin discos SMART (la SD de un Pi)
PUNTOS=${THOR_PUNTOS:-/ /mnt/nas/respaldos}
WANS=${THOR_WANS-wan1 wan2}                       # vacia en un host sin wan-balancer (nidavellir)
SMART_CADA_S=${THOR_SMART_CADA_S:-600}
DF_TIMEOUT_S=${THOR_DF_TIMEOUT_S:-15}
# Atributos SMART publicados: los que predicen fallo (5, 187, 188, 197, 198), el de cable (199)
# y contexto (9 horas, 193 ciclos de carga, 194 temperatura).
ATRIBUTOS=${THOR_ATRIBUTOS:-5 9 187 188 193 194 197 198 199}
# Mismas fuentes que el vigia de servicios: su inventario de contenedores y su lista de unidades.
INVENTARIO=${THOR_INVENTARIO:-/var/lib/yggdrasil-vigia/.inventario}
PROYECTO=${THOR_PROYECTO:-yggdrasil}
# Contenedores de midgard que no son del proyecto y se vigilan igual: la infraestructura de /srv/infra
# (Andvari, Bifrost, Hermod). Uno de la lista que no existe sale con 0.
CONTENEDORES=${THOR_CONTENEDORES:-}
# El contenedor de Andvari (OpenBao): ademas de su salud, si esta sellado. Vacio, no se mira.
ANDVARI=${THOR_ANDVARI:-}
# Contenedores de cloudflared: ademas de su salud, sus conexiones y sus cortes. Vacio, no se miran.
TUNELES=${THOR_TUNELES:-}
CERTIFICADOS=${THOR_CERTIFICADOS:-}
UNIDADES=${THOR_UNIDADES:-docker.service wan-balancer.service pia-tunel.service dnsmasq.service cd-receiver.service wan-watchdog.timer yggdrasil-respaldo.timer yggdrasil-respaldo-vigia.timer yggdrasil-vigia-servicios.timer}
RESPALDO_MARCA=${THOR_RESPALDO_MARCA:-/var/lib/yggdrasil-respaldo/ultimo-exito}
RESPALDOS=${THOR_RESPALDOS:-yggdrasil=$RESPALDO_MARCA}
DOCKER_TIMEOUT_S=${THOR_DOCKER_TIMEOUT_S:-10}
JOURNAL_TIMEOUT_S=${THOR_JOURNAL_TIMEOUT_S:-10}
SYS=${THOR_SYS:-/sys}
PROC=${THOR_PROC:-/proc}
PIA_ESTADO=${THOR_PIA_ESTADO:-/run/yggdrasil-pia/estado}   # lo escribe pia-tunel.sh (ADR-0009)
BALDR_ESTADO=${THOR_BALDR_ESTADO:-/var/lib/yggdrasil-baldr/estado}   # lo escribe yggdrasil-baldr.sh (ADR-0011)
ACTUALIZAR_ESTADO=${THOR_ACTUALIZAR_ESTADO:-/var/lib/yggdrasil-actualizar}   # lo escribe yggdrasil-actualizar.sh (HIG-267)
# Deteccion de apagones (ADR-0014): "nombre=ip" de equipos enchufados a la pared, y la IP del equipo en el
# UPS por el que pasan. Vacios (por defecto, y en nidavellir), no se mira nada.
CANARIOS=${THOR_CORRIENTE_CANARIOS:-}
TESTIGO=${THOR_CORRIENTE_TESTIGO:-}
AHORA=$(date +%s)

mkdir -p "$DIR" "$CACHE"
chmod 0755 "$DIR"
chmod 0700 "$CACHE"
tmp=$(mktemp "$DIR/.host.prom.XXXXXX")
trap 'rm -f "$tmp"' EXIT

etiqueta() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

{
echo "# HELP yggdrasil_thor_timestamp_seconds Momento de la ultima recoleccion de Thor."
echo "# TYPE yggdrasil_thor_timestamp_seconds gauge"
echo "yggdrasil_thor_timestamp_seconds $AHORA"

# --- Arranque y temperatura del procesador ----------------------------------------------------
# btime de /proc/stat: segundos desde la epoca, fijo durante todo el arranque. Si cambia, el host se
# reinicio (HostReiniciado). Ilegible, no se publica.
arranque=$(awk '$1 == "btime" {print $2; exit}' "$PROC/stat" 2>/dev/null)
if [[ "$arranque" =~ ^[0-9]+$ ]]; then
    echo "# HELP yggdrasil_arranque_timestamp_seconds Momento del ultimo arranque del host."
    echo "# TYPE yggdrasil_arranque_timestamp_seconds gauge"
    echo "yggdrasil_arranque_timestamp_seconds $arranque"
fi
# --- CPU, memoria y swap (HIG-345) ------------------------------------------------------------
# Solo los modos ocupados y iowait: `idle` puede retroceder en el kernel, y Mimir leeria ese retroceso
# como un contador a cero. El uso sale de user + system entre los nucleos. Un /proc/stat raro no se publica.
hz=$(getconf CLK_TCK 2>/dev/null); [[ "$hz" =~ ^[1-9][0-9]*$ ]] || hz=100
awk -v hz="$hz" '
    $1 == "cpu" && NF >= 9 { u = $2 + $3; s = $4 + $7 + $8 + $9; w = $6; ok = 1 }
    $1 ~ /^cpu[0-9]+$/ { n++ }
    END {
        if (!ok || !n) exit
        print "# HELP yggdrasil_cpu_seconds_total Segundos de CPU del host, sumados todos los nucleos (iowait es espera de disco, no uso)."
        print "# TYPE yggdrasil_cpu_seconds_total counter"
        printf "yggdrasil_cpu_seconds_total{modo=\"user\"} %.2f\n", u / hz
        printf "yggdrasil_cpu_seconds_total{modo=\"system\"} %.2f\n", s / hz
        printf "yggdrasil_cpu_seconds_total{modo=\"iowait\"} %.2f\n", w / hz
        print "# HELP yggdrasil_cpu_nucleos Nucleos logicos del host."
        print "# TYPE yggdrasil_cpu_nucleos gauge"
        printf "yggdrasil_cpu_nucleos %d\n", n
    }' "$PROC/stat" 2>/dev/null
# %.0f y no %d: el awk de Debian (mawk) recorta %d a 2 GB.
awk '
    $2 ~ /^[0-9]+$/ { v[$1] = $2 * 1024 }
    function serie(nombre, ayuda, valor) {
        print "# HELP " nombre " " ayuda; print "# TYPE " nombre " gauge"; printf "%s %.0f\n", nombre, valor
    }
    END {
        if (!("MemTotal:" in v) || !("MemAvailable:" in v)) exit
        serie("yggdrasil_memoria_total_bytes", "Memoria del host.", v["MemTotal:"])
        serie("yggdrasil_memoria_disponible_bytes", "Memoria que el kernel puede dar sin usar swap (MemAvailable).", v["MemAvailable:"])
        serie("yggdrasil_swap_total_bytes", "Swap del host.", v["SwapTotal:"])
        serie("yggdrasil_swap_usado_bytes", "Swap en uso.", v["SwapTotal:"] - v["SwapFree:"])
    }' "$PROC/meminfo" 2>/dev/null

# El sensor del procesador: k10temp en AMD, coretemp en Intel (su temp1 es el encapsulado), cpu_thermal en
# una Raspberry Pi. Sin el, no se publica.
for h in "$SYS"/class/hwmon/hwmon*; do
    case "$(cat "$h/name" 2>/dev/null)" in k10temp|coretemp|zenpower|cpu_thermal) ;; *) continue ;; esac
    t=$(cat "$h/temp1_input" 2>/dev/null)
    [[ "$t" =~ ^-?[0-9]+$ ]] || continue
    echo "# HELP yggdrasil_cpu_temperatura_celsius Temperatura del procesador."
    echo "# TYPE yggdrasil_cpu_temperatura_celsius gauge"
    awk -v t="$t" 'BEGIN { printf "yggdrasil_cpu_temperatura_celsius %.1f\n", t / 1000 }'
    break
done

# --- SMART -----------------------------------------------------------------------------------
echo "# HELP yggdrasil_smart_atributo Valor RAW de un atributo SMART."
echo "# TYPE yggdrasil_smart_atributo gauge"
echo "# HELP yggdrasil_smart_salud 1 si smartctl -H da PASSED, 0 si no."
echo "# TYPE yggdrasil_smart_salud gauge"
echo "# HELP yggdrasil_smart_lectura_ok 1 si la ultima lectura de smartctl funciono."
echo "# TYPE yggdrasil_smart_lectura_ok gauge"
echo "# HELP yggdrasil_nvme_temperatura_celsius Temperatura de un disco NVMe."
echo "# TYPE yggdrasil_nvme_temperatura_celsius gauge"
echo "# HELP yggdrasil_nvme_desgaste_porcentaje Vida util consumida de un NVMe (Percentage Used)."
echo "# TYPE yggdrasil_nvme_desgaste_porcentaje gauge"
echo "# HELP yggdrasil_nvme_reserva_porcentaje Bloques de reserva que le quedan a un NVMe (Available Spare)."
echo "# TYPE yggdrasil_nvme_reserva_porcentaje gauge"
echo "# HELP yggdrasil_nvme_errores_medio Errores de medio e integridad de datos de un NVMe."
echo "# TYPE yggdrasil_nvme_errores_medio gauge"
echo "# HELP yggdrasil_nvme_horas Horas encendido de un NVMe."
echo "# TYPE yggdrasil_nvme_horas gauge"
nvme=""   # las series NVMe de todos los discos: se escriben juntas tras el bucle
for disco in $DISCOS; do
    nombre=$(basename "$(readlink -f "$disco")")
    cache="$CACHE/smart-$nombre"
    edad=$(( AHORA - $(stat -c %Y "$cache" 2>/dev/null || echo 0) ))
    if [ "$edad" -ge "$SMART_CADA_S" ]; then
        if salida=$(smartctl -H -A "$disco" 2>/dev/null) || [ -n "$salida" ]; then
            printf '%s\n' "$salida" > "$cache.nuevo" && mv -f "$cache.nuevo" "$cache"
        fi
    fi
    if [ -s "$cache" ]; then
        echo "yggdrasil_smart_lectura_ok{disco=\"$nombre\"} 1"
        if grep -q -E 'test result: PASSED|SMART Health Status: OK' "$cache"; then s=1; else s=0; fi
        echo "yggdrasil_smart_salud{disco=\"$nombre\"} $s"
        awk -v d="$nombre" -v lista=" $ATRIBUTOS " '
            $1 ~ /^[0-9]+$/ && index(lista, " " $1 " ") && $10 ~ /^[0-9]+$/ {
                printf "yggdrasil_smart_atributo{disco=\"%s\",id=\"%s\",nombre=\"%s\"} %s\n", d, $1, $2, $10
            }' "$cache"
        # Un NVMe no tiene tabla de atributos ATA: smartctl -A da el registro de salud NVMe, con lineas
        # "Clave:   valor". Se publican la temperatura, el desgaste (Percentage Used, puede pasar de
        # 100), la reserva disponible, los errores de medio y las horas. Los miles llevan coma.
        nvme+="$(awk -v d="$nombre" '
            /^SMART\/Health Information/ { nvme = 1; next }
            !nvme { next }
            {
                i = index($0, ":"); if (!i) next
                clave = substr($0, 1, i - 1); v = substr($0, i + 1)
                sub(/^[ \t]+/, "", v); sub(/[ %].*$/, "", v); gsub(/,/, "", v)
                if (v !~ /^[0-9]+$/) next
                if (clave == "Temperature") m = "temperatura_celsius"
                else if (clave == "Percentage Used") m = "desgaste_porcentaje"
                else if (clave == "Available Spare") m = "reserva_porcentaje"
                else if (clave == "Media and Data Integrity Errors") m = "errores_medio"
                else if (clave == "Power On Hours") m = "horas"
                else next
                printf "yggdrasil_nvme_%s{disco=\"%s\"} %s\n", m, d, v
            }' "$cache")"
        nvme+="
"
    else
        echo "yggdrasil_smart_lectura_ok{disco=\"$nombre\"} 0"
    fi
done
# Formato de texto de Prometheus: las muestras de una familia van seguidas. Con dos NVMe, el bucle
# las intercalaria; sort -s por el nombre las agrupa sin desordenar los discos.
printf '%s' "$nvme" | grep -v '^$' | sort -s -t '{' -k1,1

# --- Tipo de disco y errores del kernel ------------------------------------------------------
# El puerto ATA sale de la ruta del dispositivo en /sys (.../ataN/...); sin el (NVMe, USB) solo se
# cuentan los errores de E/S del propio disco.
echo "# HELP yggdrasil_disco_rotacional 1 si el disco es mecanico, 0 si es SSD."
echo "# TYPE yggdrasil_disco_rotacional gauge"
echo "# HELP yggdrasil_disco_errores_kernel_15m Errores del enlace SATA o de E/S del disco en el registro del kernel en 15 min."
echo "# TYPE yggdrasil_disco_errores_kernel_15m gauge"
# Si journalctl falla no se publica el contador: un 0 diria que el disco esta bien sin saberlo.
if kernel=$(timeout "$JOURNAL_TIMEOUT_S" journalctl -k -q --since "-15min" --no-pager -o cat 2>/dev/null); then
    journal_ok=1
else
    journal_ok=0
fi
for disco in $DISCOS; do
    nombre=$(basename "$(readlink -f "$disco")")
    rotacional=$(cat "$SYS/block/$nombre/queue/rotational" 2>/dev/null)
    if [[ "$rotacional" =~ ^[01]$ ]]; then echo "yggdrasil_disco_rotacional{disco=\"$nombre\"} $rotacional"; fi
    [ "$journal_ok" = 1 ] || continue
    ata=$(readlink -f "$SYS/block/$nombre" 2>/dev/null | grep -o -E '/ata[0-9]+/' | tr -d / | head -n 1)
    patron="I/O error, dev ${nombre}[ ,]|EXT4-fs (error|warning) \(device $nombre"
    if [ -n "$ata" ]; then
        patron="$patron|$ata(\.[0-9]+)?: (exception|failed command|hard resetting link|link is slow|reset failed|disable device)"
    fi
    errores=$(printf '%s\n' "$kernel" | grep -c -E "$patron" || true)
    echo "yggdrasil_disco_errores_kernel_15m{disco=\"$nombre\"} ${errores:-0}"
done

# --- Raspberry Pi: subtension y frecuencia limitada (HIG-269) --------------------------------
# rpi_volt: in0_lcrit_alarm vale 1 mientras la tension esta por debajo del minimo, y el kernel deja un
# "Undervoltage detected" en cada caida (con una fuente justa, decenas por hora). La subtension corrompe la
# SD. Sin rpi_volt (un PC) no se publica nada.
for h in "$SYS"/class/hwmon/hwmon*; do
    [ "$(cat "$h/name" 2>/dev/null)" = rpi_volt ] || continue
    alarma=$(cat "$h/in0_lcrit_alarm" 2>/dev/null)
    [[ "$alarma" =~ ^[01]$ ]] || break
    echo "# HELP yggdrasil_subtension_activa 1 si la tension de la placa esta ahora por debajo del minimo (Raspberry Pi)."
    echo "# TYPE yggdrasil_subtension_activa gauge"
    echo "yggdrasil_subtension_activa $alarma"
    if [ "$journal_ok" = 1 ]; then
        caidas=$(printf '%s\n' "$kernel" | grep -c 'Undervoltage detected' || true)
        echo "# HELP yggdrasil_subtension_eventos_15m Caidas de tension que registro el kernel en 15 min (Raspberry Pi)."
        echo "# TYPE yggdrasil_subtension_eventos_15m gauge"
        echo "yggdrasil_subtension_eventos_15m ${caidas:-0}"
    fi
    break
done
# vcgencmd get_throttled: bits 1 (frecuencia limitada), 2 (throttling) y 3 (limite blando de temperatura) del
# momento. Los bits altos (16-19) dicen lo mismo desde el arranque y no se publican: no se borran nunca.
if command -v vcgencmd >/dev/null 2>&1 && limitado=$(timeout 5 vcgencmd get_throttled 2>/dev/null); then
    limitado=${limitado#throttled=}
    if [[ "$limitado" =~ ^0x[0-9a-fA-F]+$ ]]; then
        echo "# HELP yggdrasil_cpu_limitada 1 si el procesador va ahora con la frecuencia limitada por tension o temperatura (Raspberry Pi)."
        echo "# TYPE yggdrasil_cpu_limitada gauge"
        echo "yggdrasil_cpu_limitada $(( ((limitado >> 1) & 7) != 0 ))"
    fi
fi

# --- Espacio en disco ------------------------------------------------------------------------
echo "# HELP yggdrasil_fs_montado 1 si el punto esta montado y respondio a df a tiempo."
echo "# TYPE yggdrasil_fs_montado gauge"
echo "# HELP yggdrasil_fs_tamano_bytes Tamano del sistema de ficheros."
echo "# TYPE yggdrasil_fs_tamano_bytes gauge"
echo "# HELP yggdrasil_fs_libre_bytes Espacio disponible para usuarios sin privilegios."
echo "# TYPE yggdrasil_fs_libre_bytes gauge"
for punto in $PUNTOS; do
    p=$(etiqueta "$punto")
    # ls dispara el automount antes de df (como hace el respaldo)
    timeout "$DF_TIMEOUT_S" ls "$punto" >/dev/null 2>&1
    linea=$(timeout "$DF_TIMEOUT_S" df -B1 --output=size,avail,target "$punto" 2>/dev/null | tail -n 1)
    read -r tam libre destino <<<"$linea"
    if [ -n "${destino:-}" ] && [ "$destino" = "$punto" ] && [[ "$tam" =~ ^[0-9]+$ ]]; then
        echo "yggdrasil_fs_montado{punto=\"$p\"} 1"
        echo "yggdrasil_fs_tamano_bytes{punto=\"$p\"} $tam"
        echo "yggdrasil_fs_libre_bytes{punto=\"$p\"} $libre"
    else
        echo "yggdrasil_fs_montado{punto=\"$p\"} 0"
    fi
    unset tam libre destino
done

# --- WAN en la ruta del balanceador ----------------------------------------------------------
echo "# HELP yggdrasil_wan_en_ruta 1 si wan-balancer tiene esa WAN en la ruta por defecto."
echo "# TYPE yggdrasil_wan_en_ruta gauge"
ruta=$(ip -4 route show default 2>/dev/null)
for w in $WANS; do
    if grep -q -E "dev $w( |$)" <<<"$ruta"; then e=1; else e=0; fi
    echo "yggdrasil_wan_en_ruta{wan=\"$w\"} $e"
done

# --- Servicios -------------------------------------------------------------------------------
# Contenedores: el inventario del vigia (servicios con restart, sacado del Compose) mas los que
# esten en marcha con la etiqueta del proyecto, para no depender de que el vigia haya corrido.
# Uno del inventario que no existe sale con 0. Las tareas de un solo uso (restart "no") no cuentan.
# Al recrear un contenedor, Compose renombra el viejo a <12 hex del id>_<nombre> mientras levanta el
# nuevo; ese nombre dura segundos y no es un servicio. Sin filtrarlo, una pasada de Thor durante un
# despliegue (2026-10-17, v0.5.10) publico dos servicios caidos que nunca existieron.
echo "# HELP yggdrasil_servicio_ok 1 si el contenedor esta en marcha y sano, o la unidad activa."
echo "# TYPE yggdrasil_servicio_ok gauge"
if docker_ps=$(timeout "$DOCKER_TIMEOUT_S" docker ps -a --filter "label=com.docker.compose.project=$PROYECTO" \
        --format '{{.Names}}' 2>/dev/null); then
    docker_ps=$(printf '%s\n' "$docker_ps" | grep -Ev '^[0-9a-f]{12}_' || true)
    nombres=$( { [ -r "$INVENTARIO" ] && cat "$INVENTARIO"; printf '%s\n' "$docker_ps"; printf '%s\n' $CONTENEDORES; } \
        | grep -E '^[A-Za-z0-9_.-]+$' | sort -u)
    for c in $nombres; do
        s=$(timeout "$DOCKER_TIMEOUT_S" docker inspect -f \
            '{{.HostConfig.RestartPolicy.Name}} {{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{else}}-{{end}}' \
            "$c" 2>/dev/null) || s="- ausente -"
        read -r reinicio estado salud <<<"$s"
        [ "$reinicio" = no ] && continue
        case "$estado $salud" in
            running\ unhealthy|paused\ unhealthy) ok=0 ;;
            running\ *|paused\ *) ok=1 ;;   # paused: el respaldo congela unos segundos
            *) ok=0 ;;
        esac
        echo "yggdrasil_servicio_ok{tipo=\"contenedor\",nombre=\"$c\"} $ok"
    done
fi
for u in $UNIDADES; do
    carga=$(systemctl show -p LoadState --value "$u" 2>/dev/null)
    [ "$carga" = loaded ] || continue   # no instalada en esta maquina
    if systemctl is-active --quiet "$u"; then ok=1; else ok=0; fi
    echo "yggdrasil_servicio_ok{tipo=\"unidad\",nombre=\"$u\"} $ok"
done

# Lo que no esta en ninguna lista y nadie vigilaba (apagon del 2026-10-28, ADR-0011): cualquier unidad
# en estado failed, y los contenedores con politica de reinicio que murieron durante este arranque con
# codigo distinto de 0. Uno parado a mano antes del arranque no cuenta: `unless-stopped` es eso.
echo "# HELP yggdrasil_unidad_fallida 1 por cada unidad de systemd en estado failed."
echo "# TYPE yggdrasil_unidad_fallida gauge"
if fallidas=$(timeout "$DOCKER_TIMEOUT_S" systemctl list-units --failed --plain --no-legend 2>/dev/null); then
    # Sin barras invertidas: una unidad escapada (dev-disk-by\x2duuid...) romperia el formato de la etiqueta.
    printf '%s\n' "$fallidas" | awk '$1 ~ /^[A-Za-z0-9@:._-]+$/ {printf "yggdrasil_unidad_fallida{nombre=\"%s\"} 1\n", $1}'
fi
echo "# HELP yggdrasil_contenedor_caido 1 por cada contenedor con politica de reinicio que murio durante este arranque."
echo "# TYPE yggdrasil_contenedor_caido gauge"
if [[ "${arranque:-}" =~ ^[0-9]+$ ]] && salidos=$(timeout "$DOCKER_TIMEOUT_S" docker ps -a --filter status=exited \
        --format '{{.Names}}' 2>/dev/null); then
    for c in $salidos; do
        [[ "$c" =~ ^[A-Za-z0-9_.-]+$ ]] && [[ ! "$c" =~ ^[0-9a-f]{12}_ ]] || continue
        s=$(timeout "$DOCKER_TIMEOUT_S" docker inspect -f \
            '{{.HostConfig.RestartPolicy.Name}} {{.State.ExitCode}} {{.State.FinishedAt}}' "$c" 2>/dev/null) || continue
        read -r reinicio codigo fin <<<"$s"
        case "$reinicio" in always|unless-stopped|on-failure) ;; *) continue ;; esac
        [ "$codigo" != 0 ] || continue
        fin=$(date -u -d "$fin" +%s 2>/dev/null || echo 0)
        [ "$fin" -ge "$arranque" ] && echo "yggdrasil_contenedor_caido{nombre=\"$c\"} 1"
    done
fi

# --- Baldr (ADR-0011) ------------------------------------------------------------------------
# Su estado tras el ultimo arranque. Sin fichero (Baldr sin instalar) no se publica nada.
if [ -r "$BALDR_ESTADO" ]; then
    baldr() { awk -v k="$1" '$1 == k {print $2; exit}' "$BALDR_ESTADO"; }
    b_f=$(baldr fase); b_p=$(baldr pendientes); b_r=$(baldr relanzados); b_t=$(baldr terminado)
    b_i=$(baldr apagon_inicio); b_l=$(baldr limpio)
    if [[ "$b_f" =~ ^[0-5]$ && "$b_p" =~ ^[0-9]+$ && "$b_t" =~ ^[0-9]+$ ]]; then
        echo "# HELP yggdrasil_baldr_fase Fase de Baldr: 0 a 4 en curso, 5 terminado."
        echo "# TYPE yggdrasil_baldr_fase gauge"
        echo "yggdrasil_baldr_fase $b_f"
        echo "# HELP yggdrasil_baldr_pendientes Lo que Baldr dejo pendiente al terminar."
        echo "# TYPE yggdrasil_baldr_pendientes gauge"
        echo "yggdrasil_baldr_pendientes $b_p"
        echo "# HELP yggdrasil_baldr_terminado_timestamp_seconds Cuando termino Baldr por ultima vez (0 si no ha terminado)."
        echo "# TYPE yggdrasil_baldr_terminado_timestamp_seconds gauge"
        echo "yggdrasil_baldr_terminado_timestamp_seconds $b_t"
        if [[ "$b_r" =~ ^[0-9]+$ ]]; then
            echo "# HELP yggdrasil_baldr_relanzados Jobs que Baldr relanzo tras el ultimo arranque."
            echo "# TYPE yggdrasil_baldr_relanzados gauge"
            echo "yggdrasil_baldr_relanzados $b_r"
        fi
        if [[ "$b_i" =~ ^[0-9]+$ && "$b_i" != 0 && "$b_l" =~ ^[01]$ ]]; then
            echo "# HELP yggdrasil_baldr_caida_timestamp_seconds Ultima entrada del registro antes del ultimo arranque."
            echo "# TYPE yggdrasil_baldr_caida_timestamp_seconds gauge"
            echo "yggdrasil_baldr_caida_timestamp_seconds $b_i"
            echo "# HELP yggdrasil_baldr_apagado_limpio 1 si el host se apago en orden, 0 si fue un corte."
            echo "# TYPE yggdrasil_baldr_apagado_limpio gauge"
            echo "yggdrasil_baldr_apagado_limpio $b_l"
        fi
    fi
fi

# --- Andvari ---------------------------------------------------------------------------------
# Sellado, Andvari sigue en marcha pero no abre ninguna clave: el gateway responde 503 a todo lo cifrado. Su
# healthcheck ya lo cuenta como no sano; esto dice ademas que es el sello, no el contenedor. `bao status`
# sale con 2 cuando esta sellado, pero escribe el estado igual. Sin respuesta legible no se publica nada:
# un 0 diria que esta abierto.
if [ -n "$ANDVARI" ]; then
    estado=$(timeout "$DOCKER_TIMEOUT_S" docker exec "$ANDVARI" bao status -format=json 2>/dev/null || true)
    sellado=""
    if printf '%s' "$estado" | grep -Eq '"sealed":[[:space:]]*true'; then sellado=1
    elif printf '%s' "$estado" | grep -Eq '"sealed":[[:space:]]*false'; then sellado=0
    fi
    if [ -n "$sellado" ]; then
        echo "# HELP yggdrasil_andvari_sellado 1 si Andvari (OpenBao) esta sellado y no abre ninguna clave."
        echo "# TYPE yggdrasil_andvari_sellado gauge"
        echo "yggdrasil_andvari_sellado $sellado"
    fi
fi

# --- Tuneles de Cloudflare (HIG-326) ---------------------------------------------------------
# Con dos replicas por servicio, una puede estar sin conexiones y desde fuera no se nota: se pierde el
# relevo en silencio. Las conexiones salen de /ready de cloudflared, que cuenta las registradas; su metrica
# ha_connections cuenta tambien las que estan reintentando. Los cortes, de su log: es lo unico comun a QUIC
# y HTTP/2, y cada caida completa deja cuatro. Un contenedor parado no se publica: lo dice
# yggdrasil_servicio_ok. Uno que no contesta sale sin lectura, no con 0 conexiones.
if [ -n "$TUNELES" ]; then
    t_con=""; t_cor=""; t_lec=""
    for c in $TUNELES; do
        [[ "$c" =~ ^[A-Za-z0-9_.-]+$ ]] || continue
        s=$(timeout "$DOCKER_TIMEOUT_S" docker inspect -f \
            '{{.State.Running}} {{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$c" 2>/dev/null) || continue
        read -r marcha ips <<<"$s"
        [ "$marcha" = true ] || continue
        con=""
        for ip in $ips; do
            [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || continue
            con=$(timeout 5 curl -s -m 3 "http://$ip:20241/ready" 2>/dev/null | sed -nE 's/.*"readyConnections":([0-9]+).*/\1/p')
            [ -n "$con" ] && break
        done
        if [ -n "$con" ]; then
            t_con+="yggdrasil_tunel_conexiones{nombre=\"$c\"} $con"$'\n'
            t_lec+="yggdrasil_tunel_lectura_ok{nombre=\"$c\"} 1"$'\n'
        else
            t_lec+="yggdrasil_tunel_lectura_ok{nombre=\"$c\"} 0"$'\n'
        fi
        if registro=$(timeout "$DOCKER_TIMEOUT_S" docker logs --since 1h "$c" 2>&1); then
            t_cor+="yggdrasil_tunel_cortes_1h{nombre=\"$c\"} $(grep -c 'Connection terminated' <<<"$registro")"$'\n'
        fi
    done
    echo "# HELP yggdrasil_tunel_conexiones Conexiones de un tunel de Cloudflare registradas ahora (cuatro si esta entero)."
    echo "# TYPE yggdrasil_tunel_conexiones gauge"
    printf '%s' "$t_con"
    echo "# HELP yggdrasil_tunel_cortes_1h Conexiones que ha perdido el tunel en la ultima hora."
    echo "# TYPE yggdrasil_tunel_cortes_1h gauge"
    printf '%s' "$t_cor"
    echo "# HELP yggdrasil_tunel_lectura_ok 1 si cloudflared dijo cuantas conexiones tiene."
    echo "# TYPE yggdrasil_tunel_lectura_ok gauge"
    printf '%s' "$t_lec"
fi

# --- Certificados (HIG-365) ------------------------------------------------------------------
# Se mira el que se sirve, no el fichero: uno renovado sin reiniciar el servicio caduca igual.
# THOR_CERTIFICADOS: "<nombre>=<ip>:<puerto>" separados por espacios.
if [ -n "$CERTIFICADOS" ]; then
    c_fin=""; c_lec=""
    for c in $CERTIFICADOS; do
        nombre=${c%%=*}; destino=${c#*=}
        [[ "$nombre" =~ ^[a-z0-9_-]+$ && "$destino" =~ ^[a-zA-Z0-9.-]+:[0-9]+$ ]] || continue
        fin=$(timeout 8 openssl s_client -connect "$destino" </dev/null 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null)
        fin=${fin#notAfter=}
        # `date -d ""` no falla: da las 00:00 de hoy.
        if [ -n "$fin" ] && fin=$(date -u -d "$fin" +%s 2>/dev/null); then
            c_fin+="yggdrasil_certificado_caducidad_timestamp_seconds{nombre=\"$nombre\"} $fin"$'\n'
            c_lec+="yggdrasil_certificado_lectura_ok{nombre=\"$nombre\"} 1"$'\n'
        else
            c_lec+="yggdrasil_certificado_lectura_ok{nombre=\"$nombre\"} 0"$'\n'
        fi
    done
    echo "# HELP yggdrasil_certificado_caducidad_timestamp_seconds Caducidad del certificado que sirve ahora el servicio."
    echo "# TYPE yggdrasil_certificado_caducidad_timestamp_seconds gauge"
    printf '%s' "$c_fin"
    echo "# HELP yggdrasil_certificado_lectura_ok 1 si el servicio enseño su certificado."
    echo "# TYPE yggdrasil_certificado_lectura_ok gauge"
    printf '%s' "$c_lec"
fi

# --- Tunel PIA (ADR-0009) --------------------------------------------------------------------
# pia-tunel.sh deja su estado en /run/yggdrasil-pia/estado. El fichero desaparece con el servicio
# (RuntimeDirectory): entonces no se publica nada y avisa la unidad (yggdrasil_servicio_ok).
if [ -r "$PIA_ESTADO" ]; then
    pia() { awk -v k="$1" '$1 == k {print $2; exit}' "$PIA_ESTADO"; }
    pia_t=$(pia tunel); pia_d=$(pia desvio); pia_e=$(pia equipos); pia_h=$(pia handshake); pia_r=$(pia region)
    if [[ "$pia_t" =~ ^[01]$ && "$pia_d" =~ ^[01]$ && "$pia_e" =~ ^[0-9]+$ && "$pia_h" =~ ^[0-9]+$ ]]; then
        [[ "$pia_r" =~ ^[a-z0-9_-]+$ ]] || pia_r=desconocida
        echo "# HELP yggdrasil_pia_tunel_up 1 si el tunel a PIA responde."
        echo "# TYPE yggdrasil_pia_tunel_up gauge"
        echo "yggdrasil_pia_tunel_up $pia_t"
        echo "# HELP yggdrasil_pia_desvio_activo 1 si los equipos de PIA_MACS salen por el tunel."
        echo "# TYPE yggdrasil_pia_desvio_activo gauge"
        echo "yggdrasil_pia_desvio_activo $pia_d"
        echo "# HELP yggdrasil_pia_equipos Equipos configurados para salir por el tunel (PIA_MACS)."
        echo "# TYPE yggdrasil_pia_equipos gauge"
        echo "yggdrasil_pia_equipos $pia_e"
        echo "# HELP yggdrasil_pia_handshake_timestamp_seconds Ultimo handshake de WireGuard con PIA."
        echo "# TYPE yggdrasil_pia_handshake_timestamp_seconds gauge"
        echo "yggdrasil_pia_handshake_timestamp_seconds $pia_h"
        echo "# HELP yggdrasil_pia_region_info Region de PIA del tunel."
        echo "# TYPE yggdrasil_pia_region_info gauge"
        echo "yggdrasil_pia_region_info{region=\"$pia_r\"} 1"
        # Contadores para la revision de la ADR-0009: se reinician con el servicio (increase() lo absorbe)
        pia_s=$(pia sondas); pia_p=$(pia perdidas); pia_l=$(pia levantamientos); pia_x=$(pia rechazos); pia_rtt=$(pia rtt_ms)
        if [[ "$pia_s" =~ ^[0-9]+$ && "$pia_p" =~ ^[0-9]+$ && "$pia_l" =~ ^[0-9]+$ && "$pia_x" =~ ^[0-9]+$ ]]; then
            echo "# HELP yggdrasil_pia_sondas_total Sondas por el tunel con el desvio activo."
            echo "# TYPE yggdrasil_pia_sondas_total counter"
            echo "yggdrasil_pia_sondas_total $pia_s"
            echo "# HELP yggdrasil_pia_sondas_perdidas_total Sondas por el tunel sin respuesta, con el desvio activo."
            echo "# TYPE yggdrasil_pia_sondas_perdidas_total counter"
            echo "yggdrasil_pia_sondas_perdidas_total $pia_p"
            echo "# HELP yggdrasil_pia_levantamientos_total Veces que el tunel se ha levantado con una clave nueva."
            echo "# TYPE yggdrasil_pia_levantamientos_total counter"
            echo "yggdrasil_pia_levantamientos_total $pia_l"
            echo "# HELP yggdrasil_pia_rechazos_total Veces que PIA no dio token o rechazo la clave."
            echo "# TYPE yggdrasil_pia_rechazos_total counter"
            echo "yggdrasil_pia_rechazos_total $pia_x"
        fi
        if [[ "$pia_rtt" =~ ^[0-9]+([.][0-9]+)?$ && "$pia_rtt" != 0 ]]; then
            echo "# HELP yggdrasil_pia_rtt_ms RTT de la ultima sonda que respondio por el tunel."
            echo "# TYPE yggdrasil_pia_rtt_ms gauge"
            echo "yggdrasil_pia_rtt_ms $pia_rtt"
        fi
    fi
fi

# --- Corriente de la red (ADR-0014) ----------------------------------------------------------
# El UPS de midgard (APC Easy UPS) no tiene puerto de datos: un apagon solo se ve de forma indirecta.
# Los canarios son equipos enchufados a la PARED, fuera del UPS; el testigo, un equipo EN el UPS por el que
# pasan los canarios (el punto de acceso). Si ningun canario responde y el testigo si, se fue la luz; si el
# testigo tampoco, no se sabe y la regla no concluye nada. Tres pings por equipo: un enchufe wifi en ahorro
# de energia puede perder uno. Una IP o un nombre con formato raro no se publica.
if [ -n "$CANARIOS" ]; then
    echo "# HELP yggdrasil_corriente_canario_up 1 si responde el equipo enchufado a la pared (fuera del UPS)."
    echo "# TYPE yggdrasil_corriente_canario_up gauge"
fi
responde() { [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] && ping -n -q -c 3 -i 0.3 -W 1 "$1" >/dev/null 2>&1; }
for c in $CANARIOS; do
    nombre=${c%%=*}; ip=${c#*=}
    [[ "$nombre" =~ ^[a-z0-9_-]+$ && "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || continue
    if responde "$ip"; then e=1; else e=0; fi
    echo "yggdrasil_corriente_canario_up{canario=\"$nombre\"} $e"
done
if [[ "$TESTIGO" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; then
    echo "# HELP yggdrasil_corriente_testigo_up 1 si responde el equipo en el UPS por el que pasan los canarios."
    echo "# TYPE yggdrasil_corriente_testigo_up gauge"
    if responde "$TESTIGO"; then e=1; else e=0; fi
    echo "yggdrasil_corriente_testigo_up $e"
fi

# --- Respaldos -------------------------------------------------------------------------------
# Junto a una marca llamada ultimo-exito puede haber un ultimo-intento ("<inicio> <1|0> <duracion_s>"),
# que el respaldo escribe salga bien o mal (HIG-234): de ahi salen los fallos y la tira de ejecuciones.
echo "# HELP yggdrasil_respaldo_ultimo_exito_timestamp_seconds Momento del ultimo respaldo completado."
echo "# TYPE yggdrasil_respaldo_ultimo_exito_timestamp_seconds gauge"
intentos=""; resultados=""; duraciones=""
for r in $RESPALDOS; do
    nombre=${r%%=*}; ruta=${r#*=}
    [[ "$nombre" =~ ^[a-z0-9_-]+$ ]] || continue
    marca=$(cat "$ruta" 2>/dev/null)
    if [[ "$marca" =~ ^[0-9]+$ ]]; then
        echo "yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo=\"$nombre\"} $marca"
    fi
    [ "${ruta##*/}" = ultimo-exito ] || continue
    ts=""; res=""; dur=""
    { read -r ts res dur < "${ruta%/*}/ultimo-intento"; } 2>/dev/null
    if [[ "$ts" =~ ^[0-9]+$ && "$res" =~ ^[01]$ && "$dur" =~ ^[0-9]+$ ]]; then
        intentos+="yggdrasil_respaldo_ultimo_intento_timestamp_seconds{respaldo=\"$nombre\"} $ts"$'\n'
        resultados+="yggdrasil_respaldo_resultado{respaldo=\"$nombre\"} $res"$'\n'
        duraciones+="yggdrasil_respaldo_duracion_seconds{respaldo=\"$nombre\"} $dur"$'\n'
    fi
done
echo "# HELP yggdrasil_respaldo_ultimo_intento_timestamp_seconds Inicio del ultimo intento de respaldo, saliera bien o mal."
echo "# TYPE yggdrasil_respaldo_ultimo_intento_timestamp_seconds gauge"
printf '%s' "$intentos"
echo "# HELP yggdrasil_respaldo_resultado 1 si el ultimo intento de respaldo salio bien, 0 si fallo."
echo "# TYPE yggdrasil_respaldo_resultado gauge"
printf '%s' "$resultados"
echo "# HELP yggdrasil_respaldo_duracion_seconds Duracion del ultimo intento de respaldo."
echo "# TYPE yggdrasil_respaldo_duracion_seconds gauge"
printf '%s' "$duraciones"

# --- Actualizacion semanal (HIG-267) ---------------------------------------------------------
# ultimo-intento: "<inicio> <1|0> <duracion_s> <paquetes>"; ultimo-exito: epoch. Sin ficheros (la
# actualizacion sin instalar, o aun sin correr) no se publica nada.
a_ts=""; a_res=""; a_dur=""; a_paq=""
{ read -r a_ts a_res a_dur a_paq < "$ACTUALIZAR_ESTADO/ultimo-intento"; } 2>/dev/null
if [[ "$a_ts" =~ ^[0-9]+$ && "$a_res" =~ ^[01]$ && "$a_dur" =~ ^[0-9]+$ && "$a_paq" =~ ^[0-9]+$ ]]; then
    echo "# HELP yggdrasil_actualizacion_ultimo_intento_timestamp_seconds Inicio de la ultima actualizacion semanal, saliera bien o mal."
    echo "# TYPE yggdrasil_actualizacion_ultimo_intento_timestamp_seconds gauge"
    echo "yggdrasil_actualizacion_ultimo_intento_timestamp_seconds $a_ts"
    echo "# HELP yggdrasil_actualizacion_resultado 1 si la ultima actualizacion semanal salio bien, 0 si fallo o aborto."
    echo "# TYPE yggdrasil_actualizacion_resultado gauge"
    echo "yggdrasil_actualizacion_resultado $a_res"
    echo "# HELP yggdrasil_actualizacion_duracion_seconds Duracion de la ultima actualizacion semanal."
    echo "# TYPE yggdrasil_actualizacion_duracion_seconds gauge"
    echo "yggdrasil_actualizacion_duracion_seconds $a_dur"
    echo "# HELP yggdrasil_actualizacion_paquetes Paquetes que instalo o iba a instalar la ultima actualizacion semanal."
    echo "# TYPE yggdrasil_actualizacion_paquetes gauge"
    echo "yggdrasil_actualizacion_paquetes $a_paq"
fi
a_exito=$(cat "$ACTUALIZAR_ESTADO/ultimo-exito" 2>/dev/null)
if [[ "$a_exito" =~ ^[0-9]+$ ]]; then
    echo "# HELP yggdrasil_actualizacion_ultimo_exito_timestamp_seconds Fin de la ultima actualizacion semanal correcta."
    echo "# TYPE yggdrasil_actualizacion_ultimo_exito_timestamp_seconds gauge"
    echo "yggdrasil_actualizacion_ultimo_exito_timestamp_seconds $a_exito"
fi
} > "$tmp"

chmod 0644 "$tmp"
mv -f "$tmp" "$DIR/host.prom"
trap - EXIT

#!/usr/bin/env bash
# prueba-thor.sh — pruebas de yggdrasil-thor.sh con smartctl, df, timeout e ip simulados.
# No toca el disco ni la red. Uso:  bash deploy/cd/tests/prueba-thor.sh
set -uo pipefail

AQUI=$(cd "$(dirname "$0")" && pwd)
THOR="$AQUI/../yggdrasil-thor.sh"
T=""
trap '[ -n "$T" ] && rm -rf "$T"' EXIT
T=$(mktemp -d)
mkdir -p "$T/bin" "$T/pub" "$T/cache"

cat > "$T/smart.txt" <<'EOF'
smartctl 7.4 2023-08-01 r5530 [x86_64-linux-6.8.0] (local build)
=== START OF READ SMART DATA SECTION ===
SMART overall-health self-assessment test result: PASSED

=== START OF READ SMART DATA SECTION ===
SMART Attributes Data Structure revision number: 10
ID# ATTRIBUTE_NAME          FLAG     VALUE WORST THRESH TYPE      UPDATED  WHEN_FAILED RAW_VALUE
  1 Raw_Read_Error_Rate     0x000f   111   099   006    Pre-fail  Always       -       37254704
  5 Reallocated_Sector_Ct   0x0033   100   100   036    Pre-fail  Always       -       0
  9 Power_On_Hours          0x0032   057   057   000    Old_age   Always       -       37968
187 Reported_Uncorrect      0x0032   001   001   000    Old_age   Always       -       1375
193 Load_Cycle_Count        0x0032   001   001   000    Old_age   Always       -       609732
194 Temperature_Celsius     0x0022   038   045   000    Old_age   Always       -       38 (0 14 0 0 0)
197 Current_Pending_Sector  0x0012   100   100   000    Old_age   Always       -       16
198 Offline_Uncorrectable   0x0010   100   100   000    Old_age   Offline      -       16
199 UDMA_CRC_Error_Count    0x003e   200   001   000    Old_age   Always       -       229963
EOF

# smartctl sale con 4 o 64 cuando el registro de errores tiene entradas aunque haya leido bien
cat > "$T/bin/smartctl" <<'EOF'
#!/usr/bin/env bash
echo llamada >> "$STUB/smartctl.log"
[ -f "$STUB/smartctl-falla" ] && exit 2
case "${*: -1}" in *nvme*) cat "$STUB/smart-nvme.txt"; exit 0 ;; esac
cat "$STUB/smart.txt"; exit 64
EOF
# smartctl -H -A de un NVMe (el de nidavellir, 2026-12-24) con contadores distintos de cero y miles
# con coma: no hay tabla de atributos ATA, solo el registro de salud NVMe
cat > "$T/smart-nvme.txt" <<'EOF'
smartctl 7.5 2025-04-30 r5714 [x86_64-linux-7.0.0-48-generic] (local build)
=== START OF SMART DATA SECTION ===
SMART overall-health self-assessment test result: PASSED

SMART/Health Information (NVMe Log 0x02, NSID 0xffffffff)
Critical Warning:                   0x00
Temperature:                        41 Celsius
Available Spare:                    97%
Available Spare Threshold:          1%
Percentage Used:                    3%
Data Units Read:                    54,748 [28.0 GB]
Data Units Written:                 1,435,051 [734 GB]
Power Cycles:                       4
Power On Hours:                     1,234
Unsafe Shutdowns:                   3
Media and Data Integrity Errors:    2
Error Information Log Entries:      0
Temperature Sensor 1:               41 Celsius
Temperature Sensor 2:               44 Celsius
EOF
cat > "$T/bin/timeout" <<'EOF'
#!/usr/bin/env bash
shift; exec "$@"
EOF
# df -B1 --output=size,avail,target <punto>
cat > "$T/bin/df" <<'EOF'
#!/usr/bin/env bash
p="${*: -1}"
[ -f "$STUB/df-cuelga" ] && [ "$p" = /mnt/nas/respaldos ] && exit 124
echo "     1B-blocks         Avail Mounted on"
case "$p" in
  /) echo "490000000000 440000000000 /" ;;
  /mnt/nas/respaldos)
     if [ -f "$STUB/nas-montado" ]; then echo "3600000000000 173000000000 /mnt/nas/respaldos"
     else echo "490000000000 440000000000 /"; fi ;;
esac
EOF
cat > "$T/bin/ip" <<'EOF'
#!/usr/bin/env bash
cat "$STUB/ruta"
EOF
# docker ps -a ... --format '{{.Names}}'  /  docker inspect -f '...' <nombre>
# $STUB/contenedores: "<nombre> <restart> <estado> <salud>" por linea
# Con --filter status=exited e inspect de ExitCode: $STUB/salidos, "<nombre> <restart> <codigo> <FinishedAt>"
cat > "$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
[ -f "$STUB/docker-caido" ] && exit 1
case "$*" in *status=exited*) awk '{print $1}' "$STUB/salidos" 2>/dev/null; exit 0 ;; esac
# Tuneles: $STUB/tuneles, "<nombre> <en marcha> <ip> <ip>"; su log, en $STUB/log-<nombre>
case "$*" in *NetworkSettings*) l=$(grep "^${*: -1} " "$STUB/tuneles") || exit 1; echo "${l#* }"; exit 0 ;; esac
case "$*" in *ExitCode*) l=$(grep "^${*: -1} " "$STUB/salidos") || exit 1; echo "${l#* }"; exit 0 ;; esac
case "$1" in
  ps) awk '{print $1}' "$STUB/contenedores" ;;
  inspect) l=$(grep "^${*: -1} " "$STUB/contenedores") || exit 1; echo "${l#* }" ;;
  logs) echo "$*" >> "$STUB/logs.log"; cat "$STUB/log-${*: -1}" >&2 ;;   # cloudflared escribe en stderr
  # docker exec <andvari> bao status -format=json: $STUB/bao-status, con el codigo de $STUB/bao-rc
  exec) [ -f "$STUB/bao-status" ] || exit 1; cat "$STUB/bao-status"; exit "$(cat "$STUB/bao-rc" 2>/dev/null || echo 0)" ;;
esac
EOF
# systemctl show -p LoadState --value <u>  /  systemctl is-active --quiet <u>
# $STUB/unidades: "<unidad> <activa|inactiva>"; las que no estan, not-found
cat > "$T/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
u="${*: -1}"; l=$(grep "^$u " "$STUB/unidades")
case "$1" in
  show) [ -n "$l" ] && echo loaded || echo not-found ;;
  is-active) [ "${l#* }" = activa ] ;;
  list-units) cat "$STUB/fallidas" 2>/dev/null ;;   # --failed --plain --no-legend
esac
EOF
# journalctl -k --since -15min ... : las lineas de $STUB/kernel
cat > "$T/bin/journalctl" <<'EOF'
#!/usr/bin/env bash
[ -f "$STUB/journal-falla" ] && exit 1
cat "$STUB/kernel"
EOF
# ping ... <ip>: responde si la IP esta en $STUB/responden; cada llamada queda en $STUB/ping.log
cat > "$T/bin/ping" <<'EOF'
#!/usr/bin/env bash
echo "${*: -1}" >> "$STUB/ping.log"
grep -qxF -- "${*: -1}" "$STUB/responden" 2>/dev/null
EOF
# curl ... http://<ip>:20241/ready: el cuerpo de $STUB/ready-<ip>; sin fichero, conexion rechazada
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
u=${*: -1}; ip=${u#http://}; ip=${ip%%:*}
[ "$u" = "http://$ip:20241/ready" ] || exit 7
cat "$STUB/ready-$ip" 2>/dev/null || exit 7
EOF
# openssl s_client -connect <destino> | openssl x509 -noout -enddate: la fecha de $STUB/cert-<destino>
cat > "$T/bin/openssl" <<'STUB_OPENSSL'
#!/usr/bin/env bash
case "$1" in
  s_client) cat "$STUB/cert-${3%:*}" 2>/dev/null || exit 1 ;;
  x509) read -r f || exit 1; echo "notAfter=$f" ;;
esac
STUB_OPENSSL
chmod +x "$T/bin/"*

# /sys simulado: sda mecanico en ata1, sdb SSD en ata6. THOR_DISCOS nombra el SSD por una ruta
# estable (by-id), como en midgard.
for d in "sda ata1 0 1" "sdb ata6 5 0"; do
    read -r nombre ata host rota <<<"$d"
    dev="$T/sys/devices/pci0000:00/0000:00:17.0/$ata/host$host/target$host:0:0/$host:0:0:0/block/$nombre"
    mkdir -p "$dev/queue" "$T/sys/block"
    echo "$rota" > "$dev/queue/rotational"
    ln -s "$dev" "$T/sys/block/$nombre"
done
mkdir -p "$T/dev/disk/by-id"
touch "$T/dev/sdb"
ln -s "$T/dev/sdb" "$T/dev/disk/by-id/ata-SSD_DE_PRUEBA"
# ata16 no es ata1; un disco que se cae del bus deja exception, failed command y resets, y despues
# los errores de E/S y de ext4 del dispositivo
cat > "$T/kernel" <<'EOF'
ata1.00: configured for UDMA/133
ata16: hard resetting link
ata6.00: exception Emask 0x0 SAct 0x1f SErr 0x0 action 0x6 frozen
ata6.00: failed command: WRITE FPDMA QUEUED
ata6: hard resetting link
ata6: SATA link up 3.0 Gbps (SStatus 123 SControl 300)
ata6.00: configured for UDMA/133
I/O error, dev sdb, sector 2048 op 0x1:(WRITE) flags 0x0 phys_seg 1 prio class 2
EXT4-fs error (device sdb): ext4_find_entry:1455: inode #2: comm ls: reading directory lblock 0
EOF

# /proc/stat y los sensores: acpitz es la placa, k10temp el procesador
mkdir -p "$T/proc" "$T/sys/class/hwmon/hwmon0" "$T/sys/class/hwmon/hwmon1"
printf '%s\n' "cpu  15180143 475221 4832511 109577030 1547903 7 166413 5 99 0" "cpu0 1 0 1 1 0 0 0 0 0 0" \
    "cpu1 1 0 1 1 0 0 0 0 0 0" "btime 1792900000" "processes 4242" > "$T/proc/stat"
printf '%s\n' "MemTotal:       13727376 kB" "MemFree:          361000 kB" "MemAvailable:   10225336 kB" \
    "SwapTotal:       4194300 kB" "SwapFree:        4136332 kB" "HugePages_Total:       0" > "$T/proc/meminfo"
echo acpitz > "$T/sys/class/hwmon/hwmon0/name"; echo 27800 > "$T/sys/class/hwmon/hwmon0/temp1_input"
echo k10temp > "$T/sys/class/hwmon/hwmon1/name"; echo 41500 > "$T/sys/class/hwmon/hwmon1/temp1_input"

echo "default via 192.168.1.1 dev wan1 " > "$T/ruta"
touch "$T/nas-montado"
printf '%s\n' "yggdrasil-grafana always running healthy" "yggdrasil-prometheus unless-stopped running -" \
    "yggdrasil-node-red unless-stopped running unhealthy" "yggdrasil-mosquitto unless-stopped exited -" \
    "yggdrasil-prometheus-pausado unless-stopped paused -" "yggdrasil-node-red-init no exited -" \
    "545d8f5f4ab3_yggdrasil-host-metrics unless-stopped exited -" > "$T/contenedores"   # renombrado de Compose al recrear
printf '%s\n' yggdrasil-grafana yggdrasil-alertmanager > "$T/inventario"   # alertmanager: no existe
printf '%s\n' "docker.service activa" "wan-balancer.service inactiva" > "$T/unidades"
echo 1792180000 > "$T/ultimo-exito"

export STUB="$T" PATH="$T/bin:$PATH" THOR_DIR="$T/pub" THOR_CACHE="$T/cache" THOR_SMART_CADA_S=600 \
    THOR_INVENTARIO="$T/inventario" THOR_RESPALDO_MARCA="$T/ultimo-exito" THOR_SYS="$T/sys" THOR_PROC="$T/proc" \
    THOR_DISCOS="/dev/sda $T/dev/disk/by-id/ata-SSD_DE_PRUEBA" \
    THOR_PIA_ESTADO="$T/sin-pia" THOR_BALDR_ESTADO="$T/sin-baldr" \
    THOR_ACTUALIZAR_ESTADO="$T/sin-actualizar"   # hermetica: en midgard existen los reales
fallos=0
ok()  { echo "ok   $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
tiene()    { if grep -qF -- "$2" "$T/pub/host.prom"; then ok "$1"; else mal "$1"; fi; }
no_tiene() { if grep -qF -- "$2" "$T/pub/host.prom"; then mal "$1"; else ok "$1"; fi; }
pasada() { bash "$THOR" || mal "el recolector salio con error"; }

pasada
tiene "marca de tiempo" "yggdrasil_thor_timestamp_seconds "
# CPU, memoria y swap (HIG-345)
hz=$(getconf CLK_TCK)
cpu() { awk -v v="$2" -v hz="$hz" -v m="$1" 'BEGIN { printf "yggdrasil_cpu_seconds_total{modo=\"%s\"} %.2f", m, v / hz }'; }
tiene "CPU: user suma nice" "$(cpu user 15655364)"
tiene "CPU: system suma irq, softirq y steal" "$(cpu system 4998936)"
tiene "CPU: iowait aparte" "$(cpu iowait 1547903)"
no_tiene "CPU: idle no se publica" 'modo="idle"'
tiene "CPU: nucleos" 'yggdrasil_cpu_nucleos 2'
tiene "memoria total, por encima de 2 GB sin recortar" 'yggdrasil_memoria_total_bytes 14056833024'
tiene "memoria disponible (MemAvailable, no MemFree)" 'yggdrasil_memoria_disponible_bytes 10470744064'
tiene "swap total" 'yggdrasil_swap_total_bytes 4294963200'
tiene "swap en uso" 'yggdrasil_swap_usado_bytes 59359232'
tiene "pendientes = 16" 'yggdrasil_smart_atributo{disco="sda",id="197",nombre="Current_Pending_Sector"} 16'
tiene "errores de cable" 'yggdrasil_smart_atributo{disco="sda",id="199",nombre="UDMA_CRC_Error_Count"} 229963'
tiene "temperatura sin el detalle entre parentesis" 'yggdrasil_smart_atributo{disco="sda",id="194",nombre="Temperature_Celsius"} 38'
no_tiene "atributos fuera de la lista no se publican" 'id="1",'
tiene "salud PASSED aunque smartctl salga con 64" 'yggdrasil_smart_salud{disco="sda"} 1'
tiene "lectura ok" 'yggdrasil_smart_lectura_ok{disco="sda"} 1'
tiene "NAS montado" 'yggdrasil_fs_montado{punto="/mnt/nas/respaldos"} 1'
tiene "NAS libre" 'yggdrasil_fs_libre_bytes{punto="/mnt/nas/respaldos"} 173000000000'
tiene "raiz" 'yggdrasil_fs_tamano_bytes{punto="/"} 490000000000'
tiene "wan1 en la ruta" 'yggdrasil_wan_en_ruta{wan="wan1"} 1'
tiene "wan2 fuera de la ruta" 'yggdrasil_wan_en_ruta{wan="wan2"} 0'
[ "$(stat -c %a "$T/pub/host.prom")" = 644 ] && ok "host.prom legible (644)" || mal "host.prom legible (644)"
[ -z "$(find "$T/pub" -name '.host.prom.*')" ] && ok "sin temporales en el directorio servido" || mal "sin temporales en el directorio servido"
[ -z "$(find "$T/pub" -name 'smart*')" ] && [ -s "$T/cache/smart-sda" ] && ok "la cache de smartctl queda fuera del directorio servido" || mal "la cache de smartctl queda fuera del directorio servido"
tiene "contenedor sano" 'yggdrasil_servicio_ok{tipo="contenedor",nombre="yggdrasil-grafana"} 1'
tiene "contenedor sin healthcheck en marcha" 'yggdrasil_servicio_ok{tipo="contenedor",nombre="yggdrasil-prometheus"} 1'
tiene "contenedor unhealthy" 'yggdrasil_servicio_ok{tipo="contenedor",nombre="yggdrasil-node-red"} 0'
tiene "contenedor parado" 'yggdrasil_servicio_ok{tipo="contenedor",nombre="yggdrasil-mosquitto"} 0'
tiene "contenedor en pausa (respaldo) cuenta como en marcha" 'yggdrasil_servicio_ok{tipo="contenedor",nombre="yggdrasil-prometheus-pausado"} 1'
tiene "contenedor del inventario que no existe" 'yggdrasil_servicio_ok{tipo="contenedor",nombre="yggdrasil-alertmanager"} 0'
no_tiene "tarea de un solo uso (restart no) fuera" 'nombre="yggdrasil-node-red-init"'
no_tiene "contenedor viejo renombrado por Compose al recrear fuera" 'nombre="545d8f5f4ab3_'
tiene "unidad activa" 'yggdrasil_servicio_ok{tipo="unidad",nombre="docker.service"} 1'
tiene "unidad inactiva" 'yggdrasil_servicio_ok{tipo="unidad",nombre="wan-balancer.service"} 0'
no_tiene "unidad no instalada se salta" 'nombre="dnsmasq.service"'
tiene "ultimo respaldo, por defecto el de yggdrasil" 'yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo="yggdrasil"} 1792180000'
tiene "ruta by-id: la etiqueta es el nombre del kernel" 'yggdrasil_smart_lectura_ok{disco="sdb"} 1'
[ -s "$T/cache/smart-sdb" ] && ok "ruta by-id: cache por nombre del kernel" || mal "ruta by-id: cache por nombre del kernel"
no_tiene "ruta by-id: el nombre del enlace no sale" 'ata-SSD_DE_PRUEBA'
tiene "mecanico" 'yggdrasil_disco_rotacional{disco="sda"} 1'
tiene "SSD" 'yggdrasil_disco_rotacional{disco="sdb"} 0'
tiene "errores del kernel del SSD: exception, failed command, reset, E/S y ext4" 'yggdrasil_disco_errores_kernel_15m{disco="sdb"} 5'
tiene "ata16 y un configured no cuentan para sda" 'yggdrasil_disco_errores_kernel_15m{disco="sda"} 0'
tiene "arranque del host (btime)" 'yggdrasil_arranque_timestamp_seconds 1792900000'
tiene "temperatura del procesador: k10temp, no la de la placa" 'yggdrasil_cpu_temperatura_celsius 41.5'

pasada
[ "$(wc -l < "$T/smartctl.log")" = 2 ] && ok "segunda pasada: reutiliza la cache, no llama a smartctl" || mal "segunda pasada: reutiliza la cache"

printf 'default \n\tnexthop via 192.168.1.1 dev wan1 weight 1 \n\tnexthop via 192.168.2.1 dev wan2 weight 1 \n' > "$T/ruta"
pasada
tiene "multipath: wan1 en la ruta" 'yggdrasil_wan_en_ruta{wan="wan1"} 1'
tiene "multipath: wan2 en la ruta" 'yggdrasil_wan_en_ruta{wan="wan2"} 1'

rm "$T/nas-montado"
pasada
tiene "NAS sin montar: df devuelve / y se marca como no montado" 'yggdrasil_fs_montado{punto="/mnt/nas/respaldos"} 0'
no_tiene "NAS sin montar: no publica el espacio de / con la etiqueta del NAS" 'yggdrasil_fs_libre_bytes{punto="/mnt/nas/respaldos"}'

touch "$T/nas-montado" "$T/df-cuelga"
pasada
tiene "df colgado (timeout): no montado" 'yggdrasil_fs_montado{punto="/mnt/nas/respaldos"} 0'
rm "$T/df-cuelga"

rm -f "$T/cache/smart-"*; touch "$T/smartctl-falla"
pasada
tiene "smartctl sin salida y sin cache: lectura fallida" 'yggdrasil_smart_lectura_ok{disco="sda"} 0'
no_tiene "smartctl sin salida: no inventa atributos" 'yggdrasil_smart_atributo{'

touch "$T/docker-caido"; echo basura > "$T/ultimo-exito"
pasada
no_tiene "docker caido: no publica contenedores" 'tipo="contenedor"'
tiene "docker caido: las unidades siguen" 'yggdrasil_servicio_ok{tipo="unidad",nombre="docker.service"} 1'
grep -q '^yggdrasil_respaldo_ultimo_exito_timestamp_seconds' "$T/pub/host.prom" \
    && mal "marca de respaldo no numerica: no se publica" || ok "marca de respaldo no numerica: no se publica"
rm "$T/docker-caido"

echo 1792180000 > "$T/ultimo-exito"; echo 1792190000 > "$T/bifrost-exito"
touch "$T/journal-falla"
THOR_RESPALDOS="yggdrasil=$T/ultimo-exito bifrost=$T/bifrost-exito falta=$T/no-existe Mal\"o=$T/bifrost-exito" pasada
tiene "varios respaldos: yggdrasil" 'yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo="yggdrasil"} 1792180000'
tiene "varios respaldos: bifrost" 'yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo="bifrost"} 1792190000'
no_tiene "respaldo sin marca: no se publica" 'respaldo="falta"'
no_tiene "nombre de respaldo invalido: no se publica" 'respaldo="Mal'
no_tiene "journalctl falla: no publica un 0 que diga que el disco esta bien" 'yggdrasil_disco_errores_kernel_15m{'
tiene "journalctl falla: el tipo de disco sigue" 'yggdrasil_disco_rotacional{disco="sdb"} 0'

rm "$T/journal-falla"

# Ultimo intento junto a la marca (HIG-234): solo al lado de una marca llamada ultimo-exito. La de
# bifrost (bifrost-exito) comparte directorio en la prueba y no debe tomar el intento de yggdrasil.
echo "1792170000 0 742" > "$T/ultimo-intento"
THOR_RESPALDOS="yggdrasil=$T/ultimo-exito bifrost=$T/bifrost-exito" pasada
tiene "intento: inicio" 'yggdrasil_respaldo_ultimo_intento_timestamp_seconds{respaldo="yggdrasil"} 1792170000'
tiene "intento: fallido" 'yggdrasil_respaldo_resultado{respaldo="yggdrasil"} 0'
tiene "intento: duracion" 'yggdrasil_respaldo_duracion_seconds{respaldo="yggdrasil"} 742'
tiene "intento: el exito anterior sigue" 'yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo="yggdrasil"} 1792180000'
no_tiene "intento: una marca que no se llama ultimo-exito no lee el de al lado" 'yggdrasil_respaldo_resultado{respaldo="bifrost"}'
# Formato de texto de Prometheus: las muestras de cada familia de respaldo van seguidas, tras su TYPE
partidas=$(awk '!/^#/ { m = $0; sub(/[{ ].*/, "", m); if (m ~ /^yggdrasil_respaldo_/ && m != ultima && (m in vista)) print m; vista[m] = 1; ultima = m }' "$T/pub/host.prom")
[ -z "$partidas" ] && ok "cada familia de respaldo en un solo grupo" || mal "familias de respaldo partidas: $partidas"
echo "1792200000 1 655" > "$T/ultimo-intento"
pasada
tiene "intento correcto" 'yggdrasil_respaldo_resultado{respaldo="yggdrasil"} 1'
for basura in "1792200000 2 655" "1792200000 1" "x 1 655" ""; do
    echo "$basura" > "$T/ultimo-intento"
    pasada
    no_tiene "intento mal formado ($basura): no se publica" 'yggdrasil_respaldo_resultado{'
done
rm "$T/ultimo-intento"
pasada
no_tiene "sin intento: no inventa nada" 'yggdrasil_respaldo_ultimo_intento_timestamp_seconds{'
tiene "sin intento: el exito sigue" 'yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo="yggdrasil"} 1792180000'

# --- Contenedores de fuera del proyecto, y el sello de Andvari ---------------------------------------
printf '{"initialized": true, "sealed": false}\n' > "$T/bao-status"
THOR_CONTENEDORES="bifrost-nats" THOR_ANDVARI=andvari-openbao pasada
tiene "contenedor de fuera del proyecto que no existe: 0" 'yggdrasil_servicio_ok{tipo="contenedor",nombre="bifrost-nats"} 0'
tiene "Andvari abierto" 'yggdrasil_andvari_sellado 0'
printf '{\n  "initialized": true,\n  "sealed": true\n}\n' > "$T/bao-status"; echo 2 > "$T/bao-rc"
THOR_ANDVARI=andvari-openbao pasada
tiene "Andvari sellado, aunque bao status salga con 2" 'yggdrasil_andvari_sellado 1'
no_tiene "sin THOR_CONTENEDORES no entra nada de fuera" 'nombre="bifrost-nats"'
rm "$T/bao-status" "$T/bao-rc"
THOR_ANDVARI=andvari-openbao pasada
no_tiene "Andvari sin respuesta: no se publica un 0 que diga que esta abierto" 'yggdrasil_andvari_sellado'
printf '{"sealed": true}\n' > "$T/bao-status"
pasada
no_tiene "sin THOR_ANDVARI no se mira" 'yggdrasil_andvari_sellado'
rm "$T/bao-status"

# --- Tunel PIA (ADR-0009) ---
pasada
no_tiene "sin estado de pia-tunel no se publica el tunel" 'yggdrasil_pia_'
printf '%s\n' "tunel 1" "desvio 1" "equipos 1" "handshake 1792000000" "region us_florida" \
    "sondas 120" "perdidas 3" "rtt_ms 61.2" "levantamientos 2" "rechazos 1" > "$T/pia-estado"
THOR_PIA_ESTADO="$T/pia-estado" pasada
tiene "sondas por el tunel" 'yggdrasil_pia_sondas_total 120'
tiene "sondas perdidas" 'yggdrasil_pia_sondas_perdidas_total 3'
tiene "levantamientos" 'yggdrasil_pia_levantamientos_total 2'
tiene "rechazos de PIA" 'yggdrasil_pia_rechazos_total 1'
tiene "RTT del tunel" 'yggdrasil_pia_rtt_ms 61.2'
tiene "tunel PIA arriba" 'yggdrasil_pia_tunel_up 1'
tiene "desvio PIA activo" 'yggdrasil_pia_desvio_activo 1'
tiene "equipos por PIA" 'yggdrasil_pia_equipos 1'
tiene "ultimo handshake" 'yggdrasil_pia_handshake_timestamp_seconds 1792000000'
tiene "region de PIA" 'yggdrasil_pia_region_info{region="us_florida"} 1'
printf '%s\n' "tunel 1" "desvio x" "equipos 1" "handshake 0" "region us_florida" > "$T/pia-estado"
THOR_PIA_ESTADO="$T/pia-estado" pasada
no_tiene "estado de PIA ilegible: no se publica nada" 'yggdrasil_pia_'
printf '%s\n' "tunel 1" "desvio 1" "equipos 1" "handshake 0" "region us_florida" "sondas x" "rtt_ms 0" > "$T/pia-estado"
THOR_PIA_ESTADO="$T/pia-estado" pasada
tiene "estado de una version anterior (sin contadores): el resto se publica" 'yggdrasil_pia_desvio_activo 1'
no_tiene "contadores ilegibles: no se publican" 'yggdrasil_pia_sondas_total'
no_tiene "RTT 0 (sin sonda que respondiera): no se publica" 'yggdrasil_pia_rtt_ms'
printf '%s\n' "tunel 0" "desvio 0" "equipos 1" "handshake 0" 'region "x' > "$T/pia-estado"
THOR_PIA_ESTADO="$T/pia-estado" pasada
tiene "region con caracteres raros: desconocida" 'yggdrasil_pia_region_info{region="desconocida"} 1'
rm "$T/pia-estado"
cp "$T/unidades" "$T/unidades.antes"
echo "pia-tunel.service inactiva" >> "$T/unidades"
pasada
tiene "pia-tunel instalado y parado: unidad a 0" 'yggdrasil_servicio_ok{tipo="unidad",nombre="pia-tunel.service"} 0'
mv "$T/unidades.antes" "$T/unidades"
pasada
no_tiene "pia-tunel sin instalar: no se publica" 'nombre="pia-tunel.service"'

# --- Un host sin balanceador ni sensores (nidavellir) ---
rm -rf "$T/sys/class/hwmon/hwmon1"
THOR_WANS="" THOR_PROC="$T/no-existe" pasada
no_tiene "THOR_WANS vacia: no publica WAN que este host no tiene" 'yggdrasil_wan_en_ruta{'
no_tiene "sin /proc/stat legible: no se publica el arranque" 'yggdrasil_arranque_timestamp_seconds '
no_tiene "sin /proc/stat legible: no se publica la CPU" 'yggdrasil_cpu_'
no_tiene "sin /proc/meminfo legible: no se publica la memoria" 'yggdrasil_memoria_'
no_tiene "solo la placa (acpitz): no se publica la temperatura del procesador" 'yggdrasil_cpu_temperatura_celsius'
pasada
tiene "THOR_WANS sin definir: wan1 y wan2 por defecto" 'yggdrasil_wan_en_ruta{wan="wan2"}'

# --- Unidades fallidas y contenedores muertos fuera de las listas (ADR-0011) ---
# btime 1792900000 = 2026-10-25T21:46:40Z; el contenedor parado antes de esa hora no cuenta
printf '%s\n' "mnt-nas-descargas.mount loaded failed failed /mnt/nas/descargas" \
    'dev-disk-by\x2duuid-1234.swap loaded failed failed Swap' > "$T/fallidas"
printf '%s\n' "transmission unless-stopped 128 2026-10-28T11:59:31.5Z" "manual unless-stopped 137 2026-10-20T00:00:00Z" \
    "init no 1 2026-10-28T11:58:00Z" "limpio always 0 2026-10-28T11:58:00Z" > "$T/salidos"
pasada
tiene "unidad fallida: se publica" 'yggdrasil_unidad_fallida{nombre="mnt-nas-descargas.mount"} 1'
no_tiene "unidad con barra invertida: no rompe la etiqueta" 'x2duuid'
tiene "contenedor muerto en este arranque: caido" 'yggdrasil_contenedor_caido{nombre="transmission"} 1'
no_tiene "contenedor parado antes del arranque: no cuenta" 'yggdrasil_contenedor_caido{nombre="manual"}'
no_tiene "tarea de un solo uso: no cuenta" 'yggdrasil_contenedor_caido{nombre="init"}'
no_tiene "salida con codigo 0: no cuenta" 'yggdrasil_contenedor_caido{nombre="limpio"}'
rm "$T/fallidas" "$T/salidos"
pasada
no_tiene "sin unidades fallidas: ninguna serie" 'yggdrasil_unidad_fallida{'

# --- Baldr (ADR-0011) ---
printf '%s\n' "apagon_inicio 1793160230" "arranque 1793188246" "fase 5" "limpio 0" "pendientes 2" \
    "reintentados 1" "relanzados 3" "terminado 1793190000" > "$T/baldr-estado"
THOR_BALDR_ESTADO="$T/baldr-estado" pasada
tiene "Baldr: fase" 'yggdrasil_baldr_fase 5'
tiene "Baldr: pendientes" 'yggdrasil_baldr_pendientes 2'
tiene "Baldr: terminado" 'yggdrasil_baldr_terminado_timestamp_seconds 1793190000'
tiene "Baldr: relanzados" 'yggdrasil_baldr_relanzados 3'
tiene "Baldr: caida" 'yggdrasil_baldr_caida_timestamp_seconds 1793160230'
tiene "Baldr: corte, no apagado limpio" 'yggdrasil_baldr_apagado_limpio 0'
printf '%s\n' "fase 2" "pendientes 0" "terminado 0" "apagon_inicio 0" > "$T/baldr-estado"
THOR_BALDR_ESTADO="$T/baldr-estado" pasada
tiene "Baldr en curso: fase 2 y sin terminar" 'yggdrasil_baldr_terminado_timestamp_seconds 0'
no_tiene "Baldr sin arranque anterior: sin caida" 'yggdrasil_baldr_caida_timestamp_seconds'
echo "fase x" > "$T/baldr-estado"
THOR_BALDR_ESTADO="$T/baldr-estado" pasada
no_tiene "estado de Baldr ilegible: no se publica" 'yggdrasil_baldr_fase'
THOR_BALDR_ESTADO="$T/no-existe" pasada
no_tiene "Baldr sin instalar: no se publica" 'yggdrasil_baldr_'

# --- Actualizacion semanal (HIG-267) ---
mkdir -p "$T/actualizar"
echo "1793500000 1 412 7" > "$T/actualizar/ultimo-intento"; echo 1793500412 > "$T/actualizar/ultimo-exito"
THOR_ACTUALIZAR_ESTADO="$T/actualizar" pasada
tiene "actualizacion: inicio del intento" 'yggdrasil_actualizacion_ultimo_intento_timestamp_seconds 1793500000'
tiene "actualizacion: resultado" 'yggdrasil_actualizacion_resultado 1'
tiene "actualizacion: duracion" 'yggdrasil_actualizacion_duracion_seconds 412'
tiene "actualizacion: paquetes" 'yggdrasil_actualizacion_paquetes 7'
tiene "actualizacion: ultimo exito" 'yggdrasil_actualizacion_ultimo_exito_timestamp_seconds 1793500412'
echo "1793600000 0 5" > "$T/actualizar/ultimo-intento"
THOR_ACTUALIZAR_ESTADO="$T/actualizar" pasada
no_tiene "actualizacion: intento mal formado no se publica" 'yggdrasil_actualizacion_resultado'
tiene "actualizacion: el ultimo exito se publica aparte" 'yggdrasil_actualizacion_ultimo_exito_timestamp_seconds 1793500412'
pasada
no_tiene "actualizacion sin instalar: no se publica" 'yggdrasil_actualizacion_'

# --- Raspberry Pi: temperatura, subtension, frecuencia limitada y sin discos SMART (HIG-269) ---
mkdir -p "$T/sys/class/hwmon/hwmon5" "$T/sys/class/hwmon/hwmon6"
echo cpu_thermal > "$T/sys/class/hwmon/hwmon5/name"; echo 76312 > "$T/sys/class/hwmon/hwmon5/temp1_input"
echo rpi_volt > "$T/sys/class/hwmon/hwmon6/name"; echo 1 > "$T/sys/class/hwmon/hwmon6/in0_lcrit_alarm"
cp "$T/kernel" "$T/kernel.antes"
printf '%s\n' "hwmon hwmon1: Undervoltage detected!" "hwmon hwmon1: Voltage normalised" "hwmon hwmon1: Undervoltage detected!" > "$T/kernel"
printf '%s\n' '#!/usr/bin/env bash' 'cat "$STUB/throttled"' > "$T/bin/vcgencmd"; chmod +x "$T/bin/vcgencmd"
echo "throttled=0x70002" > "$T/throttled"
THOR_DISCOS="" pasada
tiene "Pi: temperatura de cpu_thermal" 'yggdrasil_cpu_temperatura_celsius 76.3'
tiene "Pi: subtension activa" 'yggdrasil_subtension_activa 1'
tiene "Pi: caidas de tension en 15 min" 'yggdrasil_subtension_eventos_15m 2'
tiene "Pi: frecuencia limitada ahora (bit 1)" 'yggdrasil_cpu_limitada 1'
no_tiene "THOR_DISCOS vacia: ninguna lectura SMART" 'yggdrasil_smart_lectura_ok{'
no_tiene "THOR_DISCOS vacia: ningun disco" 'yggdrasil_disco_errores_kernel_15m{'
echo "throttled=0x70000" > "$T/throttled"; echo 0 > "$T/sys/class/hwmon/hwmon6/in0_lcrit_alarm"; : > "$T/kernel"
THOR_DISCOS="" pasada
tiene "Pi: solo bits historicos, no limitada ahora" 'yggdrasil_cpu_limitada 0'
tiene "Pi: sin subtension ahora" 'yggdrasil_subtension_activa 0'
tiene "Pi: sin caidas en 15 min" 'yggdrasil_subtension_eventos_15m 0'
touch "$T/journal-falla"
THOR_DISCOS="" pasada
rm "$T/journal-falla"
no_tiene "Pi: journalctl falla, no publica un 0 de caidas" 'yggdrasil_subtension_eventos_15m'
echo "basura" > "$T/throttled"
THOR_DISCOS="" pasada
no_tiene "Pi: vcgencmd ilegible, no se publica" 'yggdrasil_cpu_limitada'
rm -rf "$T/sys/class/hwmon/hwmon5" "$T/sys/class/hwmon/hwmon6" "$T/bin/vcgencmd" "$T/throttled"
mv "$T/kernel.antes" "$T/kernel"
pasada
no_tiene "un PC: sin metricas de Raspberry Pi" 'yggdrasil_subtension_'
no_tiene "un PC sin vcgencmd: sin frecuencia limitada" 'yggdrasil_cpu_limitada'

# --- Corriente de la red (ADR-0014) ---
# Direcciones de documentacion (RFC 5737): el repositorio es publico.
rm -f "$T/ping.log"
pasada
no_tiene "sin canarios ni testigo: no se publica la corriente" 'yggdrasil_corriente_'
[ ! -s "$T/ping.log" ] && ok "sin canarios ni testigo: no hace ningun ping" || mal "sin canarios ni testigo: no hace ningun ping"
printf '%s\n' 192.0.2.11 192.0.2.12 192.0.2.1 > "$T/responden"
CANARIOS_PRUEBA="enchufe-sala=192.0.2.11 enchufe-cocina=192.0.2.12 Mal=192.0.2.13 roto=999.1 inyectado=192.0.2.14;id"
THOR_CORRIENTE_CANARIOS="$CANARIOS_PRUEBA" THOR_CORRIENTE_TESTIGO=192.0.2.1 pasada
tiene "con luz: canario de la sala" 'yggdrasil_corriente_canario_up{canario="enchufe-sala"} 1'
tiene "con luz: canario de la cocina" 'yggdrasil_corriente_canario_up{canario="enchufe-cocina"} 1'
tiene "con luz: testigo" 'yggdrasil_corriente_testigo_up 1'
no_tiene "nombre con mayusculas: no se publica" 'canario="Mal"'
no_tiene "IP mal formada: no se publica" 'canario="roto"'
no_tiene "IP con algo detras: no se publica" 'canario="inyectado"'
if grep -qvE '^192\.0\.2\.(1|11|12)$' "$T/ping.log"; then mal "solo hace ping a direcciones validas"; else ok "solo hace ping a direcciones validas"; fi
echo 192.0.2.1 > "$T/responden"
THOR_CORRIENTE_CANARIOS="$CANARIOS_PRUEBA" THOR_CORRIENTE_TESTIGO=192.0.2.1 pasada
tiene "apagon: canario de la sala a 0" 'yggdrasil_corriente_canario_up{canario="enchufe-sala"} 0'
tiene "apagon: canario de la cocina a 0" 'yggdrasil_corriente_canario_up{canario="enchufe-cocina"} 0'
tiene "apagon: el testigo en el UPS sigue" 'yggdrasil_corriente_testigo_up 1'
: > "$T/responden"
THOR_CORRIENTE_CANARIOS="$CANARIOS_PRUEBA" THOR_CORRIENTE_TESTIGO=192.0.2.1 pasada
tiene "punto de acceso caido: testigo a 0" 'yggdrasil_corriente_testigo_up 0'
THOR_CORRIENTE_CANARIOS="enchufe-sala=192.0.2.11" THOR_CORRIENTE_TESTIGO="192.0.2.1 x" pasada
no_tiene "testigo mal formado: no se publica" 'yggdrasil_corriente_testigo_up'
tiene "testigo mal formado: los canarios siguen" 'yggdrasil_corriente_canario_up{canario="enchufe-sala"} 0'

# --- Tuneles de Cloudflare (HIG-326) -----------------------------------------------------------
printf '%s\n' "hive-tunel true 172.22.0.3 " "hive-tunel-replica true 10.0.0.9 172.22.0.7 " "mudo true 172.22.0.8 " \
    "parado false " "de-host true invalid IP " > "$T/tuneles"
echo '{"status":200,"readyConnections":4,"connectorId":"x"}' > "$T/ready-172.22.0.3"
echo '{"status":503,"readyConnections":0,"connectorId":"y"}' > "$T/ready-172.22.0.7"
printf '%s\n' "2026-12-26T20:31:00Z INF Registered tunnel connection connIndex=0" \
    "2026-12-26T20:32:00Z WRN Connection terminated error=x connIndex=0" \
    "2026-12-26T20:32:00Z WRN Connection terminated error=x connIndex=1" > "$T/log-hive-tunel"
echo "2026-12-26T20:31:00Z INF Registered tunnel connection connIndex=0" > "$T/log-hive-tunel-replica"
: > "$T/log-mudo"
THOR_TUNELES="hive-tunel hive-tunel-replica mudo parado de-host no-existe" pasada
tiene "tunel con sus cuatro conexiones" 'yggdrasil_tunel_conexiones{nombre="hive-tunel"} 4'
tiene "tunel sin conexiones, aunque /ready de 503 y su IP buena sea la segunda" 'yggdrasil_tunel_conexiones{nombre="hive-tunel-replica"} 0'
tiene "cortes de la ultima hora" 'yggdrasil_tunel_cortes_1h{nombre="hive-tunel"} 2'
tiene "tunel sin cortes: 0" 'yggdrasil_tunel_cortes_1h{nombre="hive-tunel-replica"} 0'
grep -qxF 'logs --since 1h hive-tunel' "$T/logs.log" && ok "solo se lee la ultima hora del log" || mal "solo se lee la ultima hora del log"
tiene "tunel leido" 'yggdrasil_tunel_lectura_ok{nombre="hive-tunel"} 1'
tiene "tunel que no contesta: sin lectura" 'yggdrasil_tunel_lectura_ok{nombre="mudo"} 0'
no_tiene "tunel que no contesta: no se inventa un 0" 'yggdrasil_tunel_conexiones{nombre="mudo"}'
no_tiene "contenedor parado: lo avisa yggdrasil_servicio_ok" 'nombre="parado"'
tiene "red del host, sin IP: sin lectura" 'yggdrasil_tunel_lectura_ok{nombre="de-host"} 0'
no_tiene "contenedor que no existe" 'nombre="no-existe"'
partidas=$(awk '!/^#/ { m = $0; sub(/[{ ].*/, "", m); if (m ~ /^yggdrasil_tunel_/ && m != ultima && (m in vista)) print m; vista[m] = 1; ultima = m }' "$T/pub/host.prom")
[ -z "$partidas" ] && ok "tuneles: cada familia en un solo grupo" || mal "tuneles: familias partidas: $partidas"
echo 'algo raro' > "$T/ready-172.22.0.3"; rm "$T/log-hive-tunel"
THOR_TUNELES="hive-tunel" pasada
tiene "respuesta ilegible: sin lectura" 'yggdrasil_tunel_lectura_ok{nombre="hive-tunel"} 0'
no_tiene "log que no se puede leer: no se publica un 0" 'yggdrasil_tunel_cortes_1h{'
pasada
no_tiene "sin THOR_TUNELES no se mira" 'yggdrasil_tunel_'

# --- Certificados (HIG-365) --------------------------------------------------------------------
echo "Dec 27 00:00:00 2028 GMT" > "$T/cert-192.0.2.10"
THOR_CERTIFICADOS="ratatosk=192.0.2.10:8883 mudo=192.0.2.99:8883 mal-formado" pasada
tiene "certificado: su caducidad" 'yggdrasil_certificado_caducidad_timestamp_seconds{nombre="ratatosk"} 1861488000'
tiene "certificado leido" 'yggdrasil_certificado_lectura_ok{nombre="ratatosk"} 1'
tiene "servicio que no responde: sin lectura" 'yggdrasil_certificado_lectura_ok{nombre="mudo"} 0'
no_tiene "servicio que no responde: no se inventa una fecha" 'yggdrasil_certificado_caducidad_timestamp_seconds{nombre="mudo"}'
no_tiene "entrada mal formada" 'nombre="mal-formado"'
pasada
no_tiene "sin THOR_CERTIFICADOS no se mira" 'yggdrasil_certificado_'

# NVMe (HIG-266): el registro de salud sustituye a los atributos ATA
touch "$T/dev/nvme0n1"; rm -f "$T/smartctl-falla"   # la prueba de smartctl roto lo dejo puesto
THOR_DISCOS="/dev/sda $T/dev/nvme0n1" pasada
tiene "NVMe: salud PASSED" 'yggdrasil_smart_salud{disco="nvme0n1"} 1'
tiene "NVMe: temperatura (Temperature, no los sensores)" 'yggdrasil_nvme_temperatura_celsius{disco="nvme0n1"} 41'
tiene "NVMe: desgaste sin el %" 'yggdrasil_nvme_desgaste_porcentaje{disco="nvme0n1"} 3'
tiene "NVMe: reserva (Available Spare, no su umbral)" 'yggdrasil_nvme_reserva_porcentaje{disco="nvme0n1"} 97'
tiene "NVMe: errores de medio" 'yggdrasil_nvme_errores_medio{disco="nvme0n1"} 2'
tiene "NVMe: horas sin la coma de los miles" 'yggdrasil_nvme_horas{disco="nvme0n1"} 1234'
no_tiene "NVMe: sin atributos ATA" 'yggdrasil_smart_atributo{disco="nvme0n1"'
no_tiene "NVMe: el umbral de la reserva no se cuela" 'yggdrasil_nvme_reserva_porcentaje{disco="nvme0n1"} 1'
[ "$(grep -c 'yggdrasil_nvme_temperatura_celsius{' "$T/pub/host.prom")" = 1 ] && ok "NVMe: una sola temperatura por disco" || mal "NVMe: una sola temperatura por disco"
no_tiene "disco ATA: sin series NVMe" 'yggdrasil_nvme_temperatura_celsius{disco="sda"}'
tiene "disco ATA: sus atributos siguen" 'yggdrasil_smart_atributo{disco="sda",id="194",nombre="Temperature_Celsius"} 38'
touch "$T/dev/nvme1n1"
THOR_DISCOS="$T/dev/nvme0n1 /dev/sda $T/dev/nvme1n1" pasada
partidas=$(awk '!/^#/ { m = $0; sub(/[{ ].*/, "", m); if (m ~ /^yggdrasil_nvme_/ && m != ultima && (m in vista)) print m; vista[m] = 1; ultima = m }' "$T/pub/host.prom")
[ -z "$partidas" ] && ok "dos NVMe: cada familia NVMe en un solo grupo" || mal "dos NVMe: familias partidas: $partidas"
[ "$(grep 'yggdrasil_nvme_temperatura_celsius{' "$T/pub/host.prom" | tr '\n' ' ')" = 'yggdrasil_nvme_temperatura_celsius{disco="nvme0n1"} 41 yggdrasil_nvme_temperatura_celsius{disco="nvme1n1"} 41 ' ] \
    && ok "dos NVMe: los discos en el orden de THOR_DISCOS" || mal "dos NVMe: los discos en el orden de THOR_DISCOS"

echo
[ "$fallos" -eq 0 ] && echo "todas las pruebas pasan" || { echo "$fallos prueba(s) fallan"; exit 1; }

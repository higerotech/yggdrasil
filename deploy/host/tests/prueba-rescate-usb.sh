#!/usr/bin/env bash
# prueba-rescate-usb.sh — rescate de adaptadores USB colgados en wan-watchdog (HIG-262), con /sys,
# ip, ping, journalctl, curl y logger simulados. No toca la red ni el USB.
# Uso:  bash deploy/host/tests/prueba-rescate-usb.sh
# Las variables de estado (wan1_ok, DRY_RUN, WANS_USB...) las lee wan-watchdog.sh, cargado con `.`:
# shellcheck disable=SC2034
set -uo pipefail

AQUI=$(cd "$(dirname "$0")" && pwd)
T=""
trap '[ -n "$T" ] && rm -rf "$T"' EXIT
T=$(mktemp -d)
mkdir -p "$T/bin"

# ip -4 -o addr show dev <if>  |  ip -4 route show table all dev <if>
cat > "$T/bin/ip" <<'EOF'
#!/usr/bin/env bash
n="${*: -1}"
case "$*" in
    *"addr show"*)  [ -f "$STUB/ip-$n" ] && echo "2: $n    inet $(cat "$STUB/ip-$n")/24 brd x scope global $n" ;;
    *"route show"*) [ -f "$STUB/gw-$n" ] && echo "default via $(cat "$STUB/gw-$n") proto dhcp" ;;
esac
exit 0
EOF
# ping -I <if> <gw>: si el gateway "contesta", sube el contador de recibidos de la interfaz
cat > "$T/bin/ping" <<'EOF'
#!/usr/bin/env bash
i=""; prev=""
for a in "$@"; do [ "$prev" = "-I" ] && i="$a"; prev="$a"; done
if [ -n "$i" ] && [ -f "$STUB/responde-$i" ]; then
    f="$SYS_NET/$i/statistics/rx_packets"; echo $(( $(cat "$f") + 3 )) > "$f"; exit 0
fi
exit 1
EOF
cat > "$T/bin/journalctl" <<'EOF'
#!/usr/bin/env bash
[ -f "$STUB/kernel" ] && cat "$STUB/kernel"; exit 0
EOF
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB/avisos"; exit 0
EOF
cat > "$T/bin/logger" <<'EOF'
#!/usr/bin/env bash
echo "${*: -1}" >> "$STUB/log"
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/sleep"
printf '#!/usr/bin/env bash\necho midgard\n' > "$T/bin/hostname"
chmod +x "$T/bin/"*

export STUB="$T" PATH="$T/bin:$PATH"
export SYS_NET="$T/sys/class/net" SYS_USB="$T/sys/bus/usb/devices" AVISO_ENV="$T/aviso.env"
TEMA="https://ntfy.example/tema-secreto-no-imprimir"
echo "AVISO_URL=$TEMA" > "$AVISO_ENV"

# Una interfaz simulada: nic <if> <ruta del dispositivo relativa a $T/devices>
nic() {
    mkdir -p "$SYS_NET/$1/statistics" "$T/devices/$2"
    echo 1 > "$SYS_NET/$1/carrier"; echo 1000 > "$SYS_NET/$1/statistics/rx_packets"
    ln -sfn "$T/devices/$2" "$SYS_NET/$1/device"
}
nic wan1 "pci0000:00/usb4/4-1/4-1:1.0"
nic wan2 "pci0000:00/usb4/4-4/4-4:1.0"
mkdir -p "$SYS_USB/4-1" "$SYS_USB/4-4"
echo 1 > "$SYS_USB/4-1/authorized"; echo 1 > "$SYS_USB/4-4/authorized"
echo 192.0.2.4 > "$T/ip-wan2"; echo 192.0.2.1 > "$T/gw-wan2"
echo 198.51.100.33 > "$T/ip-wan1"; echo 198.51.100.1 > "$T/gw-wan1"

export WAN_WATCHDOG_SIN_PRINCIPAL=1
# shellcheck source=../wan-watchdog.sh
. "$AQUI/../wan-watchdog.sh"
DIR_ESTADO="$T/estado"; DIR_BLOQUEO="$T/run"; FICHERO_ESTADO="$DIR_ESTADO/remedios"
mkdir -p "$DIR_ESTADO" "$DIR_BLOQUEO"

# Registra cada (des)autorizacion; con "$STUB/arregla", reautorizar cura el adaptador de wan2
autorizar_puerto() {
    echo "$1=$2" >> "$STUB/autorizaciones"
    echo "$2" > "$SYS_USB/$1/authorized"
    [ "$2" = 1 ] && [ -f "$STUB/arregla" ] && touch "$STUB/responde-wan2"
    return 0
}

fallos=0
ok()  { echo "ok   $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
reset_caso() {
    rm -f "$T/log" "$T/avisos" "$T/autorizaciones" "$T/kernel" "$T/arregla" "$T"/responde-* \
        "$DIR_BLOQUEO"/sordo-* "$DIR_ESTADO"/rescates-usb-*
    touch "$T/log"
    echo 1 > "$SYS_NET/wan1/carrier"; echo 1 > "$SYS_NET/wan2/carrier"
    touch "$T/responde-wan1"          # wan1 sana en todos los casos
    wan1_ok=1; wan2_ok=1; DRY_RUN=0
}
tx_timeout() { echo "r8152 4-4:1.0 wan2: Tx timeout" > "$T/kernel"; }
marca_vieja() { echo $(( $(date +%s) - ESPERA_SORDO - 5 )) > "$DIR_BLOQUEO/sordo-wan2"; }
sin_reconexion() { [ ! -s "$T/autorizaciones" ] && ok "$1" || mal "$1"; }

# --- Casos en los que NO se toca nada -------------------------------------------------------
reset_caso; tx_timeout; marca_vieja
rescatar_adaptadores
sin_reconexion "wan2 sana: no se reconecta aunque haya Tx timeout antiguos"
[ ! -f "$DIR_BLOQUEO/sordo-wan2" ] && ok "wan2 sana: borra la marca de sordo" || mal "wan2 sana: borra la marca de sordo"

reset_caso; wan2_ok=0; tx_timeout; marca_vieja; echo 0 > "$SYS_NET/wan2/carrier"
rescatar_adaptadores
sin_reconexion "sin enlace (modem apagado o cable fuera): no se reconecta"

reset_caso; wan2_ok=0; tx_timeout; marca_vieja; touch "$T/responde-wan2"
rescatar_adaptadores
sin_reconexion "el gateway contesta (corte del ISP): no se reconecta"

reset_caso; wan2_ok=0; marca_vieja
rescatar_adaptadores
sin_reconexion "sordo pero sin Tx timeout en el kernel: no se reconecta"

reset_caso; wan2_ok=0; tx_timeout; marca_vieja; WANS_USB="wan1"
rescatar_adaptadores
sin_reconexion "wan2 fuera de WANS_USB: no se reconecta"
WANS_USB="wan1 wan2"

reset_caso; wan2_ok=0; tx_timeout; marca_vieja
rm "$SYS_NET/wan2/device"; mkdir -p "$T/devices/pci0000:00/0000:02:00.0"
ln -s "$T/devices/pci0000:00/0000:02:00.0" "$SYS_NET/wan2/device"
rescatar_adaptadores
sin_reconexion "wan2 en una NIC PCIe (no USB): no se reconecta"
rm "$SYS_NET/wan2/device"; ln -s "$T/devices/pci0000:00/usb4/4-4/4-4:1.0" "$SYS_NET/wan2/device"

# --- Primera pasada: solo marca ---------------------------------------------------------------
reset_caso; wan2_ok=0; tx_timeout
rescatar_adaptadores
sin_reconexion "primera pasada sorda: todavia no se reconecta"
[ -f "$DIR_BLOQUEO/sordo-wan2" ] && ok "primera pasada sorda: deja la marca" || mal "primera pasada sorda: deja la marca"
grep -q "wan2: el adaptador USB 4-4 no recibe nada" "$T/log" && ok "primera pasada sorda: lo registra" || mal "primera pasada sorda: lo registra"
rescatar_adaptadores
sin_reconexion "segunda pasada antes de ESPERA_SORDO: todavia no se reconecta"

# --- Rescate que funciona ---------------------------------------------------------------------
reset_caso; wan2_ok=0; tx_timeout; marca_vieja; touch "$T/arregla"
rescatar_adaptadores; r=$?
[ "$(tr '\n' ' ' < "$T/autorizaciones")" = "4-4=0 4-4=1 " ] && ok "rescate: desautoriza y reautoriza SOLO el puerto 4-4" || mal "rescate: desautoriza y reautoriza SOLO el puerto 4-4 ($(tr '\n' ' ' < "$T/autorizaciones"))"
[ "$(cat "$SYS_USB/4-1/authorized")" = 1 ] && ok "rescate: el puerto de wan1 no se toca" || mal "rescate: el puerto de wan1 no se toca"
[ "$r" = 0 ] && ok "rescate: devuelve 0 si vuelve a recibir" || mal "rescate: devuelve 0 si vuelve a recibir ($r)"
grep -q "wan2: el adaptador USB 4-4 vuelve a recibir" "$T/log" && ok "rescate: registra la vuelta" || mal "rescate: registra la vuelta"
grep -q "Title: midgard - wan2 rescatada" "$T/avisos" && ok "rescate: avisa por ntfy" || mal "rescate: avisa por ntfy"
[ "$(remedios_recientes "$DIR_ESTADO/rescates-usb-wan2")" = 1 ] && ok "rescate: gasta cupo propio" || mal "rescate: gasta cupo propio"
[ "$(remedios_recientes)" = 0 ] && ok "rescate: no gasta el cupo de remedios de la ruta" || mal "rescate: no gasta el cupo de remedios de la ruta"
[ ! -f "$DIR_BLOQUEO/sordo-wan2" ] && ok "rescate: borra la marca" || mal "rescate: borra la marca"
grep -qF -- "$TEMA" "$T/log" && mal "rescate: el tema de ntfy sale en el log" || ok "rescate: el tema de ntfy no sale en el log"

# --- Rescate que no basta ---------------------------------------------------------------------
reset_caso; wan2_ok=0; tx_timeout; marca_vieja
rescatar_adaptadores; r=$?
[ "$r" = 1 ] && ok "no basta: devuelve 1" || mal "no basta: devuelve 1 ($r)"
grep -q "wan2: sigue sin recibir tras reconectar" "$T/log" && ok "no basta: lo registra" || mal "no basta: lo registra"
grep -q "Title: midgard - wan2 sigue caida" "$T/avisos" && grep -q "Priority: high" "$T/avisos" \
    && ok "no basta: aviso con prioridad alta" || mal "no basta: aviso con prioridad alta"

# --- Cupo -------------------------------------------------------------------------------------
reset_caso; wan2_ok=0; tx_timeout; marca_vieja
anotar_remedio "$DIR_ESTADO/rescates-usb-wan2"; anotar_remedio "$DIR_ESTADO/rescates-usb-wan2"
rescatar_adaptadores; r=$?
sin_reconexion "cupo agotado (2 en la hora): no se reconecta"
[ "$r" = 3 ] && ok "cupo agotado: devuelve 3" || mal "cupo agotado: devuelve 3 ($r)"

# --- Puerto compartido ------------------------------------------------------------------------
reset_caso; wan2_ok=0; tx_timeout; marca_vieja
rm "$SYS_NET/wan1/device"; ln -s "$T/devices/pci0000:00/usb4/4-4/4-4:1.0" "$SYS_NET/wan1/device"
rescatar_adaptadores
sin_reconexion "las dos WAN en el mismo puerto: no se reconecta"
rm "$SYS_NET/wan1/device"; ln -s "$T/devices/pci0000:00/usb4/4-1/4-1:1.0" "$SYS_NET/wan1/device"

# --- Dry-run ----------------------------------------------------------------------------------
reset_caso; wan2_ok=0; tx_timeout; DRY_RUN=1
rescatar_adaptadores
sin_reconexion "dry-run: no se reconecta"
grep -q "DRY-RUN: reconectaria el puerto USB 4-4 de wan2" "$T/log" && ok "dry-run: dice que haria" || mal "dry-run: dice que haria"
[ ! -s "$T/avisos" ] && ok "dry-run: no avisa" || mal "dry-run: no avisa"

echo
[ "$fallos" -eq 0 ] && { echo "todo ok"; exit 0; } || { echo "$fallos fallo(s)"; exit 1; }

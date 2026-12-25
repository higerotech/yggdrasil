#!/usr/bin/env bash
# prueba-actualizar.sh — pruebas de yggdrasil-actualizar.sh con apt, docker, nft, systemctl, needrestart
# y curl simulados (HIG-267). No necesita root: todas las rutas del script se redirigen a un temporal.
#   bash deploy/cd/tests/prueba-actualizar.sh
# Las variables que fija ejecuta() se leen dentro de las cadenas de comprueba (eval).
# shellcheck disable=SC2034
set -uo pipefail

AQUI=$(cd "$(dirname "$0")" && pwd)
ACTUALIZAR="$AQUI/../yggdrasil-actualizar.sh"
T=""
trap '[ -n "$T" ] && rm -rf "$T"' EXIT
T=$(mktemp -d)
mkdir -p "$T/bin"

# apt-get simulado. Simulaciones: el contenido de $STUB/sim y $STUB/sim-ar. En el dist-upgrade real
# anota lo que responde el policy-rc.d en ese momento, para nftables y para docker.
cat > "$T/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB/apt.log"
case " $* " in
    *" update"*) [ -f "$STUB/falla-update" ] && exit 100; exit 0 ;;
    *" -s dist-upgrade"*) cat "$STUB/sim" 2>/dev/null; exit 0 ;;
    *" -s autoremove"*) cat "$STUB/sim-ar" 2>/dev/null; exit 0 ;;
    *" dist-upgrade"*)
        if [ -x "$ACT_POLICY_RC" ]; then
            "$ACT_POLICY_RC" --quiet nftables.service try-restart; echo "nftables=$?" >> "$STUB/policy.log"
            "$ACT_POLICY_RC" docker.service restart; echo "docker=$?" >> "$STUB/policy.log"
        else
            echo "sin-policy" >> "$STUB/policy.log"
        fi
        echo "env NEEDRESTART_MODE=${NEEDRESTART_MODE:-} DEBIAN_FRONTEND=${DEBIAN_FRONTEND:-}" >> "$STUB/policy.log"
        [ -f "$STUB/borra-tabla" ] && sed -i '/yggdrasil_pia/d' "$STUB/tablas"
        [ -f "$STUB/falla-upgrade" ] && exit 100
        exit 0 ;;
    *" autoremove"*) exit 0 ;;
esac
exit 0
EOF
cat > "$T/bin/nft" <<'EOF'
#!/usr/bin/env bash
[ "$*" = "list tables" ] && cat "$STUB/tablas"
EOF
cat > "$T/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
# is-active --quiet <unidad>: activa si esta en $STUB/activos
[ "$1" = is-active ] && grep -qx "${!#}" "$STUB/activos" 2>/dev/null && exit 0
exit 3
EOF
cat > "$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB/docker.log"
case "$1" in
    ps) [ -f "$STUB/despliegue" ] && echo abc123; exit 0 ;;
    info) exit 0 ;;
    image) echo "Total reclaimed space: 1.5GB" ;;
    builder) echo "Total:	300MB" ;;
esac
exit 0
EOF
cat > "$T/bin/needrestart" <<'EOF'
#!/usr/bin/env bash
echo "NEEDRESTART-VER: 3.6"
echo "NEEDRESTART-KSTA: 1"
cat "$STUB/needrestart" 2>/dev/null
EOF
cat > "$T/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$STUB/curl.log"
EOF
cat > "$T/bin/hostname" <<'EOF'
#!/usr/bin/env bash
echo hgtech-prueba
EOF
cat > "$T/guardian" <<'EOF'
#!/usr/bin/env bash
cat "$STUB/guardian.estado"
EOF
chmod +x "$T/bin/"* "$T/guardian"

echo "AVISO_URL=https://ntfy.invalid/tema-de-prueba" > "$T/aviso.env"
export STUB="$T" PATH="$T/bin:$PATH" AVISO_ENV="$T/aviso.env" ACT_ESTADO="$T/estado" \
    ACT_POLICY_RC="$T/policy-rc.d" ACT_REINICIO="$T/reboot-required" ACT_HOST=hgtech-prueba \
    ACT_GUARDIAN="$T/guardian" ACT_ESPERA_APT_S=2 ACT_ESPERA_PASO_S=1

SIM_NORMAL='Inst libc6 [2.39-0ubuntu8.6] (2.39-0ubuntu8.7 Ubuntu:24.04/noble-updates [amd64])
Inst docker-ce [5:29.1.0-1] (5:29.1.2-1 Docker CE:noble [amd64])
Conf libc6 (2.39-0ubuntu8.7 Ubuntu:24.04/noble-updates [amd64])'
SIM_QUITA="$SIM_NORMAL
Remv ubuntu-minimal [1.539.2]"
AR_NUCLEO='Remv linux-headers-6.8.0-151 [6.8.0-151.151]
Remv linux-image-6.8.0-155-generic [6.8.0-155.155]
Remv linux-modules-extra-6.8.0-155-generic [6.8.0-155.155]
Remv linux-image-6.6.20+rpt-rpi-v8 [1:6.6.20-1+rpt1]
Remv linux-kbuild-6.6.20+rpt [1:6.6.20-1+rpt1]'
AR_AJENO="$AR_NUCLEO
Remv libfoo1 [1.0-1]"
# Parecidos a un nucleo, pero no versionados: no se quitan
AR_CASI="Remv linux-libc-dev [6.8.0-1]
Remv linux-image-generic [6.8.0.163]"

fallos=0
ok()  { echo "ok   $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
comprueba() { if eval "$2"; then ok "$1"; else mal "$1"; fi; }

# Prepara un caso: simulaciones, tablas, nada activo, guardian sano, sin reinicio ni needrestart
prepara() {
    rm -f "$T"/*.log "$T/despliegue" "$T/falla-update" "$T/falla-upgrade" "$T/borra-tabla" \
        "$T/reboot-required" "$T/reboot-required.pkgs" "$T/needrestart" "$T/activos" "$T/policy-rc.d"
    printf '%s\n' "$1" > "$T/sim"
    printf '%s\n' "${2:-}" > "$T/sim-ar"
    printf '%s\n' 'table inet router' 'table ip nat' 'table inet yggdrasil_pia' > "$T/tablas"
    echo "ruta_main=1 dns=1 wan1=1 wan2=0" > "$T/guardian.estado"
}
ejecuta() {
    bash "$ACTUALIZAR" > "$T/salida.log" 2>&1
    rc=$?
    ts=""; res=""; dur=""; paq=""
    read -r ts res dur paq < "$T/estado/ultimo-intento" 2>/dev/null || true
}
# grep -c sobre un fichero que no existe no imprime nada: cuenta 0
cuenta() { local n; n=$(grep -c -- "$1" "$2" 2>/dev/null); echo "${n:-0}"; }
upgrade_real() { cuenta '-y -q .*dist-upgrade' "$T/apt.log"; }
aviso() { cuenta '^Title: ' "$T/curl.log"; }

# --- Nada que actualizar: sale bien, sin aviso ------------------------------------------------
prepara ""
ejecuta
comprueba "sin paquetes: sale con 0" '[ "$rc" = 0 ]'
comprueba "sin paquetes: resultado 1 y 0 paquetes" '[ "$res" = 1 ] && [ "$paq" = 0 ]'
comprueba "sin paquetes: no hay dist-upgrade real" '[ "$(upgrade_real)" = 0 ]'
comprueba "sin paquetes: no avisa" '[ "$(aviso)" = 0 ]'
comprueba "sin paquetes: marca de exito" '[ -s "$T/estado/ultimo-exito" ]'
comprueba "sin paquetes: limpia imagenes y cache con 7 dias" \
    'grep -q "image prune -a -f --filter until=168h" "$T/docker.log" && grep -q "builder prune -a -f --filter until=168h" "$T/docker.log"'

# --- Actualizacion normal que pide reinicio: no reinicia, avisa --------------------------------
prepara "$SIM_NORMAL" "$AR_NUCLEO"
touch "$T/reboot-required"; printf '%s\n' libc6 linux-image-6.8.0-164-generic libc6 > "$T/reboot-required.pkgs"
echo "NEEDRESTART-SVC: dnsmasq.service" > "$T/needrestart"
ejecuta
comprueba "normal: sale con 0, resultado 1, 2 paquetes" '[ "$rc" = 0 ] && [ "$res" = 1 ] && [ "$paq" = 2 ]'
comprueba "normal: un dist-upgrade real, no interactivo y conservando la configuracion" \
    '[ "$(upgrade_real)" = 1 ] && grep -q "force-confold dist-upgrade" "$T/apt.log"'
comprueba "normal: durante la subida el policy-rc.d niega nftables (101)" 'grep -qx "nftables=101" "$T/policy.log"'
comprueba "normal: y deja reiniciar docker (0)" 'grep -qx "docker=0" "$T/policy.log"'
comprueba "normal: needrestart en modo lista" 'grep -q "NEEDRESTART_MODE=l DEBIAN_FRONTEND=noninteractive" "$T/policy.log"'
comprueba "normal: retira el policy-rc.d" '[ ! -e "$T/policy-rc.d" ]'
comprueba "normal: autoremove de nucleos" 'grep -q -- "-y -q .* autoremove" "$T/apt.log"'
comprueba "normal: un aviso de falta reiniciar" '[ "$(aviso)" = 1 ] && grep -q "Title: hgtech-prueba - Actualizacion semanal: falta reiniciar" "$T/curl.log"'
comprueba "normal: el aviso nombra lo que pide el reinicio, sin repetir" 'grep -q "lo piden: libc6 linux-image-6.8.0-164-generic)" "$T/curl.log"'
comprueba "normal: y los servicios con librerias viejas" 'grep -q "librerias viejas: dnsmasq.service" "$T/curl.log"'
comprueba "normal: el tema de ntfy no sale en el registro" '! grep -q "tema-de-prueba" "$T/salida.log"'

# --- Solo servicios pendientes: aviso de revisar -----------------------------------------------
prepara "$SIM_NORMAL"
echo "NEEDRESTART-SVC: wan-balancer.service" > "$T/needrestart"
ejecuta
comprueba "servicios: aviso de revisar" 'grep -q "Actualizacion semanal: revisar" "$T/curl.log"'

# --- La simulacion quita un paquete: no toca nada ----------------------------------------------
exito=$(cat "$T/estado/ultimo-exito")
sleep 1
prepara "$SIM_QUITA"
ejecuta
comprueba "quita: sale con error y resultado 0" '[ "$rc" != 0 ] && [ "$res" = 0 ]'
comprueba "quita: no hay dist-upgrade real" '[ "$(upgrade_real)" = 0 ]'
comprueba "quita: aviso de fallo que nombra el paquete" 'grep -q "Actualizacion semanal FALLO" "$T/curl.log" && grep -q "ubuntu-minimal" "$T/curl.log"'
comprueba "quita: la marca de exito no cambia" '[ "$(cat "$T/estado/ultimo-exito")" = "$exito" ]'

# --- Falla el dist-upgrade: retira el policy-rc.d igual ---------------------------------------
prepara "$SIM_NORMAL"
touch "$T/falla-upgrade"
ejecuta
comprueba "falla apt: resultado 0" '[ "$rc" != 0 ] && [ "$res" = 0 ]'
comprueba "falla apt: retira el policy-rc.d" '[ ! -e "$T/policy-rc.d" ]'
comprueba "falla apt: aviso de fallo" 'grep -q "dist-upgrade salio con 100" "$T/curl.log"'

# --- Desaparece una tabla nft durante la subida ------------------------------------------------
prepara "$SIM_NORMAL"
touch "$T/borra-tabla"
ejecuta
comprueba "tablas: resultado 0" '[ "$res" = 0 ]'
comprueba "tablas: el aviso lo dice" 'grep -q "CAMBIARON LAS TABLAS NFT" "$T/curl.log"'

# --- policy-rc.d ajeno: aborta y no lo toca; el propio de una ejecucion muerta se quita ---------
prepara "$SIM_NORMAL"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$T/policy-rc.d"
ejecuta
comprueba "policy ajeno: aborta sin actualizar" '[ "$res" = 0 ] && [ "$(upgrade_real)" = 0 ]'
comprueba "policy ajeno: sigue ahi" '[ -e "$T/policy-rc.d" ] && ! grep -q yggdrasil "$T/policy-rc.d"'
prepara "$SIM_NORMAL"
printf '%s\n' '#!/bin/sh' '# yggdrasil-actualizar: temporal: viejo' 'exit 101' > "$T/policy-rc.d"
ejecuta
comprueba "policy propio viejo: lo quita y actualiza" '[ "$res" = 1 ] && [ "$(upgrade_real)" = 1 ] && [ ! -e "$T/policy-rc.d" ]'

# --- Respaldo en marcha, despliegue a medias, sin ruta, apt update roto -------------------------
prepara "$SIM_NORMAL"; echo yggdrasil-respaldo.service > "$T/activos"
ejecuta
comprueba "respaldo en marcha: aborta" '[ "$res" = 0 ] && grep -q "yggdrasil-respaldo.service esta en marcha" "$T/salida.log"'
prepara "$SIM_NORMAL"; touch "$T/despliegue"
ejecuta
comprueba "despliegue a medias: aborta" '[ "$res" = 0 ] && [ "$(upgrade_real)" = 0 ]'
prepara "$SIM_NORMAL"; echo "ruta_main=0 dns=1 wan1=0 wan2=0" > "$T/guardian.estado"
ejecuta
comprueba "sin ruta: aborta" '[ "$res" = 0 ] && grep -q "sin ruta o sin DNS" "$T/salida.log"'
prepara "$SIM_NORMAL"; touch "$T/falla-update"
ejecuta
comprueba "update roto: aborta" '[ "$res" = 0 ] && grep -q "apt-get update fallo" "$T/curl.log"'
prepara "$SIM_NORMAL"
ACT_HOST=otro ejecuta
comprueba "otro host: aborta" '[ "$res" = 0 ] && [ "$(upgrade_real)" = 0 ]'

# --- El apt automatico no termina: espera y aborta ---------------------------------------------
prepara "$SIM_NORMAL"; echo apt-daily-upgrade.service > "$T/activos"
ejecuta
comprueba "apt automatico: espera y aborta" '[ "$res" = 0 ] && grep -q "apt automatico sigue en marcha" "$T/salida.log"'

# --- autoremove que quitaria algo que no es un nucleo: se salta y se avisa ----------------------
prepara "$SIM_NORMAL" "$AR_AJENO"
ejecuta
comprueba "autoremove ajeno: resultado 1 sin autoremove" '[ "$res" = 1 ] && ! grep -q -- "-y -q .* autoremove" "$T/apt.log"'
comprueba "autoremove ajeno: aviso que nombra el paquete" 'grep -q "autoremove saltado: quitaria tambien libfoo1" "$T/curl.log"'

prepara "$SIM_NORMAL" "$AR_CASI"
ejecuta
comprueba "autoremove de metapaquetes de nucleo: se salta" '! grep -q -- "-y -q .* autoremove" "$T/apt.log" && grep -q "linux-libc-dev linux-image-generic" "$T/curl.log"'

# --- --seco: no instala, no escribe estado, no avisa -------------------------------------------
prepara "$SIM_NORMAL" "$AR_NUCLEO"
cp "$T/estado/ultimo-intento" "$T/intento-antes"
bash "$ACTUALIZAR" --seco > "$T/salida.log" 2>&1; rc=$?
comprueba "seco: sale con 0" '[ "$rc" = 0 ] && grep -q "^SECO: no instalo nada" "$T/salida.log"'
comprueba "seco: no instala ni limpia" '[ "$(upgrade_real)" = 0 ] && [ "$(cuenta prune "$T/docker.log")" = 0 ]'
comprueba "seco: no toca el estado ni avisa" 'cmp -s "$T/intento-antes" "$T/estado/ultimo-intento" && [ "$(aviso)" = 0 ]'

echo
[ "$fallos" -eq 0 ] && echo "todas las pruebas pasan" || { echo "$fallos prueba(s) fallan"; cat "$T/salida.log"; exit 1; }

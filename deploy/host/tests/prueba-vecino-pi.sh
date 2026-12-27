#!/usr/bin/env bash
# prueba-vecino-pi.sh — el vecino ARP fijo del Pi en midgard (HIG-273, THR-026), con el kernel, `ip` y
# systemd-networkd de Ubuntu 24.04 reales, en un contenedor sin red.
#
# Dentro se monta una LAN: `lan` es la interfaz de midgard, con la direccion que le da networkd desde
# /run/systemd/network/10-netplan-lan.network (como la deja netplan); al otro lado, un puente con el Pi y con un
# impostor que tiene la misma IP y contesta por ARP. Quien recibe el trafico de midgard se ve en sus contadores de UDP.
#   1. control: sin el vecino, el impostor se queda con el trafico (la trampa existe)
#   2. vecino-pi.sh lo fija al momento, aunque la tabla ya este envenenada, y sin tocar networkd ni la interfaz
#   3. repetirlo no cambia nada; tras un arranque lo pone networkd; sigue a la reserva si cambia
#   4. --quitar deshace lo suyo y nada mas
#   5. reservas que faltan, se contradicen o no son validas: no cambia nada, lo dice y sale con error
#   6. install-host.sh lo instala y lo ejecuta; si falla, avisa y sigue
# networkctl, netplan y systemctl son simulados y apuntan quien los llama.
#
# Contrato: deploy/puerta-vanaheim/tests/README.md. Necesita Docker (contenedor con --privileged y --network none).
# Uso: bash deploy/host/tests/prueba-vecino-pi.sh
set -uo pipefail

# ======================================================================================================================
# Fuera: construir la imagen y lanzarse a si misma dentro
# ======================================================================================================================
if [ "${1:-}" != --dentro ]; then
    IMAGEN=""; CONTENEDOR=""; T=""
    limpia() {
        [ -n "$CONTENEDOR" ] && docker rm -f "$CONTENEDOR" >/dev/null 2>&1
        [ -n "$IMAGEN" ] && docker rmi "$IMAGEN" >/dev/null 2>&1    # la cache de construccion se queda: repetir es rapido
        [ -n "$T" ] && rm -rf "$T"
    }
    trap limpia EXIT
    T=$(mktemp -d)
    export MSYS_NO_PATHCONV=1            # Git Bash en Windows: no convertir las rutas del contenedor
    ruta() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi; }
    DEPLOY=$(ruta "$(cd "$(dirname "$0")/../.." && pwd)")
    if [ ! -f "$DEPLOY/host/vecino-pi.sh" ]; then echo "FALLO no existe deploy/host/vecino-pi.sh"; exit 1; fi
    cat > "$T/Dockerfile" <<'EOF'
FROM ubuntu:24.04@sha256:33ceb71981b602c1a7443a53469e4dba065f7503eab3078a2d7a57a2ab987517
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends systemd iproute2 >/dev/null
EOF
    CONTENEDOR="prueba-vecino-pi-$$"
    IMAGEN="prueba-vecino-pi:$$"
    docker build -q -t "$IMAGEN" "$(ruta "$T")" > "$T/build.log" 2>&1 \
        || { echo "FALLO de entorno: docker build"; cat "$T/build.log"; IMAGEN=""; exit 1; }
    docker run --rm --name "$CONTENEDOR" --privileged --network none --init -v "$DEPLOY:/d:ro" "$IMAGEN" \
        bash /d/host/tests/prueba-vecino-pi.sh --dentro
    exit $?
fi

# ======================================================================================================================
# Dentro
# ======================================================================================================================
[ -f /.dockerenv ] || { echo "--dentro solo se usa dentro del contenedor de la prueba"; exit 2; }
SCRIPT=/d/host/vecino-pi.sh
PI=192.0.2.17;       MAC_PI=00:00:5E:00:53:17
MAC_IMPOSTOR=00:00:5E:00:53:66
MAC_NUEVA=00:00:5E:00:53:AB; PI_NUEVA=192.0.2.18
BASE=/run/systemd/network/10-netplan-lan.network
DROPIN=/etc/systemd/network/10-netplan-lan.network.d/vecino-pi.conf
LLAMADAS=/run/llamadas
NETWORKD=""

fallos=0
ok()  { echo "ok    $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
comprueba() { if eval "$2"; then ok "$1"; else mal "$1"; fi; }
fase() { echo "== $1 [${SECONDS} s]"; }
entorno() { echo "FALLO de entorno: $1"; exit 1; }
minus() { tr 'A-F' 'a-f' <<<"$1"; }

# systemd-networkd espera a udev si /sys se puede escribir; en un contenedor no hay udev.
mount -o remount,ro,bind /sys 2>/dev/null || true
for f in networkctl netplan systemctl; do
    p=$(command -v "$f" || echo "/usr/sbin/$f")
    rm -f "$p"
    printf '#!/bin/bash\necho "%s $*" >> %s\nexit 0\n' "$f" "$LLAMADAS" > "$p"
    chmod 0755 "$p"
done
: > "$LLAMADAS"

# --- La LAN ------------------------------------------------------------------------------------------------------------
for n in casa pi impostor; do ip netns add "$n" || entorno "ip netns add"; done
ip -n casa link add br0 type bridge && ip -n casa link set br0 up || entorno "puente"
equipo() {  # equipo <ns> <mac>
    ip -n casa link add "$1" type veth peer name eth0 netns "$1" address "$2" || entorno "veth de $1"
    ip -n casa link set "$1" master br0 up
    ip netns exec "$1" bash -c 'echo 1 > /proc/sys/net/ipv4/conf/eth0/arp_notify'   # al subir, se anuncia por ARP
    ip -n "$1" addr add "$PI/24" dev eth0
}
equipo pi "$MAC_PI"
equipo impostor "$MAC_IMPOSTOR"
sube() { ip -n "$1" link set eth0 up; }
baja() { ip -n "$1" link set eth0 down; }

pon_lan() {
    ip link add lan address 00:00:5e:00:53:01 type veth peer name midgard netns casa || entorno "veth de lan"
    ip -n casa link set midgard master br0 up
}
arranca_networkd() {
    install -d -o systemd-network -g systemd-network /run/systemd/netif /run/systemd/netif/links /run/systemd/netif/leases \
        /run/systemd/netif/lldp
    /usr/lib/systemd/systemd-networkd > /tmp/networkd.log 2>&1 &
    NETWORKD=$!
    for _ in $(seq 100); do
        ip -4 addr show dev lan | grep -q 'inet 192.0.2.1/24' && return 0
        sleep 0.1
    done
    echo "networkd no le dio su direccion a lan en 10 s:"; tail -n 5 /tmp/networkd.log
    return 1
}
# Como un arranque: lan nueva (el kernel no recuerda nada) y networkd leyendo de cero.
reinicia() {
    kill "$NETWORKD"; wait "$NETWORKD" 2>/dev/null
    ip link del lan
    pon_lan
    arranca_networkd
}
mkdir -p /run/systemd/network /etc/systemd/network /etc/dnsmasq.d
printf '[Match]\nName=lan\n\n[Network]\nLinkLocalAddressing=no\nAddress=192.0.2.1/24\n' > "$BASE"
chmod 0644 "$BASE"
pon_lan
arranca_networkd || entorno "networkd"

# --- Ayudas ------------------------------------------------------------------------------------------------------------
fijos() { ip -4 neigh show dev lan nud permanent | awk '{print $1, $3}' | sort; }
es_fijo() { [ "$(fijos)" = "$1 $(minus "$2")" ]; }          # el unico permanente es ese
reserva() {  # reserva <mac> <ip>: un fichero como el de midgard, con sus vecinos parecidos
    cat > /etc/dnsmasq.d/reservas.conf <<EOF
# Reservas de la casa
dhcp-range=192.0.2.100,192.0.2.150,12h
dhcp-host=00:00:5E:00:53:02,otro,192.0.2.2
dhcp-host=00:00:5E:00:53:98,nodepi2,192.0.2.98
#dhcp-host=00:00:5E:00:53:99,nodepi,192.0.2.99
dhcp-host=$1,nodepi,$2
dhcp-host=00:00:5E:00:53:97,mi-nodepi,192.0.2.97
EOF
}
recibidos() { ip netns exec "$1" awk '$1 == "Udp:" && $2 ~ /^[0-9]/ {print $2 + $3}' /proc/net/snmp; }
# Quien recibe lo que midgard manda a la IP del Pi: "<pi> <impostor>", de 5 datagramas
reparto() {
    local p i
    p=$(recibidos pi); i=$(recibidos impostor)
    for _ in 1 2 3 4 5; do echo x > "/dev/udp/$PI/9"; sleep 0.05; done 2>/dev/null
    sleep 0.3
    echo "$(($(recibidos pi) - p)) $(($(recibidos impostor) - i))"
}
# Una direccion de mas en el fichero de netplan: si alguien recarga, reconfigura o reinicia networkd, aparece en lan.
pon_testigo() { echo "Address=192.0.2.200/24" >> "$BASE"; }
quita_testigo() { sed -i '/192.0.2.200/d' "$BASE"; }
enlace() { cat /sys/class/net/lan/ifindex /sys/class/net/lan/carrier_changes; ip -4 -o addr show dev lan; ip -4 route show; }
sin_tocar_la_red() {  # sin_tocar_la_red <titulo> <enlace de antes>
    sleep 1
    comprueba "$1: networkd sigue en su proceso y sin recargar" 'kill -0 "$NETWORKD" && ! ip -4 addr show dev lan | grep -q 192.0.2.200'
    ANTES=$2 comprueba "$1: lan, sus direcciones y sus rutas no cambian" '[ "$(enlace)" = "$ANTES" ]'
    comprueba "$1: ni networkctl, ni netplan, ni systemctl sobre networkd" '! grep -E "networkctl|netplan|networkd" "$LLAMADAS"'
}

fase "1. Control: sin el vecino, el impostor se queda con el trafico del Pi"
baja pi; sube impostor; ip neigh flush dev lan
r=$(reparto)
comprueba "control: con el Pi apagado, el impostor recibe lo suyo ($r)" '[ "$r" = "0 5" ]'

fase "2. vecino-pi.sh con la tabla ya envenenada"
comprueba "control: midgard tiene apuntada la MAC del impostor" 'ip neigh show "$PI" dev lan | grep -qi "$MAC_IMPOSTOR"'
reserva "$MAC_PI" "$PI"
# Una copia en la misma carpeta, con otra MAC: no es un .conf y no cuenta
echo "dhcp-host=00:00:5E:00:53:55,nodepi,$PI" > /etc/dnsmasq.d/reservas.conf.bak-20260101
pon_testigo; antes=$(enlace)
(umask 077; bash "$SCRIPT") > /tmp/salida 2>&1; rc=$?
[ "$rc" = 0 ] || cat /tmp/salida
comprueba "sale con 0 ($rc)" '[ "$rc" = 0 ]'
comprueba "el Pi es vecino permanente en lan, con la MAC de la reserva" 'es_fijo "$PI" "$MAC_PI"'
comprueba "el drop-in queda guardado" '[ -f "$DROPIN" ]'
comprueba "y no hay otro fichero de red nuevo en /etc/systemd/network" \
    '[ "$(find /etc/systemd/network -type f \( -name "*.network" -o -name "*.conf" -o -name "*.link" -o -name "*.netdev" \))" = "$DROPIN" ]'
sin_tocar_la_red "al aplicar" "$antes"
quita_testigo
r=$(reparto)
comprueba "con el Pi apagado, el impostor ya no recibe nada ($r)" '[ "$r" = "0 0" ]'
sube pi; baja impostor; sube impostor; sleep 0.3               # el impostor se anuncia por ARP con la IP del Pi
r=$(reparto)
comprueba "con los dos encendidos y el impostor anunciandose, todo llega al Pi ($r)" '[ "$r" = "5 0" ] && es_fijo "$PI" "$MAC_PI"'

fase "3. Repetir, arrancar y cambiar la reserva"
# shellcheck disable=SC2034  # la lee `comprueba` con eval
suma=$(cat "$DROPIN" 2>/dev/null)
pon_testigo; antes=$(enlace)
bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
comprueba "otra vez: sale con 0 y todo queda igual" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && [ "$(cat "$DROPIN")" = "$suma" ]'
sin_tocar_la_red "al repetir" "$antes"
quita_testigo
reinicia; rc=$?
comprueba "tras un arranque, lan conserva la direccion que le da netplan" '[ "$rc" = 0 ]'
for _ in $(seq 50); do es_fijo "$PI" "$MAC_PI" && break; sleep 0.1; done
comprueba "tras un arranque, networkd pone el vecino desde el drop-in, sin ejecutar nada" 'es_fijo "$PI" "$MAC_PI"'
r=$(reparto)
comprueba "tras un arranque, el trafico va al Pi y no al impostor ($r)" '[ "$r" = "5 0" ]'

reserva "$MAC_NUEVA" "$PI"
bash "$SCRIPT" > /tmp/salida 2>&1
comprueba "cambia la placa del Pi (otra MAC): el vecino la sigue" 'es_fijo "$PI" "$MAC_NUEVA"'
reserva "$MAC_NUEVA" "$PI_NUEVA"
bash "$SCRIPT" > /tmp/salida 2>&1
comprueba "cambia la IP del Pi: queda la nueva y no la vieja" 'es_fijo "$PI_NUEVA" "$MAC_NUEVA"'
reinicia
for _ in $(seq 50); do es_fijo "$PI_NUEVA" "$MAC_NUEVA" && break; sleep 0.1; done
comprueba "y tras un arranque, tambien solo la nueva" 'es_fijo "$PI_NUEVA" "$MAC_NUEVA"'

fase "4. --quitar"
reserva "$MAC_PI" "$PI"
bash "$SCRIPT" > /tmp/salida 2>&1
ip neigh replace 192.0.2.2 lladdr 00:00:5e:00:53:02 nud permanent dev lan          # de otro: no se toca
printf '[Network]\nDescription=de otro\n' > "$(dirname "$DROPIN")/otro.conf" 2>/dev/null
pon_testigo; antes=$(enlace)
rm -f /etc/dnsmasq.d/reservas.conf                               # se quita aunque la reserva ya no este
bash "$SCRIPT" --quitar > /tmp/salida 2>&1; rc=$?
[ "$rc" = 0 ] || cat /tmp/salida
comprueba "sale con 0 y quita el vecino, pero no el de otro equipo" '[ "$rc" = 0 ] && es_fijo 192.0.2.2 00:00:5e:00:53:02'
comprueba "quita su drop-in y deja el de otro" '[ ! -e "$DROPIN" ] && [ -f "$(dirname "$DROPIN")/otro.conf" ]'
sin_tocar_la_red "al quitar" "$antes"
quita_testigo
bash "$SCRIPT" --quitar > /tmp/salida 2>&1; rc=$?
comprueba "quitar dos veces sale con 0" '[ "$rc" = 0 ] && es_fijo 192.0.2.2 00:00:5e:00:53:02'
baja impostor; baja pi; sube pi
r=$(reparto)
comprueba "sin el vecino, midgard vuelve a encontrar al Pi por ARP ($r)" '[ "$r" = "5 0" ]'
rm -f "$(dirname "$DROPIN")/otro.conf"
reinicia; sleep 0.5
comprueba "y tras un arranque no vuelve" '[ -z "$(fijos)" ]'

fase "5. Reservas que no valen: no cambia nada y lo dice"
export DNSMASQ_DIR=/tmp/dnsmasq NETWORK_DIR=/tmp/network
MIO="$NETWORK_DIR/10-netplan-lan.network.d/vecino-pi.conf"
estado() { fijos; find "$NETWORK_DIR" -type f -exec sha256sum {} + 2>/dev/null | sort; }
caso() {  # caso <titulo> [linea...]: con esas lineas en un .conf, sin instalar y ya instalado
    local t=$1 antes rc; shift
    rm -rf "$DNSMASQ_DIR" "$NETWORK_DIR"; ip neigh flush dev lan nud permanent
    mkdir -p "$DNSMASQ_DIR" "$NETWORK_DIR"
    [ $# = 0 ] || printf '%s\n' "$@" > "$DNSMASQ_DIR/casa.conf"
    bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
    if [ "$rc" != 0 ] && [ -s /tmp/salida ] && [ -z "$(estado)" ]; then ok "$t: no toca nada ($rc)"
    else mal "$t: salio con $rc y dejo: $(estado | tr '\n' ' ')"; fi
    # Lo mismo cuando ya estaba bien puesto: se queda como estaba
    echo "dhcp-host=$MAC_PI,nodepi,$PI" > "$DNSMASQ_DIR/casa.conf"
    bash "$SCRIPT" > /tmp/salida 2>&1
    antes=$(estado)
    if ! es_fijo "$PI" "$MAC_PI" || [ ! -f "$MIO" ]; then mal "$t: con la reserva buena no lo deja puesto"; return; fi
    rm -f "$DNSMASQ_DIR/casa.conf"
    [ $# = 0 ] || printf '%s\n' "$@" > "$DNSMASQ_DIR/casa.conf"
    bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
    if [ "$rc" != 0 ] && [ -s /tmp/salida ] && [ "$(estado)" = "$antes" ]; then ok "$t, ya instalado: lo deja como estaba ($rc)"
    else mal "$t, ya instalado: salio con $rc y dejo: $(estado | tr '\n' ' ')"; fi
}
caso "sin reservas"
caso "sin la del Pi" "dhcp-host=$MAC_PI,otro,$PI" "dhcp-host=$MAC_PI,nodepi2,$PI" "dhcp-host=$MAC_PI,mi-nodepi,$PI"
caso "comentada" "#dhcp-host=$MAC_PI,nodepi,$PI" "# dhcp-host=$MAC_PI,nodepi,$PI"
caso "dos con distinta MAC" "dhcp-host=$MAC_PI,nodepi,$PI" "dhcp-host=$MAC_NUEVA,nodepi,$PI"
caso "dos con distinta IP" "dhcp-host=$MAC_PI,nodepi,$PI" "dhcp-host=$MAC_PI,nodepi,$PI_NUEVA"
for m in 00:00:5E:00:53 00:00:5E:00:53:17:18 00:00:5E:00:53:ZZ 00005E005317 "" 00:00:00:00:00:00 ff:ff:ff:ff:ff:ff 01:00:5E:00:53:17; do
    caso "MAC «$m»" "dhcp-host=$m,nodepi,$PI"
done
for i in 192.0.2 192.0.2.256 192.0.2.17.1 192.0.2.17/24 nodepi.casa "" 0.0.0.0 2001:db8::17; do
    caso "IP «$i»" "dhcp-host=$MAC_PI,nodepi,$i"
done
caso "la buena y otra invalida" "dhcp-host=$MAC_PI,nodepi,$PI" "dhcp-host=$MAC_PI,nodepi,192.0.2.300"

rm -rf "$DNSMASQ_DIR" "$NETWORK_DIR"; ip neigh flush dev lan nud permanent
bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
comprueba "sin la carpeta de dnsmasq: no cambia nada y lo dice ($rc)" '[ "$rc" != 0 ] && [ -s /tmp/salida ] && [ -z "$(estado)" ]'
mkdir -p "$DNSMASQ_DIR"
echo "dhcp-host=$MAC_PI,nodepi,$PI" > "$DNSMASQ_DIR/a.conf"
echo "dhcp-host=$(minus "$MAC_PI"),nodepi,$PI" > "$DNSMASQ_DIR/b.conf"
bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
comprueba "la misma reserva en dos ficheros (y con otras mayusculas) vale ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && [ -f "$MIO" ]'
comprueba "NETWORK_DIR manda: no escribe en /etc/systemd/network" '[ ! -e "$DROPIN" ]'
unset DNSMASQ_DIR NETWORK_DIR
ip neigh flush dev lan nud permanent

fase "6. install-host.sh"
# Al acabar escribe el estado de wan-watchdog, que sin red espera 4 s entre sondeos: aqui no hace falta esperar
mkdir -p /run/atajo; printf '#!/bin/sh\nexit 0\n' > /run/atajo/sleep; chmod 0755 /run/atajo/sleep
instala() { : > "$LLAMADAS"; PATH="/run/atajo:$PATH" timeout 60 bash /d/host/install-host.sh "$@" > /tmp/salida 2>&1; }
reserva "$MAC_PI" "$PI"
instala --dry-run; rc=$?
comprueba "--dry-run no instala ni aplica nada ($rc)" \
    '[ "$rc" = 0 ] && [ ! -e /usr/local/sbin/vecino-pi.sh ] && [ ! -e "$DROPIN" ] && [ -z "$(fijos)" ]'
# Primero sin reserva: tiene que avisar y llegar al final igual
rm -f /etc/dnsmasq.d/*
instala; rc=$?
[ "$rc" = 0 ] || tail -n 5 /tmp/salida
comprueba "sin reserva, install-host.sh acaba bien ($rc)" '[ "$rc" = 0 ]'
comprueba "sin reserva, avisa del vecino" 'grep -i aviso /tmp/salida | grep -qi vecino'
comprueba "sin reserva, hace todo lo demas" '[ -x /usr/local/sbin/pia-tunel.sh ] && [ -x /usr/local/sbin/wan-balancer.sh ] && grep -q "== Comprobacion ==" /tmp/salida'
comprueba "sin reserva, no deja vecino ni drop-in" '[ -z "$(fijos)" ] && [ ! -e "$DROPIN" ]'
reserva "$MAC_PI" "$PI"
pon_testigo; antes=$(enlace)
instala; rc=$?
[ "$rc" = 0 ] || tail -n 5 /tmp/salida
comprueba "con reserva, acaba bien ($rc) y lo instala en /usr/local/sbin/vecino-pi.sh" \
    '[ "$rc" = 0 ] && [ -x /usr/local/sbin/vecino-pi.sh ] && cmp -s "$SCRIPT" /usr/local/sbin/vecino-pi.sh'
comprueba "con reserva, lo ejecuta: vecino puesto y drop-in guardado" 'es_fijo "$PI" "$MAC_PI" && [ -f "$DROPIN" ]'
sin_tocar_la_red "install-host.sh" "$antes"
instala; rc=$?
comprueba "repetirlo no cambia nada ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && [ -f "$DROPIN" ]'

echo
if [ "$fallos" = 0 ]; then echo "todas las pruebas pasan [${SECONDS} s]"; else echo "$fallos prueba(s) fallan"; exit 1; fi

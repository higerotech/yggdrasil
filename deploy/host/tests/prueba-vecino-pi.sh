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
#   5. un corte del cable: networkd borra el vecino que no conoce, o repone el viejo; --repone deja el guardado
#   6. dnsmasq de verdad: al contestar a quien pide la IP en nombre del Pi, suelta el vecino, salvo con dhcp-broadcast;
#      vecino-pi.sh avisa si esa opcion falta
#   7. reservas que faltan, se contradicen o no son validas: no cambia nada, lo dice y sale con error
#   8. install-host.sh lo instala, lo ejecuta y activa su timer; si falla, avisa y sigue sin activarlo
# networkctl, netplan y systemctl son simulados y apuntan quien los llama. En un segundo contenedor, a la vez, systemd
# de verdad (PID 1) comprueba las unidades: que el timer dispara cada minuto y que el sandbox deja trabajar al script, y
# que si falla queda escrito por que.
#
# Contrato: deploy/puerta-vanaheim/tests/README.md. Necesita Docker (contenedor con --privileged y --network none).
# Uso: bash deploy/host/tests/prueba-vecino-pi.sh
set -uo pipefail

# ======================================================================================================================
# Fuera: construir la imagen y lanzarse a si misma dentro
# ======================================================================================================================
if [ "${1:-}" != --dentro ] && [ "${1:-}" != --systemd ]; then
    IMAGEN=""; CONTENEDOR=""; T=""
    limpia() {
        [ -n "$CONTENEDOR" ] && docker rm -f "$CONTENEDOR" "$CONTENEDOR-systemd" >/dev/null 2>&1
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
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends systemd iproute2 dnsmasq-base python3-minimal >/dev/null
# Con --privileged, systemd-sysctl cambiaria el kernel de la maquina; lo demas no hace falta
RUN systemctl mask systemd-sysctl systemd-modules-load systemd-networkd systemd-resolved systemd-logind systemd-timesyncd
EOF
    CONTENEDOR="prueba-vecino-pi-$$"
    IMAGEN="prueba-vecino-pi:$$"
    docker build -q -t "$IMAGEN" "$(ruta "$T")" > "$T/build.log" 2>&1 \
        || { echo "FALLO de entorno: docker build"; cat "$T/build.log"; IMAGEN=""; exit 1; }
    docker run -d --rm --name "$CONTENEDOR-systemd" --privileged --cgroupns=private --network none --tmpfs /run --tmpfs /tmp \
        -v "$DEPLOY:/d:ro" "$IMAGEN" /usr/lib/systemd/systemd --unit=basic.target > "$T/systemd.log" 2>&1 \
        || { echo "FALLO de entorno: el contenedor con systemd"; cat "$T/systemd.log"; exit 1; }
    docker exec "$CONTENEDOR-systemd" bash /d/host/tests/prueba-vecino-pi.sh --systemd > "$T/systemd.log" 2>&1 &
    con_systemd=$!
    rc=0
    docker run --rm --name "$CONTENEDOR" --privileged --network none --init -v "$DEPLOY:/d:ro" "$IMAGEN" \
        bash /d/host/tests/prueba-vecino-pi.sh --dentro || rc=$?
    wait "$con_systemd" || rc=1
    cat "$T/systemd.log"
    [ "$rc" = 0 ] && echo "todo pasa [${SECONDS} s]"
    exit "$rc"
fi

# ======================================================================================================================
# Dentro
# ======================================================================================================================
[ -f /.dockerenv ] || { echo "$1 solo se usa dentro del contenedor de la prueba"; exit 2; }
SCRIPT=/d/host/vecino-pi.sh
PI=192.0.2.17;       MAC_PI=00:00:5E:00:53:17
MAC_IMPOSTOR=00:00:5E:00:53:66
MAC_NUEVA=00:00:5E:00:53:AB; PI_NUEVA=192.0.2.18
BASE=/run/systemd/network/10-netplan-lan.network
DROPIN=/etc/systemd/network/10-netplan-lan.network.d/vecino-pi.conf
LLAMADAS=/run/llamadas
TIMER=/run/vecino-pi.timer               # como tiene el systemctl simulado el timer: activado, arrancado
NETWORKD=""

fallos=0
ok()  { echo "ok    $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
comprueba() { if eval "$2"; then ok "$1"; else mal "$1"; fi; }
fase() { echo "== $1 [${SECONDS} s]"; }
entorno() { echo "FALLO de entorno: $1"; exit 1; }
minus() { tr 'A-F' 'a-f' <<<"$1"; }
fijos() { ip -4 neigh show dev lan nud permanent | awk '{print $1, $3}' | sort; }
# Con pipefail, `orden | grep -q` puede fallar aunque encuentre la linea (grep sale antes de que la orden termine de
# escribir), y con `!` delante, dar por bueno lo que no lo es. Por eso aqui grep -q lee de <<< o de un fichero.
direccion() { grep -q 'inet 192.0.2.1/24' <<<"$(ip -4 addr show dev lan)"; }
es_fijo() { [ "$(fijos)" = "$1 $(minus "$2")" ]; }          # el unico permanente es ese
termina() { if [ "$fallos" = 0 ]; then echo "$1 [${SECONDS} s]"; exit 0; else echo "$fallos prueba(s) fallan"; exit 1; fi; }

# ----------------------------------------------------------------------------------------------------------------------
# Con systemd de verdad: las unidades. Aqui no hay networkd ni LAN, solo una interfaz `lan` donde poner el vecino.
# ----------------------------------------------------------------------------------------------------------------------
if [ "$1" = --systemd ]; then
    fase "Con systemd real: vecino-pi.timer y vecino-pi.service"
    for _ in $(seq 100); do systemctl is-active --quiet basic.target 2>/dev/null && break; sleep 0.1; done
    systemctl is-active --quiet basic.target || entorno "systemd no arranca"
    for f in vecino-pi.service vecino-pi.timer; do
        [ -f "/d/host/$f" ] || { mal "no existe deploy/host/$f"; termina; }
        install -m 0644 "/d/host/$f" "/etc/systemd/system/$f"
    done
    install -m 0755 "$SCRIPT" /usr/local/sbin/vecino-pi.sh
    ip link add lan type dummy && ip addr add 192.0.2.1/24 dev lan && ip link set lan up || entorno "lan"
    mkdir -p /etc/dnsmasq.d
    echo "dhcp-host=$MAC_PI,nodepi,$PI" > /etc/dnsmasq.d/reservas.conf
    segundos() { systemd-analyze timespan "$1" | awk 'NR == 2 {printf "%d", ($2 + 999999) / 1000000}'; }
    proximo() {  # segundos hasta el siguiente disparo; 9999 si no hay
        local n
        n=$(systemctl list-timers --all -o json vecino-pi.timer | grep -oE '"next":[0-9]+' | cut -d: -f2)
        [ "${n:-0}" -gt 0 ] && echo $((n / 1000000 - $(date +%s))) || echo 9999
    }
    /usr/local/sbin/vecino-pi.sh > /tmp/salida 2>&1 && es_fijo "$PI" "$MAC_PI" || { mal "no fija el vecino"; cat /tmp/salida; }
    systemctl daemon-reload
    systemctl enable --now vecino-pi.timer > /tmp/salida 2>&1; rc=$?
    comprueba "systemd acepta el timer y lo arranca ($rc)" '[ "$rc" = 0 ] && systemctl is-active --quiet vecino-pi.timer'
    comprueba "y arranca solo con midgard" 'grep -qw vecino-pi.timer <<<"$(systemctl show -p Wants --value timers.target)"'
    comprueba "dispara vecino-pi.service" '[ "$(systemctl show -p Triggers --value vecino-pi.timer)" = vecino-pi.service ]'
    s=$(proximo); a=$(segundos "$(systemctl show -p AccuracyUSec --value vecino-pi.timer)")
    comprueba "el primer disparo llega en un minuto (en $s s, con $a s de margen)" '[ "$s" -le 61 ] && [ "${a:-99}" -le 15 ]'
    ip neigh flush dev lan nud permanent
    systemctl start vecino-pi.service; rc=$?
    comprueba "la unidad, con su sandbox, repone el vecino ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI"'
    systemctl start vecino-pi.service; rc=$?
    comprueba "y si ya estaba, acaba bien ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI"'
    [ "$rc" = 0 ] || journalctl -u vecino-pi.service --no-pager 2>/dev/null | tail -n 5
    # OnActiveSec solo cuenta una vez: lo que se repite es OnUnitActiveSec u OnUnitInactiveSec
    s=$(systemctl show -p TimersMonotonic --value vecino-pi.timer | sed -n 's/.*OnUnit[A-Za-z]*USec=\([^;]*\) ;.*/\1/p' | head -n 1)
    s=$(segundos "${s:-1h}")
    comprueba "y luego otra vuelta cada minuto (cada $s s)" '[ "$s" -le 60 ]'
    # Y dispara de verdad: el mismo timer, con el primer disparo adelantado a 1 s
    mkdir -p /etc/systemd/system/vecino-pi.timer.d
    printf '[Timer]\nOnActiveSec=1s\nAccuracySec=100ms\n' > /etc/systemd/system/vecino-pi.timer.d/prueba.conf
    systemctl daemon-reload
    ip neigh flush dev lan nud permanent
    systemctl restart vecino-pi.timer
    for _ in $(seq 60); do es_fijo "$PI" "$MAC_PI" && break; sleep 0.1; done
    comprueba "el timer, al disparar, repone el vecino solo" 'es_fijo "$PI" "$MAC_PI"'
    # Sin `lan` (la interfaz ha cambiado de nombre, la tarjeta no aparece) la unidad falla, y el journal tiene que decir
    # por que: lo que escribe el propio script, no el «Failed» de systemd, que no da el motivo.
    systemctl stop vecino-pi.timer
    ip link del lan
    systemctl start vecino-pi.service > /dev/null 2>&1; rc=$?
    journalctl --sync 2>/dev/null
    journalctl _SYSTEMD_UNIT=vecino-pi.service -o cat --no-pager > /tmp/journal 2>/dev/null
    comprueba "sin la interfaz lan, la unidad falla ($rc) y el journal dice por que: $(tail -n 1 /tmp/journal)" \
        '[ "$rc" != 0 ] && grep -qw lan <<<"$(tail -n 3 /tmp/journal)"'
    systemctl reset-failed vecino-pi.service 2>/dev/null
    ip link add lan type dummy && ip addr add 192.0.2.1/24 dev lan && ip link set lan up || entorno "lan"
    systemctl start vecino-pi.timer
    /usr/local/sbin/vecino-pi.sh > /tmp/salida 2>&1
    comprueba "cuando lan vuelve, se fija otra vez" 'es_fijo "$PI" "$MAC_PI"'
    /usr/local/sbin/vecino-pi.sh --quitar > /tmp/salida 2>&1; rc=$?
    comprueba "--quitar para el timer, no lo deja para el proximo arranque y quita el vecino ($rc)" \
        '[ "$rc" = 0 ] && [ -z "$(fijos)" ] && ! systemctl is-active --quiet vecino-pi.timer && ! systemctl is-enabled --quiet vecino-pi.timer'
    systemctl start vecino-pi.service; rc=$?
    comprueba "una vuelta que ya estuviera en marcha no lo devuelve ($rc)" '[ "$rc" = 0 ] && [ -z "$(fijos)" ]'
    # Un midgard con el vecino puesto y sin las unidades: systemctl falla, y quitar tiene que seguir
    rm -rf /etc/systemd/system/vecino-pi.*; systemctl daemon-reload
    /usr/local/sbin/vecino-pi.sh > /dev/null 2>&1
    /usr/local/sbin/vecino-pi.sh --quitar > /tmp/salida 2>&1; rc=$?
    comprueba "sin las unidades instaladas, --quitar tambien acaba bien ($rc)" '[ "$rc" = 0 ] && [ -z "$(fijos)" ] && [ ! -e "$DROPIN" ]'
    termina "las unidades pasan"
fi

# ----------------------------------------------------------------------------------------------------------------------
# Con la LAN y systemd-networkd
# ----------------------------------------------------------------------------------------------------------------------
# systemd-networkd espera a udev si /sys se puede escribir; en un contenedor no hay udev.
mount -o remount,ro,bind /sys 2>/dev/null || true
for f in networkctl netplan systemctl; do
    p=$(command -v "$f" || echo "/usr/sbin/$f")
    rm -f "$p"
    printf '#!/bin/bash\necho "%s $*" >> %s\nexit 0\n' "$f" "$LLAMADAS" > "$p"
    chmod 0755 "$p"
done
# systemctl, ademas, recuerda como queda vecino-pi.timer y que vecinos habia cuando se le para
cat > "$(command -v systemctl)" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> /run/llamadas
E=/run/vecino-pi.timer
unidades() { cat /etc/systemd/system/vecino-pi.service /etc/systemd/system/vecino-pi.timer 2>/dev/null | sha256sum; }
[[ " $* " != *" daemon-reload "* ]] || unidades > "$E.leidas"
[[ " $* " == *" vecino-pi.timer "* ]] || exit 0
ahora=0; [[ " $* " == *" --now "* ]] && ahora=1
for orden in "$@"; do [[ $orden == -* ]] || break; done
case "$orden" in
    enable|reenable|start|restart) [ "$(unidades)" = "$(cat "$E.leidas" 2>/dev/null)" ] || touch "$E.sin-releer" ;;
esac
case "$orden" in
    enable|reenable) touch "$E.activado"; [ $ahora = 0 ] || touch "$E.arrancado" ;;
    start|restart) touch "$E.arrancado" ;;
    disable) rm -f "$E.activado"; [ $ahora = 0 ] || { rm -f "$E.arrancado"; ip -4 neigh show dev lan nud permanent > "$E.al-parar"; } ;;
    stop) rm -f "$E.arrancado"; ip -4 neigh show dev lan nud permanent > "$E.al-parar" ;;
    is-enabled) [ -e "$E.activado" ]; exit ;;
    is-active) [ -e "$E.arrancado" ]; exit ;;
esac
exit 0
EOF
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
        direccion && return 0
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
    comprueba "$1: networkd sigue en su proceso y sin recargar" \
        'kill -0 "$NETWORKD" && d=$(ip -4 addr show dev lan) && ! grep -q 192.0.2.200 <<<"$d"'
    ANTES=$2 comprueba "$1: lan, sus direcciones y sus rutas no cambian" '[ "$(enlace)" = "$ANTES" ]'
    comprueba "$1: ni networkctl, ni netplan, ni systemctl sobre networkd" '! grep -E "networkctl|netplan|networkd" "$LLAMADAS"'
}

fase "1. Control: sin el vecino, el impostor se queda con el trafico del Pi"
baja pi; sube impostor; ip neigh flush dev lan
r=$(reparto)
comprueba "control: con el Pi apagado, el impostor recibe lo suyo ($r)" '[ "$r" = "0 5" ]'

fase "2. vecino-pi.sh con la tabla ya envenenada"
comprueba "control: midgard tiene apuntada la MAC del impostor" 'grep -qi "$MAC_IMPOSTOR" <<<"$(ip neigh show "$PI" dev lan)"'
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

fase "5. Un corte del cable de lan"
# Se va el enlace hasta que networkd recoge lo suyo, y vuelve
corta() {
    ip -n casa link set midgard down
    for _ in $(seq 80); do direccion || break; sleep 0.1; done
    ip -n casa link set midgard up
    for _ in $(seq 80); do direccion && break; sleep 0.1; done
    direccion || entorno "networkd no devolvio la direccion a lan tras el corte"
    sleep 0.3
}
repone() { bash "$SCRIPT" --repone > /tmp/salida 2>&1; }

# networkd arranco sin el drop-in, como tras la primera instalacion
reserva "$MAC_PI" "$PI"
bash "$SCRIPT" > /tmp/salida 2>&1
# shellcheck disable=SC2034  # la lee `comprueba` con eval
suma=$(cat "$DROPIN")
sube impostor; baja pi
corta
comprueba "control: tras el corte, networkd ha borrado el vecino (la trampa existe)" '[ -z "$(fijos)" ]'
r=$(reparto)
comprueba "control: y el impostor vuelve a recibir lo del Pi ($r)" '[ "$r" = "0 5" ]'
ip neigh replace 192.0.2.2 lladdr 00:00:5e:00:53:02 nud permanent dev lan          # de otro: no se toca
pon_testigo; antes=$(enlace)
repone; rc=$?
[ "$rc" = 0 ] || cat /tmp/salida
comprueba "--repone deja el vecino guardado y no toca el de otro equipo ($rc)" \
    '[ "$rc" = 0 ] && [ "$(fijos)" = "$(printf "%s\n" "192.0.2.2 00:00:5e:00:53:02" "$PI $(minus "$MAC_PI")" | sort)" ]'
sin_tocar_la_red "al reponer" "$antes"
quita_testigo
ip neigh del 192.0.2.2 dev lan
r=$(reparto)
comprueba "el impostor deja de recibir ($r)" '[ "$r" = "0 0" ]'

# Con todo bien: ni salida, ni ficheros, ni un solo cambio en la tabla de vecinos
marca() { find /etc/systemd/network -printf '%p %i %T@ %s\n' | sort; }
m=$(marca)
ip monitor neigh dev lan > /tmp/cambios 2>&1 & vigia=$!
sleep 0.3
repone; rc=$?
sleep 0.3; kill "$vigia"; wait "$vigia" 2>/dev/null
comprueba "con todo bien, --repone sale con 0 y no escribe nada ($rc)" '[ "$rc" = 0 ] && [ ! -s /tmp/salida ] && [ "$(marca)" = "$m" ]'
comprueba "con todo bien, no toca la tabla de vecinos" '! grep -qF "$PI " /tmp/cambios && es_fijo "$PI" "$MAC_PI"'

# Usa lo instalado, no la reserva: un cambio en dnsmasq no entra hasta que alguien repite la instalacion
for c in "otra MAC" "sin reserva" "dos distintas"; do
    case "$c" in
        "otra MAC") reserva "$MAC_NUEVA" "$PI" ;;
        "sin reserva") rm -f /etc/dnsmasq.d/*.conf ;;
        "dos distintas") reserva "$MAC_NUEVA" "$PI"; echo "dhcp-host=$MAC_PI,nodepi,$PI_NUEVA" > /etc/dnsmasq.d/otra.conf ;;
    esac
    ip neigh flush dev lan nud permanent
    repone; rc=$?
    comprueba "con la reserva cambiada ($c), repone lo instalado ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && [ "$(cat "$DROPIN")" = "$suma" ]'
done
rm -f /etc/dnsmasq.d/otra.conf

# Lo guardado se ha estropeado (un apagon a mitad de escritura): lo que haya en el kernel se queda
cp -p "$DROPIN" /tmp/dropin
: > "$DROPIN"
repone; rc=$?
comprueba "con el drop-in vacio, no toca el vecino que hay ($rc)" 'es_fijo "$PI" "$MAC_PI"'
cp -p /tmp/dropin "$DROPIN"

# La placa cambia despues de que networkd leyera la MAC vieja: en el corte repone la vieja
reinicia
for _ in $(seq 50); do es_fijo "$PI" "$MAC_PI" && break; sleep 0.1; done
reserva "$MAC_NUEVA" "$PI"
bash "$SCRIPT" > /tmp/salida 2>&1
comprueba "cambia la placa: vecino con la MAC nueva" 'es_fijo "$PI" "$MAC_NUEVA"'
corta
comprueba "control: tras el corte, networkd ha puesto la MAC vieja (la otra trampa)" 'es_fijo "$PI" "$MAC_PI"'
repone; rc=$?
comprueba "--repone deja la MAC nueva ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_NUEVA"'

# Sin nada instalado, aunque haya una reserva buena
bash "$SCRIPT" --quitar > /tmp/salida 2>&1
repone; rc=$?
comprueba "sin nada instalado, --repone sale con 0 y no pone nada ($rc)" '[ "$rc" = 0 ] && [ -z "$(fijos)" ] && [ ! -e "$DROPIN" ]'
baja impostor; sube pi
reinicia

fase "6. dnsmasq y dhcp-broadcast"
OPCION=/etc/dnsmasq.d/difusion.conf
# Una peticion DHCP completa desde el impostor, con la MAC del Pi en los datos y la suya en la trama
cat > /tmp/pide.py <<'EOF'
import socket, struct, sys
mac = bytes.fromhex(sys.argv[1].replace(":", ""))
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
s.setsockopt(socket.SOL_SOCKET, 25, b"eth0")            # SO_BINDTODEVICE
s.bind(("", 68))
def manda(opciones):
    s.sendto(struct.pack("!BBBBIHH16s16s192s", 1, 1, 6, 0, 0x5E0053, 0, 0, bytes(16), mac + bytes(10), bytes(192))
             + bytes([99, 130, 83, 99]) + opciones + bytes([255]), ("255.255.255.255", 67))
ip, servidor = (socket.inet_aton(x) for x in sys.argv[2:4])
manda(bytes([53, 1, 1]))
manda(bytes([53, 1, 3, 50, 4]) + ip + bytes([54, 4]) + servidor)
EOF
piden() {  # alguien pide en nombre del Pi; vuelve cuando dnsmasq ha contestado
    local d
    rm -f /tmp/dnsmasq.log
    dnsmasq --conf-file=/dev/null --conf-dir=/etc/dnsmasq.d/,*.conf --port=0 --interface=lan --bind-interfaces --user=root \
        --dhcp-leasefile=/tmp/leases --pid-file=/run/dnsmasq-prueba.pid --log-facility=/tmp/dnsmasq.log || entorno "dnsmasq"
    ip netns exec impostor python3 /tmp/pide.py "$MAC_PI" "$PI" 192.0.2.1
    for _ in $(seq 50); do grep -q DHCPACK /tmp/dnsmasq.log 2>/dev/null && break; sleep 0.1; done
    d=$(cat /run/dnsmasq-prueba.pid); kill "$d"
    while kill -0 "$d" 2>/dev/null; do sleep 0.05; done
    rm -f /tmp/leases
    grep -qF "DHCPACK(lan) $PI " /tmp/dnsmasq.log || { cat /tmp/dnsmasq.log; entorno "dnsmasq no contesta a la peticion"; }
}
avisa() { grep -qF dhcp-broadcast <<<"$(grep -i aviso /tmp/salida)"; }
calla() { ! grep -qiE 'aviso|broadcast' /tmp/salida; }
sube impostor; baja pi
reserva "$MAC_PI" "$PI"
bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
comprueba "sin dhcp-broadcast en dnsmasq, fija el vecino, avisa y sale con 0 ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && avisa'
piden
comprueba "control: sin la opcion, pedir la IP en nombre del Pi suelta el vecino (la trampa existe)" '[ -z "$(fijos)" ]'
repone; rc=$?
comprueba "--repone lo repone y no avisa de la opcion ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && calla'
repone; rc=$?
comprueba "--repone, con el vecino en su sitio, tampoco ($rc)" '[ "$rc" = 0 ] && [ ! -s /tmp/salida ]'
echo dhcp-broadcast > "$OPCION"
bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
comprueba "con dhcp-broadcast no avisa ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && calla'
ip monitor neigh dev lan > /tmp/cambios 2>&1 & vigia=$!
sleep 0.3
piden
sleep 0.3; kill "$vigia"; wait "$vigia" 2>/dev/null
comprueba "con dhcp-broadcast, dnsmasq contesta a la misma peticion y el vecino no se mueve" \
    '! grep -qF "$PI " /tmp/cambios && es_fijo "$PI" "$MAC_PI"'
r=$(reparto)
comprueba "y el impostor no recibe nada ($r)" '[ "$r" = "0 0" ]'
for c in "  dhcp-broadcast  " "dhcp-broadcast # para el Pi"; do
    echo "$c" > "$OPCION"
    dnsmasq --test --conf-file="$OPCION" > /dev/null 2>&1 || entorno "dnsmasq no acepta «$c»"
    bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
    comprueba "escrita «$c» tambien vale ($rc)" '[ "$rc" = 0 ] && calla'
done
printf 'dhcp-broadcast' > "$OPCION"
bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
comprueba "y sin salto de linea al final ($rc)" '[ "$rc" = 0 ] && calla'
# Donde dnsmasq no la lee, o solo para algunos equipos: como si no estuviera
for c in "#dhcp-broadcast" "# dhcp-broadcast" "dhcp-broadcast=tag:otros"; do
    echo "$c" > "$OPCION"
    bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
    comprueba "con «$c», avisa ($rc)" '[ "$rc" = 0 ] && avisa'
done
rm -f "$OPCION"; echo dhcp-broadcast > "$OPCION.bak"
bash "$SCRIPT" > /tmp/salida 2>&1; rc=$?
comprueba "si solo esta en un fichero que no es .conf, avisa ($rc)" '[ "$rc" = 0 ] && avisa'
rm -f "$OPCION.bak"
bash "$SCRIPT" --quitar > /tmp/salida 2>&1
baja impostor; sube pi
reinicia

fase "7. Reservas que no valen: no cambia nada y lo dice"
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

fase "8. install-host.sh"
# Al acabar escribe el estado de wan-watchdog, que sin red espera 4 s entre sondeos: aqui no hace falta esperar
mkdir -p /run/atajo; printf '#!/bin/sh\nexit 0\n' > /run/atajo/sleep; chmod 0755 /run/atajo/sleep
instala() { : > "$LLAMADAS"; PATH="/run/atajo:$PATH" timeout 60 bash /d/host/install-host.sh "$@" > /tmp/salida 2>&1; }
reserva "$MAC_PI" "$PI"
timer_en_marcha() { [ -e "$TIMER.activado" ] && [ -e "$TIMER.arrancado" ]; }
rm -f "$TIMER".*
instala --dry-run; rc=$?
comprueba "--dry-run no instala ni aplica nada ($rc)" \
    '[ "$rc" = 0 ] && [ ! -e /usr/local/sbin/vecino-pi.sh ] && [ ! -e "$DROPIN" ] && [ -z "$(fijos)" ]'
comprueba "--dry-run no copia las unidades ni activa el timer" \
    '! ls /etc/systemd/system/vecino-pi.* 2>/dev/null && ! grep -q vecino-pi "$LLAMADAS" && ! ls "$TIMER".* 2>/dev/null'
# Primero sin reserva: tiene que avisar y llegar al final igual
rm -f /etc/dnsmasq.d/*
instala; rc=$?
[ "$rc" = 0 ] || tail -n 5 /tmp/salida
comprueba "sin reserva, install-host.sh acaba bien ($rc)" '[ "$rc" = 0 ]'
comprueba "sin reserva, avisa del vecino" 'grep -qi vecino <<<"$(grep -i aviso /tmp/salida)"'
comprueba "sin reserva, hace todo lo demas" '[ -x /usr/local/sbin/pia-tunel.sh ] && [ -x /usr/local/sbin/wan-balancer.sh ] && grep -q "== Comprobacion ==" /tmp/salida'
comprueba "sin reserva, no deja vecino ni drop-in" '[ -z "$(fijos)" ] && [ ! -e "$DROPIN" ]'
comprueba "sin reserva, no activa ni arranca el timer" '[ ! -e "$TIMER.activado" ] && [ ! -e "$TIMER.arrancado" ]'
reserva "$MAC_PI" "$PI"
pon_testigo; antes=$(enlace)
instala; rc=$?
[ "$rc" = 0 ] || tail -n 5 /tmp/salida
comprueba "con reserva, acaba bien ($rc) y lo instala en /usr/local/sbin/vecino-pi.sh" \
    '[ "$rc" = 0 ] && [ -x /usr/local/sbin/vecino-pi.sh ] && cmp -s "$SCRIPT" /usr/local/sbin/vecino-pi.sh'
comprueba "con reserva, lo ejecuta: vecino puesto y drop-in guardado" 'es_fijo "$PI" "$MAC_PI" && [ -f "$DROPIN" ]'
comprueba "y quien instala ve que falta dhcp-broadcast" 'avisa'
comprueba "con reserva, copia las unidades tal cual, legibles" \
    'for f in vecino-pi.service vecino-pi.timer; do cmp "/d/host/$f" "/etc/systemd/system/$f" && [ "$(stat -c %a "/etc/systemd/system/$f")" = 644 ] || break; done && [ "$f" = vecino-pi.timer ] && [ -f "/etc/systemd/system/$f" ]'
comprueba "con reserva, activa y arranca el timer" 'timer_en_marcha'
comprueba "y systemd ha releido las unidades antes" '[ ! -e "$TIMER.sin-releer" ]'
sin_tocar_la_red "install-host.sh" "$antes"
instala; rc=$?
comprueba "repetirlo no cambia nada ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && [ -f "$DROPIN" ] && timer_en_marcha'
# La reserva se estropea despues: la instalacion avisa, pero lo que ya protegia sigue protegiendo
rm -f /etc/dnsmasq.d/*
instala; rc=$?
comprueba "si la reserva desaparece despues, el vecino y el timer siguen ($rc)" '[ "$rc" = 0 ] && es_fijo "$PI" "$MAC_PI" && timer_en_marcha'
reserva "$MAC_PI" "$PI"
/usr/local/sbin/vecino-pi.sh --quitar > /tmp/salida 2>&1; rc=$?
comprueba "--quitar desactiva y para el timer ($rc)" '[ "$rc" = 0 ] && [ -z "$(fijos)" ] && [ ! -e "$TIMER.activado" ] && [ ! -e "$TIMER.arrancado" ]'
comprueba "y lo para antes de quitar el vecino, para que no lo reponga entre medias" 'grep -qF "$PI " "$TIMER.al-parar"'
/usr/local/sbin/vecino-pi.sh --repone > /tmp/salida 2>&1; rc=$?
comprueba "un --repone posterior no lo devuelve, aunque la reserva siga ($rc)" '[ "$rc" = 0 ] && [ -z "$(fijos)" ] && [ ! -e "$DROPIN" ]'

echo
termina "las pruebas con la LAN pasan"

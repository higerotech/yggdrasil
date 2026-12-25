#!/usr/bin/env bash
# prueba-nftables-sin-flush.sh — el drop-in de HIG-268 con systemd y nft reales.
#
# Una unidad de prueba con la misma forma que el nftables.service de Ubuntu (oneshot, ExecStart y ExecReload
# `nft -f <conf>`, ExecStop `nft flush ruleset`) carga una configuracion idempotente como la de midgard, que
# solo borra y recrea su tabla. Otra tabla, la "ajena", hace de Docker o de yggdrasil_pia:
#   1. control, sin el drop-in: try-restart (lo que hace el postinst del paquete) se lleva la ajena;
#   2. con el drop-in: try-restart y stop la respetan, y la del router se recarga sin duplicarse.
# Todo corre en un espacio de red propio: el flush del control no toca el firewall de la maquina.
#   sudo bash deploy/host/tests/prueba-nftables-sin-flush.sh   (necesita root, systemd, ip y nft)
set -uo pipefail

if [ "$(id -u)" != 0 ] || ! command -v nft >/dev/null || [ ! -d /run/systemd/system ]; then
    echo "prueba-nftables-sin-flush.sh: necesita root, nft y systemd (ver la cabecera)"
    exit 2
fi

AQUI=$(cd "$(dirname "$0")" && pwd)
DROPIN="$AQUI/../nftables-sin-flush.conf"
UNIDAD=prueba-hig268.service
NS=prueba-hig268
NFT=$(command -v nft)
T=$(mktemp -d)

limpia() {
    systemctl stop "$UNIDAD" >/dev/null 2>&1
    rm -rf "/etc/systemd/system/$UNIDAD" "/etc/systemd/system/$UNIDAD.d"
    systemctl daemon-reload
    ip netns del "$NS" 2>/dev/null
    rm -rf "$T"
}
trap limpia EXIT

ip netns del "$NS" 2>/dev/null
ip netns add "$NS" || { echo "no se pudo crear el espacio de red"; exit 1; }
ens() { ip netns exec "$NS" "$@"; }

# Como /etc/nftables.conf de midgard: declara y borra SOLO su tabla antes de recrearla
cat > "$T/nftables.conf" <<'EOF'
table inet prueba_router
delete table inet prueba_router
table inet prueba_router {
    chain input {
        type filter hook input priority 0; policy accept;
        tcp dport 9 counter accept
    }
}
EOF
cat > "/etc/systemd/system/$UNIDAD" <<EOF
[Unit]
Description=Prueba de HIG-268 (forma de nftables.service)

[Service]
Type=oneshot
RemainAfterExit=yes
NetworkNamespacePath=/run/netns/$NS
ExecStart=$NFT -f $T/nftables.conf
ExecReload=$NFT -f $T/nftables.conf
ExecStop=$NFT flush ruleset
EOF
systemctl daemon-reload

fallos=0
ok()  { echo "ok   $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
comprueba() { if eval "$2"; then ok "$1"; else mal "$1"; fi; }
tiene_tabla() { ens nft list tables | grep -qx "table $1"; }
ajena() { ens nft add table ip prueba_ajena && ens nft add chain ip prueba_ajena c && ens nft add rule ip prueba_ajena c counter; }
reglas_router() { ens nft list table inet prueba_router | grep -c 'tcp dport 9'; }

systemctl start "$UNIDAD" || { echo "la unidad de prueba no arranca"; systemctl status "$UNIDAD" --no-pager; exit 1; }
comprueba "arranque: la tabla del router esta cargada" 'tiene_tabla "inet prueba_router"'
comprueba "arranque: nada fuera del espacio de red" '! nft list tables 2>/dev/null | grep -q prueba_'

# --- 1. Control: sin el drop-in, try-restart vacia el ruleset ----------------------------------
ajena
comprueba "control: la tabla ajena existe" 'tiene_tabla "ip prueba_ajena"'
systemctl try-restart "$UNIDAD"
comprueba "control: sin el drop-in, try-restart se lleva la tabla ajena (la trampa existe)" '! tiene_tabla "ip prueba_ajena"'
comprueba "control: y vuelve a cargar la del router" 'tiene_tabla "inet prueba_router"'

# --- 2. Con el drop-in ---------------------------------------------------------------------------
install -D -m 0644 "$DROPIN" "/etc/systemd/system/$UNIDAD.d/sin-flush.conf"
systemctl daemon-reload
comprueba "drop-in: ExecStop queda vacio" '[ -z "$(systemctl show -p ExecStop --value "$UNIDAD")" ]'
comprueba "drop-in: ExecStart sigue siendo nft -f" 'systemctl show -p ExecStart --value "$UNIDAD" | grep -q "nftables.conf"'
ajena
systemctl try-restart "$UNIDAD"
comprueba "drop-in: try-restart respeta la tabla ajena" 'tiene_tabla "ip prueba_ajena"'
comprueba "drop-in: la del router sigue cargada" 'tiene_tabla "inet prueba_router"'
comprueba "drop-in: y sin duplicar sus reglas" '[ "$(reglas_router)" = 1 ]'
comprueba "drop-in: la unidad sigue activa" 'systemctl is-active --quiet "$UNIDAD"'
systemctl reload "$UNIDAD"
comprueba "drop-in: reload tampoco duplica" '[ "$(reglas_router)" = 1 ] && tiene_tabla "ip prueba_ajena"'
systemctl stop "$UNIDAD"
comprueba "drop-in: stop no abre el firewall (las dos tablas siguen)" 'tiene_tabla "ip prueba_ajena" && tiene_tabla "inet prueba_router"'

echo
[ "$fallos" -eq 0 ] && echo "todas las pruebas pasan" || { echo "$fallos prueba(s) fallan"; exit 1; }

#!/usr/bin/env bash
# deploy/host/vecino-pi.sh
# Fija en midgard la MAC del Pi de Vanaheim (HIG-273, THR-026), para que otro equipo de la LAN no se quede con su
# trafico contestando por ARP con su IP. No protege de quien ademas clone la MAC.
#
#   sudo vecino-pi.sh             fija el vecino ahora y para los arranques
#   sudo vecino-pi.sh --quitar    deshace las dos cosas
#   sudo vecino-pi.sh --repone    si el kernel ha perdido el vecino guardado, lo vuelve a poner (vecino-pi.timer)
#
# La IP y la MAC salen de la reserva `dhcp-host=<mac>,nodepi,<ip>` de dnsmasq: no se escriben en ningun otro sitio.
# Si la reserva falta, se contradice o no es valida, no cambia nada, dice por que y sale con error.
#
# Nunca recarga la red. El vecino se pone con `ip neigh` y, para los arranques, con un drop-in de systemd-networkd.
# networkd no relee ese drop-in hasta que arranca. Si `lan` pierde el cable antes, networkd borra el vecino que no
# conoce, o vuelve a poner el que leyo la ultima vez: por eso vecino-pi.timer lo revisa cada minuto.
#
# dnsmasq tambien lo estropea: al contestar a un DHCP escribe el mismo la entrada ARP y deja de ser permanente, y basta
# con que otro equipo pida la IP en nombre del Pi. Se evita con `dhcp-broadcast` en su configuracion (README.md).

set -euo pipefail

NOMBRE=nodepi
INTERFAZ=lan
DNSMASQ_DIR="${DNSMASQ_DIR:-/etc/dnsmasq.d}"
NETWORK_DIR="${NETWORK_DIR:-/etc/systemd/network}"
CARPETA="$NETWORK_DIR/10-netplan-lan.network.d"
DROPIN="$CARPETA/vecino-pi.conf"
TEMPORIZADOR=vecino-pi.timer

falla() { echo "vecino-pi: $1; no se cambia nada" >&2; exit 1; }

ip_valida() {
    local o octetos
    [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS=. read -ra octetos <<<"$1"
    for o in "${octetos[@]}"; do
        [[ $o == 0 || $o != 0* ]] && ((o <= 255)) || return 1
    done
    # De equipo: ni 0.x, ni loopback, ni multicast o reservadas
    ((octetos[0] >= 1 && octetos[0] <= 223 && octetos[0] != 127))
}

mac_valida() {  # en minusculas; ni la de todo ceros ni las de grupo (primer octeto impar)
    [[ $1 =~ ^[0-9a-f]{2}(:[0-9a-f]{2}){5}$ && $1 != 00:00:00:00:00:00 ]] && ((16#${1:0:2} % 2 == 0))
}

# Las reservas de NOMBRE, una por linea: "<mac> <ip>", sin repetir. Falla si alguna no es valida.
reservas() {
    local f linea mac ip
    for f in "$DNSMASQ_DIR"/*.conf; do
        [[ -f $f ]] || continue
        while IFS= read -r linea || [[ -n $linea ]]; do
            linea="${linea//$'\r'/}"
            [[ $linea =~ ^[[:space:]]*(dhcp-host=.*)$ ]] || continue
            linea="${BASH_REMATCH[1]}"
            [[ $linea =~ ^(.*[^[:space:]])[[:space:]]+#.*$ ]] && linea="${BASH_REMATCH[1]}"
            linea="${linea%"${linea##*[![:space:]]}"}"
            [[ ,${linea#dhcp-host=}, == *",$NOMBRE,"* ]] || continue
            [[ $linea =~ ^dhcp-host=([^,]*),$NOMBRE,([^,]*)$ ]] \
                || { echo "la reserva de $NOMBRE en $f no tiene la forma <mac>,$NOMBRE,<ip>"; return 1; }
            mac="${BASH_REMATCH[1],,}"; ip="${BASH_REMATCH[2]}"
            mac_valida "$mac" || { echo "la MAC de $NOMBRE en $f no es valida"; return 1; }
            ip_valida "$ip" || { echo "la IP de $NOMBRE en $f no es valida"; return 1; }
            echo "$mac $ip"
        done < "$f"
    done | sort -u
}

# Lo que este script dejo guardado la ultima vez
guardado() { [[ -f $DROPIN ]] && sed -n "s/^$1=//p" "$DROPIN" | head -n 1 || true; }

quita_vecino() {  # solo si es fijo: uno aprendido por ARP no es nuestro
    [[ -n $1 && -n "$(ip -4 neigh show "$1" dev "$INTERFAZ" nud permanent 2>/dev/null)" ]] || return 0
    ip neigh del "$1" dev "$INTERFAZ"
}

# Uno a la vez: que el temporizador no reponga lo viejo mientras se instala lo nuevo
exec 9< "${BASH_SOURCE[0]}"
flock -w 10 9 || falla "otra ejecucion no termina"

case "${1:-}" in
    "") ;;
    --repone)  # sin mirar la reserva: solo mantiene lo que se instalo
        ip="$(guardado Address)"; mac="$(guardado LinkLayerAddress)"
        [[ -n $ip && -n $mac ]] || exit 0
        [[ "$(ip -4 neigh show "$ip" dev "$INTERFAZ" nud permanent)" != *"lladdr $mac "* ]] || exit 0
        ip neigh replace "$ip" lladdr "$mac" nud permanent dev "$INTERFAZ"
        echo "vecino-pi: el vecino del Pi se habia perdido en $INTERFAZ; repuesto"
        exit 0 ;;
    --quitar)
        # Primero el temporizador, o lo volveria a poner
        [[ ! -f /etc/systemd/system/$TEMPORIZADOR ]] || systemctl disable --now "$TEMPORIZADOR"
        quita_vecino "$(guardado Address)"
        rm -f "$DROPIN"
        rmdir "$CARPETA" 2>/dev/null || true
        echo "vecino-pi: quitado. Si networkd ya lo habia leido, un corte de cable lo repone hasta el proximo arranque"
        exit 0 ;;
    *) echo "opcion desconocida: $1" >&2; exit 64 ;;
esac

encontradas="$(reservas)" || falla "$encontradas"
[[ -n $encontradas ]] || falla "no hay reserva de $NOMBRE en $DNSMASQ_DIR/*.conf"
[[ $encontradas != *$'\n'* ]] || falla "hay mas de una reserva de $NOMBRE y no coinciden"
read -r mac ip <<<"$encontradas"
anterior="$(guardado Address)"

nuevo="$(mktemp)"
trap 'rm -f "$nuevo"' EXIT
cat > "$nuevo" <<EOF
# Lo escribe vecino-pi.sh a partir de la reserva de $NOMBRE en dnsmasq (HIG-273). No editar a mano.
[Neighbor]
Address=$ip
LinkLayerAddress=$mac
EOF

# Primero el vecino: si el kernel no lo acepta, no queda nada a medias
ip neigh replace "$ip" lladdr "$mac" nud permanent dev "$INTERFAZ" || falla "no se pudo fijar el vecino en $INTERFAZ"
[[ -z $anterior || $anterior == "$ip" ]] || quita_vecino "$anterior"

# Legible por systemd-network, con cualquier umask. install escribe en un temporal y networkd solo lee los *.conf
if [[ ! -f $DROPIN ]] || ! cmp -s "$nuevo" "$DROPIN" || [[ "$(stat -c %a "$DROPIN")" != 644 ]]; then
    install -d -m 0755 "$CARPETA"
    install -m 0644 "$nuevo" "$DROPIN.nuevo"
    mv -f "$DROPIN.nuevo" "$DROPIN"
    echo "vecino-pi: fijado en $INTERFAZ y guardado en $DROPIN"
else
    echo "vecino-pi: fijado en $INTERFAZ; $DROPIN ya estaba igual"
fi

if ! grep -qsE '^[[:space:]]*dhcp-broadcast[[:space:]]*(#.*)?$' "$DNSMASQ_DIR"/*.conf; then
    echo "vecino-pi: AVISO: falta dhcp-broadcast en $DNSMASQ_DIR; una peticion DHCP puede soltar el vecino hasta un minuto" >&2
fi

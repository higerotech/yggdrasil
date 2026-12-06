#!/usr/bin/env bash
# yggdrasil-corriente.sh — fase 2 de la ADR-0014: alargar la batería del UPS durante un apagón.
#
# Lo lanza yggdrasil-corriente.timer cada 30 s en los dos hosts. Cada uno hace un papel distinto, según su
# configuración (/etc/default/yggdrasil-corriente):
#   - nidavellir (CORRIENTE_APAGAR_TRAS_S): se apaga en orden si el apagón dura más de ese tiempo. Es el que más
#     consume, y lo que corre en él puede esperar: sin él, midgard y la red aguantan más con la batería.
#   - midgard (CORRIENTE_DESPERTAR_*): cuando vuelve la luz tras un apagón, enciende nidavellir por Wake-on-LAN si
#     no responde. midgard no se apaga solo (ADR-0014, fase 3).
#
# El apagón se deduce como en Thor: ningún canario (enchufado a la pared) responde y el testigo (el punto de acceso,
# en el UPS) sí. Sin testigo no se concluye nada y no se hace nada. Cada host mira por su cuenta: no hay claves SSH
# entre ellos ni dependencia de los contenedores.
#
# CORRIENTE_MODO=observar (por defecto) solo registra en el journal lo que haría; `actuar` lo hace. Pasar a actuar
# es decisión humana, tras un tiempo de la fase 1 sin falsos avisos.
#
# Estado en CORRIENTE_ESTADO (clave valor), escrito con mv atómico:
#   apagon_inicio    cuándo empezó el apagón en curso (0: hay luz)
#   hubo_apagon      1 si hubo un apagón y aún no se resolvió el despertar de nidavellir (midgard)
#   luz_desde        cuándo volvió la luz tras el último apagón
#   apagado_pedido   cuándo se pidió (o se habría pedido) el apagado de este host en el apagón en curso
#   despertares      paquetes de Wake-on-LAN enviados tras el último apagón
#   ultimo_despertar cuándo se envió el último
#   observacion      luz | apagon | desconocido: la última, para registrar solo los cambios
set -uo pipefail

CANARIOS=${CORRIENTE_CANARIOS:-}                 # "nombre=ip ...", como THOR_CORRIENTE_CANARIOS
TESTIGO=${CORRIENTE_TESTIGO:-}
MODO=${CORRIENTE_MODO:-observar}
APAGAR_TRAS_S=${CORRIENTE_APAGAR_TRAS_S:-}       # vacío: este host no se apaga
ARRANQUE_MIN_S=${CORRIENTE_ARRANQUE_MIN_S:-600}  # no apagar recién arrancado: evita ciclos de encendido y apagado
DESPERTAR_MAC=${CORRIENTE_DESPERTAR_MAC:-}       # vacío: este host no despierta a nadie
DESPERTAR_IP=${CORRIENTE_DESPERTAR_IP:-}
DESPERTAR_BROADCAST=${CORRIENTE_DESPERTAR_BROADCAST:-}
DESPERTAR_TRAS_S=${CORRIENTE_DESPERTAR_TRAS_S:-120}   # luz estable antes de despertar
DESPERTAR_INTENTOS=${CORRIENTE_DESPERTAR_INTENTOS:-3}
DESPERTAR_PAUSA_S=${CORRIENTE_DESPERTAR_PAUSA_S:-120}
ESTADO=${CORRIENTE_ESTADO:-/var/lib/yggdrasil-corriente/estado}
PROC=${CORRIENTE_PROC:-/proc}
AHORA=${CORRIENTE_AHORA:-$(date +%s)}

log() { echo "corriente: $*"; }
es_ip() { [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]]; }
es_num() { [[ "$1" =~ ^[0-9]+$ ]]; }
es_mac() { [[ "$1" =~ ^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$ ]]; }
responde() { es_ip "$1" && ping -n -q -c 3 -i 0.3 -W 1 "$1" >/dev/null 2>&1; }

case "$MODO" in observar|actuar) ;; *) log "CORRIENTE_MODO='$MODO' no vale (observar|actuar): no hago nada"; exit 1 ;; esac
for v in ARRANQUE_MIN_S DESPERTAR_TRAS_S DESPERTAR_INTENTOS DESPERTAR_PAUSA_S AHORA; do
    es_num "${!v}" || { log "$v='${!v}' no es un número: no hago nada"; exit 1; }
done
if [ -n "$APAGAR_TRAS_S" ] && ! es_num "$APAGAR_TRAS_S"; then
    log "CORRIENTE_APAGAR_TRAS_S='$APAGAR_TRAS_S' no es un número: no hago nada"; exit 1
fi
despertar=0
if [ -n "$DESPERTAR_MAC" ]; then
    if es_mac "$DESPERTAR_MAC" && es_ip "$DESPERTAR_IP" && es_ip "$DESPERTAR_BROADCAST"; then despertar=1
    else log "CORRIENTE_DESPERTAR_MAC, _IP o _BROADCAST mal formados: no despertaré a nadie"; fi
fi

# --- Observación ---------------------------------------------------------------------------------
validos=0; vivos=0
for c in $CANARIOS; do
    nombre=${c%%=*}; ip=${c#*=}
    [[ "$nombre" =~ ^[a-z0-9_-]+$ ]] && es_ip "$ip" || continue
    validos=$((validos + 1))
    if responde "$ip"; then vivos=$((vivos + 1)); break; fi   # con uno basta: hay luz
done
# Sin canarios o sin testigo no hay detector: no se toca nada, ni el estado.
[ "$validos" -gt 0 ] && es_ip "$TESTIGO" || exit 0
if [ "$vivos" -gt 0 ]; then obs=luz
elif responde "$TESTIGO"; then obs=apagon
else obs=desconocido; fi

# --- Estado --------------------------------------------------------------------------------------
leer() { local v; v=$(awk -v k="$1" '$1 == k {print $2; exit}' "$ESTADO" 2>/dev/null); es_num "$v" && echo "$v" || echo 0; }
apagon_inicio=$(leer apagon_inicio); hubo_apagon=$(leer hubo_apagon); luz_desde=$(leer luz_desde)
apagado_pedido=$(leer apagado_pedido); despertares=$(leer despertares); ultimo_despertar=$(leer ultimo_despertar)
anterior=$(awk '$1 == "observacion" {print $2; exit}' "$ESTADO" 2>/dev/null)
guardar() {
    mkdir -p "$(dirname "$ESTADO")"
    local tmp
    tmp=$(mktemp "$ESTADO.XXXXXX") || return 1
    printf '%s\n' "apagon_inicio $apagon_inicio" "hubo_apagon $hubo_apagon" "luz_desde $luz_desde" \
        "apagado_pedido $apagado_pedido" "despertares $despertares" "ultimo_despertar $ultimo_despertar" \
        "observacion $obs" > "$tmp" && mv -f "$tmp" "$ESTADO"
}
if [ "$obs" = desconocido ] && [ "$anterior" != desconocido ]; then
    log "ningún canario responde, pero el testigo tampoco: no sé si hay luz y no hago nada"
fi

# Paquete mágico: 6 bytes 0xFF y 16 veces la MAC, por UDP a la difusión de la LAN (puertos 9 y 7).
wol() {
    python3 - "$1" "$2" <<'PY'
import socket, sys
mac = bytes.fromhex(sys.argv[1].replace(":", ""))
paquete = bytes([255]) * 6 + mac * 16
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
for puerto in (9, 7):
    s.sendto(paquete, (sys.argv[2], puerto))
PY
}

case "$obs" in
apagon)
    if [ "$apagon_inicio" = 0 ]; then
        apagon_inicio=$AHORA; hubo_apagon=1; luz_desde=0; apagado_pedido=0; despertares=0; ultimo_despertar=0
        log "apagón: ningún canario responde y el testigo sí"
    fi
    dura=$((AHORA - apagon_inicio))
    if [ -n "$APAGAR_TRAS_S" ] && [ "$dura" -ge "$APAGAR_TRAS_S" ] && [ "$apagado_pedido" = 0 ]; then
        activo=$(cut -d. -f1 "$PROC/uptime" 2>/dev/null)
        if ! es_num "$activo"; then
            log "no puedo leer cuánto lleva arrancado este host: no lo apago"
        elif [ "$activo" -lt "$ARRANQUE_MIN_S" ]; then
            log "apagón de ${dura} s, pero el host arrancó hace ${activo} s (< ${ARRANQUE_MIN_S}): espero"
        elif [ "$MODO" = actuar ]; then
            apagado_pedido=$AHORA; guardar
            log "apagón de ${dura} s: apago este host en orden para alargar la batería"
            systemctl poweroff
            exit 0
        else
            apagado_pedido=$AHORA
            log "observar: apagaría este host (apagón de ${dura} s; CORRIENTE_MODO=actuar para hacerlo)"
        fi
    fi
    ;;
luz)
    if [ "$apagon_inicio" != 0 ]; then
        log "vuelve la luz tras $((AHORA - apagon_inicio)) s de apagón"
        apagon_inicio=0; apagado_pedido=0; luz_desde=$AHORA; despertares=0; ultimo_despertar=0
    fi
    if [ "$hubo_apagon" = 1 ]; then
        if [ "$despertar" = 0 ]; then
            hubo_apagon=0
        elif [ $((AHORA - luz_desde)) -ge "$DESPERTAR_TRAS_S" ]; then
            if responde "$DESPERTAR_IP"; then
                [ "$despertares" -gt 0 ] && log "$DESPERTAR_IP responde tras $despertares Wake-on-LAN"
                hubo_apagon=0
            elif [ "$despertares" -ge "$DESPERTAR_INTENTOS" ]; then
                log "$DESPERTAR_IP sigue sin responder tras $despertares Wake-on-LAN: me rindo, hay que encenderlo a mano"
                hubo_apagon=0
            elif [ $((AHORA - ultimo_despertar)) -ge "$DESPERTAR_PAUSA_S" ]; then
                if [ "$MODO" = actuar ]; then
                    if wol "$DESPERTAR_MAC" "$DESPERTAR_BROADCAST"; then
                        log "Wake-on-LAN a $DESPERTAR_IP ($((despertares + 1)) de $DESPERTAR_INTENTOS)"
                    else
                        log "no pude enviar el Wake-on-LAN a $DESPERTAR_IP"
                    fi
                    despertares=$((despertares + 1)); ultimo_despertar=$AHORA
                else
                    log "observar: despertaría a $DESPERTAR_IP con Wake-on-LAN (no responde tras el apagón)"
                    hubo_apagon=0
                fi
            fi
        fi
    fi
    ;;
desconocido)
    : # el testigo tampoco responde: no se concluye nada y se conserva el estado
    ;;
esac
guardar

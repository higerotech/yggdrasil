#!/bin/sh
# arranca.sh — deja a nginx la IP que puede entrar (VANAHEIM_EMISOR) y lo arranca. Corre dentro del contenedor.
# Cerrado por defecto: si la variable falta, está vacía o no es una IPv4 suelta, la puerta arranca y no entra nadie.
# Un rango o una palabra como `default` abrirían la puerta de más: por eso solo vale una IP.
set -eu

CONF=/etc/puerta/nginx.conf

emisor=${VANAHEIM_EMISOR:-}
if printf '%s' "$emisor" | awk -F. '
    NR > 1 || NF != 4 { mal = 1 }
    { for (i = 1; i <= NF; i++) if ($i !~ /^(0|[1-9][0-9]?[0-9]?)$/ || $i > 255) mal = 1 }
    END { exit (NR == 0 || mal) }'; then
    echo "$emisor 1;" > /tmp/emisor.conf
    echo "puerta-vanaheim: solo entra VANAHEIM_EMISOR"
else
    : > /tmp/emisor.conf
    if [ -n "$emisor" ]; then
        echo "puerta-vanaheim: VANAHEIM_EMISOR no es una IPv4; no entra nadie" >&2
    else
        echo "puerta-vanaheim: sin VANAHEIM_EMISOR no entra nadie" >&2
    fi
fi

# En un despliegue, compose recrea la puerta mientras sync-host aún actualiza estos ficheros: puede arrancar con los
# viejos. Si cambian, se para, y la política de reinicio la levanta con los nuevos. Unos ficheros que nginx no acepta no
# la paran: sigue con lo que tenía y lo dice.
suma() { cat "$CONF" /etc/puerta/arranca.sh 2>/dev/null | cksum; }
vigila() {
    antes=$1
    while sleep 10; do
        ahora=$(suma)
        [ "$ahora" != "$antes" ] || continue
        antes=$ahora
        if sh -n /etc/puerta/arranca.sh && nginx -t -q -c "$CONF"; then
            echo "puerta-vanaheim: la configuración ha cambiado; se reinicia"
            kill -TERM 1
        else
            echo "puerta-vanaheim: la configuración nueva no es válida; sigue con la anterior" >&2
        fi
    done
}
vigila "$(suma)" &

exec nginx -c "$CONF" -g 'daemon off;'

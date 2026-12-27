#!/bin/sh
# arranca.sh — deja a nginx la IP que puede entrar (VANAHEIM_EMISOR) y lo arranca. Corre dentro del contenedor.
# Cerrado por defecto: si la variable falta, está vacía o no es una IPv4 suelta, la puerta arranca y no entra nadie.
# Un rango o una palabra como `default` abrirían la puerta de más: por eso solo vale una IP.
set -eu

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

exec nginx -c /etc/puerta/nginx.conf -g 'daemon off;'

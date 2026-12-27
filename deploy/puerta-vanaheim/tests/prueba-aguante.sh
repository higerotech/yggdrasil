#!/usr/bin/env bash
# prueba-aguante.sh — nada de lo que la puerta deja pasar tumba a Mimir ni a Loki (HIG-273).
#
# El Pi, u otro que se haga pasar por él, pide y manda sin parar lo más caro que se le permite. El que manda es docker: si
# Mimir o Loki se paran, se reinician o se quedan sin memoria, la prueba falla. Qué contesta la puerta a cada petición
# cara da igual; la casa tiene que seguir preguntando a Mimir mientras tanto, y lo normal tiene que salir después.
#
# Los dos corren con el margen de memoria que tienen en midgard, no con su límite entero (ver escenario.py).
#
# Necesita Docker y python3. No a la vez que prueba-puerta.sh. Uso: bash deploy/puerta-vanaheim/tests/prueba-aguante.sh
set -uo pipefail

TMP=""; fallos=0
trap limpia EXIT
# shellcheck source=comun.sh
. "$(dirname "$0")/comun.sh"
TMP=$(mktemp -d)
PUERTA=192.0.2.10; MIMIR=192.0.2.20; LOKI=198.51.100.22

# aguanta <mimir|loki> <tras qué>: la misma vida que al empezar. Se deja un momento por si la caída llega tarde.
declare -A vida_de
aguanta() {
    local ahora
    sleep 2
    ahora=$(vida "$1")
    if [ "$ahora" = "${vida_de[$1]}" ]; then
        echo "ok    $1 sigue vivo y sin reiniciarse tras $2 ($(docker stats --no-stream --format '{{.MemUsage}}' "prueba-puerta-$1"))"
        return
    fi
    mal "$1 se cayó con $2: ${vida_de[$1]} -> $ahora"
    sonda testigo listos "$MIMIR" "$LOKI"            # que lo siguiente se juzgue por sí mismo
    vida_de[$1]=$(vida "$1")
}

levanta aguante

fase "1. Arrancan la puerta, y Mimir y Loki con la memoria justa"
compose escenario.json up -d --no-deps pi testigo puerta-vanaheim mimir loki > "$TMP/up.log" 2>&1 \
    || { echo "FALLO no arrancan"; cat "$TMP/up.log"; exit 1; }
sonda testigo listos "$MIMIR" "$LOKI" || exit 1
sonda pi sirve "$PUERTA" 30 "recién arrancados" || exit 1
vida_de[mimir]=$(vida mimir); vida_de[loki]=$(vida loki); vida_puerta=$(vida puerta-vanaheim)

# Mimir y Loki son independientes: a la vez, para tardar la mitad
fase "2. Las consultas permitidas más caras y envíos de 1 MB, sin parar"
lanza "consultas caras del Pi" sonda pi caras-mimir "$PUERTA" "$AHORA" 25
lanza "la casa, mientras" sonda testigo turno "$MIMIR" 25
lanza "envíos de 1 MB, 14 a la vez" sonda pi caros-loki "$PUERTA" 14 25
recoge
aguanta mimir "las consultas caras"
aguanta loki "los envíos de 1 MB"
# La puerta tiene 32 MB, y en ellos cuentan las respuestas a medio leer: alguna vez no le bastan. Vuelve sola y solo lo
# nota el Pi. Se avisa, sin que sea un fallo (README, «Sin fijar»).
if [ "$(vida puerta-vanaheim)" != "$vida_puerta" ]; then
    echo "AVISO la puerta se quedó sin memoria y volvió: $vida_puerta -> $(vida puerta-vanaheim)"
    vida_puerta=$(vida puerta-vanaheim)
fi

fase "3. Envíos de 1 MB, colgando sin esperar la respuesta"
sonda pi caros-loki "$PUERTA" 14 15 corta || mal "envíos caros que cuelgan"
aguanta loki "los envíos que cuelgan"

fase "4. Lo normal sigue saliendo"
sonda pi sirve "$PUERTA" 30 "después de todo" || mal "la puerta no vuelve a servir"
if [ "$(vida puerta-vanaheim)" = "$vida_puerta" ]; then
    echo "ok    la puerta tampoco se ha reiniciado"
else
    mal "la puerta se reinició: $vida_puerta -> $(vida puerta-vanaheim)"
fi

echo
if [ "$fallos" = 0 ]; then echo "todas las pruebas pasan [${SECONDS} s]"; else echo "$fallos grupo(s) fallan"; exit 1; fi

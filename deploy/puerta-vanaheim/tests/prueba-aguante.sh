#!/usr/bin/env bash
# prueba-aguante.sh — ningún envío de los que la puerta deja pasar tumba a Loki (HIG-273).
#
# El Pi, u otro que se haga pasar por él, manda sin parar los envíos que más memoria cuestan. El que manda es docker: si
# Loki se para, se reinicia o se queda sin memoria, la prueba falla. Qué contesta la puerta a cada envío caro da igual;
# lo normal, después, tiene que seguir saliendo.
#
# Loki corre con el margen de memoria que tiene en midgard, no con su límite entero (ver escenario.py).
#
# Necesita Docker y python3. No a la vez que prueba-puerta.sh. Uso: bash deploy/puerta-vanaheim/tests/prueba-aguante.sh
set -uo pipefail

TMP=""; fallos=0
trap limpia EXIT
# shellcheck source=comun.sh
. "$(dirname "$0")/comun.sh"
TMP=$(mktemp -d)
PUERTA=192.0.2.10; MIMIR=192.0.2.20; LOKI=198.51.100.22

# aguanta <tras qué>: Loki tiene la misma vida que al empezar. Se deja un momento por si la caída llega tarde.
aguanta() {
    local ahora
    sleep 2
    ahora=$(vida loki)
    if [ "$ahora" = "$vida_loki" ]; then
        echo "ok    Loki sigue vivo y sin reiniciarse tras $1 ($(docker stats --no-stream --format '{{.MemUsage}}' prueba-puerta-loki))"
        return
    fi
    mal "Loki se cayó con $1: $vida_loki -> $ahora"
    sonda testigo listos "$MIMIR" "$LOKI"            # que lo siguiente se juzgue por sí mismo
    vida_loki=$(vida loki)
}

levanta aguante

fase "1. Arrancan la puerta, Mimir y Loki, este con la memoria justa"
compose escenario.json up -d --no-deps pi testigo puerta-vanaheim mimir loki > "$TMP/up.log" 2>&1 \
    || { echo "FALLO no arrancan"; cat "$TMP/up.log"; exit 1; }
sonda testigo listos "$MIMIR" "$LOKI" || exit 1
sonda pi sirve "$PUERTA" 30 "recién arrancados" || exit 1
vida_loki=$(vida loki); vida_puerta=$(vida puerta-vanaheim)

fase "2. Envíos de 1 MB sin parar, 14 a la vez"
sonda pi caros-loki "$PUERTA" 14 25 || mal "envíos caros"
aguanta "los envíos de 1 MB"

fase "3. Lo mismo, colgando sin esperar la respuesta"
sonda pi caros-loki "$PUERTA" 14 15 corta || mal "envíos caros que cuelgan"
aguanta "los envíos que cuelgan"

fase "4. Lo normal sigue saliendo"
sonda pi sirve "$PUERTA" 30 "después de todo" || mal "la puerta no vuelve a servir"
if [ "$(vida puerta-vanaheim)" = "$vida_puerta" ]; then
    echo "ok    la puerta tampoco se ha reiniciado"
else
    mal "la puerta se reinició: $vida_puerta -> $(vida puerta-vanaheim)"
fi

echo
if [ "$fallos" = 0 ]; then echo "todas las pruebas pasan [${SECONDS} s]"; else echo "$fallos grupo(s) fallan"; exit 1; fi

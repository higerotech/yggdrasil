# shellcheck shell=bash disable=SC2034
# comun.sh — lo que comparten las pruebas de la puerta: rutas, .env de prueba, `compose config`, y levantar, lanzar en
# paralelo y limpiar el escenario. Se carga con `.`; quien lo carga define TMP, su directorio temporal, y pone `fallos` a 0.

export MSYS_NO_PATHCONV=1                # Git Bash en Windows: no convertir las rutas de los contenedores
export PYTHONUTF8=1

AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# En Git Bash, docker y python son programas de Windows y no entienden /c/... ni /tmp: se les pasan rutas de Windows.
ruta() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else echo "$1"; fi; }
TESTS=$(ruta "$AQUI")
DEPLOY=$(ruta "$AQUI/../..")

EMISOR=192.0.2.17                        # el Pi de la prueba
IP_LAN=127.0.31.73                       # hace de HOST_LAN_IP: un loopback propio, para no chocar con otros puertos

# El entorno de quien lanza la prueba manda sobre --env-file: fuera lo que aquí se fija.
unset VANAHEIM_EMISOR HOST_LAN_IP LOKI_EMISORES SAGA_EMISORES IMAGE_TAG COMPOSE_FILE COMPOSE_PROFILES \
    COMPOSE_PROJECT_NAME COMPOSE_ENV_FILES GRAFANA_ADMIN_PASSWORD

# Tres .env a partir del de ejemplo: con el emisor, con la variable vacía y sin ella. Los secretos llevan un centinela
# reconocible, para ver si alguno acaba en la puerta.
prepara_env() {
    grep -vE '^(VANAHEIM_EMISOR|HOST_LAN_IP|LOKI_EMISORES)=' "$DEPLOY/.env.example" \
        | sed 's/=CAMBIAR$/=centinela-secreto/' > "$TMP/sin-definir.env"
    printf '%s\n' "HOST_LAN_IP=$IP_LAN" "LOKI_EMISORES=192.0.2.2/32" >> "$TMP/sin-definir.env"
    cp "$TMP/sin-definir.env" "$TMP/vacia.env"
    echo "VANAHEIM_EMISOR=" >> "$TMP/vacia.env"
    cp "$TMP/sin-definir.env" "$TMP/emisor.env"
    echo "VANAHEIM_EMISOR=$EMISOR" >> "$TMP/emisor.env"
}

# rinde <env> <compose> <salida.json>: el compose real, ya interpretado
rinde() {
    IMAGE_TAG=sha-0000000 docker compose --env-file "$(ruta "$TMP/$1.env")" -f "$DEPLOY/$2" \
        config --format json > "$TMP/$3" 2> "$TMP/$3.err"
}

# ----------------------------------------------------------------------------------------------------------------------
# Lo que sigue lo usan prueba-puerta.sh y prueba-aguante.sh, que levantan contenedores. No a la vez en la misma maquina.
# ----------------------------------------------------------------------------------------------------------------------
PROYECTO=prueba-puerta-vanaheim
compose() { local f=$1; shift; docker compose -p "$PROYECTO" -f "$(ruta "$TMP/$f")" "$@"; }
limpia() {
    [ -n "$TMP" ] && [ -f "$TMP/escenario.json" ] && {
        docker unpause prueba-puerta-mimir >/dev/null 2>&1
        compose escenario.json down -v --remove-orphans --timeout 1 >/dev/null 2>&1
    }
    [ -n "$TMP" ] && rm -rf "$TMP"
}

fase() { echo "== $1 [${SECONDS} s]"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
# sonda <contenedor> <orden> [args]: lanza sonda.py en un cliente
sonda() { local c=$1; shift; docker exec "prueba-puerta-$c" python -u /p/sonda.py "$@"; }

# Trabajos en paralelo: cada uno escribe en su fichero y `recoge` los enseña en orden.
trabajos=(); pids=()
lanza() {  # lanza <título> <orden...>
    local t=$1 f="$TMP/salida-${#trabajos[@]}"; shift
    "$@" > "$f" 2>&1 &
    pids+=($!); trabajos+=("$t")
}
recoge() {
    local i r
    for i in "${!trabajos[@]}"; do
        [ -n "${trabajos[$i]}" ] || continue
        r=0; wait "${pids[$i]}" || r=$?
        echo "-- ${trabajos[$i]}"
        cat "$TMP/salida-$i"
        [ "$r" = 0 ] || mal "${trabajos[$i]} (salió con $r)"
        trabajos[i]=""
    done
}
# Cuándo arrancó y cuántas veces se ha reiniciado: si cambia, no aguantó
vida() { docker inspect -f '{{.Id}} {{.State.StartedAt}} {{.RestartCount}} {{.State.Running}} {{.State.OOMKilled}}' "prueba-puerta-$1"; }

# levanta <completo|aguante>: deja en $TMP el escenario sacado del compose real y las imágenes bajadas
levanta() {
    local e
    prepara_env
    for e in emisor vacia sin-definir; do
        rinde "$e" docker-compose.yml "base-$e.json" || { echo "FALLO el compose no es válido ($e):"; cat "$TMP/base-$e.json.err"; exit 1; }
    done
    cp -r "$AQUI/../../prometheus" "$TMP/prometheus"
    # Dos copias de los ficheros de la puerta, para cambiarlos en marcha
    for e in cambia rota; do
        mkdir "$TMP/puerta-$e"
        find "$AQUI/.." -mindepth 1 -maxdepth 1 ! -name tests -exec cp -r {} "$TMP/puerta-$e/" \;
    done
    AHORA=$(($(date +%s) - 60)); echo "$AHORA" > "$TMP/ahora"     # hasta cuándo hay datos sembrados
    chmod -R a+rX "$TMP"                     # ni Mimir ni la puerta son root y tienen que poder leer lo suyo
    python3 "$TESTS/escenario.py" "$(ruta "$TMP")" "$TESTS" "$1" || exit 1
    compose escenario.json down -v --remove-orphans --timeout 1 >/dev/null 2>&1   # restos de una ejecución cortada
    compose escenario.json pull --quiet > "$TMP/pull.log" 2>&1 || { echo "FALLO de entorno: docker pull"; cat "$TMP/pull.log"; exit 1; }
    chmod a+r "$TMP/siembra.om"
    compose escenario.json run --rm siembra > "$TMP/siembra.log" 2>&1 || { echo "FALLO de entorno: no se siembra Mimir"; tail -n 5 "$TMP/siembra.log"; exit 1; }
}

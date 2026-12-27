# shellcheck shell=bash disable=SC2034
# comun.sh — lo que comparten prueba-compose.sh y prueba-puerta.sh: rutas, .env de prueba y `compose config`.
# Se carga con `.`; quien lo carga define antes TMP (su directorio temporal).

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

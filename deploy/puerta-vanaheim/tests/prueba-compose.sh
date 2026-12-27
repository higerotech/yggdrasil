#!/usr/bin/env bash
# prueba-compose.sh — la puerta de Vanaheim en el compose real, sin levantar nada (HIG-273).
#
# Interpreta docker-compose.yml y docker-compose.cd.yml con VANAHEIM_EMISOR puesta, vacía y sin definir, y comprueba el
# contenedor, los puertos, las redes, lo que no debía cambiar y que no se haya colado ninguna dirección de la casa.
#
# Necesita docker compose y python3. Uso: bash deploy/puerta-vanaheim/tests/prueba-compose.sh
set -uo pipefail

TMP=""
trap '[ -n "$TMP" ] && rm -rf "$TMP"' EXIT
TMP=$(mktemp -d)
# shellcheck source=comun.sh
. "$(dirname "$0")/comun.sh"

prepara_env
pids=""
for e in emisor vacia sin-definir; do
    rinde "$e" docker-compose.yml "base-$e.json" & pids="$pids $!"
    rinde "$e" docker-compose.cd.yml "cd-$e.json" & pids="$pids $!"
done
fallos=0
for p in $pids; do wait "$p" || fallos=1; done
if [ "$fallos" != 0 ]; then
    echo "FALLO el compose no es válido con VANAHEIM_EMISOR puesta, vacía o sin definir:"
    cat "$TMP"/*.err
    exit 1
fi
python3 "$TESTS/comprueba_compose.py" "$(ruta "$TMP")" "$DEPLOY" "$IP_LAN"

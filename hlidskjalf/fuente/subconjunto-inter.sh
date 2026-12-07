#!/usr/bin/env bash
# subconjunto-inter.sh — regenera deploy/nornas/hlidskjalf/inter-latin.woff2 y LICENCIA-INTER.txt (HIG-230).
#
#   bash hlidskjalf/fuente/subconjunto-inter.sh [Inter-4.1.zip]
#
# Sin argumento descarga el zip oficial de Inter 4.1. En los dos casos comprueba su SHA-256 antes de abrirlo.
# El subconjunto se hace en un contenedor con fontTools y brotli fijados, para que salga igual en cualquier
# máquina. Después hay que regenerar el flujo: python3 deploy/nornas/generar-flujo.py
set -euo pipefail

URL=https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip
SHA256=9883fdd4a49d4fb66bd8177ba6625ef9a64aa45899767dde3d36aa425756b11e
IMAGEN=python:3.12-slim
FONTTOOLS=4.69.1
BROTLI=1.2.1

AQUI=$(cd "$(dirname "$0")" && pwd)
DESTINO=$(cd "$AQUI/../../deploy/nornas/hlidskjalf" && pwd)
TRABAJO=$(mktemp -d)
trap 'rm -rf "$TRABAJO"' EXIT

if [ $# -ge 1 ]; then
    cp "$1" "$TRABAJO/Inter.zip"
else
    curl -fsSL -o "$TRABAJO/Inter.zip" "$URL"
fi
echo "$SHA256  $TRABAJO/Inter.zip" | sha256sum -c --quiet - || { echo "subconjunto-inter: el zip no es el de Inter 4.1"; exit 1; }
cp "$AQUI/subconjunto-inter.py" "$TRABAJO/"

# En Git Bash, docker necesita la ruta de Windows del directorio temporal, y MSYS no debe tocar /t
ORIGEN=$TRABAJO
if command -v cygpath >/dev/null; then ORIGEN=$(cygpath -m "$TRABAJO"); fi
export MSYS_NO_PATHCONV=1
docker run --rm -v "$ORIGEN:/t" -w /t "$IMAGEN" sh -c \
    "pip install --quiet --disable-pip-version-check --root-user-action=ignore fonttools==$FONTTOOLS brotli==$BROTLI \
     && python -I subconjunto-inter.py Inter.zip inter-latin.woff2 \
     && python -I -c 'import zipfile; open(\"LICENCIA-INTER.txt\", \"wb\").write(zipfile.ZipFile(\"Inter.zip\").read(\"LICENSE.txt\"))'"

cp "$TRABAJO/inter-latin.woff2" "$TRABAJO/LICENCIA-INTER.txt" "$DESTINO/"
sha256sum "$DESTINO/inter-latin.woff2"

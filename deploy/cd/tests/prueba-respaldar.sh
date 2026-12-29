#!/usr/bin/env bash
# prueba-respaldar.sh — pruebas de yggdrasil-respaldar.sh con docker simulado (HIG-234).
#
# El script escribe en rutas fijas del host (/var/lib/docker/volumes, /var/lib/cd-receiver,
# /srv/apps/yggdrasil), así que la prueba solo corre dentro de un contenedor desechable y como root:
#   docker run --rm -v "$PWD/deploy:/d:ro" ubuntu:24.04 bash /d/cd/tests/prueba-respaldar.sh
# Las variables que fijan ejecuta() e intento() se leen dentro de las cadenas de comprueba (eval).
# shellcheck disable=SC2034
set -uo pipefail

if [ ! -f /.dockerenv ] || [ "$(id -u)" != 0 ]; then
    echo "prueba-respaldar.sh: solo dentro de un contenedor desechable y como root (ver la cabecera)"
    exit 2
fi

AQUI=$(cd "$(dirname "$0")" && pwd)
RESPALDAR="$AQUI/../yggdrasil-respaldar.sh"
T=""
trap '[ -n "$T" ] && rm -rf "$T"' EXIT
T=$(mktemp -d)
mkdir -p "$T/bin" "$T/nas"
command -v age >/dev/null || { apt-get update -qq && apt-get install -y -qq age >/dev/null 2>&1; }
command -v age >/dev/null || { echo "prueba-respaldar.sh: no pude instalar age"; exit 2; }
age-keygen -o "$T/clave.key" 2>/dev/null
age-keygen -y "$T/clave.key" > "$T/clave.pub"

# docker simulado: registra cada llamada. `pause` puede mandar TERM al script (como systemd al agotar
# TimeoutStartSec) cuando el fichero termina-en nombra el contenedor.
cat > "$T/bin/docker" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB/docker.log"
case "$1" in
    pause)
        if [ -f "$STUB/termina-en" ] && [ "$2" = "$(cat "$STUB/termina-en")" ]; then kill -TERM "$PPID"; fi ;;
    ps) echo "yggdrasil-prometheus prom/prometheus Up 2 days" ;;
esac
exit 0
EOF
chmod +x "$T/bin/docker"

VOLUMENES="mimir-datos odin-datos gjallarhorn-datos nornas-datos ratatosk-datos sleipnir-datos"
for v in $VOLUMENES; do
    mkdir -p "/var/lib/docker/volumes/yggdrasil_$v/_data"
    echo "$v" > "/var/lib/docker/volumes/yggdrasil_$v/_data/dato"
done
mkdir -p /srv/apps/yggdrasil/deploy /var/lib/cd-receiver /etc/dnsmasq.d
echo "dhcp-host=00:00:5E:00:53:01,prueba,192.0.2.23" > /etc/dnsmasq.d/reservas.conf
echo "SECRETO=prueba" > /srv/apps/yggdrasil/deploy/.env
echo '{"etiqueta":"v0.0.0"}' > /var/lib/cd-receiver/yggdrasil.json

export STUB="$T" PATH="$T/bin:$PATH" RESPALDO_DESTINO="$T/nas/yggdrasil" RESPALDO_ESTADO="$T/estado" RESPALDO_RETENER=2 RESPALDO_CLAVE="$T/clave.pub"
fallos=0
ok()  { echo "ok   $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
comprueba() { if eval "$2"; then ok "$1"; else mal "$1"; fi; }
llamadas() { grep -c "^$1 " "$T/docker.log" 2>/dev/null || true; }
# Ejecuta el respaldo; deja en $rc su código y en $antes/$despues la ventana de tiempo
ejecuta() {
    : > "$T/docker.log"
    antes=$(date -u +%s)
    bash "$RESPALDAR" > "$T/salida.log" 2>&1
    rc=$?
    despues=$(date -u +%s)
}
# Lee ultimo-intento en $ts $res $dur
intento() { ts=""; res=""; dur=""; read -r ts res dur < "$T/estado/ultimo-intento" 2>/dev/null || true; }

# --- Respaldo correcto, con retención por nombre ---------------------------------------------
mkdir -p "$T/nas/yggdrasil"
for viejo in 20260101T0230Z 20260102T0230Z; do
    echo x > "$T/nas/yggdrasil/yggdrasil-$viejo.tar.gz"; echo x > "$T/nas/yggdrasil/yggdrasil-$viejo.tar.gz.sha256"
done
ejecuta
comprueba "correcto: sale con 0" '[ "$rc" = 0 ]'
nuevo=$(find "$T/nas/yggdrasil" -name 'yggdrasil-2*.tar.gz.age' -newer "$T/nas/yggdrasil/yggdrasil-20260102T0230Z.tar.gz" | head -n 1)
comprueba "correcto: el archivo está en el NAS" '[ -s "$nuevo" ]'
comprueba "correcto: la suma del NAS cuadra" '( cd "$T/nas/yggdrasil" && sha256sum -c --quiet "$(basename "$nuevo").sha256" )'
comprueba "correcto: el archivo lleva los volúmenes y el .env" 'age -d -i "$T/clave.key" "$nuevo" | tar -xzO r/despliegue.tar | tar -t | grep -q "deploy/.env"'
comprueba "correcto: lleva las reservas de IP de dnsmasq" 'age -d -i "$T/clave.key" "$nuevo" | tar -xzO r/host/host.tar | tar -xO etc/dnsmasq.d/reservas.conf | grep -q "192.0.2.23"'
comprueba "cifrado: sin la clave no se abre y no sube nada en claro" '! tar -tzf "$nuevo" >/dev/null 2>&1 && head -c 21 "$nuevo" | grep -q "^age-encryption.org/v1" && ! grep -rq "SECRETO" "$T/nas"'
comprueba "cifrado: otra clave tampoco lo abre" 'age-keygen -o "$T/otra.key" 2>/dev/null; ! age -d -i "$T/otra.key" "$nuevo" >/dev/null 2>&1'
comprueba "correcto: archivo y suma con modo 600" '[ "$(stat -c %a "$nuevo")" = 600 ] && [ "$(stat -c %a "$nuevo.sha256")" = 600 ]'
comprueba "retención: quedan los 2 más recientes por nombre" '[ "$(find "$T/nas/yggdrasil" -name "yggdrasil-*.tar.gz*" ! -name "*.sha256" | wc -l)" = 2 ] && [ -e "$T/nas/yggdrasil/yggdrasil-20260102T0230Z.tar.gz" ] && [ ! -e "$T/nas/yggdrasil/yggdrasil-20260101T0230Z.tar.gz" ]'
comprueba "correcto: congela y reanuda los tres contenedores" '[ "$(llamadas pause)" = 3 ] && [ "$(llamadas unpause)" = 3 ]'
comprueba "correcto: no deja temporales" '[ -z "$(find /var/tmp -maxdepth 1 -name "yggdrasil-respaldo.*")" ]'
exito=$(cat "$T/estado/ultimo-exito" 2>/dev/null)
comprueba "correcto: marca de éxito" '[ "$exito" -ge "$antes" ] && [ "$exito" -le "$despues" ]'
intento
comprueba "correcto: último intento con resultado 1" '[ "$res" = 1 ]'
comprueba "correcto: inicio y duración del intento" '[ "$ts" -ge "$antes" ] && [ "$ts" -le "$despues" ] && [ "$dur" -ge 0 ] && [ "$dur" -le $((despues - antes)) ]'
comprueba "correcto: sin temporal del intento" '[ ! -e "$T/estado/ultimo-intento.tmp" ]'

# --- NAS sin montar: falla antes de congelar nada ----------------------------------------------
RESPALDO_DESTINO="$T/no-montado/yggdrasil" ejecuta
comprueba "sin NAS: falla" '[ "$rc" != 0 ]'
comprueba "sin NAS: no congela nada" '[ "$(llamadas pause)" = 0 ]'
intento
comprueba "sin NAS: último intento con resultado 0" '[ "$res" = 0 ] && [ "$ts" -ge "$antes" ]'
comprueba "sin NAS: la marca de éxito no cambia" '[ "$(cat "$T/estado/ultimo-exito")" = "$exito" ]'

# --- Sin clave publica, o con la privada en su sitio: falla sin congelar nada ni subir en claro ---
RESPALDO_CLAVE="$T/no-existe" ejecuta
comprueba "sin clave: falla sin congelar nada" '[ "$rc" != 0 ] && [ "$(llamadas pause)" = 0 ] && grep -q "falta la clave" "$T/salida.log"'
intento
comprueba "sin clave: resultado 0" '[ "$res" = 0 ]'
RESPALDO_CLAVE="$T/clave.key" ejecuta
comprueba "clave privada en el host: falla sin congelar nada" '[ "$rc" != 0 ] && [ "$(llamadas pause)" = 0 ] && grep -q "PRIVADA" "$T/salida.log"'

# --- Falla con los contenedores congelados: el trap los reanuda ---------------------------------
mv /var/lib/docker/volumes/yggdrasil_sleipnir-datos /var/lib/docker/volumes/apartado
ejecuta
mv /var/lib/docker/volumes/apartado /var/lib/docker/volumes/yggdrasil_sleipnir-datos
comprueba "falla congelado: sale con error" '[ "$rc" != 0 ]'
comprueba "falla congelado: reanuda los tres" '[ "$(llamadas unpause)" = 3 ]'
comprueba "falla congelado: no deja temporales" '[ -z "$(find /var/tmp -maxdepth 1 -name "yggdrasil-respaldo.*")" ]'
intento
comprueba "falla congelado: resultado 0" '[ "$res" = 0 ]'

# --- TERM de systemd en mitad de la congelación ------------------------------------------------
echo yggdrasil-grafana > "$T/termina-en"
ejecuta
rm "$T/termina-en"
comprueba "TERM: sale con 143" '[ "$rc" = 143 ]'
comprueba "TERM: reanuda lo que llegó a congelar, también el que se pausaba al llegar la señal" \
    'grep -qx "unpause yggdrasil-prometheus" "$T/docker.log" && grep -qx "unpause yggdrasil-grafana" "$T/docker.log"'
comprueba "TERM: no llega a congelar el tercero" '! grep -qx "pause yggdrasil-alertmanager" "$T/docker.log"'
intento
comprueba "TERM: resultado 0" '[ "$res" = 0 ]'
comprueba "TERM: no deja temporales" '[ -z "$(find /var/tmp -maxdepth 1 -name "yggdrasil-respaldo.*")" ]'

# --- Después de un fallo, un intento correcto vuelve a 1 ---------------------------------------
ejecuta
intento
comprueba "recuperado: resultado 1" '[ "$rc" = 0 ] && [ "$res" = 1 ]'

# --- Cifrar las copias antiguas -----------------------------------------------------------------
A="$T/antiguas"; mkdir "$A"
for f in 20260103T0230Z 20260104T0230Z; do
    echo "SECRETO $f" > "$A/yggdrasil-$f.tar.gz"; ( cd "$A" && sha256sum "yggdrasil-$f.tar.gz" > "yggdrasil-$f.tar.gz.sha256" )
done
echo danado >> "$A/yggdrasil-20260104T0230Z.tar.gz"
antiguos() { RESPALDO_DESTINO="$A" bash "$RESPALDAR" cifrar-antiguos > "$T/salida.log" 2>&1; rc=$?; }
antiguos
comprueba "antiguas: una copia dañada se queda como estaba y avisa" '[ "$rc" != 0 ] && [ -e "$A/yggdrasil-20260104T0230Z.tar.gz" ] && [ ! -e "$A/yggdrasil-20260104T0230Z.tar.gz.age" ]'
comprueba "antiguas: la buena queda cifrada, con suma, y sin el claro" '[ ! -e "$A/yggdrasil-20260103T0230Z.tar.gz" ] && [ ! -e "$A/yggdrasil-20260103T0230Z.tar.gz.sha256" ] && ( cd "$A" && sha256sum -c --quiet yggdrasil-20260103T0230Z.tar.gz.age.sha256 )'
comprueba "antiguas: se descifra igual que era" '[ "$(age -d -i "$T/clave.key" "$A/yggdrasil-20260103T0230Z.tar.gz.age")" = "SECRETO 20260103T0230Z" ]'
( cd "$A" && sha256sum yggdrasil-20260104T0230Z.tar.gz > yggdrasil-20260104T0230Z.tar.gz.sha256 )
antiguos
comprueba "antiguas: al repetir termina lo pendiente" '[ "$rc" = 0 ] && [ "$(find "$A" -name "*.age" | wc -l)" = 2 ] && ! grep -rq SECRETO "$A"'
antiguos
comprueba "antiguas: sin nada que hacer sale con 0" '[ "$rc" = 0 ] && grep -q " 0 copia" "$T/salida.log"'

echo
[ "$fallos" -eq 0 ] && echo "todas las pruebas pasan" || { echo "$fallos prueba(s) fallan"; cat "$T/salida.log"; exit 1; }

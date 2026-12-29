#!/usr/bin/env bash
# yggdrasil-respaldar.sh — respaldo nocturno de Yggdrasil al NAS.
#
# Que copia: los volumenes de datos del stack (Mimir, Odin, Gjallarhorn, Nornas, Ratatosk,
# Sleipnir), el despliegue /srv/apps/yggdrasil/deploy CON su .env, la etiqueta desplegada y la
# configuracion del router que el stack necesita (nftables, sysctl, netplan, unidades WAN).
# El archivo lleva secretos y el NAS lo sirve por NFS a toda la LAN, asi que sale CIFRADO con age (HIG-366).
# Este host solo tiene la clave publica, /etc/yggdrasil-respaldo.pub: no puede abrir lo que sube. La
# privada la guarda Jeremi fuera de los hosts y del NAS; sin ella no hay restauracion.
#
# Consistencia: Mimir (TSDB) y Odin (SQLite) se congelan con `docker pause` solo mientras se copian
# a disco local, unos 5 s. Los demas se copian en caliente: Ratatosk y Nornas escriben su estado
# con fichero temporal + rename, y congelarlos marcaria su healthcheck como unhealthy varios
# minutos cada noche.
#
# Lo lanza yggdrasil-respaldo.timer. A mano:  sudo /usr/local/sbin/yggdrasil-respaldar.sh
# Una sola vez, para las copias anteriores a HIG-366:  ... yggdrasil-respaldar.sh cifrar-antiguos
set -euo pipefail
umask 077

DESTINO=${RESPALDO_DESTINO:-/mnt/nas/respaldos/yggdrasil}
RETENER=${RESPALDO_RETENER:-14}
APP_DIR=${APP_DIR:-/srv/apps/yggdrasil}
CLAVE=${RESPALDO_CLAVE:-/etc/yggdrasil-respaldo.pub}   # clave PUBLICA de age
ESTADO=${RESPALDO_ESTADO:-/var/lib/yggdrasil-respaldo}
CONGELAR="yggdrasil-prometheus yggdrasil-grafana yggdrasil-alertmanager"
VOLUMENES="mimir-datos odin-datos gjallarhorn-datos nornas-datos ratatosk-datos sleipnir-datos"

[ "$(id -u)" = 0 ] || { echo "ejecutar como root"; exit 1; }

# Sin clave valida no se sube nada: mejor un respaldo que falla y avisa que uno en claro.
clave_valida() {
    command -v age >/dev/null || { echo "respaldo: falta age (apt-get install age)"; return 1; }
    [ -s "$CLAVE" ] || { echo "respaldo: falta la clave publica en $CLAVE"; return 1; }
    if grep -q "AGE-SECRET-KEY" "$CLAVE"; then
        echo "respaldo: $CLAVE contiene la clave PRIVADA: quitarla de este host"; return 1
    fi
}

# Cifra en el NAS las copias en claro. Borra cada una solo cuando su cifrada se ha releido y coincide.
cifrar_antiguos() {
    local f n suma hechos=0
    clave_valida || return 1
    for f in "$DESTINO"/yggdrasil-*.tar.gz; do
        [ -e "$f" ] || continue
        n=$(basename "$f")
        ( cd "$DESTINO" && sha256sum -c --quiet "$n.sha256" ) || { echo "respaldo: $n no coincide con su suma: no se toca"; return 1; }
        suma=$(age -R "$CLAVE" "$f" | tee "$DESTINO/.$n.age.parcial" | sha256sum | cut -d' ' -f1) || return 1
        sync "$DESTINO/.$n.age.parcial"
        echo "$suma  .$n.age.parcial" | ( cd "$DESTINO" && sha256sum -c --quiet - ) || { echo "respaldo: $n cifrado no coincide al releerlo"; return 1; }
        mv -f "$DESTINO/.$n.age.parcial" "$DESTINO/$n.age" || return 1
        echo "$suma  $n.age" > "$DESTINO/$n.age.sha256" || return 1
        rm -f "$f" "$f.sha256"
        hechos=$((hechos + 1)); echo "respaldo: $n cifrado"
    done
    echo "respaldo: $hechos copia(s) antigua(s) cifrada(s)"
}
case "${1:-}" in
    "") ;;
    cifrar-antiguos) cifrar_antiguos; exit ;;
    *) echo "uso: $0 [cifrar-antiguos]"; exit 2 ;;
esac

inicio=$(date -u +%s)
mkdir -p "$ESTADO"

# Ultimo intento, salga bien o mal (HIG-234): "<inicio> <resultado 1|0> <duracion_s>". Thor lo
# publica y la historia de Hlidskjalf reconstruye con el la tira de ejecuciones de 30 dias.
registrar_intento() {
    local resultado=0 f="$ESTADO/ultimo-intento"
    [ "$1" = 0 ] && resultado=1
    { echo "$inicio $resultado $(( $(date -u +%s) - inicio ))" > "$f.tmp" && mv -f "$f.tmp" "$f"; } 2>/dev/null \
        || echo "AVISO: no pude registrar el intento en $f"
}

# El trap va antes de crear nada: si el script muere con contenedores congelados, los reanuda.
# TERM e INT salen por exit con su codigo: systemd manda TERM si se agota TimeoutStartSec, y sin
# esto el trap corre igual pero con $? = 0, y el intento quedaria registrado como exito.
pausados=""
tmp=""
limpiar() {
    local rc=$?
    for c in $pausados; do docker unpause "$c" >/dev/null 2>&1 || echo "AVISO: no pude reanudar $c"; done
    if [ -n "$tmp" ]; then rm -rf "$tmp"; fi
    registrar_intento "$rc"
}
trap limpiar EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

fecha=$(date -u +%Y%m%dT%H%MZ)   # UTC explicito: el host va en UTC y la casa no
nombre="yggdrasil-$fecha.tar.gz.age"
clave_valida
tmp=$(mktemp -d /var/tmp/yggdrasil-respaldo.XXXXXX)   # disco local, no /tmp en RAM
mkdir -p "$tmp/r/volumenes" "$tmp/r/host"

# Dispara el automount ANTES de congelar: si el NAS no responde, falla aqui sin tocar el stack.
ls "$(dirname "$DESTINO")" >/dev/null

t0=$(date +%s)
# Se anota ANTES de pausar: un TERM que llegue justo al volver `docker pause` dejaria un contenedor
# congelado sin anotar. Reanudar uno que no llego a pausarse solo deja un aviso.
for c in $CONGELAR; do pausados="$pausados $c"; docker pause "$c" >/dev/null; done
for v in $VOLUMENES; do
    tar -C "/var/lib/docker/volumes/yggdrasil_$v/_data" --numeric-owner -cpf "$tmp/r/volumenes/$v.tar" .
done
for c in $pausados; do docker unpause "$c" >/dev/null; done
pausados=""
echo "respaldo: Mimir, Odin y Gjallarhorn congelados $(( $(date +%s) - t0 )) s"

tar -C "$APP_DIR" --numeric-owner -cpf "$tmp/r/despliegue.tar" deploy
cp -p /var/lib/cd-receiver/yggdrasil.json "$tmp/r/"
tar -C / --numeric-owner -cpf "$tmp/r/host/host.tar" --ignore-failed-read \
    etc/nftables.conf etc/systemd/system/nftables.service.d \
    etc/sysctl.d/90-yggdrasil.conf etc/netplan etc/dnsmasq.d etc/cd-receiver/apps.yml \
    etc/systemd/system/yggdrasil-arranque.service \
    etc/systemd/system/yggdrasil-respaldo.service etc/systemd/system/yggdrasil-respaldo.timer \
    etc/systemd/system/wan-balancer.service \
    etc/systemd/system/wan-watchdog.service etc/systemd/system/wan-watchdog.timer \
    usr/local/sbin/wan-balancer.sh usr/local/sbin/wan-watchdog.sh \
    usr/local/sbin/yggdrasil-arranque.sh usr/local/sbin/yggdrasil-respaldar.sh
docker ps -a --filter label=com.docker.compose.project=yggdrasil \
    --format '{{.Names}} {{.Image}} {{.Status}}' > "$tmp/r/contenedores.txt"

# El claro solo existe en el disco local, en un directorio 700 que el trap borra.
tar -C "$tmp" -czf "$tmp/claro.tar.gz" r
tar -tzf "$tmp/claro.tar.gz" >/dev/null
age -R "$CLAVE" -o "$tmp/$nombre" "$tmp/claro.tar.gz"
rm -f "$tmp/claro.tar.gz"
( cd "$tmp" && sha256sum "$nombre" > "$nombre.sha256" )

echo "respaldo: subiendo al NAS ($DESTINO)"
mkdir -p "$DESTINO"
chmod 700 "$DESTINO"
cp "$tmp/$nombre" "$DESTINO/.$nombre.parcial"
cp "$tmp/$nombre.sha256" "$DESTINO/$nombre.sha256"
mv -f "$DESTINO/.$nombre.parcial" "$DESTINO/$nombre"
chmod 600 "$DESTINO/$nombre" "$DESTINO/$nombre.sha256"
( cd "$DESTINO" && sha256sum -c --quiet "$nombre.sha256" ) \
    || { echo "respaldo: la copia en el NAS no coincide con la suma"; exit 1; }

# Retencion: los RETENER mas recientes. Nunca borra si la subida de hoy no esta verificada
# (set -e ya habria salido antes). Ordena por el NOMBRE, que lleva la fecha UTC de midgard, y no
# por mtime: la pone el reloj del NAS, que va desfasado y puede saltar tras un apagon.
# Cuentan tambien las copias en claro anteriores a HIG-366: caducan igual.
shopt -s nullglob
archivos=("$DESTINO"/yggdrasil-*.tar.gz "$DESTINO"/yggdrasil-*.tar.gz.age)
mapfile -t archivos < <(printf '%s\n' "${archivos[@]}" | sort)   # del mas antiguo al mas nuevo
viejos=()
if [ "${#archivos[@]}" -gt "$RETENER" ]; then
    viejos=("${archivos[@]:0:${#archivos[@]}-RETENER}")
fi
for f in "${viejos[@]}"; do rm -f "$f" "$f.sha256"; done

# Marca del ultimo exito: RespaldoAtrasado salta si pasan mas de 30 h sin el.
date -u +%s > "$ESTADO/ultimo-exito"

echo "respaldo: $nombre ($(du -h "$DESTINO/$nombre" | cut -f1)) verificado; ${#viejos[@]} antiguo(s) borrado(s)"

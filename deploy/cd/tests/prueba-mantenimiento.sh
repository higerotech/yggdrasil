#!/usr/bin/env bash
# prueba-mantenimiento.sh — yggdrasil-mantenimiento.sh con un Docker de verdad, dentro de un contenedor
# desechable (docker:dind). Son reales el demonio con live-restore, los contenedores y sus senales; son
# simulados systemctl, findmnt, lsblk, smartctl, apt-get y el script de actualizacion. El arranque del host
# se imita matando containerd y dockerd y reiniciando el contenedor.
# No toca el Docker anfitrion mas que para ese contenedor. Necesita red para las imagenes.
# Uso:  bash deploy/cd/tests/prueba-mantenimiento.sh
set -uo pipefail
export MSYS_NO_PATHCONV=1

AQUI=$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })
C=prueba-mantenimiento-$$
IMG=yggdrasil-prueba-mantenimiento:local
trap 'docker rm -f -v "$C" >/dev/null 2>&1' EXIT

docker build -q -t "$IMG" - >/dev/null <<'EOF' || exit 1
FROM docker:29-dind
# containerd aparte, como en el host: la imagen dind ya no lo trae
RUN apk add --no-cache containerd bash jq coreutils findutils grep sed gawk procps util-linux
EOF
docker run -d --init --privileged --name "$C" --hostname banco -v "$AQUI/..:/cd:ro" -v /var/lib/containerd --entrypoint sh "$IMG" \
    -c 'rm -rf /run/docker* /run/containerd /run/mascara; mkdir -p /run/mascara /sys/fs/cgroup/init
        xargs -rn1 < /sys/fs/cgroup/cgroup.procs > /sys/fs/cgroup/init/cgroup.procs 2>/dev/null
        sed -e "s/ / +/g" -e "s/^/+/" < /sys/fs/cgroup/cgroup.controllers > /sys/fs/cgroup/cgroup.subtree_control
        exec sleep infinity' >/dev/null || exit 1
dentro() { docker exec -i "$C" bash /cd/tests/prueba-mantenimiento-dentro.sh "$@"; }

rc=0
# Las imagenes salen del Docker anfitrion, que las descarga solo si no las tiene
for i in postgres:18-alpine alpine:3.22; do
    docker image inspect "$i" >/dev/null 2>&1 || docker pull -q "$i" >/dev/null || exit 1
    docker save "$i" | docker exec -i "$C" sh -c "cat > /${i%%:*}.tar" || exit 1
done
dentro preparar || exit 1
dentro antes || rc=1
docker restart -t 1 "$C" >/dev/null       # el host se apaga y vuelve
dentro despues || rc=1
[ "$rc" = 0 ] && echo "prueba-mantenimiento: todo bien" || echo "prueba-mantenimiento: HAY FALLOS"
exit "$rc"

#!/usr/bin/env bash
# Prepara el appliance (midgard) para desplegar Yggdrasil con el receptor de despliegue-continuo.
# Idempotente. Ejecutar como root:  sudo bash bootstrap-midgard.sh
# BRANCH (por defecto main): rama a la que apunta el clon inicial. Hasta que los artefactos de CD
# lleguen a main, usar BRANCH=develop para que el receptor encuentre deploy/docker-compose.cd.yml.
# No imprime secretos. Después: crear el webhook en GitHub (deploy/cd/README.md, paso 3).
set -euo pipefail
APP_DIR=${APP_DIR:-/srv/apps/yggdrasil}
REPO=${REPO:-https://github.com/higerotech/yggdrasil.git}
BRANCH=${BRANCH:-main}
LAN_IF=${LAN_IF:-lan}
APPS_YML=/etc/cd-receiver/apps.yml
[ "$(id -u)" = 0 ] || { echo "ejecutar con sudo"; exit 1; }
id deploy >/dev/null 2>&1 || { echo "no existe el usuario deploy: instalar despliegue-continuo primero"; exit 1; }

echo "== 1. ICMP sin root para blackbox (net.ipv4.ping_group_range)"
printf 'net.ipv4.ping_group_range = 0 2147483647\n' > /etc/sysctl.d/90-yggdrasil.conf
sysctl -q -p /etc/sysctl.d/90-yggdrasil.conf
echo "   ping_group_range = $(sysctl -n net.ipv4.ping_group_range)"

echo "== 2. Clon del repositorio en $APP_DIR (dueño: deploy)"
if [ ! -d "$APP_DIR/.git" ]; then
  install -d -o deploy -g deploy -m 0750 "$APP_DIR"
  sudo -u deploy git clone --quiet "$REPO" "$APP_DIR"
fi
sudo -u deploy git -C "$APP_DIR" fetch --quiet origin "$BRANCH"
sudo -u deploy git -C "$APP_DIR" checkout --quiet --detach "origin/$BRANCH"
echo "   $(sudo -u deploy git -C "$APP_DIR" log -1 --format='%h %s')"

echo "== 3. deploy/.env (solo si no existe; nunca se sobrescribe)"
ENV_FILE="$APP_DIR/deploy/.env"
LAN_IP=$(ip -4 -o addr show "$LAN_IF" | awk '{print $4}' | cut -d/ -f1)
if [ ! -f "$ENV_FILE" ]; then
  sudo -u deploy cp "$APP_DIR/deploy/.env.example" "$ENV_FILE"
  chmod 0600 "$ENV_FILE"
  sed -i "s|^HOST_LAN_IP=.*|HOST_LAN_IP=$LAN_IP|" "$ENV_FILE"
  sed -i "s|^DOCKER_HOST_GW=.*|DOCKER_HOST_GW=$(ip -4 -o addr show docker0 | awk '{print $4}' | cut -d/ -f1)|" "$ENV_FILE"
  sed -i "s|^GRAFANA_ADMIN_PASSWORD=.*|GRAFANA_ADMIN_PASSWORD=$(openssl rand -base64 24 | tr -d '/+=')|" "$ENV_FILE"
  sed -i "s|^NORNAS_WEBHOOK_TOKEN=.*|NORNAS_WEBHOOK_TOKEN=$(openssl rand -hex 32)|" "$ENV_FILE"
  printf '\n# uid/gid del usuario deploy, dueño del clon (para las tareas sync del CD)\nDEPLOY_UID=%s\nDEPLOY_GID=%s\n' "$(id -u deploy)" "$(id -g deploy)" >> "$ENV_FILE"
  echo "   creado con contraseña de Grafana y token aleatorios (ver: sudo cat $ENV_FILE)"
else
  echo "   ya existe; se conservan los valores actuales"
fi
# Completa claves nuevas de .env.example que falten en .env (versiones posteriores del stack);
# los CAMBIAR se sustituyen por valores aleatorios. Nunca modifica claves existentes.
while IFS= read -r linea; do
  clave=${linea%%=*}; valor=${linea#*=}
  grep -q "^${clave}=" "$ENV_FILE" && continue
  if [ "$valor" = CAMBIAR ]; then
    case "$clave" in *_SECRET|*_TOKEN) valor=$(openssl rand -hex 32) ;; *) valor=$(openssl rand -base64 24 | tr -d '/+=') ;; esac
  fi
  printf '%s=%s\n' "$clave" "$valor" >> "$ENV_FILE"; echo "   añadida $clave"
done < <(grep -E '^[A-Z_]+=' "$APP_DIR/deploy/.env.example")
# El webhook de Alertmanager va ahora por la red interna (ADR-0006)
if grep -q '^NORNAS_URL=http://host.docker.internal' "$ENV_FILE"; then
  sed -i 's|^NORNAS_URL=.*|NORNAS_URL=http://nornas:1880/heimdall/alertas|' "$ENV_FILE"; echo "   NORNAS_URL actualizada a la red interna"
fi
echo "   revisar WAN1_IF/WAN2_IF ($(ip -4 -o addr show | awk '{print $2}' | grep -E '^wan' | tr '\n' ' '))"

echo "== 4. Render inicial y validación"
( cd "$APP_DIR/deploy" && sudo -u deploy ./scripts/render.sh --sin-recarga )

echo "== 5. Inventario del receptor ($APPS_YML)"
if ! grep -q 'repo: higerotech/yggdrasil' "$APPS_YML"; then
  sed "s|http://192.0.2.10:3000|http://$LAN_IP:3000|" "$APP_DIR/deploy/cd/apps.yggdrasil.yml" >> "$APPS_YML"
  curl -fsS -X POST http://127.0.0.1:9000/reload >/dev/null && echo "   añadido y receptor recargado"
else
  echo "   ya declarado"
fi

echo "== 5b. Unidad de arranque (converge el stack tras un reinicio)"
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-arranque.sh" /usr/local/sbin/yggdrasil-arranque.sh
install -m 0644 "$APP_DIR/deploy/cd/yggdrasil-arranque.service" /etc/systemd/system/yggdrasil-arranque.service
systemctl daemon-reload
systemctl enable yggdrasil-arranque.service >/dev/null 2>&1 && echo "   yggdrasil-arranque.service habilitada"

echo "== 5c. Respaldo nocturno al NAS (/mnt/nas/respaldos/yggdrasil, cifrado, 14 días)"
command -v age >/dev/null || apt-get install -y -qq age >/dev/null
[ -s /etc/yggdrasil-respaldo.pub ] || echo "   FALTA /etc/yggdrasil-respaldo.pub con la clave pública de age; sin ella el respaldo falla (deploy/cd/README.md)"
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-respaldar.sh" /usr/local/sbin/yggdrasil-respaldar.sh
install -m 0644 "$APP_DIR/deploy/cd/yggdrasil-respaldo.service" /etc/systemd/system/yggdrasil-respaldo.service
install -m 0644 "$APP_DIR/deploy/cd/yggdrasil-respaldo.timer" /etc/systemd/system/yggdrasil-respaldo.timer
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-respaldo-aviso.sh" /usr/local/sbin/yggdrasil-respaldo-aviso.sh
for u in yggdrasil-respaldo-fallo.service yggdrasil-respaldo-vigia.service yggdrasil-respaldo-vigia.timer; do
  install -m 0644 "$APP_DIR/deploy/cd/$u" "/etc/systemd/system/$u"
done
systemctl daemon-reload
systemctl enable --now yggdrasil-respaldo.timer >/dev/null 2>&1 && echo "   yggdrasil-respaldo.timer habilitado"
systemctl enable --now yggdrasil-respaldo-vigia.timer >/dev/null 2>&1 && echo "   yggdrasil-respaldo-vigia.timer habilitado"
# El tema de ntfy es la credencial y no va al repo: se enlaza al de smartd para no duplicarlo.
if [ ! -e /etc/yggdrasil-aviso.env ]; then
  if [ -f /etc/smartd-aviso.env ]; then
    ln -s /etc/smartd-aviso.env /etc/yggdrasil-aviso.env && echo "   avisos: /etc/yggdrasil-aviso.env -> /etc/smartd-aviso.env"
  else
    echo "   FALTA /etc/yggdrasil-aviso.env (root, 600) con AVISO_URL=<tema de ntfy>; sin él no hay avisos"
  fi
fi

echo "== 5d. Vigía de servicios (aviso por ntfy si un servicio sale de línea)"
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-vigia-servicios.sh" /usr/local/sbin/yggdrasil-vigia-servicios.sh
for u in yggdrasil-vigia-servicios.service yggdrasil-vigia-servicios.timer; do
  install -m 0644 "$APP_DIR/deploy/cd/$u" "/etc/systemd/system/$u"
done
systemctl daemon-reload
systemctl enable --now yggdrasil-vigia-servicios.timer >/dev/null 2>&1 && echo "   yggdrasil-vigia-servicios.timer habilitado"

echo "== 5d2. Certificado del MQTT cifrado (ADR-0016)"
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-mqtt-tls.sh" /usr/local/sbin/yggdrasil-mqtt-tls.sh
if [ -s /etc/yggdrasil-mqtt/servidor/servidor.pem ]; then
  echo "   certificado presente"
else
  /usr/local/sbin/yggdrasil-mqtt-tls.sh crear || echo "   AVISO: sin certificado, Ratatosk no abre el 8883"
fi

echo "== 5e. Thor: métricas del host (SMART, NAS, WAN en la ruta, servicios, respaldo) para Mimir"
command -v smartctl >/dev/null || echo "   FALTA smartmontools: sin él Thor no publica el SMART del disco"
# Discos, puntos y respaldos de este host: los escribe el operador (ver el README), no este script
if [ -r /etc/default/yggdrasil-thor ]; then
  echo "   /etc/default/yggdrasil-thor presente"
else
  echo "   sin /etc/default/yggdrasil-thor: Thor vigila solo /dev/sda, / y el NAS"
fi
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-thor.sh" /usr/local/sbin/yggdrasil-thor.sh
for u in yggdrasil-thor.service yggdrasil-thor.timer; do
  install -m 0644 "$APP_DIR/deploy/cd/$u" "/etc/systemd/system/$u"
done
systemctl daemon-reload
# Primera recolección antes de que el contenedor `thor` monte el directorio
systemctl start yggdrasil-thor.service || echo "   AVISO: la primera recolección de Thor falló"
systemctl enable --now yggdrasil-thor.timer >/dev/null 2>&1 && echo "   yggdrasil-thor.timer habilitado"

echo "== 5f. Saga: el almacén de trazas en el SSD (ADR-0008)"
# Solo dentro del SSD: si /srv/rapido no está montado no se crea nada, y Saga no arranca en vez de escribir en el
# HDD (el compose monta el directorio sin create_host_path). 10001 es el usuario de la imagen de Tempo.
if findmnt -rn /srv/rapido >/dev/null 2>&1; then
  install -d -o 10001 -g 10001 -m 0750 /srv/rapido/saga
  echo "   /srv/rapido/saga listo ($(stat -c '%U:%G %a' /srv/rapido/saga 2>/dev/null))"
else
  echo "   AVISO: /srv/rapido no está montado; Saga no arrancará hasta que lo esté y se repita este paso"
fi

echo "== 5f2. Loki: los logs de Hive en el SSD (ADR-0013)"
# Igual que Saga: solo dentro del SSD. 10001 es también el usuario de la imagen de Loki.
if findmnt -rn /srv/rapido >/dev/null 2>&1; then
  install -d -o 10001 -g 10001 -m 0750 /srv/rapido/loki
  echo "   /srv/rapido/loki listo ($(stat -c '%U:%G %a' /srv/rapido/loki 2>/dev/null))"
else
  echo "   AVISO: /srv/rapido no está montado; Loki no arrancará hasta que lo esté y se repita este paso"
fi

echo "== 5g. Revisiones programadas de decisiones (ADR-0009: tunel PIA, 2026-11-20)"
install -m 0755 "$APP_DIR/deploy/cd/revisar-adr-0009.sh" /usr/local/sbin/revisar-adr-0009.sh
for u in yggdrasil-revision-adr-0009.service yggdrasil-revision-adr-0009.timer; do
  install -m 0644 "$APP_DIR/deploy/cd/$u" "/etc/systemd/system/$u"
done
systemctl daemon-reload
systemctl enable --now yggdrasil-revision-adr-0009.timer >/dev/null 2>&1 && echo "   yggdrasil-revision-adr-0009.timer habilitado"

echo "== 5h. Fáfnir: catálogo del almacenamiento (ADR-0010)"
# La configuración (/etc/fafnir/fafnir.toml) nombra carpetas personales: la escribe el operador a partir de
# deploy/fafnir/fafnir.ejemplo.toml, igual en midgard y en nidavellir. Sin ella, las unidades no hacen nada.
install -d -m 0755 /usr/local/lib/fafnir
install -m 0755 "$APP_DIR/deploy/fafnir/fafnir.py" /usr/local/lib/fafnir/fafnir.py
for u in fafnir-escaneo.service fafnir-escaneo.timer fafnir-catalogo.service fafnir-catalogo.timer; do
  install -m 0644 "$APP_DIR/deploy/fafnir/$u" "/etc/systemd/system/$u"
done
[ -f /etc/default/fafnir ] || echo "FAFNIR_HOST=midgard" > /etc/default/fafnir
systemctl daemon-reload
if [ -r /etc/fafnir/fafnir.toml ]; then
  systemctl enable --now fafnir-escaneo.timer fafnir-catalogo.timer >/dev/null 2>&1 && echo "   fafnir-escaneo.timer y fafnir-catalogo.timer habilitados"
else
  echo "   sin /etc/fafnir/fafnir.toml: Fáfnir instalado pero sin activar (ver deploy/fafnir/README.md)"
fi
echo "== 5i. Baldr: protocolo tras el arranque (ADR-0011)"
# /etc/default/yggdrasil-baldr lleva la IP del NAS y los montajes de este host: la escribe el operador a partir
# de deploy/cd/yggdrasil-baldr.ejemplo. Sin ella, Baldr converge y verifica, pero no espera al NAS ni relanza jobs.
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-baldr.sh" /usr/local/sbin/yggdrasil-baldr.sh
install -m 0644 "$APP_DIR/deploy/cd/yggdrasil-baldr.service" /etc/systemd/system/yggdrasil-baldr.service
systemctl daemon-reload
systemctl enable yggdrasil-baldr.service >/dev/null 2>&1 && echo "   yggdrasil-baldr.service habilitada (corre en el próximo arranque)"
[ -r /etc/default/yggdrasil-baldr ] || echo "   sin /etc/default/yggdrasil-baldr: copiar deploy/cd/yggdrasil-baldr.ejemplo y ajustarlo"
echo "== 5j. Actualización semanal de paquetes, sin reinicio (HIG-267)"
# /etc/default/yggdrasil-actualizar (host esperado y guardián de las WAN) lo escribe el operador a partir de
# deploy/cd/yggdrasil-actualizar.ejemplo. Sin él se actualiza igual, pero sin comprobar el host ni la ruta.
install -m 0755 "$APP_DIR/deploy/cd/yggdrasil-actualizar.sh" /usr/local/sbin/yggdrasil-actualizar.sh
for u in yggdrasil-actualizar.service yggdrasil-actualizar.timer; do
  install -m 0644 "$APP_DIR/deploy/cd/$u" "/etc/systemd/system/$u"
done
systemctl daemon-reload
systemctl enable --now yggdrasil-actualizar.timer >/dev/null 2>&1 && echo "   yggdrasil-actualizar.timer habilitado (domingos 04:15 hora de la casa)"
[ -r /etc/default/yggdrasil-actualizar ] || echo "   sin /etc/default/yggdrasil-actualizar: copiar deploy/cd/yggdrasil-actualizar.ejemplo y ajustarlo"
echo "== 6. nftables (proyecto de routing, /etc/nftables.conf): comprobación"
if nft list chain inet router input 2>/dev/null | grep -q 'dport { 9115, 9469 }'; then
  echo "   regla de sondas presente (ip saddr DKR_NET tcp dport { 9115, 9469 } accept)"
else
  cat <<'N'
   FALTA en chain input de la tabla inet router (junto a la regla de DNS para contenedores):
   ip saddr $DKR_NET tcp dport { 9115, 9469 } accept
   Recargar con: nft -c -f /etc/nftables.conf && nft -f /etc/nftables.conf
N
fi
echo "== Listo. Falta el webhook en GitHub (paso 3 de deploy/cd/README.md) y el primer push a main."

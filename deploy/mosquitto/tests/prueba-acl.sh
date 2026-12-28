#!/usr/bin/env bash
# Permisos de Ratatosk (TS-05, RS01 y RS02 de F-003): arranca el servicio del Compose tal cual, con Mosquitto real y
# contraseñas de prueba. Tres suscriptores escuchan todo, cada usuario publica en todo, y se compara lo que llega.
# Uso: bash deploy/mosquitto/tests/prueba-acl.sh   (necesita Docker; no toca un Yggdrasil en marcha)
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/../.."

export MQTT_NORNAS_PASSWORD=prueba-nornas MQTT_IOT_PASSWORD=prueba-iot MQTT_FRIGATE_PASSWORD=prueba-frigate
export IMAGE_TAG=prueba
dc() { docker compose --env-file .env.example -p prueba-ratatosk -f docker-compose.yml -f mosquitto/tests/compose.prueba.yml "$@" 2>/dev/null; }
trap 'dc down -v >/dev/null || true' EXIT
dc down -v >/dev/null || true

fallos=0
comprobar() {   # nombre, esperado, obtenido
  if [ "$2" = "$3" ]; then echo "ok    $1"; else
    echo "FALLO $1"; echo "  esperado: ${2//$'\n'/ | }"; echo "  obtenido: ${3//$'\n'/ | }"; fallos=$((fallos + 1)); fi
}
en() { docker exec "$id" sh -c "$1"; }
arrancar() {
  dc up -d --force-recreate ratatosk >/dev/null || { echo "el servicio no arranca"; exit 1; }
  id=$(dc ps -q ratatosk)
  esperar "el broker" "mosquitto_pub -u nornas -P prueba-nornas -t midgard/arranque -m 1"
}
esperar() {   # qué, orden que debe acabar bien dentro del contenedor
  local _
  for _ in $(seq 40); do if en "$2" >/dev/null 2>&1; then return; fi; sleep 0.5; done
  echo "no llega: $1"; docker logs "$id" 2>&1 | tail -n 20; exit 1
}
publicar() { en "mosquitto_pub -V mqttv5 -q 1 -u $1 -P prueba-$1 -t '$2' -m '$3' ${4:-}" >/dev/null 2>&1 || true; }
escuchar() {   # usuario: deja lo que recibe en /tmp/<usuario>
  docker exec -d "$id" sh -c "exec mosquitto_sub -i oye-$1 -u $1 -P prueba-$1 -t '#' -F '%t %p' > /tmp/$1"
  for _ in $(seq 40); do docker logs "$id" 2>&1 | grep -q "as oye-$1 " && return; sleep 0.25; done
  echo "no conecta el suscriptor $1"; exit 1
}
recibido() { en "grep -v -e '^midgard/ratatosk/salud' -e '^midgard/arranque' -e '^midgard/fin' /tmp/$1 | sort" || true; }
entra() { if en "mosquitto_pub $1 -t midgard/x -m x" >/dev/null 2>&1; then echo si; else echo no; fi; }
ORDEN=frigate/cam_01/recordings/set

arrancar
comprobar "usuarios creados" $'nornas\niot\nfrigate' "$(en 'cut -d: -f1 /mosquitto/data/passwd')"
comprobar "un cliente anónimo no entra" no "$(entra '')"
comprobar "frigate con otra contraseña no entra" no "$(entra '-u frigate -P otra')"
comprobar "frigate con la suya entra" si "$(entra '-u frigate -P prueba-frigate')"

for u in nornas iot frigate; do escuchar "$u"; done
for u in nornas iot frigate; do
  for t in midgard/x frigate/events otro/x "$ORDEN"; do publicar "$u" "$t" "de-$u"; done
done
publicar frigate frigate/available online -r
publicar nornas midgard/fin 1
esperar "el mensaje final a nornas" "grep -q midgard/fin /tmp/nornas"
esperar "el mensaje final a iot" "grep -q midgard/fin /tmp/iot"
comprobar "nornas lee lo suyo y lo de frigate, y nadie más escribe ahí" \
  "$(printf '%s\n' "frigate/available online" "$ORDEN de-frigate" "frigate/events de-frigate" "midgard/x de-nornas" | LC_ALL=C sort)" \
  "$(recibido nornas | LC_ALL=C sort)"
comprobar "iot solo lee midgard/#" "midgard/x de-nornas" "$(recibido iot)"
comprobar "frigate no recibe nada: ni órdenes ni sus propios eventos" "" "$(recibido frigate)"
# Los retenidos se entregan al suscribirse, por otro camino que los mensajes en vivo.
comprobar "iot no recibe el retenido de frigate" "" \
  "$(en "mosquitto_sub -u iot -P prueba-iot -t 'frigate/#' -W 2 -F '%t %p'" 2>/dev/null || true)"

# Control negativo: con la ACL de septiembre, frigate sí recibe la orden. Si no, el vacío de arriba no probaría nada.
en "sed -i 's|^topic write frigate/#|topic readwrite frigate/#|' /mosquitto/data/acl && kill -HUP 1"
sleep 1
publicar frigate "$ORDEN" OFF
esperar "la orden con la ACL de septiembre (control negativo)" "grep -q '$ORDEN OFF' /tmp/frigate"
echo "ok    control negativo: con readwrite, frigate recibe la orden"

# T-23: el broker se reinicia y todo sigue sin tocar a los clientes.
docker restart "$id" >/dev/null
esperar "el broker tras reiniciar" "mosquitto_pub -u nornas -P prueba-nornas -t midgard/arranque -m 1"
comprobar "tras reiniciar, frigate entra con la misma contraseña" si "$(entra '-u frigate -P prueba-frigate')"
comprobar "tras reiniciar, vuelve la ACL del repositorio" 1 "$(en "grep -c '^topic write frigate/#' /mosquitto/data/acl")"
comprobar "tras reiniciar, nornas conserva el último estado de frigate" "frigate/available online" \
  "$(en "mosquitto_sub -u nornas -P prueba-nornas -t frigate/available -C 1 -W 5 -F '%t %p'" 2>/dev/null || true)"

# Sin la variable en el .env, Ratatosk arranca igual y frigate no existe.
export MQTT_FRIGATE_PASSWORD=
arrancar
comprobar "sin contraseña en el .env no se crea frigate" $'nornas\niot' "$(en 'cut -d: -f1 /mosquitto/data/passwd')"
comprobar "y no entra con la contraseña vacía" no "$(entra "-u frigate -P ''")"

[ "$fallos" -eq 0 ] || { echo "$fallos comprobaciones fallidas"; exit 1; }
echo "Todo correcto."

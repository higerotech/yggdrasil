#!/usr/bin/env bash
# Ratatosk (TS-05; RS01, RS02 y RS03 de F-003): el servicio del Compose tal cual, con Mosquitto real, y
# yggdrasil-mqtt-tls.sh creando y renovando el certificado de verdad. Los clientes van en otro contenedor de la misma red.
# Uso: bash deploy/mosquitto/tests/prueba-ratatosk.sh   (necesita Docker; no toca un Yggdrasil en marcha)
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/../.."

export MQTT_NORNAS_PASSWORD=prueba-nornas MQTT_IOT_PASSWORD=prueba-iot MQTT_FRIGATE_PASSWORD=prueba-frigate
export IMAGE_TAG=prueba
IP=172.30.251.10
CLI=prueba-ratatosk-clientes
ORDEN=frigate/cam_01/recordings/set
CA=/etc/yggdrasil-mqtt/ca/ca.crt
dc() { docker compose --env-file .env.example -p prueba-ratatosk -f docker-compose.yml -f mosquitto/tests/compose.prueba.yml "$@" 2>/dev/null; }
limpiar() { docker rm -f "$CLI" >/dev/null 2>&1 || true; dc down -v >/dev/null || true; }
trap limpiar EXIT
limpiar

fallos=0
comprobar() {   # nombre, esperado, obtenido
  if [ "$2" = "$3" ]; then echo "ok    $1"; else
    echo "FALLO $1"; echo "  esperado: ${2//$'\n'/ | }"; echo "  obtenido: ${3//$'\n'/ | }"; fallos=$((fallos + 1)); fi
}
broker() { docker exec "$id" sh -c "$1"; }
cli() { docker exec "$CLI" bash -c "$1"; }
esperar() {   # qué, orden que debe acabar bien en el contenedor de los clientes
  local _
  for _ in $(seq 60); do if cli "$2" >/dev/null 2>&1; then return; fi; sleep 0.3; done
  echo "no llega: $1"; docker logs "$id" 2>&1 | tail -n 20; exit 1
}
arrancar() {
  dc up -d --force-recreate ratatosk >/dev/null || { echo "el servicio no arranca"; exit 1; }
  id=$(dc ps -q ratatosk)
}
listo() { esperar "el broker" "mosquitto_pub -h $IP -u nornas -P prueba-nornas -t midgard/arranque -m 1"; }
por() { if [ "$1" = frigate ]; then echo "-h $IP -p 8883 --cafile $CA"; else echo "-h $IP"; fi; }
publicar() { cli "mosquitto_pub -V mqttv5 -q 1 $(por "$1") -u $1 -P prueba-$1 -t '$2' -m '$3' ${4:-}" >/dev/null 2>&1 || true; }
escuchar() {
  docker exec -d "$CLI" bash -c "exec mosquitto_sub -i oye-$1 $(por "$1") -u $1 -P prueba-$1 -t '#' -F '%t %p' > /tmp/$1"
  for _ in $(seq 60); do if docker logs "$id" 2>&1 | grep -q "as oye-$1 "; then return; fi; sleep 0.2; done
  echo "no conecta el suscriptor $1"; exit 1
}
recibido() { cli "grep -v -e '^midgard/ratatosk/salud' -e '^midgard/arranque' -e '^midgard/fin' /tmp/$1 | LC_ALL=C sort" || true; }
paho() { cli "python3 /p/mosquitto/tests/fenrir.py $*"; }
tls() { cli "MQTT_TLS_IP=$IP MQTT_TLS_CONTENEDOR=$id ${2:-} /p/cd/yggdrasil-mqtt-tls.sh $1 2>&1"; }
huella() { cli "openssl s_client -connect $IP:8883 </dev/null 2>/dev/null | openssl x509 -noout -fingerprint"; }

echo "== Compose"
comprobar "los dos puertos, solo en la IP de la LAN" $'192.0.2.10 1883\n192.0.2.10 8883' \
  "$(docker compose --env-file .env.example -f docker-compose.yml config ratatosk 2>/dev/null |
     awk '/host_ip:/{h=$2} /published:/{gsub(/"/,"",$2); print h, $2}')"

echo "== Sin certificado"
docker build -q -t yggdrasil-prueba-ratatosk:local - < mosquitto/tests/clientes.Dockerfile >/dev/null
arrancar
aqui=$(pwd -W 2>/dev/null || pwd)
docker run -d --init --name "$CLI" --network prueba_ratatosk_heimdall -v /var/run/docker.sock:/var/run/docker.sock \
  -v prueba-ratatosk-tls-servidor:/etc/yggdrasil-mqtt/servidor -v "$aqui:/p:ro" \
  yggdrasil-prueba-ratatosk:local sleep 600 >/dev/null
listo
comprobar "Nornas entra por el 1883 y el 8883 está cerrado" "conecta no conecta" \
  "$(paho $IP 1883 - nornas prueba-nornas) $(paho $IP 8883 - nornas prueba-nornas)"
comprobar "estado lo dice y falla" "ERROR: no hay certificado: crear" "$(tls estado || true)"

echo "== Con certificado"
tls crear >/dev/null
comprobar "crear no pisa una autoridad que ya existe" 1 "$(tls crear | grep -c 'ya hay una autoridad' || true)"
comprobar "claves solo para root" $'600 root\n600 root\n700 root' \
  "$(cli 'cd /etc/yggdrasil-mqtt && stat -c "%a %U" ca/ca.key servidor/servidor.pem ca')"
arrancar; listo
comprobar "estado: el broker sirve este certificado" 1 "$(tls estado | grep -c 'sirve este certificado' || true)"
comprobar "la clave de la autoridad no llega al contenedor, ni la del broker al volumen que se respalda" "" \
  "$(broker "ls /mosquitto/tls | grep -v '^servidor.pem$'; grep -rl 'PRIVATE KEY' /mosquitto/data" || true)"
comprobar "cada puerto con sus usuarios" $'nornas\niot\nfrigate' \
  "$(broker 'cut -d: -f1 /mosquitto/data/passwd /mosquitto/data/passwd-tls')"
cli "openssl req -x509 -newkey rsa:2048 -noenc -days 9 -subj /CN=otra -keyout /dev/null -out /tmp/otra.crt" 2>/dev/null
comprobar "frigate entra por el 8883" conecta "$(paho $IP 8883 $CA frigate prueba-frigate)"
comprobar "con otra autoridad, no" "no conecta" "$(paho $IP 8883 /tmp/otra.crt frigate prueba-frigate)"
comprobar "con otro nombre, no" "no conecta" "$(paho ratatosk 8883 $CA frigate prueba-frigate)"
comprobar "sin TLS, no" "no conecta" "$(paho $IP 8883 - frigate prueba-frigate)"
comprobar "con otra contraseña, no" rechazado "$(paho $IP 8883 $CA frigate otra)"
comprobar "frigate no entra por el 1883" rechazado "$(paho $IP 1883 - frigate prueba-frigate)"
comprobar "nornas e iot no entran por el 8883" "rechazado rechazado" \
  "$(paho $IP 8883 $CA nornas prueba-nornas) $(paho $IP 8883 $CA iot prueba-iot)"
comprobar "un anónimo no entra por ninguno" "no no" \
  "$(for p in "-h $IP" "-h $IP -p 8883 --cafile $CA"; do
       if cli "mosquitto_pub $p -t midgard/x -m x" >/dev/null 2>&1; then echo si; else echo no; fi; done | xargs)"
# «Verify return code: 0» sale también sin conexión: hay que mirar la versión negociada y, en la 1.1, quién la rechaza.
version() { cli "openssl s_client -connect $IP:8883 $1 -cipher 'ALL:@SECLEVEL=0' </dev/null 2>&1 | grep -o -m 1 -e '^New, TLSv1.[23]' -e 'alert protocol version'" || true; }
comprobar "TLS 1.1 lo rechaza el broker; 1.2 y 1.3, sí" "alert protocol version / New, TLSv1.2 / New, TLSv1.3" \
  "$(version -tls1_1) / $(version -tls1_2) / $(version -tls1_3)"

echo "== Permisos"
for u in nornas iot frigate; do escuchar "$u"; done
for u in nornas iot frigate; do
  for t in midgard/x frigate/events otro/x "$ORDEN"; do publicar "$u" "$t" "de-$u"; done
done
publicar frigate frigate/available online -r
cli "head -c 70000 /dev/zero | tr '\0' x | mosquitto_pub $(por frigate) -u frigate -P prueba-frigate -t frigate/grande -s" >/dev/null 2>&1 || true
publicar nornas midgard/fin 1
esperar "el mensaje final a nornas" "grep -q midgard/fin /tmp/nornas"
esperar "el mensaje final a iot" "grep -q midgard/fin /tmp/iot"
comprobar "nornas lee lo suyo y lo de frigate; nadie más escribe ahí, ni más de 64 KB" \
  "$(printf '%s\n' "frigate/available online" "$ORDEN de-frigate" "frigate/events de-frigate" "midgard/x de-nornas" | LC_ALL=C sort)" \
  "$(recibido nornas)"
comprobar "iot solo lee midgard/#" "midgard/x de-nornas" "$(recibido iot)"
comprobar "frigate no recibe nada: ni órdenes ni sus propios eventos" "" "$(recibido frigate)"
# Los retenidos se entregan al suscribirse, por otro camino que los mensajes en vivo.
comprobar "iot no recibe el retenido de frigate" "" \
  "$(cli "mosquitto_sub -h $IP -u iot -P prueba-iot -t 'frigate/#' -W 2 -F '%t %p'" 2>/dev/null || true)"
# Control negativo: con la ACL de septiembre, frigate sí recibe la orden. Si no, el vacío de arriba no probaría nada.
broker "sed -i 's|^topic write frigate/#|topic readwrite frigate/#|' /mosquitto/data/acl-tls && kill -HUP 1"
sleep 1
publicar frigate "$ORDEN" OFF
esperar "la orden con la ACL de septiembre (control negativo)" "grep -q '$ORDEN OFF' /tmp/frigate"
echo "ok    control negativo: con readwrite, frigate recibe la orden"

echo "== Renovación, con los clientes conectados"
docker exec -d "$CLI" python3 /p/mosquitto/tests/fenrir.py $IP 8883 $CA frigate prueba-frigate 120
esperar "los latidos de frigate" "grep -q '^frigate/latido' /tmp/nornas"
antes=$(huella); cli "cp /etc/yggdrasil-mqtt/servidor/servidor.pem /tmp/viejo.pem"
comprobar "renovar deja el nuevo servido" 1 "$(tls renovar | grep -c 'sirve este certificado' || true)"
if [ -n "$antes" ] && [ "$antes" != "$(huella)" ]; then echo "ok    es otro certificado"; else echo "FALLO es otro certificado"; fallos=$((fallos + 1)); fi
cli ": > /tmp/nornas"
esperar "latidos tras renovar: frigate y nornas se reconectan solos (T-23)" "grep -q '^frigate/latido' /tmp/nornas"
echo "ok    frigate y nornas se reconectan solos (T-23)"
comprobar "vuelve la ACL del repositorio" 1 "$(broker "grep -c '^topic write frigate/#' /mosquitto/data/acl-tls")"
comprobar "se conserva el último estado de frigate" "frigate/available online" \
  "$(cli "mosquitto_sub -h $IP -u nornas -P prueba-nornas -t frigate/available -C 1 -W 5 -F '%t %p'" 2>/dev/null || true)"
bueno=$(huella)
cli "cp /etc/yggdrasil-mqtt/servidor/servidor.pem /tmp/bueno.pem; cat /tmp/viejo.pem > /etc/yggdrasil-mqtt/servidor/servidor.pem"
comprobar "estado avisa si el broker sirve otro" 1 "$(tls estado | grep -c 'sirve OTRO' || true)"
cli "cat /tmp/bueno.pem > /etc/yggdrasil-mqtt/servidor/servidor.pem"
comprobar "no emite un certificado que dure más que la autoridad" 1 \
  "$(tls renovar MQTT_TLS_DIAS=4000 | grep -c 'la autoridad caduca antes' || true)"
# Un docker que la primera vez no reinicia nada: el broker sigue con el certificado de antes.
cli 'mkdir -p /tmp/falso; printf "%s\n" "#!/bin/sh" "if [ ! -e /tmp/falso/ya ]; then touch /tmp/falso/ya; exit 0; fi" "exec /usr/local/bin/docker \"\$@\"" > /tmp/falso/docker; chmod +x /tmp/falso/docker'
comprobar "si el broker no sirve el nuevo, vuelve al anterior y falla" "1 $bueno" \
  "$(tls renovar 'PATH=/tmp/falso:$PATH MQTT_TLS_ESPERA=5' | grep -c 'sigue el certificado anterior' || true) $(huella)"
comprobar "y no deja restos" $'ca\nservidor\nservidor.pem' "$(cli 'cd /etc/yggdrasil-mqtt && ls -A . servidor | grep -v -e : -e "^$" | sort')"

echo "== Sin contraseña de frigate"
export MQTT_FRIGATE_PASSWORD=
arrancar; listo
comprobar "el 8883 queda cerrado y no hay restos de la cuenta" "no conecta " \
  "$(paho $IP 8883 $CA frigate "''") $(broker 'ls /mosquitto/data | grep tls' || true)"

[ "$fallos" -eq 0 ] || { echo "$fallos comprobaciones fallidas"; exit 1; }
echo "Todo correcto."

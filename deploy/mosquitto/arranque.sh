#!/bin/sh
# Arranque de Ratatosk: contraseñas desde el entorno, ficheros de seguridad con dueño mosquitto y, si hay certificado, el
# puerto 8883 con TLS. Sin certificado o sin MQTT_FRIGATE_PASSWORD arranca igual, solo con el 1883: a Nornas no le afecta.
set -eu
umask 077
D=/mosquitto/data
C=/tmp/mosquitto.conf

mosquitto_passwd -c -b "$D/passwd" nornas "$MQTT_NORNAS_PASSWORD"
mosquitto_passwd -b "$D/passwd" iot "$MQTT_IOT_PASSWORD"
cp /mosquitto/config/acl "$D/acl"
cp /mosquitto/config/mosquitto.conf "$C"
rm -rf "$D/passwd-tls" "$D/acl-tls" /tmp/tls

if [ -n "${MQTT_FRIGATE_PASSWORD:-}" ] && [ -s /mosquitto/tls/servidor.pem ]; then
  mosquitto_passwd -c -b "$D/passwd-tls" frigate "$MQTT_FRIGATE_PASSWORD"
  cp /mosquitto/config/acl-tls "$D/acl-tls"
  # En /tmp, que es memoria: la clave no llega al volumen ni, con él, al respaldo del NAS.
  mkdir /tmp/tls
  cp /mosquitto/tls/servidor.pem /tmp/tls/servidor.pem
  cat /mosquitto/config/mosquitto-tls.conf >> "$C"
  chown -R mosquitto:mosquitto "$D/passwd-tls" "$D/acl-tls" /tmp/tls
  echo "ratatosk: 8883 con TLS abierto para frigate"
else
  echo "ratatosk: sin certificado o sin MQTT_FRIGATE_PASSWORD, el 8883 queda cerrado"
fi

chown mosquitto:mosquitto "$D/passwd" "$D/acl" "$C"
exec /docker-entrypoint.sh mosquitto -c "$C"

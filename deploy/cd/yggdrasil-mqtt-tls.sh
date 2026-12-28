#!/usr/bin/env bash
# yggdrasil-mqtt-tls.sh — certificado del MQTT cifrado de Ratatosk, puerto 8883 (ADR-0016, HIG-365).
#
#   crear     la autoridad propia (10 años) y el primer certificado (2 años). No toca el broker.
#   renovar   un certificado nuevo de la misma autoridad. Reinicia Ratatosk y comprueba que lo sirve; si no,
#             vuelve al anterior. Los clientes no cambian nada: confían en la autoridad.
#   estado    caducidades, y qué certificado sirve el broker ahora.
#
# Todo vive en /etc/yggdrasil-mqtt, de root. La clave de la autoridad no sale de ca/: ni al contenedor, que solo monta
# servidor/, ni al respaldo. Si se pierde, se crea otra y se copia su ca.crt a los clientes.
set -euo pipefail
umask 077

DIR=${MQTT_TLS_DIR:-/etc/yggdrasil-mqtt}
ENV_FILE=${MQTT_TLS_ENV:-/srv/apps/yggdrasil/deploy/.env}
CONTENEDOR=${MQTT_TLS_CONTENEDOR:-yggdrasil-mosquitto}
DIAS_CA=3650
DIAS=${MQTT_TLS_DIAS:-730}
CA=$DIR/ca/ca.crt
CLAVE_CA=$DIR/ca/ca.key
PEM=$DIR/servidor/servidor.pem

morir() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || morir "ejecutar como root"

IP=${MQTT_TLS_IP:-$(sed -n 's/^HOST_LAN_IP=//p' "$ENV_FILE" 2>/dev/null | tail -n 1)}
[[ "$IP" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || morir "no encuentro HOST_LAN_IP en $ENV_FILE"

tmp=""
trap '[ -z "$tmp" ] || rm -rf "$tmp"' EXIT

huella() { openssl x509 -noout -fingerprint -sha256 2>/dev/null || true; }
servido() { timeout 8 openssl s_client -connect "$IP:8883" </dev/null 2>/dev/null | huella; }

crear_ca() {
  tmp=$(mktemp -d "$DIR/.nuevo.XXXXXX")
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -sha256 -days "$DIAS_CA" \
    -subj "/CN=Yggdrasil MQTT" -keyout "$tmp/ca.key" -out "$tmp/ca.crt" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null
  mv "$tmp/ca.key" "$CLAVE_CA"
  mv "$tmp/ca.crt" "$CA"
  rm -rf "$tmp"; tmp=""
}

# Deja en servidor.pem un certificado nuevo con su clave. Un solo fichero: se cambia de una vez.
emitir() {
  openssl x509 -in "$CA" -noout -checkend $((DIAS * 86400)) >/dev/null ||
    morir "la autoridad caduca antes que el certificado nuevo: hay que crear otra (ver deploy/cd/README.md)"
  tmp=$(mktemp -d "$DIR/.nuevo.XXXXXX")
  # El CN no puede parecer un nombre de equipo: sin nombres DNS en el certificado, Python lo aceptaría como uno.
  openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -subj "/CN=Ratatosk MQTT" \
    -keyout "$tmp/clave" -out "$tmp/csr" 2>/dev/null
  printf '%s\n' "basicConstraints=critical,CA:FALSE" "keyUsage=critical,digitalSignature" "extendedKeyUsage=serverAuth" \
    "subjectAltName=IP:$IP" "subjectKeyIdentifier=hash" "authorityKeyIdentifier=keyid:always" > "$tmp/ext"
  openssl x509 -req -in "$tmp/csr" -CA "$CA" -CAkey "$CLAVE_CA" -set_serial "0x$(openssl rand -hex 16)" -sha256 \
    -days "$DIAS" -extfile "$tmp/ext" -out "$tmp/crt" 2>/dev/null
  openssl verify -x509_strict -purpose sslserver -verify_ip "$IP" -CAfile "$CA" "$tmp/crt" >/dev/null ||
    morir "el certificado nuevo no se valida con la autoridad"
  cat "$tmp/crt" "$tmp/clave" > "$tmp/pem"
  mv -f "$tmp/pem" "$PEM"
  rm -rf "$tmp"; tmp=""
}

# Reinicia el broker y espera a que sirva el certificado de servidor.pem.
recargar() {
  local quiero
  quiero=$(huella < "$PEM")
  docker restart "$CONTENEDOR" >/dev/null || return 1
  for _ in $(seq "${MQTT_TLS_ESPERA:-30}"); do
    if [ -n "$quiero" ] && [ "$(servido)" = "$quiero" ]; then return 0; fi
    sleep 1
  done
  return 1
}

estado() {
  local s
  echo "autoridad:   $(openssl x509 -in "$CA" -noout -enddate | cut -d= -f2)"
  echo "certificado: $(openssl x509 -in "$PEM" -noout -enddate | cut -d= -f2), para $IP"
  openssl verify -verify_ip "$IP" -CAfile "$CA" "$PEM" >/dev/null 2>&1 || { echo "NO es válido para $IP"; return 1; }
  s=$(servido)
  if [ -z "$s" ]; then echo "broker:      no responde en $IP:8883"; return 1; fi
  if [ "$s" != "$(huella < "$PEM")" ]; then echo "broker:      sirve OTRO certificado; falta reiniciarlo"; return 1; fi
  echo "broker:      sirve este certificado"
}

case "${1:-}" in
  crear)
    if [ -e "$CLAVE_CA" ] || [ -e "$CA" ]; then morir "ya hay una autoridad en $DIR/ca; para un certificado nuevo, renovar"; fi
    mkdir -p "$DIR/ca" "$DIR/servidor"
    chmod 700 "$DIR" "$DIR/ca" "$DIR/servidor"
    crear_ca
    emitir
    echo "creados. Certificado público de la autoridad, para los clientes: $CA"
    ;;
  renovar)
    [ -s "$CLAVE_CA" ] || morir "no hay autoridad: crear"
    if [ -e "$PEM" ]; then cp -p "$PEM" "$PEM.anterior"; fi
    emitir
    if recargar; then
      rm -f "$PEM.anterior"
      estado
    else
      echo "el broker no sirve el certificado nuevo" >&2
      [ -e "$PEM.anterior" ] || morir "y no había otro al que volver: revisar docker logs $CONTENEDOR"
      mv -f "$PEM.anterior" "$PEM"
      if recargar; then morir "renovación cancelada; sigue el certificado anterior"; fi
      morir "tampoco sirve el anterior: revisar docker logs $CONTENEDOR"
    fi
    ;;
  estado) [ -s "$PEM" ] || morir "no hay certificado: crear"; estado ;;
  *) echo "uso: yggdrasil-mqtt-tls.sh crear | renovar | estado" >&2; exit 2 ;;
esac

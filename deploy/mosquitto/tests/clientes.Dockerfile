# Clientes de la prueba de Ratatosk: Mosquitto, paho (la librería MQTT de Frigate), openssl y docker para reiniciar el broker.
FROM docker:29-cli
RUN apk add --no-cache bash coreutils openssl mosquitto-clients py3-pip \
    && pip install --no-cache-dir --break-system-packages paho-mqtt==2.1.0

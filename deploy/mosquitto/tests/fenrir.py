"""Hace de Frigate con su librería, paho. Uso: fenrir.py <ip> <puerto> <ca|-> <usuario> <contraseña> [segundos]

Sin segundos, intenta conectar una vez y dice «conecta», «rechazado» (contraseña) o «no conecta» (TLS o red).
Con segundos, publica un contador en frigate/latido y se reconecta solo, como Frigate.
"""
import ssl
import sys
import threading
import time

import paho.mqtt.client as mqtt

ip, puerto, ca, usuario, clave = sys.argv[1:6]
segundos = int(sys.argv[6]) if len(sys.argv) > 6 else 0
listo, resultado = threading.Event(), []


def al_conectar(_c, _u, _f, motivo, _p):
    resultado.append("rechazado" if motivo.is_failure else "conecta")
    listo.set()


c = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"paho-{usuario}-{puerto}")
c.on_connect = al_conectar
c.username_pw_set(usuario, clave)
if ca != "-":
    c.tls_set(ca_certs=ca)
c.reconnect_delay_set(min_delay=1, max_delay=2)
try:
    c.connect(ip, int(puerto), keepalive=10)
except (ssl.SSLError, OSError):
    print("no conecta")
    sys.exit()
c.loop_start()
if segundos:
    for n in range(segundos * 2):
        c.publish("frigate/latido", n)
        time.sleep(0.5)
else:
    print(resultado[0] if listo.wait(4) else "no conecta")

# Aceptación de la puerta de Vanaheim y del vecino fijo del Pi (HIG-273, T-031)

Pruebas **protegidas**: las escribió un evaluador independiente antes que el código, y quien implementa no las cambia.
Si una parece equivocada, se discute en la issue. Este fichero es el contrato. El diseño está en vanaheim: ADR-0006
(decisión 1 y sus precisiones) y el threat model (THR-013, THR-014 y THR-026).

| Fichero | Qué comprueba | Tarda |
|---|---|---|
| `prueba-compose.sh` (con `comprueba_compose.py`) | El compose real, interpretado: contenedor, puertos, redes, privacidad y lo que no debía cambiar | 2 s |
| `prueba-puerta.sh` (con `escenario.py` y `sonda.py`) | La puerta en marcha, con el nginx, el Mimir y el Loki reales | 1 min |
| `prueba-aguante.sh` (con los mismos) | Nada de lo que la puerta deja pasar tumba a Mimir ni a Loki | 1 min |
| `../../host/tests/prueba-vecino-pi.sh` | `vecino-pi.sh` e `install-host.sh`, con el kernel, el systemd-networkd, el systemd y el dnsmasq de Ubuntu 24.04 | 25 s (más la imagen, la primera vez) |

## Qué debe ejecutar el CI

En `.github/workflows/validar-configs.yml`, sin `sudo` y sin preparar nada antes:

```sh
bash deploy/puerta-vanaheim/tests/prueba-compose.sh
bash deploy/puerta-vanaheim/tests/prueba-puerta.sh
bash deploy/puerta-vanaheim/tests/prueba-aguante.sh
bash deploy/host/tests/prueba-vecino-pi.sh
```

Y en la lista de ShellCheck (`-S warning`): `/mnt/host/vecino-pi.sh`, `/mnt/host/tests/prueba-vecino-pi.sh`,
`/mnt/puerta-vanaheim/tests/comun.sh`, `/mnt/puerta-vanaheim/tests/prueba-compose.sh`,
`/mnt/puerta-vanaheim/tests/prueba-puerta.sh` y `/mnt/puerta-vanaheim/tests/prueba-aguante.sh`.

Corren igual en Git Bash con Docker Desktop. Usan contenedores `prueba-puerta-*` y `prueba-vecino-pi-*`, las redes
`192.0.2.0/24`, `198.51.100.0/24` y `203.0.113.0/24`, y los puertos 9090 y 3101 de `127.0.31.73`. `prueba-puerta.sh` y
`prueba-aguante.sh` comparten nombres y redes: en la misma máquina, una detrás de otra.

## Contrato de la puerta

Lo marcado **(evaluador)** no estaba decidido en el diseño: es la opción prudente que propuso quien escribió las pruebas.
Jeremi las validó todas el 2026-12-26: las nueve primeras en el CP-2.1 de T-031 y, después, las seis que se añadieron
(JSON sin comprimir, que lo permitido no tumbe nada, los cambios en los ficheros, el corte del cable, `dhcp-broadcast` y
el motivo en el journal). Una regla nueva lleva **(evaluador, pendiente de validar)** hasta que la confirme.

### Servicio

- `puerta-vanaheim` en `deploy/docker-compose.yml`; contenedor `yggdrasil-puerta-vanaheim`; imagen de nginx fijada con
  `@sha256:`.
- `read_only`, `cap_drop: ALL` sin `cap_add`, `mem_limit: 64m`, `no-new-privileges`. Ningún proceso corre como root.
  Jeremi la subió de 32 a 64 MB el 2026-12-26: las respuestas a medio leer cuentan ahí, y con 32 alguna vez se reiniciaba.
- Vuelve sola tras un reinicio (`restart`) y su log rota, como los demás servicios.
- Solo monta ficheros de `deploy/puerta-vanaheim/`, y en solo lectura. Ningún secreto del `.env` llega al contenedor.
- Publica 9090 y 3101 solo en `${HOST_LAN_IP}`. No escucha en ningún otro puerto alcanzable.
- `VANAHEIM_EMISOR` se lee del `.env` al interpretar el compose, sin pasos previos (`render.sh` no hace falta). Vacía o
  sin definir, el compose es válido, la puerta arranca y no entra nadie. `deploy/.env.example` la documenta en una
  línea, vacía o con una IP de `192.0.2.0/24`.
- No lleva `depends_on` de `mimir` ni de `loki` **(evaluador)**: si el SSD no está montado, Loki no
  arranca, y con la dependencia compose tampoco arrancaría la puerta.

### Redes

- Está en `yggdrasil_loki_entrada` y en una red propia, creada en este compose, en la que solo están ella y `mimir`.
  El nombre de esa red es libre: las pruebas la buscan por sus miembros.
- Mimir conserva `heimdall`. Loki, la `loki-puerta` y sus puertos no cambian.

### 9090, hacia Mimir

- Solo `GET` de `/api/v1/query` y `/api/v1/query_range`, con una consulta sencilla. Todo lo demás, 403. `HEAD` también es
  403.
- La ruta tiene que venir escrita exactamente así. `//api/v1/query`, `/api/v1/quer%79`, `/api/v1/query/` y parecidas dan
  403, aunque al normalizarlas fueran la misma.
- Las peticiones malformadas pueden dar cualquier 4xx (o 501 o 505) o cerrar la conexión. nginx contesta por su cuenta a
  `TRACE`, `CONNECT`, dos `Host` o un byte nulo.
- Si una petición permitida esconde otra (contrabando), la escondida no llega. Lo confirman los contadores de Mimir y de
  Loki: tras los ataques solo pueden haber subido `query`, `query_range` y `push`.
- 5 por segundo con ráfagas de 10; lo que pase, 429. Se admite retrasar la ráfaga o servirla de golpe. Los rechazos de
  otros equipos no gastan la cuenta del Pi **(evaluador)**: si la gastaran, cualquiera de la LAN
  podría dejar a Vör sin gráficas. Mientras inunda, ese otro equipo puede ver 403 o 429.
- Si Mimir no contesta, 504 a los 10 s (se admite 502 o 503, entre 8,5 y 13 s).
- Las respuestas grandes llegan enteras aunque el Pi lea despacio (la prueba usa una de más de 1 MB).

#### Qué consultas pasan

Lo decidió Jeremi el 2026-12-26: solo las sencillas. Sustituye a «cualquier consulta». Con PromQL entero, una línea basta
para dejar a Mimir sin memoria, y Mimir es quien avisa a la casa.

- Una métrica con sus etiquetas exactas (`=`) y, como mucho, una función de tiempo: `rate`, `increase`, `avg_over_time`,
  `max_over_time` o `min_over_time`, con ventana de hasta 1 hora, en minutos o en segundos sueltos: `[60m]` y
  `[3600s]` pasan, `[61m]` y `[3601s]` no. Por ejemplo, `up`, `up{}`, `up{a="b",c="d"}` o
  `max_over_time(up{a="b"}[1h])`. El nombre puede llevar `:`.
- Los valores de etiqueta admiten letras, cifras, `_ . : / ~ - +`, coma y espacio. Hay espacios donde PromQL los admite
  entre las etiquetas y dentro del paréntesis.
- Los signos valen tal cual o codificados con `%`, y el espacio como `%20` o `+`. Un `+` de verdad en un valor es `%2B`.
- Parámetros: un solo `query` y, además, solo `start`, `end`, `step`, `time` y `timeout`, en cualquier orden.
- La consulta llega intacta: por la puerta sale lo mismo que preguntando a Mimir.
- Todo lo demás da 403 y no llega a Mimir: operadores, `=~`, `!=`, `!~`, subconsultas, `offset`, `@`, otras funciones o
  anidadas, agregaciones, literales, selectores sin nombre de métrica, ventanas de más de 1 h o sin función, comillas
  simples, escapes, letras codificadas, `query` repetido o en mayúsculas y parámetros desconocidos.
- Lo que mira la puerta es lo mismo que recibe Mimir. Un `#` sin codificar, esté donde esté, da 403: hay programas que
  cortan ahí la dirección, y para PromQL es un comentario que acaba en el siguiente salto de línea.

### 3101, hacia Loki

- Solo `POST /loki/api/v1/push`, escrita exactamente así. Todo lo demás, 403. Loki también se lee con `POST`, así que no
  basta con mirar el método.
- Cuerpo de 1 MB como máximo, con `Content-Length` o en trozos. 990 000 bytes entran y 1 100 000 no, valga el MB
  1 000 000 o 1 048 576. El rechazo puede ser 413 o 403 **(evaluador)**.
- Sin límite de ritmo: 60 envíos normales a la vez dan 60 veces 204.
- Solo JSON sin comprimir **(evaluador)**: `Content-Type: application/json`, solo o con
  parámetros (`charset`). Con `Content-Encoding`, con otro tipo o sin él, 403. El tope de 1 MB mide lo que llega, no en
  qué se convierte dentro de Loki.

### Lo permitido no tumba nada

**(evaluador)** Ni Mimir ni Loki se paran, se reinician o se quedan sin memoria por lo que la puerta deja pasar, y las
alertas de la casa no se retrasan. El Pi puede acabar en malas manos. Hay una excepción: el envío masivo de registros
normales, que se cierra en HIG-328.

- Mimir aguanta las consultas permitidas más caras, sin parar y desde 24 conexiones, con la mitad de las respuestas a
  medio leer: 40 o 400 series de una métrica con un dato cada 5 s, hasta 11 000 pasos y ventanas de 1 h.
- Mientras, la casa no se queda sin turno: una consulta directa a Mimir de 173 000 muestras, lo que gastan sus reglas de
  30 días, contesta siempre y en 5 s como máximo, y no se salta ninguna vuelta de las alertas.
- Loki aguanta 14 envíos de 1 MB a la vez, sin parar, con el JSON que más memoria le cuesta (`{"streams":[{},{},…]}` y otros).
  Los que no quepan pueden recibir 429 o 5xx.
- También si el Pi envía cada uno y cuelga sin esperar la respuesta.
- La propia puerta tampoco se reinicia **(evaluador, pendiente de validar)**. Con 64 MB, lo más que llegó a usar con todo
  eso a la vez fueron 48.
- Se mide con el margen de memoria de midgard, donde Mimir ya usa unos 330 MB y Loki unos 190. En la prueba arrancan con
  menos de 50, así que su `mem_limit` se recorta en la diferencia, sin swap, y `GOMEMLIMIT` en la misma proporción.

### Cambios en los ficheros

**(evaluador)** En un despliegue, compose recrea la puerta antes de que lleguen los ficheros
nuevos.

- Si cambian los ficheros de `deploy/puerta-vanaheim/` con la puerta en marcha, los aplica ella sola en 30 s como mucho.
- Si los nuevos no son válidos (los de nginx o el programa de arranque), sigue con los anteriores sin reiniciarse ni
  dejar de atender, y su registro lo dice. Cuando se corrigen, los aplica en el mismo plazo.
- La prueba cambia los 403 por 418 en los `*.conf` de una copia: alguno tiene que estar escrito así.

### Origen

- Solo la IP exacta de `VANAHEIM_EMISOR`; el resto, 403 en los dos puertos. Cuenta la IP de la conexión: ninguna
  cabecera la cambia, ni a favor ni en contra, y tampoco el protocolo PROXY.

### Reinicios

- Arranca sin Mimir ni Loki. Mientras no están, contesta 502, 503 o 504 en 12 s como máximo.
- Los encuentra cuando llegan y cuando se recrean con otra IP, en 30 s como máximo **(evaluador)**
  y sin reiniciarse.

## Contrato de `vecino-pi.sh`

- `deploy/host/vecino-pi.sh`, para root y sin argumentos: toma la reserva `dhcp-host=<mac>,nodepi,<ip>` de los `.conf` de
  `DNSMASQ_DIR` (`/etc/dnsmasq.d` por defecto), fija el vecino permanente en `lan` y guarda
  `10-netplan-lan.network.d/vecino-pi.conf` en `NETWORK_DIR` (`/etc/systemd/network` por defecto).
- Fija el vecino aunque el kernel ya tenga otro para esa IP. No llama a `networkctl`, a `netplan` ni a systemd-networkd,
  y no toca la interfaz, sus direcciones ni sus rutas.
- Tras un arranque, systemd-networkd pone el vecino desde el drop-in sin ejecutar nada más, y `lan` conserva lo que le da
  netplan. El drop-in tiene que poder leerlo el usuario `systemd-network`, también si se instaló con `umask 077`.
- Solo cuentan los `.conf` y las líneas sin comentar cuyo nombre es exactamente `nodepi`. La misma reserva repetida, o con
  otras mayúsculas en la MAC, es una sola.
- Sin reserva, con más de una distinta o con la MAC o la IP no válidas: no cambia nada, ni lo nuevo ni lo que ya estuviera
  puesto, escribe por qué y sale con un código distinto de 0 **(evaluador)**.
  - No valen como MAC las de grupo (primer octeto impar) ni la de todo ceros **(evaluador)**.
  - Una reserva válida junto a otra no válida cuenta como contradicción **(evaluador)**.
- Si la reserva cambia y se repite la instalación, queda solo lo nuevo: la IP vieja no conserva su vecino fijo
  **(evaluador)**. Si lo conservara, el equipo que heredase esa IP no hablaría con midgard hasta el
  siguiente arranque.
- `--quitar` borra el vecino y el drop-in, y nada de otros. Funciona aunque la reserva ya no exista, y repetirlo sale con 0
  **(evaluador)**. No recarga la red.
- `install-host.sh` lo instala en `/usr/local/sbin/vecino-pi.sh` (ejecutable) y lo ejecuta. Si falla, escribe una línea con
  las palabras «aviso» y «vecino», hace todo lo demás y acaba con 0. Con `--dry-run` no instala ni aplica nada.

### Un corte del cable

networkd no lee el drop-in hasta que arranca, y la instalación no recarga la red. Hasta entonces, si `lan` pierde el
enlace, networkd borra el vecino que no conoce o repone la MAC que leyó la última vez, y el impostor vuelve a recibir el
tráfico del Pi. Lo cubren `vecino-pi.service` y `vecino-pi.timer`, en `deploy/host/` **(evaluador)**:

- El timer dispara la unidad cada minuto como mucho, también la primera vez, con 15 s de margen como máximo
  (`AccuracySec`; el de systemd es de 1 min). Se repite con `OnUnitActiveSec` u `OnUnitInactiveSec` y arranca solo con
  midgard. La unidad ejecuta `/usr/local/sbin/vecino-pi.sh --repone`, y su sandbox tiene que dejarle hacerlo.
- `--repone` deja en `lan` el vecino guardado en el drop-in, falte o tenga otra MAC. No mira la reserva: un cambio en
  dnsmasq no entra hasta que se repite la instalación. No recarga la red, no toca la interfaz ni los vecinos de otros.
- Con todo bien, sale con 0 sin escribir nada ni cambiar la tabla de vecinos. Sin nada instalado, sale con 0 y no pone
  nada, aunque haya una reserva. Con el drop-in vacío, no toca el vecino que haya.
- `install-host.sh` copia las dos unidades a `/etc/systemd/system`, hace que systemd las relea y activa y arranca el timer
  solo si `vecino-pi.sh` fue bien. Si falla con todo ya instalado, el vecino y el timer siguen como estaban. Con
  `--dry-run` no copia ni activa nada.
- `--quitar` para y desactiva el timer antes de quitar el vecino. Un `--repone` posterior no lo devuelve. También acaba
  bien si las unidades no están instaladas.

### dnsmasq

dnsmasq, al contestar a una petición DHCP, escribe él mismo la entrada ARP y el vecino deja de ser fijo. Basta con que
otro equipo pida la IP en nombre del Pi. Con `dhcp-broadcast` contesta por difusión y no la toca. La prueba lo comprueba
con el dnsmasq de Ubuntu 24.04, con la opción y sin ella **(evaluador)**:

- Si ningún `.conf` de `DNSMASQ_DIR` lleva `dhcp-broadcast`, `vecino-pi.sh` fija el vecino igual, avisa y sale con 0. El
  aviso lleva las palabras «aviso» y «dhcp-broadcast», y se ve también al ejecutar `install-host.sh`.
- Comentada, en un fichero que no es `.conf` o solo para algunos equipos (`dhcp-broadcast=tag:…`) no cuenta. Con espacios
  o con un comentario detrás, sí.
- `--repone` no avisa nunca de esto.

### Si la unidad falla

Un fallo de `vecino-pi.service` deja el motivo en el journal, escrito por el propio script **(evaluador)**. Por
ejemplo, sin la interfaz `lan` el mensaje la nombra.

## Privacidad

Ni direcciones privadas ni MAC reales en `deploy/puerta-vanaheim/`, en `vecino-pi.sh`, en su prueba ni en el servicio, y
tampoco como valor por defecto de una variable. Se usan las de RFC 5737 y las MAC `00:00:5E:00:53:xx`. El CHANGELOG y la
documentación los mira quien revisa el PR: ahí ya había direcciones de antes y una prueba no distingue de quién son.

## Qué cambia del compose real

`escenario.py` parte de `docker compose config`, no de una copia. Solo cambia:

- los nombres de contenedores, redes y volúmenes, y las direcciones, que son fijas;
- el almacén de Loki, en memoria (en `prueba-aguante.sh`, en un volumen: ahí la memoria se mide);
- en `prueba-aguante.sh`, la memoria de Mimir y de Loki, recortada como se explica arriba;
- antes de arrancar Mimir se le ponen cuatro horas de datos inventados (`prueba:casa` y `prueba_muchas`), con `promtool`;
- los destinos de la casa en una copia de `prometheus.yml`, para no llamar a sus equipos desde una prueba;
- los demás servicios, que no se levantan: en `heimdall` hay un señuelo que hace de Grafana y de Alertmanager.

Los clientes entran por la red de la puerta, con IP fija. Por el puerto publicado solo se comprueba que contesta la puerta
(403), porque Docker Desktop cambia ahí la IP de origen.

## Sin fijar

- Que por el puerto publicado de midgard llegue la IP real del Pi. Depende del Docker de midgard: se comprueba al
  desplegar, con una consulta desde el Pi y otra desde otro equipo de la LAN.
- Cuánto tiempo deja de atender la puerta mientras aplica unos ficheros nuevos.
- Que un cambio a medias (un fichero cortado que aun así es válido) no se aplique.
- Comentarios en la consulta, nombres de métrica entre comillas, `NaN` e `Inf` (parecen nombres de métrica), y ventanas de
  hasta 1 h escritas de otra forma (`1m30s`, `500ms`).
- Que cientos de MB de registros normales seguidos tumben Loki. Jeremi decidió el 2026-12-26 que se cierra en HIG-328.
- Llenar el disco de Loki, o su límite de series, con envíos normales.
- Un valor de `VANAHEIM_EMISOR` que no sea una IPv4 (un nombre, un rango, `all`).
- El plazo de conexión y el total: se prueba un Mimir que acepta y no contesta, no uno que responda a gotas.
- El plazo hacia Loki.
- Qué puertos del propio midgard alcanza la puerta saliendo por su red (por ejemplo, el 3000 de Grafana en la IP de la
  LAN, abierto a toda la casa).
- El registro de los rechazos, un healthcheck y las alertas de la puerta.
- `vecino-pi.sh` a mano si `lan` no existe o está caída, si no se ejecuta como root, o si la reserva lleva más campos
  (`,infinite`), otro orden o un comentario detrás.
- Lo que networkd recuerda y ya no vale, si hay un corte del cable antes de que vuelva a arrancar. Comprobado con el de
  Ubuntu 24.04: tras un cambio de IP del Pi, repone la IP vieja y `--repone` no la quita; tras `--quitar`, repone el
  vecino quitado. En los dos casos dura, como mucho, hasta que se reinicia midgard. Jeremi lo
  aceptó el 2026-12-26.
- IPv6: midgard conoce al Pi por IPv4.

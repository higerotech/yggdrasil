# Changelog

Todos los cambios notables de este proyecto se documentan en este archivo.

El formato está basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/),
y este proyecto se adhiere a [Versionado Semántico](https://semver.org/lang/es/).

## [Unreleased]

> Gate 4 (Deployment) abierto el 2026-10-19 sobre el sistema que opera en midgard desde la 0.4.0.

## [0.5.50] - 2027-01-01

**Mimir vigila Fenrir, el grabador de las cámaras, y avisa al móvil si deja de grabar.** No deja pasos a mano.

### Añadido

- **Mimir vigila Fenrir, el grabador de las cámaras, desde nidavellir (HIG-355, ADR-0016).** Job `fenrir`, 9 alertas y el panel
  «Fenrir · cámaras» en Odín. Avisan si Fenrir se cae, si una cámara deja de verse o de grabar, si se llena el almacén de vídeo y
  si pasa de sus límites de CPU o memoria. La especificación vive en `higerotech/fenrir`. Su recolector ya está instalado en
  nidavellir, así que no deja pasos a mano.

## [0.5.49] - 2027-01-01

**El Pi tiene su tarjeta en Hlidskjalf.** Tras el despliegue hay que recargar la página en la tablet.

### Añadido

- **Tarjeta VANAHEIM en Hlidskjalf (HIG-288).** El Pi tiene su tarjeta en la fila 03: tiempo encendido, temperatura de la CPU con
  sus 24 h, servicios, disco, RAM y uso de CPU. Antes solo salía en una línea al pie de NIDAVELLIR. Las cuatro tarjetas de la
  fila miden ahora lo mismo, con barras y gráficos más estrechos. Solo cambia la página: la app de la tablet sigue igual.

## [0.5.48] - 2026-12-29

**El resumen de Hlidskjalf lleva los datos que enseñará Vör, y el SLO de NetUno vuelve a 360 Mbps.** No deja pasos a mano: el
respaldo que guarda `/etc/dnsmasq.d` ya se instaló en midgard.

### Añadido

- **El resumen de Hlidskjalf lleva los datos que enseña Vör, la terminal de Vanaheim (HIG-295).** El túnel PIA y, por host, CPU,
  RAM, última actualización y respaldos. Salen de Mimir en la misma consulta. La tablet no los usa y no cambia.

### Cambiado

- **El SLO de NetUno vuelve a 360/360 Mbps**, el 90 % de lo contratado. Estaba en 306/306 porque su adaptador iba en un USB
  2.0 que no pasaba de 340. Desde el 2026-12-28 las dos WAN van en una NIC PCIe Intel I340-T2 (ADR-0012), y Sleipnir mide 421
  de bajada y 897 de subida. `WanThroughputBajo` avisará por debajo de 360. No hay que instalar nada a mano.
- **El respaldo nocturno guarda también `/etc/dnsmasq.d`** (HIG-341): el rango DHCP y las reservas de IP de la casa, que solo
  estaban en el disco de midgard. **Hay que instalarlo a mano**: el `yggdrasil-respaldar.sh` nuevo.

## [0.5.47] - 2026-12-28

**Mimir avisa si se para el servicio de Vanaheim en el Pi, y el respaldo nocturno sale cifrado de midgard.** No deja pasos a
mano: el respaldo cifrado ya se instaló en midgard el 2026-12-28.

### Añadido

- **Mimir lee a `vanaheimd` y avisa si cae (HIG-285).** Job `vanaheim`: el puerto 9472 del Pi cada 15 s, con un tope de 500
  series por lectura. `VanaheimServicioCaido` (aviso) salta a los 5 min y dice qué servicio es; si no responde el Pi entero,
  solo avisa `ThorSinMetricas`. Los demás servicios de Vanaheim se añaden cuando existan. No hay que instalar nada a mano.

### Seguridad

- **El respaldo nocturno sale cifrado de midgard (HIG-366).** Lleva el `.env`, y el NAS sirve la carpeta a toda la LAN por NFS sin
  autenticar. Se cifra con `age`; midgard solo tiene la clave pública. **Hay que instalarlo a mano**: `age`,
  `/etc/yggdrasil-respaldo.pub` y el script nuevo, en ese orden. `cifrar-antiguos` convierte las copias en claro que ya hay.

## [0.5.46] - 2026-12-27

**Mimir pasa a medir la CPU, la memoria y el swap de los hosts**, para saber si Fenrir cabe en nidavellir. Después hay que
instalar a mano el Thor nuevo en midgard, nidavellir y Vanaheim.

### Añadido

- **Thor publica CPU, memoria y swap del host (HIG-345).** Hacían falta para medir si Fenrir cabe en nidavellir. Se
  reutiliza Thor en lugar de desplegar `node_exporter`: ya corre en los tres hosts y no añade un contenedor que monte
  la raíz. Siete alertas nuevas, solo para nidavellir, con los límites del PRD de Fenrir. **Hay que instalar a mano el
  Thor nuevo** en cada host; hasta entonces las de CPU, memoria y swap no tienen datos.

## [0.5.45] - 2026-12-27

**Ratatosk queda listo para recibir a Fenrir desde nidavellir, cifrado y sin que pueda recibir órdenes por el bus.** Ratatosk
se recrea una vez. Después hay que instalar a mano el Thor nuevo en midgard, con `THOR_CERTIFICADOS`, para vigilar el
certificado.

### Añadido

- **Diseño de la vuelta de Fenrir, desde nidavellir (PRD F-003 y ADR-0016, HIG-338).** Solo documentación. El usuario MQTT
  `frigate` volverá con permiso solo de escritura: con la ACL de septiembre, su credencial bastaba para parar la
  grabación. Las métricas llegarán en un fichero servido por Thor, como las de Bragi. Sus eventos irán
  cifrados con TLS por un puerto nuevo de Ratatosk, el 8883, con una autoridad propia. Nueva amenaza T16.

- **Mantenimiento de nidavellir con apagado seguro (`yggdrasil-mantenimiento.sh`, HIG-364).** Cuatro fases que lanza el
  operador: `inventario`, `apagar`, `verificar` y `actualizar`. Cierra los contenedores en orden, las bases de datos al
  final, sin que pierdan su arranque automático, y comprueba después que todo volvió. Si una base de datos no cierra a
  tiempo, cancela el apagado. Se instala a mano; los pasos están en `deploy/cd/README.md`.

- **Ratatosk vuelve a tener el usuario `frigate`, solo para publicar (HIG-344).** Escribe en `frigate/#` y no lee nada, así
  que su credencial no sirve para dar órdenes al NVR. Solo Nornas lee esos eventos. La contraseña de septiembre no se
  reutiliza: en midgard se cambió el 2026-12-27.

- **Los eventos de Fenrir van cifrados (HIG-365).** Ratatosk abre el 8883 con TLS en la IP LAN, y `frigate` solo entra por
  ahí; `nornas` e `iot` siguen en el 1883. `yggdrasil-mqtt-tls.sh` crea la autoridad propia y crea y renueva el certificado.
  Thor publica cuándo caduca el que sirve el broker, y `CertificadoPorCaducar` avisa 30 días antes. El certificado de
  midgard se creó el 2026-12-27; los pasos están en `deploy/cd/README.md`. Sin certificado, Ratatosk funciona como hasta
  ahora y el 8883 queda cerrado.

### Corregido

- **Los cambios en el Compose se aplican en su propia versión (HIG-330).** Lo hace ahora el receptor, en el mismo
  despliegue. El segundo lanzamiento del workflow `build` se retira: desde noviembre no provocaba otro despliegue en
  midgard, y las versiones 0.5.27, 0.5.28 y 0.5.44 quedaron a medias. El workflow pierde el permiso `actions: write`.

## [0.5.44] - 2026-12-27

**El Pi de Vanaheim puede consultar Mimir y enviar registros a Loki, y nada más.** Necesita `VANAHEIM_EMISOR` en el `.env`
de midgard antes de desplegar. Mimir se recrea una vez. El vecino fijo del Pi se instala a mano después.

### Añadido

- **La puerta de Vanaheim: el Pi consulta Mimir y envía registros a Loki, y nada más (HIG-273).** Un nginx publica en la
  LAN de midgard el 9090 (solo `GET` de `query` y `query_range`, con consultas sencillas, 5 por segundo con ráfagas de 10 y
  10 s de plazo) y el 3101 (solo `POST` de `push`, en JSON sin comprimir y 1 MB como máximo). Entra una sola IP,
  `VANAHEIM_EMISOR` del `.env`; sin ella, nadie. Mimir gana una red propia con la puerta, así que se recrea una vez. Los
  pasos están en `deploy/cd/README.md`.
- **midgard ata la IP del Pi a su MAC (`vecino-pi`, HIG-273),** para que otro equipo de la LAN no reciba su tráfico
  contestando por ARP. Toma los datos de la reserva de dnsmasq y no recarga la red; un temporizador lo repone si se
  pierde. No protege de quien clone también la MAC. Es código de host: se instala a mano con `install-host.sh`, y pide
  `dhcp-broadcast` en dnsmasq.

### Cambiado

- **Mimir limita lo que gasta cada consulta (HIG-273):** 500 000 muestras, casi el triple de la más cara de hoy, y 30 s. Su
  límite de memoria pasa de 512 a 768 MB. Una consulta a mano que pase del tope da un error claro en Odín.

## [0.5.43] - 2026-12-27

**Los túneles de Cloudflare avisan si pierden el relevo o se cortan a menudo.** El despliegue continuo lleva las alertas a
midgard; las métricas las da Thor, que se instala a mano en nidavellir. Hasta entonces, las alertas no hacen nada.

### Añadido

- **Aviso de los cortes de los túneles de Cloudflare (HIG-326).** Con dos réplicas por servicio, una puede estar sin
  conexiones sin que se note desde fuera. Thor publica, de los túneles de `THOR_TUNELES`, las conexiones que tienen y
  las que perdieron en la última hora, y avisan tres alertas: `TunelSinConexiones` (5 min a cero), `TunelInestable`
  (16 cortes en una hora) y `TunelSinLectura`. Con el umbral de 16, `hive-tunel` habría avisado en 12 horas de las
  cuatro semanas anteriores. Thor es código de host: en nidavellir se instala a mano, con `THOR_TUNELES` en
  `/etc/default/yggdrasil-thor`. Sin la clave no cambia nada.

## [0.5.42] - 2026-12-26

**El SLO de Hive deja de contar los fallos de la conexión de la casa.** Son reglas de Mimir y un tablero: los lleva el
despliegue continuo y no hay nada que instalar a mano.

### Cambiado

- **`ZitadelExternoCaido` manda mirar los dos túneles de Zitadel (HIG-327).** Hive le añade una segunda réplica,
  `hive-idp-tunel-replica`, que sale por la ruta de `PIA_DIRECTO_WAN` de la 0.5.41. La condición de la alerta no cambia.
  La lista de Thor de nidavellir en la documentación incluye las dos réplicas, la de Hive y la de Zitadel.
- **El SLO de Hive deja de contar los fallos de la conexión de la casa (HIG-325).** No cuenta la sonda que no llega a
  conectar con Cloudflare mientras falla otra sonda TLS de la casa a un destino ajeno. Repetido sobre el historial, el
  2026-12-02 pasa de 717 fallos de `hive-api` a 6, y el 2026-12-25, con Hive caído de verdad, sigue en 208. Los 30 días
  ya grabados no se recalculan: el 2-dic, casi todo lo contado de más, sale de la ventana el 2027-01-01.

### Añadido

- **`HiveSLOSondaCiega`:** avisa si más de la mitad de las sondas de una hora no salen de la casa, porque en ese rato una
  caída de Hive no se vería. El tablero «Hive · SLO» enseña esas sondas.

## [0.5.41] - 2026-12-26

**midgard queda listo para una segunda réplica del túnel de Hive, y el balanceador deja de sacar a wan2 por pérdidas que
la casa no nota.** Las dos cosas son código de host: el despliegue continuo no las instala, hay que hacerlo a mano.

### Añadido

- **`PIA_DIRECTO_WAN`: destinos que salen sin túnel y por una WAN fija (HIG-326, ADR-0009 1.3.0).** Es para la segunda
  réplica del túnel de Hive: la región 1 de Cloudflare por wan1 y la 2 por wan2, solo TCP 7844. Los túneles de hoy, que
  usan QUIC, siguen en PIA. Sin la clave en `/etc/yggdrasil-pia.conf` no cambia nada. Es código de host: se instala a
  mano en midgard con un reinicio de `pia-tunel`, que corta la VPN unos segundos.

### Cambiado

- **El balanceador saca a wan2 con 5 ping perdidos de 48, no con 3 (HIG-323).** Del 24 al 26 de diciembre wan2 salió de
  la ruta 151 veces (308 min) por 3-4 perdidos con TCP sano; la pérdida estaba en la red de NetUno, no en el módem, y la
  casa no la notaba. Con las sondas ICMP de Heimdall de esos días, la ventana de wan2 no pasó de 4 perdidos: con 5 no
  habría salido ninguna vez. wan1 se queda en 3, su calibración de octubre. `PERDIDA_SALIDA` pasa a
  `PERDIDA_SALIDA_WAN1` y `PERDIDA_SALIDA_WAN2`, y `prueba-perdida.sh` pasa de 42 a 50 comprobaciones. Es código de host:
  se instala a mano en midgard con un reinicio de `wan-balancer`.

## [0.5.40] - 2026-12-25

**Vanaheim, una Raspberry Pi 3B (hostname `nodepi`), entra en la vigilancia.** Mimir lee su Thor con `host: vanaheim`, que mide la temperatura, la subtensión y
si la frecuencia va limitada; avisan `HostSubtension` y `CpuCaliente`. El Pi está preparado e instalado desde el
2026-12-25 18:40 UTC: sin escritorio, solo por cable con reserva DHCP en la .171, y con la actualización semanal
de los domingos a las 03:50.

### Añadido

- **nodepi, una Raspberry Pi 3B, entra como host vigilado** (HIG-269). Es la base de Urd y de un servicio propio
  que vendrá después.
  - **Thor en una Pi:**
    - lee la temperatura de `cpu_thermal`;
    - publica la subtensión: `yggdrasil_subtension_activa`, con la alarma de `rpi_volt`, y
      `yggdrasil_subtension_eventos_15m`, con las caídas del kernel;
    - publica si la frecuencia va limitada: `yggdrasil_cpu_limitada`, con `vcgencmd get_throttled`.

    `THOR_DISCOS=""` ahora significa «sin discos»; la SD no tiene SMART, y antes volvía a `/dev/sda`.
  - **Alertas nuevas:**
    - `HostSubtension`: caídas de tensión durante 10 min;
    - `CpuCaliente`: más de 80 °C durante 15 min. En 30 días midgard llegó como mucho a 76 °C y nidavellir a
      61 °C.
  - **Mimir** recoge su Thor en el job `thor` con `host: vanaheim`: la etiqueta lleva el nombre del mundo, como
    `host: nidavellir`, y no el hostname.
  - **La actualización semanal** tiene su propio ajuste de hora en el Pi: domingos a las 03:50, entre nidavellir y
    midgard.
    Su autoremove reconoce también los núcleos de Raspberry Pi OS (`linux-image-6.6.20+rpt-rpi-v8`); antes los
    tomaba por ajenos y se saltaba cada semana.
  - **Al incorporarla**, la Pi registró 18 caídas de tensión en 33 min y llegó a 81,7 °C. Hacen falta una fuente
    de 5,1 V y 2,5 A y un disipador.

## [0.5.39] - 2026-12-25

**Actualizar nftables ya no vacía el firewall de midgard.** Hasta ahora, una actualización del paquete por el apt
automático diario, un `apt upgrade` manual o un `systemctl restart nftables` borraba las reglas de Docker y de PIA.
Desde esta versión, nftables solo recarga las tablas del router. Está instalado y probado en midgard desde el
2026-12-25 17:53 UTC, con un `try-restart` real que dejó las 8 tablas idénticas.

### Corregido

- **Una actualización de nftables ya no vacía el firewall de midgard** (`deploy/host/nftables-sin-flush.conf`,
  HIG-268).
  - **El riesgo:** el `nftables.service` de Ubuntu se para con `nft flush ruleset`, y el postinst del paquete hace
    `try-restart`. Cualquier actualización de nftables borraba las tablas de Docker (NAT y forward de los
    contenedores) y la de PIA hasta reiniciarlos. Pasaba con el apt automático diario, que en midgard no solo
    instala parches de seguridad, con un `apt upgrade` manual o con un `systemctl restart nftables`. Solo la
    actualización semanal (HIG-267) estaba protegida.
  - **El arreglo:** un drop-in que deja `ExecStop=` vacío; lo instala `install-host.sh`. `/etc/nftables.conf` ya
    borra y recrea solo sus tablas, así que reiniciar el servicio pasa a ser una recarga que no toca lo de los
    demás, y `systemctl stop nftables` deja de abrir el firewall.
  - **La prueba:** `prueba-nftables-sin-flush.sh` usa systemd y nft reales en el CI, en un espacio de red propio.
    Demuestra que sin el drop-in `try-restart` se lleva una tabla ajena, y que con él la respetan `try-restart`,
    `reload` y `stop`, y la del router no se duplica.
  - **El respaldo nocturno** guarda también `/etc/systemd/system/nftables.service.d` en `host.tar`.
  - **Instalado en midgard el 2026-12-25.** Un `systemctl try-restart nftables` real a las 17:53 UTC dejó las 8
    tablas con las mismas cadenas y reglas; los contenedores siguieron con salida y PIA con sus 6 equipos.

## [0.5.38] - 2026-12-25

**Los hosts se actualizan solos cada semana.** midgard y nidavellir instalan sus paquetes los domingos de
madrugada, sin reiniciar: si hace falta un reinicio, llega un aviso. Ya está instalado en los dos desde el
2026-12-25, y esta versión lleva a Mimir sus alertas, `ActualizacionFallida` y `ActualizacionAtrasada`.

### Añadido

- **Actualización semanal de paquetes en midgard y nidavellir, sin reinicio** (`deploy/cd/yggdrasil-actualizar.sh`,
  HIG-267).
  - **Cuándo:** los domingos de madrugada, hora de la casa. nidavellir a las 03:30 y midgard a las 04:15, porque
    nidavellir necesita internet, y por tanto a midgard, para actualizarse.
  - **Qué hace:** `dist-upgrade` no interactivo. Antes comprueba el host, el respaldo, un despliegue a medias, la
    ruta en midgard y el apt automático. Si la simulación quitaría algún paquete, no instala nada.
  - **nftables:** un `policy-rc.d` temporal impide que el postinst de nftables haga `try-restart`, que en midgard
    vaciaría el ruleset con las reglas de Docker y de `yggdrasil_pia` (lección de la actualización manual del
    2026-12-24). Al terminar se comparan las tablas. needrestart solo lista.
  - **Limpieza:** `autoremove` solo si se lleva núcleos viejos, más imágenes de Docker sin uso y caché de
    compilación de más de 7 días.
  - **No reinicia nunca:** si queda `/run/reboot-required` o servicios con librerías viejas, avisa por ntfy y el
    reinicio lo decide el operador. Si falla, el aviso lleva el motivo.
  - **Vigilancia:** Thor publica `yggdrasil_actualizacion_*`, y avisan `ActualizacionFallida` y
    `ActualizacionAtrasada` (más de 15 días sin una buena).
  - **Pruebas:** `prueba-actualizar.sh` simula apt, docker, nft, systemctl, needrestart y curl. El modo `--seco` se
    ensayó contra apt real en los dos hosts el 2026-12-25.
  - **Instalado el 2026-12-25 en los dos hosts**, con el Thor nuevo. La primera pasada es el domingo 2026-12-27:
    07:30 UTC en nidavellir y 08:15 UTC en midgard.

## [0.5.37] - 2026-12-24

**Una clave nueva en Hive avisa.** Cuando un cliente de Hive añade una clave de firma, salta `HiveClaveAnadida`
(critical), la alerta que faltó en el simulacro de clave robada (HIG-259 de Hive). El contador de nidavellir ya
cuenta el evento desde el 2026-12-24 17:06 UTC: esta versión trae la alerta y el tablero.

### Añadido

- **`HiveClaveAnadida`: avisa cuando un cliente de Hive añade una clave de firma** (`hive-alertas.yml`, HIG-259 de
  Hive).
  - **Qué pasó:** en el simulacro de clave robada del 2026-12-09, el atacante añadió una clave suya con la robada
    y nada avisó. Las alertas llegaron después de contener, por sus reintentos con claves ya quitadas.
  - **La alerta:** el contador de seguridad de Hive cuenta un evento nuevo, `clave_anadida`, y la alerta salta con
    el primero, como `HiveTokenFrenado`. Hoy no hay clientes externos, así que cualquier alta es rara; con clientes,
    el umbral se decide con datos. Es `critical` porque una clave que nadie reconoce es una clave robada en uso.
  - **Su prueba de promtool:** avisa a la primera, no avisa con el contador quieto aunque no esté a cero, y se
    resuelve sola a los 10 min.
  - **El tablero «Hive · seguridad»** suma `clave_anadida` al panel de acceso.
  - El contador nuevo de Hive está instalado en nidavellir desde el 2026-12-24 17:06 UTC y la serie
    `clave_anadida` ya existe, a 0.

## [0.5.36] - 2026-12-24

**Thor vigila los discos NVMe.** Publica la temperatura, el desgaste, la reserva y los errores de medio del NVMe
de nidavellir; avisa si suben sus errores de medio o si llega al 80 % de vida útil, y la tablet enseña su
temperatura (HIG-266). Thor ya está instalado en los dos hosts: esta versión trae las alertas y el tablero.

### Añadido

- **Thor publica la temperatura y el desgaste de los discos NVMe** (`deploy/cd/yggdrasil-thor.sh`, HIG-266).
  - **Qué pasó:** el NVMe de nidavellir, donde viven las películas sin otra copia, solo publicaba su salud. Thor
    leía la tabla de atributos ATA, que un NVMe no tiene, y el tablero lo pintaba como «SSD nvme0n1 —».
  - **Métricas nuevas** (`{disco}`), sacadas del registro de salud NVMe de `smartctl -A`:
    `yggdrasil_nvme_temperatura_celsius`, `_desgaste_porcentaje` (Percentage Used), `_reserva_porcentaje`
    (Available Spare), `_errores_medio` (Media and Data Integrity Errors) y `_horas`.
  - **Alertas** (`thor-alertas.yml`):
    - `NvmeErroresDeMedio`: suben los errores de medio respecto al mínimo de 24 h, como `DiscoEmpeora`;
    - `NvmeDesgastado`: el desgaste llega al 80 %.
  - **Hlidskjalf:** la tarjeta de un disco sin atributos ATA toma la temperatura y las horas del NVMe, y la
    historia de temperatura de los discos incluye los NVMe (consulta probada contra Mimir).
  - **Pruebas:** 13 aserciones nuevas en `prueba-thor.sh` con la salida real de `smartctl` del NVMe (también con
    dos NVMe, cada familia seguida), un grupo en `thor-alertas.test.yml` y una prueba del resumen en
    `hlidskjalf.test.mjs`.
  - **Despliegue:** Thor es código de host y se instala a mano en nidavellir (y en midgard, aunque allí no hay
    NVMe). Las alertas y el tablero llegan con la próxima versión.

## [0.5.35] - 2026-12-24

**Los medios de nidavellir viven en el NVMe y el WD se retira.** Fáfnir y el ejemplo de Thor conocen el NVMe
nuevo de 1 TB, y el tablero de Hlidskjalf llama «Medios» a `/srv/medios/nvme` y espera `sda` y `nvme0n1` en
nidavellir (HIG-261). Las configuraciones reales de los hosts ya se cambiaron a mano: esta versión solo trae el
tablero.

### Cambiado

- **Fáfnir conoce el NVMe de nidavellir y marca el WD como disco en riesgo** (`deploy/fafnir/fafnir.ejemplo.toml`,
  HIG-261).
  - **Qué pasó:** el 2026-12-22, el WD10EZEX pasó de 0 a 245 sectores pendientes. El 2026-12-23, las películas y
    `personal` se copiaron a un NVMe nuevo de 1 TB en `/srv/medios/nvme` (56 458 ficheros, 0 errores), y Bragi lee
    de él desde ese día.
  - **El ejemplo:**
    - añade el medio `nvme` y la ubicación `nvme-medios`, con `punto_de_montaje`, porque el fstab lo monta con
      `nofail`;
    - pone `riesgo = true` en el WD, para que lo que solo esté en él salga «en riesgo»;
    - añade `punto_de_montaje` a `wd-medios`, como ya tenía la configuración real;
    - añade reglas `nvme-medios:` a `personal`, `peliculas` y `series`.
  - **Pruebas:** `test_la_configuracion_de_ejemplo_es_valida` comprueba las colecciones del NVMe y el riesgo de los
    dos medios.
  - **Despliegue:** la configuración real (`/etc/fafnir/fafnir.toml`, igual en midgard y nidavellir) no está en el
    repositorio y se cambia a mano en los dos hosts.
- **El WD de nidavellir se retira; los medios viven en el NVMe** (HIG-261).
  - **Decisión:** las películas se quedan con una sola copia sana, la del NVMe (`copias_minimas = 1`). `personal`
    mantiene dos, en el NAS y en el NVMe. El WD se borra y se guarda como repuesto.
  - **Fáfnir** (`fafnir.ejemplo.toml`, README y prueba): quita el medio `wd`, la ubicación `wd-medios` y sus reglas.
    Los ejemplos de `mover` apuntan al NVMe.
  - **Hlidskjalf** (`tablero.js` y flujo regenerado): `/srv/medios/nvme` se llama «Medios». Las tarjetas sin datos
    de nidavellir esperan `sda` y `nvme0n1` (antes `sdb` y `sdc`) y el volumen del NVMe.
  - **Thor** (`deploy/cd/README.md`): el ejemplo de nidavellir vigila el NVMe en `THOR_DISCOS` y `THOR_PUNTOS`.
  - **Despliegue:** `/etc/fafnir/fafnir.toml`, `/etc/default/yggdrasil-thor`, `/etc/default/yggdrasil-baldr` y el
    fstab de nidavellir se cambian a mano. El tablero llega con la próxima versión.

## [0.5.34] - 2026-12-14

**El guardián de las WAN rescata los adaptadores USB colgados.** Si el adaptador de una WAN se queda sordo (enlace
arriba, cero paquetes recibidos y `Tx timeout` en el kernel), el guardián reautoriza su puerto USB sin recargar el
driver y avisa por ntfy (HIG-262). Es código del router: se instala a mano con `install-host.sh`.

### Añadido

- **El guardián rescata los adaptadores USB colgados de las WAN** (`deploy/host/wan-watchdog.sh`, HIG-262).
  - **Qué pasó:** el 2026-12-14, el adaptador r8152 de wan2 en la tarjeta VL805 se quedó sordo. Tenía enlace,
    pero recibía cero paquetes, y wan2 estuvo 47 min fuera hasta que se reautorizó el puerto USB a mano.
  - **Cuándo actúa:** cada minuto, si una WAN de `WANS_USB` está caída, tiene enlace, no recibe nada aunque se le
    hable a su gateway y el kernel registró `Tx timeout` de esa interfaz en la última hora. Tiene que seguir así
    dos minutos.
  - **Qué hace:** desautoriza y reautoriza su puerto USB sin recargar el driver, comprueba que vuelve a recibir y
    avisa por ntfy.
  - **Límites:** como mucho dos reconexiones por adaptador y hora, con un cupo propio. Nunca toca un puerto que
    compartan las dos WAN.
  - **Pruebas:** `tests/prueba-rescate-usb.sh`. `prueba-sandbox-guardian.sh` comprueba además que el sandbox de
    la unidad deja `/sys` escribible.
  - **Instalación:** el código de host se instala a mano con `sudo bash deploy/host/install-host.sh`.

## [0.5.33] - 2026-12-08

**Hlidskjalf V2, el Observability Wallboard de YGGDRASIL.** La tablet de la pared pasa a la retícula nueva: estado
global, incidentes correlacionados con su tendencia, historia de 60 min, 24 h y 30 días, infraestructura de los dos
hosts y protección de datos. Nornas sirve el resumen v2 y el endpoint nuevo `/hlidskjalf/historia` (ADR-0015), y las
reglas de alerta llevan la anotación `titulo`. Thor y el script de respaldo cambian en el host y se instalan a mano
(`deploy/cd/README.md`). La app de la tablet 0.2.1 ya está instalada.

### Añadido

- **PRD de Hlidskjalf V2, el Observability Wallboard de YGGDRASIL** (`docs/01-requirements/hlidskjalf-v2.md`,
  F-002, aprobado por Jeremi el 2026-12-06: cierra el Gate 0 de la V2; HIG-223).
  - **Identidad:** YGGDRASIL es el proyecto y HLIDSKJALF la interfaz; MIDGARD y NIDAVELLIR son nodos. No se renombra
    ningún identificador interno.
  - **Taxonomía del estado global** decidida por Jeremi (HIG-221): incidentes por entidad, avisos que no degradan y
    hallazgos operacionales (alertas silenciadas y contadores estables de Thor).
  - **Historia por bloque** de 60 min, 24 h y 30 d, según las series comprobadas en Mimir. Inter variable embebida
    (HIG-222).
  - Requisitos, escenarios de abuso, trazas a ASVS y criterios de aceptación medibles (prueba a 3 m, layout estable,
    presupuestos de rendimiento y de carga en Mimir).
- **Glosario 0.2.0:** contexto acotado «Observabilidad de la pared», con incidente, aviso, hallazgo operacional,
  estado global y frescura.
- **ADR-0015 (propuesta): historia en Hlidskjalf V2** (HIG-224). Endpoint aparte, `/hlidskjalf/historia`, con
  consultas de rango fijas en el servidor y caché por niveles: 60 min cada minuto, 24 h cada 5 min y 30 d cada hora.
  - Coste medido contra el Mimir real: las 13 consultas leen 2,4 M de muestras, y las de 30 d se llevan el 94 %. Con
    los niveles quedan unos 4,2 M por hora, frente a 144 M si se recalculara todo cada minuto.
  - Respuesta compacta de unos 34 KB, con presupuesto de 50 KB y 20 consultas por minuto. Los eventos de `ALERTS` se
    calculan en el servidor.
  - Sin reglas de grabación nuevas mientras ninguna consulta pase de 1 s.
- **Sistema visual de Hlidskjalf V2** (`docs/02-design/hlidskjalf-v2-sistema-visual.md`, HIG-226).
  - **Escala:** se maqueta en px de la maqueta con `html { zoom: calc(100vw / 1920px) }`. Comprobado en la tablet:
    1 px de maqueta es 1 px físico, y no hace falta cambiar el APK.
  - **Tokens:** superficies, texto, estados reservados, tiras, tintes, forma y tipografía, sacados de la maqueta.
  - **Retícula** medida en la maqueta: calles de 24 px y alturas fijas por bloque.
  - **Validación de color:** las tiras de la maqueta suspendían (rojo y verde con ΔE 3,5 en protanopia, y sin datos
    casi igual que sano). Se ajustan el verde de los segmentos y el hueco sin datos, y todo el texto aprueba el WCAG AA.
- **PRD de Hlidskjalf V2 0.2.0.** La tablet tiene 207 ppp reales (unas 11″). A 3 m, el estado y la gravedad se leen
  por color; a 1 m, el detalle. Ningún texto baja de 12 px (decisión de Jeremi).
- **Identidad YGGDRASIL: isotipo y marca** (`docs/00-project/identidad/`, HIG-227, pendiente de la aprobación de
  Jeremi).
  - **Isotipo:** árbol de líneas dentro de un anillo, con la geometría de la maqueta sin cambios. Es monocromo, con
    `currentColor`, y no usa colores de estado.
  - **Cortes:** el completo desde 40 px y uno pequeño para 16–32 px. Además, la marca horizontal y el favicon.
  - **Iconos de la app**, vectoriales: adaptativo para Android 8+ y uno para Android 7.1. El manifiesto no cambia,
    y el icono nuevo llega con el APK 0.2.0 (HIG-231).
  - La maqueta y la fuente de la marca entran en el repo sin tocar
    (`docs/02-design/hlidskjalf-v2-maqueta.svg`), y el sistema visual 0.1.1 la enlaza.
- **ADR-0007 2.0.0 (propuesta): Hlidskjalf pasa a ser el Observability Wallboard de YGGDRASIL** (HIG-225).
  - **Identidad en tres niveles:** YGGDRASIL es el proyecto, HLIDSKJALF la interfaz, y MIDGARD y NIDAVELLIR son nodos.
  - **Modo wallboard** a 1920 × 1200 nativos, con escala por `zoom`. Solo la T11620-6.
  - **Odín en kiosco se descarta otra vez,** lo que cierra la condición de revisión de la 1.2.0.
  - **`naming.md` 0.6.0:** tabla de lo que cambia con la identidad (cabecera, título, metadatos, etiqueta e icono de
    la app) y de lo que no cambia nunca: métricas y labels, alertas, contenedores, endpoints, paquete Android,
    variables, tópicos MQTT y hostnames. El glosario 0.2.1 la enlaza.
  - **PRD 0.2.1:** las maquetas están en el repo y RNF02 recoge la escala por `zoom`.
- **Contratos JSON de Hlidskjalf V2** (`docs/02-design/hlidskjalf-v2-contratos.md`, HIG-228).
  - **Resumen v2:** superconjunto del v1, con `estado_global`, `contadores`, `incidentes`, `avisos`, `hallazgos` y
    `frescura`. La página V1 sigue funcionando con él.
  - **Historia v1:** tres niveles (60 min, 24 h y 30 d), huecos a `null`, eventos de `ALERTS` y `parcial`.
  - **Correlación por entidad**, deducida de las etiquetas reales de las alertas: WAN, colección, servicio o host.
    Los hallazgos de SMART salen de `DiscoEmpeora` sin consultas nuevas, y con Gjallarhorn caído el estado global
    es SIN DATOS.
  - **Esquemas** en `deploy/nornas/contratos/`, **fixtures** de la maqueta y de sus variantes, un validador sin
    dependencias y cinco pruebas nuevas. La historia completa ocupa 30,7 KB, con un presupuesto de 50 KB.
  - **Threat model 0.3.0:** T6 amplía su alcance a 30 d de historia y entran T13 (historia en bucle para cargar
    Mimir) y T14 (datos viejos o parciales vistos como sanos). Puntuaciones pendientes de confirmar.
- **La identidad YGGDRASIL queda aprobada** (HIG-227).
- **Los recordatorios de pago son avisos en Hlidskjalf V2** (decisión de Jeremi). Toda alerta con
  `tipo="recordatorio"` es un aviso con `motivo: "recordatorio"`, aunque sea `warning`: no abre incidentes ni
  degrada la cabecera. Contratos 0.2.0, PRD 0.2.2 y glosario 0.2.2.
- **ADR-0007 2.0.0 aceptada y DREAD de T6, T13 y T14 aceptado** por Jeremi (threat model 0.3.1). El checklist del
  Gate 1 abre la sección de Hlidskjalf V2: solo falta aceptar la ADR-0015.
- **Gate 1 de Hlidskjalf V2 cerrado** (aprobado por Jeremi el 2026-12-06). La ADR-0015 queda aceptada, y el sistema
  visual y los contratos pasan a `approved`.
- **Retícula de Hlidskjalf V2 con la cabecera de transición** (HIG-232). La página pasa a la retícula de 1920 × 1200 px
  de maqueta, con `zoom` en la raíz: cabecera, fila de KPI, 01 / CONECTIVIDAD, 02 / CENTRO DE INCIDENTES, 03 /
  INFRAESTRUCTURA Y PROTECCIÓN DE DATOS y 04 / ECOSISTEMA DE SERVICIOS.
  - **Transición:** pinta el resumen v1, así que se puede desplegar antes del hito 4. La cabecera da los cuatro
    estados de la V2 con los datos de la V1, y pasa a SIN DATOS si Gjallarhorn no responde o si la tablet lleva 60 s
    sin un resumen nuevo.
  - **Layout estable:** cada bloque tiene posición y tamaño fijos. Sin datos, esqueleto atenuado con «—», nunca en
    verde. Los huecos de historia se ven vacíos.
  - **Escalera de compresión** de la V1 dentro de cada bloque, con el pie que nombra lo tapado.
  - **Pruebas:** la retícula del CSS frente a la del sistema visual, la cabecera, los KPI y los esqueletos. 56 de 56 en
    la imagen de Node-RED.
  - **Vista previa:** el medidor compara cada bloque con la retícula. `probar` carga una URL nueva en cada escenario:
    con la misma, la tablet no recargaba y el informe atribuía la captura anterior al escenario nuevo.
  - Seis escenarios probados en la tablet T11620-6, sin saltos ni recortes.
- **Inter embebida en Hlidskjalf** (HIG-230). La página ya no depende de las fuentes de la tablet.
  - **Fuente:** subconjunto latino de Inter 4.1 variable, con `tnum`, el eje wght de 400 a 700 y el eje opsz entero.
    Pesa 40 852 bytes en woff2 y va en base64 dentro del `@font-face` de `tablero.css`.
  - **Reproducible:** `hlidskjalf/fuente/subconjunto-inter.sh` lo saca en un contenedor con fontTools 4.69.1 fijado, a
    partir del zip oficial comprobado por SHA-256. El mismo zip da el mismo woff2, byte a byte. La licencia OFL 1.1 va
    al lado: `deploy/nornas/hlidskjalf/LICENCIA-INTER.txt`.
  - **Una sola compilación:** `deploy/nornas/hlidskjalf/compilar.py` arma la página y la CSP para el flujo y para la
    vista previa.
  - **CSP:** añade `font-src data:`, sin `unsafe-inline` y sin orígenes externos. Una prueba comprueba la CSP y que el
    base64 del flujo es exactamente el fichero.
  - **Tamaño:** el flujo pasa de 93 586 a 148 637 bytes (+55 KB, +59 %) y la página servida pesa 120 KB. Solo entran
    el latín y los pesos de 400 a 700.
  - **Primera carga en la tablet T11620-6** (WebView 140, por Wi-Fi): en frío, DOM listo a 168 ms y primer pintado a
    208 ms; las recargas, DOM entre 66 y 101 ms y primer pintado entre 108 y 144 ms. Con `font-display: block` no se
    ve el salto de la fuente del sistema a Inter.
  - **Ajustes por el ancho de Inter**, que es algo más ancha que Roboto:
    - la columna de nombres de los hosts pasa de 96 a 112 px, para que quepa «SSD nvme0n1»;
    - la fila «En orden» parte en líneas entre elementos en vez de cortarse con «…». Si así no cabe, la escalera sube
      la densidad.
  - **Vista previa:** el medidor informa del estado de Inter y de los tiempos de carga. Si Inter no carga, lo cuenta
    como fallo.
  - **CI:** shellcheck y `py_compile` de los scripts nuevos. La comprobación de que el flujo está al día ya existía y
    ahora cubre la fuente.
  - Cinco escenarios en la tablet, con Inter cargada, la retícula exacta y nada recortado. 57 de 57 pruebas en la
    imagen de Node-RED.
- **Cabecera global de Hlidskjalf** (HIG-229).
  - **Estado y contadores:** con el resumen v2, la cabecera pinta `estado_global`, que decide el servidor. La línea
    cuenta los incidentes siempre, y los avisos y hallazgos solo si los hay: «2 incidentes · 1 hallazgo operacional».
    Si el servidor da SIN DATOS, la línea es su `motivo`. Un estado desconocido no se pinta: vuelve a la cabecera de
    transición. Con el v1, que es lo que manda Nornas hasta el hito 4, todo sigue como en HIG-232.
  - **Frescura del resumen, con color y palabra:**
    - fresca hasta 30 s: «Actualizado hace 14 s»;
    - retrasada hasta 60 s, en ámbar;
    - vieja a partir del minuto, el mismo umbral de SIN DATOS de la V1;
    - sin conexión en rojo desde el primer fallo, aunque la cabecera espere al minuto para pasar a SIN DATOS.
  - **Zonas de ancho fijo:** frescura y fecha en 220 px y reloj en 132 px, con `tabular-nums`, igual que los
    contadores. Un contador que pasa de 9 a 10 no mueve nada.
  - **Corregido:** con Inter, la línea justa de la pastilla recortaba la tilde de «OPERACIÓN CRÍTICA». Pasa de 24 a
    28 px, y una prueba lo vigila.
  - **Vista previa:** escenario `sin-conexion.json`, en el que el servidor corta sin responder. El medidor también mira
    si la frescura y la fecha caben.
  - **En la tablet T11620-6:** los cuatro estados (normal, degradado y crítico con los fixtures v2, y sin conexión),
    más sin Gjallarhorn, wan2-caída, estrés y extremo. En todos, la retícula queda exacta y no hay nada recortado.
    60 de 60 pruebas.
- **Título, metadatos y APK 0.2.0 de Hlidskjalf** (HIG-231). Cierra la identidad del hito 3.
  - **Página:**
    - el título pasa a «YGGDRASIL | HLIDSKJALF», igual que `application-name`;
    - `theme-color` es `#141C26`;
    - el favicon es el de `docs/00-project/identidad/` en línea, como `data:`, que la CSP ya admitía.
  - **App Android:** la etiqueta pasa a «HLIDSKJALF» y la versión a 0.2.0 (`versionCode` 2), con los iconos
    adaptativos de HIG-227. Siguen igual el paquete, la actividad, la URL, el token en el fragmento, `instalar.sh` y
    `Tablero.java`.
  - **CI:** comprueba con `aapt2 dump badging` que el APK lleva la etiqueta, el icono adaptativo y la versión de
    `construir.sh`. Una prueba nueva comprueba el título, los metadatos y el favicon del flujo. 61 de 61 pruebas.
  - **En la tablet T11620-6:**
    - se instaló con `instalar.sh`, que conserva la URL con el token y no fuerza ninguna parada;
    - la ficha de Ajustes enseña el icono del isotipo y «HLIDSKJALF»;
    - el tablero volvió solo, sin `process is bad`.
- **Resumen v2 de Hlidskjalf: correlación de incidentes** (HIG-235, hito 4). `GET /hlidskjalf/resumen` pasa a la
  versión 2. Conserva todo el v1, así que la página de hoy sigue igual, y añade estado global, contadores, incidentes,
  avisos, hallazgos y frescura, según `docs/02-design/hlidskjalf-v2-contratos.md` (0.3.0).
  - **Incidentes:** las alertas activas de una misma entidad (WAN, host, servicio o colección de FAFNIR) forman un
    incidente. Su severidad es la mayor, y las `info` de esa entidad van como impacto («no apta para llamadas»).
    Orden: crítico primero y, a igual severidad, el más antiguo.
  - **Avisos:** las `info` sin incidente y los recordatorios de pago. Nunca degradan la cabecera.
  - **Hallazgos:** las alertas silenciadas, con el comentario y el fin del silencio pero sin quién lo puso, y los
    contadores SMART distintos de cero sin `DiscoEmpeora` (estables en 24 h).
  - **Nornas lee también las silenciadas, las inhibidas y `/api/v2/silences`.** Si los silencios no se pueden leer,
    las alertas silenciadas cuentan como activas: mejor enseñar de más que esconder.
  - **Contrato 0.3.0:** regla nueva `disco` → host, antes de `nombre`. `DiscoEmpeora` lleva el `nombre` del atributo
    SMART y, con la regla anterior, habría salido como un servicio «Current_Pending_Sector».
  - **Con los datos reales de midgard del 2026-12-06:**
    - el resultado cumple el esquema y pesa 10 KB;
    - sale DEGRADADA, con dos incidentes: «personal» sin copias y WAN 02 degradada, con su impacto;
    - hay tres hallazgos: dos silencios de Hive y el SMART de sda;
    - las alertas activas coinciden con las de Gjallarhorn.
  - **Efecto en la tablet al desplegar:** la cabecera de HIG-229 pasa a contar incidentes, avisos y hallazgos.
  - **Pruebas:** siete nuevas. Reproducen los tres fixtures del contrato y cubren un host sin Thor, `DiscoEmpeora`
    activa y silenciada, lo inhibido, los silencios que no se leen y el recorte de textos. 68 de 68.
- **Historia de Hlidskjalf: `GET /hlidskjalf/historia`** (HIG-233, hito 4, ADR-0015). Nodo nuevo
  `deploy/nornas/src/hlidskjalf-historia.js`, detrás de la misma autorización de la tablet. Devuelve la historia v1
  del contrato en tres niveles: 60 min (latencia y pérdida por WAN), 24 h (uptime y throughput por WAN, temperaturas,
  espacio y servicios) y 30 d (Internet del hogar, uptime por WAN, FAFNIR en riesgo y servicios por host).
  - **Consultas fijas en el servidor:** 12 `query_range` con paso fijo por nivel. No lee parámetros del cliente.
  - **Caché por nivel** (60 s, 5 min y 1 h) con una sola petición en vuelo y 4 consultas a la vez como mucho. Un nivel
    parcial se reintenta al minuto; si Mimir no responde, sale la última caché buena con su `generado_en`.
  - **Huecos como `null`, nunca como 0.** Los días de 30 d son días locales de midgard y el último es el de hoy.
  - **Contrato 0.3.1:** el throughput de 24 h cuenta solo las medias horas con medición. Sleipnir publica el último
    resultado en cada scrape, y con `max_over_time` las 48 medias horas salían llenas.
  - **Contra el Mimir real del 2026-12-07:** las 12 consultas leen 2,48 M de muestras y evalúan en 245 ms en total.
    La más cara son los servicios de 30 d, con 148 ms. La respuesta cumple el esquema y pesa 20 KB, con 4 + 5
    mediciones de throughput, las mismas que Sleipnir en 24 h.
  - **Los eventos de 24 h llegan con HIG-236:** hasta entonces van a `null` y la historia sale `parcial`.
  - **Pruebas:** siete nuevas:
    - la maqueta reproducida desde un Mimir simulado;
    - la alineación a días locales;
    - la caché por nivel;
    - la petición única en vuelo;
    - los fallos parciales y totales;
    - los huecos;
    - el cableado del flujo.

    75 de 75.
- **Historia de Hlidskjalf: eventos de 24 h y tendencia de los incidentes** (HIG-236, hito 4). Los `eventos` de la
  historia dejan de ir a `null`, así que la historia ya no sale `parcial` cuando todo responde.
  - **Eventos:** `ALERTS{alertstate="firing"}` de las últimas 24 h, con paso de 60 s, convertido en rachas con
    `inicio`, `fin`, severidad y la entidad del resumen v2. Una alerta que entra, sale y vuelve son dos rachas. La que
    ya venía de antes de la ventana toma su inicio de `ALERTS_FOR_STATE`, y la que sigue activa lleva `fin: null`.
  - **Tendencia:** tres bloques nuevos de 24 h, que la tablet empareja con cada incidente por su entidad:
    - pérdida de cada WAN;
    - bytes en riesgo de cada colección de FAFNIR;
    - los cuatro contadores SMART que vigila `DiscoEmpeora`, por disco.
  - **Contrato 0.4.0:** el esquema gana los tres bloques y la serie `serie_smart`. Los fixtures pierden 19 rachas
    imposibles, de alertas que se solapaban consigo mismas.
  - **Contra el Mimir real del 2026-12-07:**
    - las 17 consultas evalúan en 257 ms;
    - la respuesta cumple el esquema y pesa 31 KB;
    - salen 56 rachas: 23 por el aleteo de wan2 y 7 que venían de antes de la ventana;
    - en la tendencia SMART se ven los 1375 sectores no corregidos de sda.
  - **Pruebas:** tres nuevas y las de la historia ampliadas:
    - entrar, salir y volver;
    - `ALERTS_FOR_STATE`, y qué pasa si falla;
    - el tope de 500 rachas;
    - que la entidad coincide con la del resumen;
    - los contadores SMART;
    - los eventos de la maqueta.

    78 de 78.

- **Historial de respaldos: Thor publica cada intento y la historia gana la tira de 30 d** (HIG-234, hito 4).
  - **Respaldo:** `yggdrasil-respaldar.sh` deja en `/var/lib/yggdrasil-respaldo/ultimo-intento` el inicio, el
    resultado (1 o 0) y la duración de cada intento. Lo escribe el `trap` de salida, así que queda también cuando
    falla o cuando systemd lo para con TERM.
  - **Thor:** publica `yggdrasil_respaldo_ultimo_intento_timestamp_seconds`, `yggdrasil_respaldo_resultado` y
    `yggdrasil_respaldo_duracion_seconds` de cada respaldo de `THOR_RESPALDOS`. Lee el `ultimo-intento` que hay junto
    a su `ultimo-exito`. Si falta o está mal formado, no publica nada.
  - **Historia:** el bloque `respaldo_resultado` de 30 d, con 1, 0 o `null` por día local. Un día sin intento es
    `null`, aunque Thor siga publicando el resultado anterior. Hasta el despliegue la consulta da 0 series, así que
    la tira empieza vacía y la tablet la pinta gris, nunca verde. Contrato 0.5.0, con la serie `serie_respaldo`.
  - **Alerta `RespaldoFallido`** (warning): el último intento salió con error. Repite el aviso de `OnFailure` por
    ntfy, pero así también se ve en la tablet. Se apaga con el siguiente intento bueno.
  - **Contra el Mimir real del 2026-12-07:**
    - las 18 consultas leen 2,52 M de muestras y evalúan en 250 ms;
    - la respuesta cumple el esquema y pesa 31 KB.
  - **Pruebas:**
    - suite nueva `deploy/cd/tests/prueba-respaldar.sh`, con 26 comprobaciones y docker simulado, que corre en un
      contenedor ubuntu:24.04 desechable: respaldo correcto con retención, NAS sin montar, fallo con los
      contenedores congelados, TERM a mitad de la congelación y recuperación;
    - en Thor, las tres familias y las entradas mal formadas;
    - en promtool, fallo y recuperación, y fallo en otro host;
    - en Nornas, la tira de la historia: 79 de 79.
- **Gráficos compartidos de Hlidskjalf: sparkline, tira de segmentos y barra de uso en SVG** (HIG-237, hito 5).
  Son funciones puras de `tablero.js`, sin dependencias, que las secciones del hito 5 usarán con los datos de
  `/hlidskjalf/historia`.
  - **Sparkline:** línea de 2 px sin ejes, con una sola escala. Opcionalmente, el eje empieza en 0 y tiene una
    amplitud mínima, para que el ruido no llene el alto. Un hueco corta la línea y un punto suelto se ve como punto.
    Sin ningún dato sale la línea discontinua de «sin historia», nunca una línea plana que parezca un cero.
  - **Tira de segmentos:** un segmento por posición, separados 2 px y llenando el ancho exacto. Cada segmento es ok,
    aviso, crítico o sin dato, y el sin dato es un hueco del color del borde, nunca verde.
  - **Barra de uso:** 9 px, recortada a 0–100 %, con el porcentaje en texto fuera de la barra. Sin dato, solo la
    pista.
  - **Color por clase:** la CSP no admite atributos `style`, así que el color lo ponen clases de `tablero.css`, que
    gana los tokens `--seg-*` y `--trazo` del sistema visual.
  - **Pruebas:** 7 nuevas, de escala, tramos, segmentación, geometría de la tira, barra de uso y tokens del CSS, con
    huecos, valor único y todo cero. Verificadas con mutaciones: interpolar los huecos, pintar en verde un segmento
    sin dato y quitar el recorte de la barra. Hay 87 de 87.
- **Fila de KPI con sus tiras de 30 d** (HIG-238, hito 5). Las cuatro tarjetas pintan, debajo de la cifra, un
  segmento por día local con las primitivas de HIG-237.
  - **Historia en la tablet.** `tablero.js` pide `/hlidskjalf/historia` cada 60 s, aparte del resumen (15 s) y del
    reloj (1 s). Si falla, sigue con la última buena hasta que tenga 15 min. Una tarjeta solo se repinta si cambia su
    HTML, así que una tira igual no se redibuja.
  - **Umbrales.** Un día con 99,9 % de disponibilidad o más es verde; desde el 95 %, ámbar; por debajo, rojo. Están
    comprobados con los 30 d reales de Mimir: los días normales salen en verde, y el corte de internet de 52 min del
    27-nov, en ámbar. En Conectividad, el ámbar es que una WAN falló y la otra aguantó, y el rojo que ninguna llegó
    al 95 %. En Servicios cuenta el peor host del día.
  - **Protección de datos** enseña los bytes con menos copias sanas de las que pide su colección (los 201,1 GB de
    «personal» en Mimir, que es la cifra de la maqueta).
    - La issue citaba `en_riesgo`, pero eso es solo lo que está en discos que fallan, y hoy vale 0.
    - El texto da lo más urgente: primero los respaldos atrasados, después lo que está en discos que fallan.
    - La tira es ámbar el día con bytes bajo política y roja si falló un respaldo.
    - La historia gana el bloque de 30 d `fafnir_bajo_politica_bytes` (contrato 0.6.0, 19 consultas). FAFNIR
      publica una vez al día, así que su último punto es el valor actual.
  - **Sin datos:** «—» y los 31 segmentos en gris, nunca verde.
  - **La vista previa** sirve también `/hlidskjalf/historia`: la de la maqueta, o la que diga el campo `_historia`
    del escenario. Con `null` responde 503, para ver las tiras en gris.
  - **Pruebas:** 4 nuevas y la de los KPI reescrita, verificadas con mutaciones. Cubren todos los estados de cada
    tarjeta y los cuatro de cada tira. Hay 91 de 91.
- **Tarjetas WAN con su historia** (HIG-239, hito 5). Cada WAN pinta:
  - la latencia y la pérdida de los últimos 60 min, con el color de su cifra;
  - la tira de 24 h, con un segmento por hora y la peor de sus dos medias horas;
  - las mediciones de Sleipnir de 24 h, unidas y con un punto en cada una.
  - **Con la WAN caída,** las líneas van en rojo y las velocidades dejan sitio a «Caída hace…», como en la V1. Mimir
    da 0 ms de latencia con la WAN caída (983 de 984 minutos a 0, en 30 d), así que un 0 se pinta como hueco.
  - **Sin historia o sin dato actual,** los gráficos salen vacíos, nunca con una línea plana que parezca un cero.
  - **El pie** dice «Referencia: 900 Mbps» si las dos direcciones piden lo mismo, como en la maqueta.
  - **`sparkline`** gana dos opciones: `unir` (la línea cruza los huecos entre mediciones) y `puntos`.
  - **Repintado:** al llegar la historia se repintan la fila de KPI y las WAN, y una tarjeta solo se redibuja si
    cambia su HTML.
  - **Escenarios nuevos de la vista previa:** `wan2-degradada.json` (wan2 al 5,5 % de pérdida y wan1 midiendo), y
    la historia de `wan2-caida.json`, con la caída.
  - **Pruebas:** 4 nuevas y la del esqueleto reescrita, verificadas con cinco mutaciones. Hay 95 de 95.
- **Centro de incidentes de la V2** (HIG-240, hito 5). Sustituye a «Alertas activas» y pinta el resumen v2.
  - **Orden de las filas:** incidentes, hallazgos y avisos, en tres huecos de 100 px.
  - **Cada incidente** lleva su título, la entidad con su métrica y su duración en el color de la severidad
    («Packet loss 5,0 % · 9 min», «FAFNIR · medios · 215,9 GB · 26 h»), el impacto o el resumen de la alerta, y la
    tendencia de 24 h de su entidad a la derecha.
  - **Los hallazgos** van sin fondo teñido, un escalón por debajo de los incidentes, y los avisos en azul.
  - **Si no caben,** dos líneas por fila y «y N más:» en el color del peor de los que quedan.
  - **Sin incidentes,** «Sin incidentes · N h desde el último», con las horas sacadas de los eventos de 24 h.
  - **La línea de eventos de 24 h** pinta un punto donde empezó cada racha, con el color de su severidad.
  - **Con un resumen v1,** el de los escenarios de la vista previa, cada alerta sigue siendo un incidente.
  - **El título** era el `resumen` de la alerta hasta HIG-251, que añade la anotación `titulo` a las 69 reglas
    (contratos 0.6.1 y 0.6.2).
  - **Corregido:** la pista vacía de la línea de eventos no se veía desde el #167, que quitó su regla de CSS.
  - **Vista previa:** escenarios v2 con 0, 1, 3 y 6 incidentes, que cumplen el esquema. El servidor desplaza
    hasta ahora todas las fechas del v2 y las marcas de la historia.
  - **Pruebas:** 7 nuevas, que sustituyen a las 2 del bloque V1, verificadas con ocho mutaciones. Hay 100 de 100.
- **Anotación `titulo` en las 69 reglas de alerta** (HIG-251, hito 5). Es el título corto que el Centro de
  incidentes pinta en lugar del `resumen`: «WAN 02 degradada», «Redundancia insuficiente», «Disco sda de nidavellir
  empeora», «Contenedor loki caído».
  - **Las WAN** salen como en la maqueta: `reReplaceAll "^wan" "WAN 0"` sobre `$labels.wan`.
  - **Los contenedores** van sin el prefijo `yggdrasil-`, como la línea de entidad del Centro de incidentes.
  - **`WanNoAptaLlamadas`** no repite la WAN («No apta para llamadas»): dentro del incidente de la WAN sale como
    «Impacto: no apta para llamadas».
  - **Longitud:** con las etiquetas de las pruebas, ninguno pasa de 40 caracteres salvo
    «/mnt/nas/respaldos de nidavellir sin montar» (43), que cabe en la fila.
  - **El push no cambia:** ntfy y Alertmanager siguen usando `resumen` y `descripcion`.
  - **Pruebas:** las 66 `exp_annotations` de promtool llevan su `titulo` (los alias YAML lo heredan del ancla). Un
    caso nuevo comprueba que se quita el prefijo de `yggdrasil-loki`. Verificado con la mutación que quita el
    `reReplaceAll` de las WAN.
  - **Vista previa:** `incidentes-6.json` usa los títulos reales.
- **Tarjetas MIDGARD y NIDAVELLIR con su historia** (HIG-241, hito 5). Sustituyen al panel de filas de la V1, como
  en la maqueta.
  - **MIDGARD:** la temperatura de cada disco con su línea de 24 h, y lo que diga SMART en una línea debajo («HDD
    sda: 16 pendientes · 16 incorregibles»). Después, cada volumen con su barra de uso, el «% usado» y su línea de
    24 h.
  - **NIDAVELLIR:** uptime, CPU y servicios; la temperatura de la CPU de 24 h a todo el ancho; sus volúmenes; y en el
    pie, la temperatura de sus discos y el estado de otros hosts, si los hubiera.
  - **El uso es «% usado»** (decisión de Jeremi del 2026-12-07), como la barra. La V1 decía «% libre» al lado de una
    barra que se llenaba con lo usado. No se dan los bytes: no caben junto a la línea de 24 h. Los umbrales no
    cambian: ámbar con menos del 10 % libre y rojo con menos del 3 %.
  - **La barra de uso mide 270 × 9**, no 300 × 9: deja sitio a «usado».
  - **Sin datos,** las dos tarjetas enseñan su esqueleto con «—», con los discos y volúmenes que se esperan
    (inventario de Mimir del 2026-12-07), y nunca un verde. Un host que no responde enseña la forma de su tarjeta,
    sin datos viejos.
  - **La frescura de Thor** sigue en la etiqueta de MIDGARD.
  - **Las tarjetas se repintan cuando llega la historia**, no solo con el resumen.
  - **Vista previa:** escenarios `hosts-sano`, `hosts-smart`, `hosts-sin-datos` y `hosts-lleno`, que cumplen el
    esquema. `hosts-lleno` trae su historia, con el NAS subiendo del 95 al 98 % y el SSD sin montar.
  - **Pruebas:** 8 nuevas, que sustituyen a las 6 del panel V1, verificadas con diez mutaciones. Hay 102 de 102.
- **Tarjeta PROTECCIÓN DE DATOS con FAFNIR y el historial de respaldos** (HIG-242, hito 5). Sustituye a las filas
  de la V1, como en la maqueta.
  - **FAFNIR:** los bytes con menos copias sanas de las que pide su colección hoy (la cifra del KPI, 201,1 GB de
    «personal» en Mimir el 2026-12-07) y su línea de 30 d. Si hay datos solo en discos que fallan, lo dice la
    etiqueta, que es lo más urgente. Va en ámbar, como sus alertas (warning); la maqueta pintaba la cifra en rojo.
  - **Yggdrasil:** la antigüedad de su último respaldo, en ámbar desde 26 h, y su historial de ejecuciones de 30 d:
    el resultado del último intento de cada día (HIG-234). Un día sin intento es gris, nunca verde.
  - **Los demás respaldos** (Bifröst, Hermod, Andvari y Morocota, de nidavellir), en una línea con su antigüedad. Su
    historial llega con HIG-249.
  - **Sin datos:** esqueleto con «—» y los respaldos que se esperan. Sin Mimir pero con historia, FAFNIR se ve y los
    respaldos salen en esqueleto, sin su historial.
  - **Eliminado:** la escalera de densidades de las filas (`bloqueHost`, `fila`, las reglas `.fila` del CSS). Las
    tres tarjetas de 03 tienen un sitio fijo para cada cosa.
  - **Vista previa:** escenarios `proteccion-sana`, `-insuficiente`, `-respaldo-viejo` y `-respaldo-fallido`, cada
    uno con su historia, que cumplen los esquemas.
  - **Pruebas:** 3 nuevas, que sustituyen a las 2 de las filas, verificadas con once mutaciones. Hay 103 de 103.
- **Matriz de servicios con su tira de 24 h** (HIG-243, hito 5). Sustituye a las fichas de la V1, como en la
  maqueta.
  - **6 × 2 fichas fijas**, una por contenedor de midgard (12 en Mimir el 2026-12-07): nombre nórdico, nombre
    técnico real del Compose (sin los errores de la maqueta: `loki-puerta`, `saga-puerta`, `throughput-probe`…) y
    una tira de 24 segmentos de `yggdrasil_servicio_ok`, roja la hora en que estuvo caído en alguna media hora.
  - **Las unidades del host** solo llevan ficha si fallan (regla de la V1); las demás se cuentan en la cabecera:
    «12/12 operativos · 10 unidades del host en orden».
  - **Con texto, no solo con color:** un servicio caído dice «caído» y uno que está en marcha pero falló en las
    24 h, «intermitente».
  - **Si no caben 12 fichas,** los que fallan van primero y la última ficha junta el resto con sus nombres. La
    matriz ya no cambia de densidad.
  - **Sin datos:** los 12 contenedores que se esperan, en gris y sin historia.
  - **Las fichas se repintan cuando llega la historia**, no solo con el resumen.
  - **Vista previa:** escenarios `servicios-sano`, `-caido` y `-intermitente`, cada uno con su historia, que cumplen
    los esquemas.
  - **Pruebas:** 2 nuevas y la de formato reescrita, que sustituyen a las 2 de las fichas V1, verificadas con doce
    mutaciones. Hay 104 de 104.
- **Escenarios del tablero completo y la prueba de que sus cajas no se mueven** (HIG-244, hito 6).
  - **Ocho escenarios** en `hlidskjalf/escenarios/tablero.lista`, en el orden de la incidencia: todo sano, la maqueta
    del 06-dic, wan1 caída desde hace 2 h 15 min, sin conexión con midgard, Thor de midgard sin publicar desde hace
    25 min, seis incidentes, historia parcial y respaldo fallido. Cinco son nuevos (`tablero-*.json`, tres con su
    historia); los otros tres ya estaban.
  - **`vista-previa.sh recorrer`** los prueba uno tras otro en la tablet, cada uno con su captura y su medida.
  - **Sin conexión, como en la tablet:** con `_corte_s`, la vista previa responde los primeros segundos y después
    corta; con `_medir_s`, el medidor espera a que pase el minuto de SIN DATOS. `probar` espera la medida hasta 120 s.
  - **El informe comprueba el estado que pide el escenario:** el medidor manda también la cabecera (pastilla,
    frescura y si está atenuada), y con `_espera` el informe falla si no llega a ese estado.
  - **La vista previa no prueba contra un servidor viejo.** Cada respuesta lleva `X-Vista-Previa`, el SHA-256 de
    `vista-previa.py`, y `abrir` y `probar` se niegan si no coincide con el del disco. En Windows, un servidor
    anterior seguía escuchando en el 8099, el nuevo no arrancaba, y la primera vuelta de los ocho midió sin
    conexión con el código viejo: pasó sin haber llegado a SIN DATOS.
  - **Pruebas:** 2 nuevas. La primera valida los ocho contra los esquemas y la coherencia del contrato, y comprueba
    que cada uno es lo que dice: en todo sano no hay nada en ámbar ni en rojo. La segunda pinta cada bloque con los
    ocho, con su historia, sin ella y sin Mimir (24 casos), y comprueba que las cajas y los gráficos miden lo mismo
    en todos. Solo se admiten dos diferencias: una WAN caída cambia sus dos columnas de velocidad por la caída, en el
    mismo sitio, y NIDAVELLIR en esqueleto no tiene pie (HIG-241). Verificadas con trece mutaciones; seis solo las
    cazan estas pruebas. Hay 106 de 106.
  - **El CI monta la raíz del repositorio** para las pruebas de Nornas: los escenarios viven fuera de `deploy/nornas`.
- **Rendimiento de la V2 medido en la T11620-6, y dentro del presupuesto** (HIG-245; el RNF03 del PRD). La medida
  sale de un soak de 6 h con la V2 en la vista previa. Las cifras y el método están en la sección Rendimiento del
  README de Hlidskjalf.
  - **Render del refresco:** resumen con mediana 39,8 ms y máximo 47,4 ms; historia con mediana 25,5 ms y máximo
    40,8 ms. 0 frames perdidos en 11 trazas de 75 s.
  - **CPU del renderer en reposo:** 2,7 % de un núcleo.
  - **Memoria del proceso entre 1 h y 6 h:** renderer +0,6 %, app −1,7 %.
  - **Heap de JS:** sube un 30,6 %, pero casi todo es código que V8 compila con las horas (475 kB, visto con dos
    instantáneas). Los datos suben un 2,2 % y la caché de gráficos ocupa 14 kB. Jeremi aceptó el presupuesto con esa
    lectura: el ±10 % está para cazar fugas.
  - **`rendimiento.mjs`** mide por adb y CDP la memoria, la CPU, el heap, el render de cada refresco (envolviendo el
    `fetch`, sin trazar) y los frames, sin leer la URL, que lleva el token. Con `informe` saca la tabla y la
    comparación de 1 h y 6 h; con `recargar` recarga la página por CDP.
  - **Aguanta a la tablet que se va:** cada muestra vuelve a conectar y rehace el `adb reverse`, todo lo de CDP tiene
    plazo, e `INICIO` y `N0` continúan una prueba cortada.
  - **Dos escenarios para medir:** `rendimiento-peor.json` (`_rotar`: todo el tablero cambia cada 15 s) y
    `rendimiento-real.json` (`_variar`: la maqueta con lo que se mueve en producción).
  - **Pruebas:** 2 nuevas, una de la caché de gráficos y otra del DOM remendado nodo a nodo. Hay 108 de 108.


### Cambiado

- **Documentación de la V2 de Hlidskjalf** (HIG-247).
  - `architecture.md` 0.3.0: C4 Component de la tablet y del flujo de Nornas, y la secuencia del ciclo de la tablet
    (carga, resumen, historia y recarga). La nota del tablero de pared suma la historia y los silencios.
  - README de Hlidskjalf: el diagrama pasa de ASCII a Mermaid, y hay tres capturas de la V2 en la T11620-6
    (`hlidskjalf/capturas/`, escenarios sano, degradado y wan1 caída de la vista previa).
  - La cabecera de `tablero.js` ya no dice que es la versión de transición del hito 4.
  - Diagramas validados con `validate_mermaid.py`.
- **El tablero pinta cada refresco en menos de 50 ms en la T11620-6** (HIG-245). La primera medida llegaba a 99 ms
  con el resumen y a 87 ms con la historia. Ahora queda en 28–46 ms con lo que cambia en producción y en 33–39 ms
  con la historia. El peor caso, todo el tablero cambiando, puede llegar a 52 ms, y Nornas nunca lo produce.
  - `remendar()` cambia el DOM nodo a nodo desde una plantilla, en vez de reescribirlo con `innerHTML`: lo que no
    cambia no se vuelve a crear ni a pintar.
  - `ajustar()` escribe todos los cuerpos y mira el desborde una sola vez: un layout forzado, no cuatro.
  - Las sparklines y las tiras se recuerdan por sus argumentos (hasta 400), y hay un `Intl.NumberFormat` por número
    de decimales.
- **El README de Hlidskjalf ya no dice que `RECARGAR` recarga el tablero.** El soak de HIG-245 mostró que ni esa
  acción, ni el botón de inicio, ni la recarga de 6 h recargan la página cuando la URL no cambia: Chromium lo trata
  como una navegación dentro del mismo documento. Hasta el arreglo (HIG-253), se recarga por CDP con
  `rendimiento.mjs recargar`. La memoria no necesita la recarga, pero los despliegues sí.
- **Los README cuentan el producto de hoy.** El de la raíz seguía en la plataforma demo con Heimdall como primer
  servicio y un párrafo de versiones que acababa en la `0.5.22`. Ahora abre con qué vigila Yggdrasil en los dos
  hosts, cómo y dónde se ve. El estado va en listas y tablas: la `0.5.32`, el Gate 4 abierto, la V2 de Hlidskjalf
  con sus Gates 0 y 1 cerrados, y una tabla de versiones. El mapa del repo, los nombres (Fáfnir y los servicios de
  otros repos), la anonimización y el despliegue (reconciliador y túnel en nidavellir) quedan al día. El de
  Hlidskjalf presenta el Observability Wallboard con su estado, el diagrama con `/historia`, los tres niveles de
  historia y qué significa cada color. Ya no dice que la historia llega en el hito 4 ni que cada alerta es un
  incidente.
- **La desconexión se pinta en gris, no en rojo** (decisión de Jeremi del 2026-12-07, al cerrar HIG-244). La
  frescura «Sin conexión» (y «Error de Nornas») salía en rojo desde el primer fallo, mientras la pastilla esperaba
  al minuto para pasar a SIN DATOS, que es gris. Ahora las dos son grises: perder la conexión es no saber, no un
  incidente, y el rojo queda para los incidentes críticos. «Retrasado» sigue en ámbar. La prueba de la frescura
  comprueba además que nunca es roja, con y sin error.
- **La tira de Conectividad es verde desde el 99,5 %, no desde el 99,9 %** (decisión de Jeremi del 2026-12-07,
  provisional por 30 días). Con los 30 d reales, los microcortes de 3 a 7 min de una WAN pintaban 7 días ámbar de 31;
  con el 99,5 % (7,2 min caída) salen 2: el día que wan1 se cayó 16 h y el día con wan2 al 97,8 %. Las otras tres
  tarjetas siguen en el 99,9 %. HIG-250 mide el 2027-01-06 los días por debajo de cada umbral y decide si se vuelve
  al 99,9 %. La prueba de la tira cubre el umbral exacto (0,995 verde y 0,9949 ámbar), verificada con la mutación
  que lo devuelve al 99,9 %.
- **`RespaldoFallido` ya no manda push** (seguimiento de HIG-234). Tras un fallo llegaban dos avisos a ntfy: el
  directo de `OnFailure` y el de la alerta, que Nornas reenvía como todas las que no son de WAN. La alerta lleva
  ahora la etiqueta `push: "no"`, y Nornas no manda push, ni al dispararse ni al resolverse, por las alertas sin WAN
  que la lleven. Sigue en la tablet y en Grafana. En las de WAN la etiqueta no cambia nada. Prueba nueva en
  `flujo.test.mjs`, verificada quitando la línea: 80 de 80.

### Corregido

- **Legibilidad y accesibilidad de la V2** (HIG-246), medidas en la T11620-6.
  - **Datos viejos en gris, no atenuados.** Sin un resumen nuevo en 60 s, `opacity: 0.45` dejaba 134 textos por
    debajo de WCAG AA (2,1–4,1:1). Ahora pasan a gris con `grayscale(1)`: se leen con AA y ningún color dice un
    estado (decisión de Jeremi). PRD 0.2.3, escenario 6.
  - **El KPI de Protección sin FAFNIR ya no se atenúa** (3,3:1): solo `sinDatos()` es un esqueleto.
  - **El medidor de la vista previa comprueba el contraste** de cada texto visible, y `probar`/`recorrer` fallan si
    uno no llega a AA. Los ocho escenarios pasan; el más justo, 5,46:1. El esqueleto atenuado es una excepción
    decidida.
  - **Prueba a 3 m superada:** con un escenario desconocido, Jeremi dijo en 5 s el estado global, qué fallaba y si
    los datos eran frescos. Checklist en el sistema visual 0.1.16, sección 4.
- **PROTECCIÓN DE DATOS salía en verde sin datos de FAFNIR** (HIG-252). La tarjeta decía «● SALUDABLE» y el KPI iba en
  verde con «Sin datos de FAFNIR», mientras el Centro de incidentes enseñaba la redundancia insuficiente de FAFNIR.
  FAFNIR no contaba para el estado si no tenía datos. Ahora cuenta como `nodato`: con los respaldos al día, la
  tarjeta y el KPI van en gris (SIN DATOS). Si un respaldo pide ámbar o rojo, manda lo peor, y con datos de FAFNIR
  nada cambia (decisión de Jeremi del 2026-12-07). Comprobado en la tablet con el escenario 7, `tablero-historia-parcial`.
- **La app de la tablet no recargaba el tablero** (HIG-253, APK 0.2.1, `versionCode` 3). Ni `RECARGAR`, ni el botón de
  inicio, ni atrás, ni la recarga de 6 h: un `loadUrl` a la página que ya se ve solo cambia el fragmento `#t=`, y
  Chromium lo trata como una navegación dentro del mismo documento. Un despliegue de Nornas no llegaba a la tablet, ni
  el token nuevo de `instalar.sh`. Ahora la app pasa por `about:blank` y vuelve a cargar la página. `WebView.reload()`
  no servía: en el WebView 140 de la T11620-6 no inicia ninguna navegación. Comprobado en la tablet el 2026-12-08 con
  `performance.timeOrigin` por CDP: documento nuevo tras `RECARGAR`, inicio y atrás, y el token nuevo leído con la
  vista previa. La 0.2.1 queda instalada en la tablet.
- **Un hallazgo SMART bajaba 18 px los volúmenes de MIDGARD** (HIG-244). La línea de SMART solo salía si algún disco
  no estaba sano, y empujaba los volúmenes. Ahora está siempre, vacía si todos lo están, como pide el sistema visual
  («cada cosa tiene su sitio»). Lo encontró la prueba nueva de las cajas.
- **`incidentes-6.json` no seguía el orden del contrato**: la WAN 02 degradada iba antes que dos incidentes más
  antiguos de su misma gravedad. Lo encontró la comprobación de coherencia, que ahora pasa también por los escenarios.
- **El respaldo de Yggdrasil podía dejar un contenedor congelado si systemd lo paraba con TERM** (HIG-234). El
  contenedor se anotaba como pausado después de `docker pause`. Con una señal a mitad de la pausa, el `trap` reanudaba
  los anteriores, pero no ese, que quedaba congelado. Ahora se anota antes de pausarlo. Comprobado con el script
  anterior: en la prueba del TERM, Grafana se quedaba en pausa. TERM e INT salen además con 143 y 130, para que el
  intento conste como fallo: sin eso, el `trap` ve `$? = 0`.

## [0.5.32] - 2026-12-06

**El detector de apagones usa el Archer como canario y no da la luz por vuelta cuando se apaga nidavellir;
Hlidskjalf apunta solo a la tablet nueva.** Las alertas de corriente cambian en Prometheus. La configuración de los
hosts ya se hizo a mano y la versión no la toca.

### Cambiado

- **Hlidskjalf apunta solo a la tablet T11620-6** (Android 16, WebView Chromium 140, 1920×1200). La Galaxy Tab 2
  (Chromium 81) se retira y deja de probarse (ADR-0007 1.2.0, decisión de Jeremi del 2026-12-06, HIG-220). La app
  mantiene `minSdk` 25. El README de Hlidskjalf y el diagrama de despliegue (`deployment.md` 0.2.1) describen la
  tablet nueva.
- **Detector de apagones: el Archer C80 pasa a canario y cada host es el testigo del otro** (ADR-0014 1.2.0).
  Jeremi lo enchufó a la pared mientras llegan los enchufes inteligentes. Se configuró a mano en los dos hosts el
  2026-12-06, en modo `observar`, con su IP reservada en dnsmasq.
  - Las alertas `CorrienteCaida` y `CorrienteTestigoCaido` ya no nombran al punto de acceso, sino al testigo. El
    README de `deploy/cd` describe la configuración nueva.
  - Con un solo canario, un reinicio del Archer da un `CorrienteCaida` falso.
  - Antes de pasar a `actuar` conviene tener un segundo canario.

### Corregido

- **Instalar Hlidskjalf o la vista previa dejaba el tablero en negro en la tablet T11620-6** (Android 16).
  `instalar.sh` y `vista-previa.sh` relanzaban la app con `am start -S`. Parar a la fuerza la app que hace de
  pantalla de inicio y relanzarla deja el renderer del WebView rechazado («process is bad»): pasó dos veces el
  2026-12-06.
  - Ahora recargan con una acción propia (`com.higerotech.hlidskjalf.RECARGAR`), que siempre llega a
    `onNewIntent()`. Ahí se relee `files/url`. `adb install -r` no provoca el fallo.
  - El README explica cómo recuperar la pantalla sin reiniciar la tablet: `cmd activity clear-bad-process`.
- **`CorrienteCaida` se habría resuelto en pleno apagón con la fase 2 en `actuar`** (ADR-0014 1.2.1). nidavellir,
  testigo de midgard, se apaga a los 5 min de apagón. Con el testigo mudo, la alerta dejaba de cumplirse y ntfy
  avisaba de que se había resuelto, aunque la luz seguía sin volver.
  - Ahora, una vez disparada, `CorrienteCaida` sigue activa aunque el testigo calle, y solo se resuelve cuando responde
    un canario. La alerta pendiente no engancha: un switch que cae a la vez que los canarios sigue sin concluir nada.
  - `CorrienteTestigoCaido` calla durante un `CorrienteCaida` y cuenta sus 15 min desde la vuelta de la luz.
  - Dos pruebas nuevas en `thor-alertas.test.yml`; con la regla anterior fallan.

## [0.5.31] - 2026-12-06

**nidavellir se apaga en un apagón y vuelve con Wake-on-LAN; el aviso de batería de Hlidskjalf funciona en la tablet
nueva.** El apagado llega en modo `observar` (solo registra lo que haría) y se instala a mano en los dos hosts.

### Añadido

- **El aviso de batería de Hlidskjalf funciona en la tablet nueva** (T11620-6, Android 16, WebView Chromium 140).
  Desde la 103, Chromium solo da `navigator.getBattery` a páginas seguras, y el tablero se sirve por http en la LAN:
  el aviso no salía nunca.
  - **La app** expone la batería de Android a la página: `Bateria.java`, `window.HlidskjalfBateria.estado()`. Solo
    lectura, sin permisos nuevos.
  - **La página** la consulta cada minuto cuando no tiene `getBattery`, y descarta lo que no sea un nivel entre 0 y 1
    con un `cargando` booleano (`leerBateriaAndroid`, con pruebas).
  - **Despliegue:** hace falta la app nueva en la tablet (`instalar.sh`) y la página nueva en midgard (flujo de
    Nornas, con la versión).

- **nidavellir se apaga en orden durante un apagón, y midgard lo despierta al volver la luz** (ADR-0014 1.1.0,
  fase 2; decisión de Jeremi del 2026-12-06). Así la batería del UPS dura más para midgard y la red.
  - **`yggdrasil-corriente.sh`** corre en los dos hosts, cada 30 s (`yggdrasil-corriente.timer`). Cada uno deduce el
    apagón por su cuenta, con los mismos canarios y testigo que Thor: no hay claves SSH entre hosts ni dependencia de
    los contenedores.
    - **nidavellir** se apaga con `systemctl poweroff` tras 5 min de apagón seguido.
    - **midgard** envía el Wake-on-LAN cuando la luz lleva 2 min estable y nidavellir no responde (3 intentos). Solo lo
      hace tras un apagón.
  - **Salvaguardas:**
    - sin testigo no concluye nada;
    - nidavellir no se apaga si arrancó hace menos de 10 min;
    - el estado vive en disco, así que sobrevive a que midgard muera con el UPS vacío.
  - **Modo `observar` por defecto:** solo registra lo que haría. Pasar a `actuar` es decisión de Jeremi.
  - **`yggdrasil-wol@.service`** deja la tarjeta de nidavellir lista para Wake-on-LAN en cada arranque
    (`ethtool -s <tarjeta> wol g`), sin tocar netplan.
  - **Pruebas:** 31 comprobaciones nuevas en `prueba-corriente.sh`, con ping, systemctl y python3 simulados, en el CI y
    en shellcheck.

## [0.5.30] - 2026-12-06

**Mimir sabe cuándo se va la luz.** midgard y nidavellir van con un UPS sin puerto de datos. Thor deduce el
apagón por ping a equipos enchufados a la pared y avisa con `CorrienteCaida` (ADR-0014).

### Añadido

- **Thor detecta los apagones aunque el UPS no dé datos** (ADR-0014, decisión de Jeremi del 2026-12-06). Desde
  el 2026-12-05, midgard, nidavellir y la red van en un APC Easy UPS de 1200 VA. Ese modelo no tiene puerto de
  datos, así que ni NUT ni apcupsd pueden leerlo.
  - **Cómo se detecta.** Thor hace ping cada minuto a dos tipos de equipo:
    - los **canarios** (`THOR_CORRIENTE_CANARIOS`): equipos enchufados a la pared, fuera de cualquier UPS;
    - el **testigo** (`THOR_CORRIENTE_TESTIGO`): el punto de acceso, que va en el UPS y por el que pasan los
      canarios.

    Publica `yggdrasil_corriente_canario_up{canario}` y `yggdrasil_corriente_testigo_up`.
  - **Tres alertas nuevas**, con 3 pruebas de promtool:
    - `CorrienteCaida` (critical): ningún canario responde y el testigo sí, en dos pasadas seguidas;
    - `CorrienteCanarioMudo`: un canario calla mientras otro responde;
    - `CorrienteTestigoCaido`: el punto de acceso no responde y el detector queda ciego.
  - **Sin las variables, no cambia nada.** Thor no publica estas métricas, así que se puede desplegar antes de
    instalar los enchufes.
  - **Pendiente** (fases 2 y 3 de la ADR): apagar nidavellir en orden durante el apagón y encenderlo con
    Wake-on-LAN al volver la luz.

## [0.5.29] - 2026-11-20

**Mimir mide a Hive desde fuera.** hive-api y hive-webhook tienen un SLO del 99,5 % en 30 días, con sondas por
Cloudflare, alertas de quema del presupuesto y el tablero «Hive · SLO».

### Añadido

- **El SLO de Hive: hive-api y hive-webhook, disponibles el 99,5 % en 30 días** (HIG-140 de Hive, punto 4; decisión de
  Jeremi del 2026-11-20). Hasta ahora Mimir no medía la disponibilidad ni la latencia de Hive, y su tráfico real (unas
  60 peticiones por semana) no basta para medirlas.
  - **Sondas desde fuera** (job `hive_externo`, módulo `https_hive_salud`): el `/health` de los dos por Cloudflare, el
    camino de los clientes y de Meta, cada 15 s. Exigen el cuerpo de Hive, no solo el 200. Cuando midgard no tiene
    ruta, no cuentan.
  - **Reglas** (`rules/hive-slo.yml`): disponibilidad y presupuesto de 30 días, y latencia (el 99 % de las respuestas
    en menos de 1 s). Avisan por quema del presupuesto, de ventana doble: `HiveSLOQuemaRapida` (critical),
    `HiveSLOQuemaLenta`, `HiveSLOPresupuestoAgotado`, `HiveLatenciaFueraDeSLO` y `HiveSLOSinSondas`, con 7 pruebas
    de promtool.
  - **Tablero «Hive · SLO»** en Odín, carpeta Hive. El de seguridad deja de contar las alertas del SLO.

### Corregido

- **`deploy/cd/README.md`, «Loki desde nidavellir»: falta reiniciar Odín.** Grafana solo lee el provisioning al
  arrancar, y el despliegue de la 0.5.28 no lo recreó: el datasource «Loki» no apareció hasta un `restart odin` a mano.

## [0.5.28] - 2026-11-20

**Los logs de Hive salen de nidavellir.** Loki los guarda 90 días en el SSD de midgard, sin borrado por API, y Odín
los consulta junto a las métricas y las trazas. Gná los lleva desde nidavellir, leyendo Docker por un proxy que solo
le deja leer.

### Añadido

- **Loki y Gná: los logs de Hive y de su plataforma, 90 días en midgard** (ADR-0013; HIG-140 de Hive, punto 3).
  Hasta ahora los logs se quedaban en los `json-file` de nidavellir: unos tres días de historia para el audit de
  Andvari, sin consulta conjunta y borrables desde el host que se investiga.
  - **Loki** (Grafana Loki 3.7.9) en midgard, con almacén en el SSD (`/srv/rapido/loki`), 90 días de retención y sin
    borrado por API. Se consulta desde Odín, con el datasource «Loki».
  - **Gná** (Grafana Alloy v1.21.3) en nidavellir (`deploy/nidavellir/gna.yml`), que se instala a mano. Lleva los
    contenedores `hive-*` (también Zitadel), Bifröst, Hermod y Andvari con su audit log. Nada más.
  - **Gná no tiene el socket de Docker:** lo lee a través de un proxy (wollomatic/socket-proxy 1.13.2) que solo le deja
    listar contenedores, inspeccionarlos y leer sus logs. Nada de `/archive`, `/export` ni `POST`.
  - **La puerta de Loki**, como la de Saga: el 3100 publicado solo en la LAN de midgard, y solo para nidavellir.
  - **Tres alertas** en `rules/loki-alertas.yml`: `LokiCaido`, `LokiSinLogs` (2 h sin una línea) y `LokiDescartaLogs`.
  - **`prueba-gna.sh`** levanta en el CI el `gna.yml` real con un Loki de prueba. Comprueba que solo llegan los logs de
    Hive y que el proxy no deja más que leer, y solo a Gná. Tiene controles negativos.

  Los pasos de instalación están en `deploy/cd/README.md`, «Loki desde nidavellir». Lo que hay que hacer a mano:
  - el directorio del SSD en midgard;
  - un `up -d` de Loki tras la release, porque el receptor aplica el compose en el despliegue siguiente;
  - Gná y su lista de Thor en nidavellir.

## [0.5.27] - 2026-11-19

**Heimdall vigila la seguridad de Hive.** Mimir lee los contadores de eventos de seguridad que Hive deja en nidavellir,
ocho alertas avisan por Nornas y Odín estrena el dashboard «Hive · seguridad». El guardián deja `sudo` por `setpriv`
para seguir funcionando en Ubuntu 26.04.

### Añadido

- **Alertas y dashboard de los eventos de seguridad de Hive** (HIG-140, Gate 5 de Hive). Hive cuenta cada minuto en
  sus logs nueve eventos de seguridad y deja los contadores en `hive_seguridad.prom`, que Thor sirve en nidavellir:
  - **El scrape:** el job `hive_seguridad`, cada 60 s.
  - **Ocho alertas** en el grupo `hive-seguridad` de `rules/hive-alertas.yml`, que avisan por Nornas:
    - rechazos repetidos de `/oauth/token`, su límite frenando a alguien y rutas denegadas a un rol;
    - avisos al webhook que no son de Meta y bots que pasan a ERR;
    - Andvari, Bifröst o MongoDB que Hive no puede usar durante 6 min;
    - el contador sin métricas o sin poder leer un contenedor.

    Los umbrales salen de 48 h de producción, y cada uno tiene su prueba de promtool por debajo y por encima.
  - **El dashboard «Hive · seguridad»** de Odín, en la carpeta Hive (`grafana/dashboards-hive/`).

  Está descrito en `deploy/cd/README.md`.

### Cambiado

- **El túnel de despliegue pasa a nidavellir, y midgard despliega con el reconciliador** (ADR-0012,
  revisión del 2026-11-03; ADR-0005). Los webhooks de bragi y morocota llegaban a midgard, que los
  ignoraba: morocota no se desplegaba. El conector de `deploy.higerotech.com` corre ahora en nidavellir
  (`/srv/apps/deploy-tunnel`). El receptor de midgard consulta cada 300 s el último `build` correcto,
  así que un despliegue tarda hasta unos 7 min tras el merge y `gh run rerun` deja de servir como
  rollback (`deployment.md` §3.2). Antes de moverlo hubo que arreglar el reconciliador
  (`despliegue-continuo` #16: no veía las 6 apps de ves) e igualar el `WEBHOOK_SECRET` de nidavellir con
  el de midgard (`deploy/cd/README.md` §3).
- **Thor vigila `yggdrasil-saga-rele` en nidavellir.** Si el relé cae, las trazas de Hive dejan de llegar a Saga sin
  que nada avise. Ahora está en `THOR_CONTENEDORES`, y `ServicioDeHostCaido` lo nombra. La lista de nidavellir del
  README de `deploy/cd` se pone al día con la que corre allí desde la fase 2.

### Corregido

- **El guardián ejecuta el render de las sondas con `setpriv`, no con `sudo -u`.** `wan-watchdog.service` tiene
  `NoNewPrivileges`, y la sudo de Ubuntu 26.04 se niega a correr con esa marca aunque ya sea root. Lo vio la prueba del
  sandbox el 2026-11-17, cuando el runner `ubuntu-latest` pasó a 26.04. midgard sigue en 24.04 y no fallaba, pero lo
  haría al actualizarse. `setpriv --reuid --regid --init-groups --reset-env` solo deja privilegios, así que funciona
  en las dos. Probado en midgard con `systemd-run` y el sandbox de la unidad: el render corre como `deploy`, con su
  HOME, igual que antes.
- **El control negativo de esa prueba exige el motivo correcto.** Con el runner nuevo, fallaba porque sudo no arrancaba,
  y el control daba por bueno ese fallo. Ahora el render sin `ReadWritePaths` tiene que fallar con
  `Read-only file system`.
- **La ruta del relé de Saga.** El README de `deploy/cd` y la cabecera de `deploy/nidavellir/saga-rele.yml` decían
  que nidavellir tenía un clon del repo en `/srv/apps/yggdrasil`. No lo tiene: el fichero llega por `scp` y vive en
  `/srv/apps/yggdrasil-saga/`, que es como se instaló el 2026-11-02.

## [0.5.26] - 2026-11-02

**Hive sale directo hacia Atlas y Meta.** El túnel de PIA aprende excepciones por equipo: nidavellir sigue en PIA,
pero las conexiones de Hive a Atlas y a Meta salen sin túnel, y cada mensaje gana unos 1,8 s (ADR-0009 1.2.0).

### Añadido
- **Excepciones del túnel PIA por equipo: el tráfico de Hive hacia Atlas y Meta sale directo** (ADR-0009 1.2.0).
  - **El problema:** nidavellir sale por PIA, y PIA le añade a Hive unos 1,8 s por mensaje, medidos el 2026-11-02 con la GPU libre.
  - **La configuración:** `PIA_DIRECTO_MACS` y `PIA_DIRECTO_PUERTOS` en `/etc/yggdrasil-pia.conf`, y las redes en
    `/etc/yggdrasil-pia-directo.txt`. Hoy son Atlas (puertos 27015-27017) y las 34 redes IPv4 de Meta (AS32934, de
    RIPEstat, en `deploy/host/pia/directo.txt`, que instala `install-host.sh`).
  - **Cómo funciona:** las excepciones van en la cadena `marcar`, antes de la marca, y las redes en un set con
    `auto-merge`. El resto del tráfico del equipo sigue por PIA, y sin `PIA_DIRECTO_MACS` no cambia nada.
  - **Pruebas:** `tests/prueba-pia.sh` gana casos para las excepciones y un `nft -c` de la tabla con las redes de Meta.

### Corregido
- **`tests/prueba-pia.sh` contaba sus fallos en `fallos`**, la misma variable con la que `pia-tunel.sh` cuenta las
  sondas fallidas y que pone a 0 en cada vuelta. Una prueba que fallaba no hacía fallar la ejecución, y además podía
  desatar un rescate del túnel que descuadraba otras. Ahora cuenta en `fallidas`.

## [0.5.25] - 2026-11-02

**Saga recibe otra vez las trazas de hive, y los recordatorios de pago.** Una puerta en midgard y un relé en
nidavellir devuelven a Saga las trazas que hive dejó de mandar al mudarse (ADR-0008 1.1.0). Heimdall recuerda los
pagos de Servitel y NetUno.

### Añadido
- **Recordatorios de pago de Servitel y NetUno** (`rules/recordatorios.yml`). El 2026-11-02 los dos cortaron
  por facturación: Servitel wan1 de madrugada, casi 8 h, y NetUno wan2 a media mañana. Los dos parecían
  averías: el router de Servitel devolvía `net unreachable` y la luz PON parpadeaba; el de NetUno rechazaba
  todo con `admin prohibited filter`. `RecordatorioPagoServitel` y `RecordatorioPagoNetUno` avisan el día 1
  de cada mes de 08:00 a 23:59 en Caracas, con un solo push cada una. Las alertas con `tipo: recordatorio`
  no mandan push al resolverse en Nornas ni cuentan como pendientes en Baldr. Pruebas en
  `tests/recordatorios.test.yml`, en `flujo.test.mjs` y en `prueba-baldr.sh`.
- **Las trazas de hive vuelven a Saga desde nidavellir** (ADR-0008 1.1.0). Tras la fase 2 de ADR-0012, los
  servicios de hive mandaban sus trazas a `saga:4318` por una red `yggdrasil_saga` vacía en nidavellir: no llegaban,
  y cada worker escribía un error cada pocos segundos.
  - **`yggdrasil-saga-rele`** (`deploy/nidavellir/saga-rele.yml`): socat con el alias `saga` en nidavellir, que
    reenvía a midgard.
  - **`yggdrasil-saga-puerta`** en midgard: publica el 4318 solo en la LAN y solo acepta a nidavellir
    (`SAGA_EMISORES`, 192.168.10.2/32 por defecto). Saga sigue sin puertos publicados.
  - **`alpine/socat:1.8.1.3`**, pineada por digest en el Compose, en `deploy/imagenes.md` y en el informe de
    Trivy. Es una excepción a la regla de las dos semanas, decisión de Jeremi: la 1.8.1.1 trae socat con
    CVE-2026-56123 (CRÍTICA), arreglada en socat 1.8.1.2.

## [0.5.24] - 2026-11-02

**Hive y morocota en nidavellir.** La caída del SSD de datos de midgard adelanta la fase 2 de la ADR-0012:
hive, morocota y su infraestructura (Andvari, Bifröst y Hermod) pasan a nidavellir. Yggdrasil vigila
Bifröst desde el Thor de nidavellir y deja de dar la falsa `BifrostCaido` de la sonda al loopback de midgard.

### Cambiado
- **hive y morocota pasan a nidavellir con su infraestructura** (ADR-0012 0.2.0, fase 2 adelantada). El
  2026-11-01 a las 20:32 UTC el SSD de datos de midgard se cayó del bus SATA con los almacenes de Bifröst y
  morocota. En la noche del 1 al 2 de noviembre se mudaron a nidavellir hive, morocota, Andvari, Bifröst y
  Hermod (21 contenedores). Bifröst y morocota se restauraron de los respaldos de esa madrugada y Andvari y
  Hermod se copiaron vivos. No se publica nada nuevo en la LAN: las redes viajan con sus clientes.
  - **`BifrostCaido`** (`rules/hive-alertas.yml`) deja la sonda de blackbox al loopback de midgard y mira la
    salud del contenedor que publica el Thor de nidavellir. Avisa con una muestra mala en cada ventana de
    5 min durante 6 min, para no perder un bucle de reinicios. Fuera el job `bifrost` y el módulo
    `http_nats_salud`. Pruebas nuevas en `tests/hive-alertas.test.yml`: bucle, caída total y fallo suelto.
  - El README de Thor y `yggdrasil-baldr.ejemplo` reparten la vigilancia entre los dos hosts. El piloto de
    nidavellir sigue, con hive y morocota ya dentro.

## [0.5.23] - 2026-11-01

**Los proveedores con nombre y la tarjeta que tumbaba las WAN.** Servitel y NetUno pasan a tener nombre y
umbral propio, el de su garantía. Entre el 30-oct y el 1-nov las dos WAN cayeron varias veces, y la causa no
eran los proveedores sino la tarjeta USB 3.0 VIA VL805 de midgard. wan2 sale de ella a un USB 2.0 de la placa,
y su umbral baja al techo medido de ese puerto. La ADR-0012 reparte los servicios entre midgard y nidavellir.

### Añadido
- **ADR-0012 (propuesto): reparto de servicios entre midgard y nidavellir.** midgard pasa a ser el router y
  el observador: red de la casa, Heimdall y el stack de Yggdrasil. nidavellir pasa a ser el host de
  aplicaciones. El router no se muda mientras no se cumplan tres condiciones: nidavellir 4 semanas sin
  cuelgues, un memtest completo y una NIC PCIe para las WAN. Diagnóstico del 31-oct: las caídas de las dos
  WAN vienen de la tarjeta USB 3.0 VIA VL805 de midgard, no de los proveedores. Nuevo
  `docs/05-deployment/piloto-nidavellir.md`: una semana en dos olas (canario y transmission; luego
  ves-market completo), con prueba de estrés previa, criterios de corte y de éxito, y vuelta atrás.

### Cambiado
- **El SLO de throughput de NetUno baja al tope del USB 2.0** (`wan:slo_throughput_mbps`, wan2 306/306). El
  2026-11-01 el adaptador de wan2 pasó de la tarjeta USB 3.0 VIA VL805, que colgaba los dos adaptadores
  (ADR-0012), a un puerto USB 2.0 de la placa. Nueve pruebas Ookla contra los tres servidores de Sleipnir
  dieron 336–346 Mbps de bajada y 331–341 de subida, sin pérdida. El tope operativo es 340/340 y el umbral
  aplica el mismo 90 % que el contrato: 306. Con 360, `WanThroughputBajo` habría saltado por el adaptador
  y no por NetUno. Se vuelve a 360 cuando wan2 vaya en la NIC PCIe de dos puertos.
- **Los proveedores tienen nombre y el SLO de throughput es su garantía** (`wan:slo_throughput_mbps`).
  `wan1` es Servitel (1000/1000 Mbps) y `wan2` es NetUno (400/400 Mbps), que sustituyó a Silverdata
  (1000/500) hacia el 2026-10-19. Los dos garantizan el 90 % del plan: los umbrales pasan de 800/800 y
  800/400 a **900/900 y 360/360**. Con el umbral viejo, `WanThroughputBajo` llevaba días disparada para wan2
  a 420 Mbps de bajada, por encima de lo contratado. Sobre los 30 días previos, los umbrales nuevos solo
  habrían alertado del 21 al 24-oct, cuando NetUno entregó 180–370 Mbps. Prueba nueva
  `tests/throughput.test.yml` (falla con las reglas de develop). El panel de throughput de Odín dibuja
  el SLO de cada WAN en vez de un umbral fijo de 800. Glosario, charter, PRD, arquitectura y despliegue
  nombran a los proveedores.
- **El balanceador da más peso a Servitel** (`deploy/host/wan-balancer.sh`). La ruta multipath pasa de 1:1 a
  **5:2**, en proporción a los planes: Servitel (wan1) vende 1000/1000 y NetUno (wan2) 400/400. Con 1:1, la
  mitad de las conexiones de la casa iban al enlace de 400, que además pierde paquetes a ráfagas desde el
  cambio de proveedor. El reparto sigue siendo por conexión (`fib_multipath_hash_policy=1`).

### Corregido
- **El MSS de los equipos desviados por PIA** (`deploy/host/pia-tunel.sh`, ADR-0009 1.1.2). La tabla
  `inet yggdrasil_pia` gana la cadena `mss`, que recorta el SYN de lo que sale por `pia0` a la MTU del túnel
  (`rt mtu`: 1380, MSS 1340). Sin ella anunciaban 1460. El 2026-10-28 el SMTP de Zitadel en Nidavellir, que
  sale por PIA, no llegaba a Resend: el saludo pasaba y el TLS se colgaba al llegar el certificado. Desde
  midgard, que no sale por el túnel, funcionaba. La ADR decía «MSS recortado» y solo lo estaba en las WAN.
  `prueba-pia.sh` pasa a 70 comprobaciones.

## [0.5.22] - 2026-10-28

**Lo que destapó el cuarto corte.** A las 18:28 del 2026-10-28 la luz se fue por cuarta vez. Al volver, el SSD de
midgard llegó tarde y `/var/lib/bifrost` no se montó: Hive pasó 77 min sin bus, Baldr dio el parte por bueno y la
alerta de la plataforma tardó 33 min.

### Añadido
- **Vigilancia de las piezas de Hive en la plataforma** (`rules/hive-alertas.yml`, con sus pruebas).
  - **`BifrostCaido`.** Blackbox, en host-mode, sondea `/healthz` de NATS en `127.0.0.1:8222` de midgard
    (job `bifrost`, módulo `http_nats_salud`). El 2026-10-28 `bifrost-nats` pasó 77 min en bucle de
    reinicios con su almacén sin montar, y `ServicioDePlataformaCaido` tardó 33 min en avisar: Thor lo veía
    sano en cada arranque y el `for` volvía a cero. La nueva avisa a los ~2 min, porque falla con la media de
    las sondas, no con una sola.
  - **`ZitadelExternoCaido`.** `https://hive-auth.higerotech.com/debug/healthz` debe responder `ok` desde
    fuera (job `zitadel_externo`, módulo `https_zitadel_salud`).
  - **El respaldo de Zitadel.** Mimir lee `hive_idp_respaldo.prom` de nidavellir (job `hive_idp_respaldo`).
    Avisan `ZitadelRespaldoAtrasado` (más de 26 h), `ZitadelRespaldoFallido` y `ZitadelRespaldoSinMetricas`.
  - **Nidavellir caído** ya lo cubría `ThorSinMetricas`. El README de `deploy/cd` añade los contenedores y
    timers de Zitadel a la configuración de Thor en nidavellir.

### Corregido
- **Baldr recupera un montaje que cayó por su dependencia y lo que corría sin él** (ADR-0011 1.1.0). En el
  corte del 2026-10-28 a las 18:28, el SSD de midgard no apareció antes de su `device-timeout` y
  `/var/lib/bifrost` quedó sin montar: `bifrost-nats` en bucle y Hive 77 min sin bus, con un parte de
  Baldr que decía que todo iba bien.
  - Reintenta también el montaje `inactive` sin trabajo en cola, no solo el `failed`. El que aún pasa su
    fsck se sigue esperando.
  - Tras recuperarlo, reinicia los contenedores que ya corrían con un bind por debajo de él.
  - Cuenta como pendiente un contenedor en bucle de reinicios o `unhealthy`.
  - El ejemplo de midgard añade `/srv/rapido`, `/var/lib/bifrost` y `/var/lib/morocota` a
    `BALDR_MONTAJES`.
  - `prueba-baldr.sh`: 72/72 (10 nuevas).

## [0.5.21] - 2026-10-28

**Baldr, el protocolo tras un apagón.** El 2026-10-28 hubo tres cortes de luz: de 7 h 47 min, 7 min y 11 min.
Tras el primero, el arranque dejó cosas mal sin que nada avisara. Baldr ya gestionó solo el segundo y el
tercero en los dos hosts, y dio el parte por push.

### Añadido
- **Baldr, el protocolo tras un apagón** (ADR-0011). Corre una vez tras cada arranque en midgard y en
  nidavellir. El apagón del 2026-10-28 (7 h 47 min) dejó unidades de arranque fallidas, un montaje del NAS
  caído con su contenedor, un respaldo lanzado antes que el NAS y un catálogo de Fáfnir sin inventarios,
  y casi nada avisó.
  - Espera a NTP, al NAS y a los montajes, y reintenta los que fallaron.
  - Reintenta las unidades `*-arranque` que no convergieron y arranca los contenedores que murieron
    durante el arranque.
  - Relanza solo los jobs declarados (`BALDR_JOBS`) que corrieron antes de tiempo o fallaron.
  - En midgard, a los 15 min, revisa las alertas y manda un push con el parte.
  - Thor publica su estado (`yggdrasil_baldr_*`); `BaldrConPendientes` y `BaldrSinTerminar` salen también
    en Hlidskjalf.
- Thor publica las unidades de systemd en `failed` y los contenedores que murieron durante el arranque.
  Avisan `UnidadFallida` y `ContenedorCaido`, sin duplicar lo que ya cubre `yggdrasil_servicio_ok`.

### Corregido
- **`yggdrasil-arranque` reintenta si el stack no converge** (`Restart=on-failure`, 5 veces en 20 min).
  Tras los apagones del 2026-10-24 y el 2026-10-28 falló porque Nornas aún no estaba sano, y nadie se
  enteró.
- La prueba de Thor ya no lee el estado real del túnel PIA ni el de Baldr cuando corre en midgard.
- `yggdrasil-baldr.sh verificar`, a mano, lee `/etc/default/yggdrasil-baldr`: sin él no verificaba nada.
  Sin una pasada previa en este arranque, calcula la ventana en vez de darla por un reinicio ordenado.
  En un host sin Mimir (`BALDR_VERIFICAR=0`) no consulta Gjallarhorn. Visto al instalarlo el 2026-10-28.
- **Baldr espera a cada montaje** (`BALDR_ESPERA_MONTAJE_S`, 5 min), no solo al NAS. En el apagón de
  las 15:22 del 2026-10-28, el WD de nidavellir pasó su fsck y montó 4 s después de que Baldr lo diera por
  perdido: un falso «sin montar» en el parte. La lectura del registro del arranque anterior tiene tope
  (`BALDR_ESPERA_REGISTRO_S`, 15 min): con el HDD de midgard saturado tardó 3,5 min. Si no termina, el
  arranque se trata como un corte sin hora de caída, en vez de dejar a Baldr colgado.
- `yggdrasil-baldr.sh verificar` se niega mientras la pasada automática sigue en marcha. Lanzado a mano a
  las 17:50 del 2026-10-28, dejó su estado en fase 5 mientras ella esperaba para verificar.
- **Hlidskjalf: ninguna fila asoma por detrás del pie de Host.** Cuando Host no cabía, el pie
  nombraba las filas tapadas, pero la primera empezaba por encima de él y se veía cortada (la
  fila «Medios» de nidavellir, 2026-10-26). Ahora esas filas se ocultan sin mover las demás, y
  solo las nombra el pie.

## [0.5.20] - 2026-10-26

### Cambiado
- **Mimir lee Bragi en nidavellir.** Bragi se muda allí (ADR-0010 de Bragi). El job `bragi` pasa de
  `bragi-metricas:9470`, en la red heimdall, a `192.168.10.2:9471` con `host="nidavellir"`. Ese
  `bragi.prom` lo sirve el httpd de Thor, que solo admite a midgard. Las alertas no cambian.

## [0.5.19] - 2026-10-26

**Fáfnir cataloga el almacenamiento de midgard y nidavellir** (ADR-0010): sabe qué hay en el NAS y en cada disco,
cuántas copias sanas tiene cada colección y qué solo vive en un disco que falla, y mueve verificando.

### Añadido
- **Fáfnir, catálogo del almacenamiento de midgard y nidavellir** (ADR-0010, `deploy/fafnir/`).
  - Inventaría cada día, en cada host, el NAS y los discos; publica el inventario en el NAS (`descargas/fafnir`), y
    midgard lo junta en un SQLite.
  - Cuenta las copias de cada colección por medio físico sano y por contenido (tamaño + huella: SHA-256 en los
    respaldos, huella rápida en los vídeos), y marca lo que solo vive en un disco que falla.
  - `fafnir.py informe` lo cuenta; `fafnir.py mover` copia verificando cada fichero y solo borra el origen con
    `--borrar-origen` y sin fallos.
  - Mimir recoge `fafnir.prom` (job `fafnir`) y avisa con `FafnirDatosEnRiesgo`, `FafnirColeccionSinCopias`,
    `FafnirInventarioViejo` y `FafnirSinCatalogo`.
  - `bootstrap-midgard.sh` lo instala en midgard (paso 5h); en nidavellir se instala a mano.
  - Pruebas: `deploy/fafnir/tests/test_fafnir.py` (18) y `fafnir-alertas.test.yml` (4 grupos).
  - Convención de nombres 0.4.0.

### Corregido
- **El inventario de Fáfnir ya no desplaza la caché de Bragi.** Leer cientos de GB llenaba la caché de páginas
  (12 GB de pico en nidavellir). `fafnir-escaneo.service` lleva `MemoryHigh=1G`: el inventario recicla su propia
  caché antes que la de los demás.

## [0.5.18] - 2026-10-25

### Corregido
- **Hlidskjalf no mostraba nidavellir mientras estaba en marcha.** El resumen pedía
  `{__name__=~"…"} or up{job="thor"}`, y `or` compara las etiquetas sin el nombre: el `up` de un host coincidía
  con su `yggdrasil_thor_timestamp_seconds` y se descartaba. Solo habría aparecido al colgarse. Ahora el `up` lleva
  la etiqueta `serie="up"` (`label_replace`). Comprobado contra el Mimir de midgard: 130 series, con los dos `up`.

## [0.5.17] - 2026-10-25

**Hlidskjalf y las alertas ven también nidavellir, y el PC desviado por PIA vuelve a resolver la casa:** Thor corre
en el segundo servidor de la LAN y avisa si se cuelga o se reinicia (ADR-0007 1.1.0); la revisión a 30 días de
la ADR-0009 queda programada.

### Añadido
- **Hlidskjalf y las alertas de Thor ven también nidavellir** (ADR-0007 1.1.0).
  - Thor corre en nidavellir con su propia configuración. Lo sirve en la LAN `yggdrasil-thor-http.service`, solo
    para midgard (`IPAddressAllow`), y Mimir lo recoge en el job `thor` con la etiqueta `host="nidavellir"`. Las
    series de midgard no cambian.
  - Métricas nuevas de Thor, en todos los hosts: `yggdrasil_arranque_timestamp_seconds` y
    `yggdrasil_cpu_temperatura_celsius`. `THOR_WANS` admite estar vacía, para un host sin balanceador.
  - Alertas nuevas: `HostReiniciado` (arranque en los últimos 15 min: apagón o cuelgue resuelto por el watchdog)
    y `ServicioDeHostCaido` (un servicio de otro host, que no tiene el vigía de midgard). Las alertas de discos,
    puntos y Thor nombran el host cuando no es midgard; las de las WAN y el espacio del NAS solo miran midgard.
  - El tablero pinta cada host como un bloque en el panel de midgard (antes «Host»): cabecera con su estado y la
    CPU, y debajo sus discos, volúmenes y servicios. Un host colgado sale «NO RESPONDE», y la cabecera de la
    página lo dice.
  - Pruebas: `prueba-thor.sh` pasa de 74 a 81 comprobaciones, `thor-alertas.test.yml` de 15 a 21 grupos y
    `hlidskjalf.test.mjs` de 23 a 27 `test()`. Los escenarios de la vista previa llevan a nidavellir.
- **Revisión a 30 días de la ADR-0009, programada.**
  - `pia-tunel.sh` cuenta las sondas por el túnel (solo con el desvío activo), las perdidas, el RTT, los
    levantamientos y los rechazos de PIA. Thor los publica como `yggdrasil_pia_sondas_total`,
    `yggdrasil_pia_sondas_perdidas_total`, `yggdrasil_pia_rtt_ms`, `yggdrasil_pia_levantamientos_total` y
    `yggdrasil_pia_rechazos_total`.
  - `deploy/cd/revisar-adr-0009.sh` aplica las condiciones de revisión de la ADR sobre 30 días de Mimir.
    - Compara con la WAN directa que menos pierde y con el mismo destino, `1.1.1.1`.
    - Propone mantener la Fase 1, pasar a la Fase 2, revertir, o esperar si faltan datos.
    - El informe llega por ntfy y se guarda en `/var/lib/yggdrasil-revisiones/`.
  - `yggdrasil-revision-adr-0009.timer` lo ejecuta el 2026-11-20 a las 09:00 (Caracas) y lo instala
    `bootstrap-midgard.sh`.
  - Seguimiento en la issue #88, del milestone «Revisión ADR-0009 (2026-11-20)».
  - Prueba nueva: `deploy/cd/tests/prueba-revision.sh`, con 21 comprobaciones.

### Corregido
- **`hlidskjalf/vista-previa.sh` restaura la URL de producción.** En la tablet, `run-as <paquete> test -f` sale con 1
  aunque el fichero exista: `probar` no medía y `cerrar` habría dejado la tablet en la vista previa. La comprobación
  va dentro de `sh -c`.
- **El PC desviado por PIA vuelve a resolver los nombres de la casa.** El DNAT del túnel llevaba todo su DNS al
  de PIA, también `casa.lan`, que PIA no conoce. Ahora `pia-tunel.sh` arranca un reenviador (un dnsmasq aparte
  en `192.168.10.1:5354`): los nombres de la casa y la inversa de la LAN van al dnsmasq de midgard, y el resto
  va al DNS de PIA por el túnel, así que el ISP sigue sin ver las consultas. Si el reenviador no arranca, el
  DNS vuelve directo al de PIA. `/etc/nftables.conf` abre el puerto 5354 solo a lo que llega por ese DNAT
  (`ct status dnat`), y `pia-tunel.service` suma `CAP_SETUID` y `CAP_SETGID`, para que dnsmasq baje a su usuario, y `CAP_KILL`,
  para vigilarlo y pararlo.
  ADR-0009 1.1.1; `prueba-pia.sh` pasa de 55 a 69 comprobaciones.

### Cambiado
- **Threat model:** DREAD de T11 (3,2) y T12 (3,8) aceptado (HITL 2026-10-21).
- **Convención de nombres 0.3.0:** nuevo mundo **Nidavellir**, el taller, para `hgtech002`, el segundo servidor de
  la LAN (192.168.10.2, alias DNS `nidavellir.casa.lan`).

## [0.5.16] - 2026-10-21

**Una WAN que pierde paquetes sale de la ruta, y el PC de Jeremi sale por PIA:** wan-balancer mide la pérdida y ya
no deja en el multipath una WAN que responde por TCP pero pierde un 20 % (ADR-0009, túnel WireGuard desde midgard).

### Añadido
- **ADR-0009 (propuesta): túnel para las llamadas.** Fase 1: WireGuard a PIA desde midgard, solo para el tráfico
  de tiempo real (Chime, Teams, Meet y Zoom), con su salida por la mejor WAN y vuelta a la salida directa si el
  túnel cae. Fase 2, solo si los datos lo piden: un VPS propio en Miami con engarde, que duplica cada paquete por
  las dos WAN, con PIA de respaldo y segunda región. Matriz PxD con cinco candidatos.
  - La medición del 2026-10-21 a seis regiones de PIA muestra que cada WAN tiene una región cercana distinta:
    wan1 está a 21 ms de Bogotá y wan2 a 33 ms de Miami.
  - La llamada de ese día ya iba por PIA desde el PC, como un único flujo UDP que el multipath puso en wan2.
  - Herramienta de solo lectura `deploy/host/medir-tuneles.sh`, en el ShellCheck del CI.
- **ADR-0009 aceptada (HITL 2026-10-21) y túnel PIA en midgard (`pia-tunel`).** Jeremi cambia el alcance de la
  Fase 1: todo el tráfico de su PC, elegido por MAC, sale por PIA, no solo las llamadas. Acepta T12 y deja de usar
  la app de PIA en el PC.
  - `deploy/host/pia-tunel.sh` y `pia-tunel.service` hacen el trabajo:
    - WireGuard `pia0` con MTU 1380.
    - Tabla propia `inet yggdrasil_pia`: marca por MAC, DNS al de PIA, IPv6 hacia fuera descartado y masquerade.
    - Reglas 87/88: la LAN y Docker siguen en local.
    - Sonda cada 5 s por el túnel: con 3 fallos los equipos salen directo y el túnel se rehace con otra clave.
  - Las credenciales viven en `/etc/yggdrasil-pia.env` (root 600) y las escribe Jeremi. Usuario, contraseña,
    token y clave privada llegan por descriptor, nunca como argumento ni al journal.
  - Prueba nueva `deploy/host/tests/prueba-pia.sh`, 48 comprobaciones más `nft -c` de la tabla real en el CI.
  - `install-host.sh` instala el túnel y el certificado de PIA, y solo arranca el servicio si existen las
    credenciales.
- **Thor publica el estado del túnel** (`yggdrasil_pia_*`) y vigila `pia-tunel.service`. Alertas nuevas
  `TunelPiaSinDesvio` y `TunelPiaCaido`, con dos grupos nuevos en `thor-alertas.test.yml`.
- **Threat model:** T11 (credenciales de PIA en midgard) y T12 (PIA ve los metadatos del PC, riesgo aceptado),
  con puntuaciones propuestas. `data-classification.md` añade las credenciales, el token, la clave y los
  metadatos.

### Cambiado
- **`wan-balancer` saca una WAN que pierde paquetes, aunque responda por TCP.** Del 19 al 21 de octubre wan2
  perdía un 15-30 % de los ping y solo fallaba el 2 % de las comprobaciones HTTPS. Nunca sumaba 3 fallos
  seguidos, así que se quedó en el multipath con la mitad de los flujos de la casa, una llamada de Slack entre
  ellos.
  - **Ventana de pérdida:** en cada chequeo, un ping a cada objetivo ICMP de Heimdall. La WAN sale si pierde
    ≥ 3 de 48 en 2 min, contando los dos mejores objetivos, y vuelve con ≤ 1 y la ventana llena.
  - **Menos tolerancia:** sale con 2 fallos TCP seguidos (eran 3) y vuelve con 6 aciertos (eran 3).
  - **Las dos fuera:** la ruta va por la menos mala, en vez de conservar la última. Cuatro veces un corte de
    segundos en wan1 había mandado la casa entera por wan2.
  - Umbrales calibrados con 7 días de sondas de Heimdall. Prueba nueva `deploy/host/tests/prueba-perdida.sh`
    en el CI; detalle en `deploy/host/README.md`.
- **`WanSanaFueraDeRuta`** no avisa de una WAN que el balanceador saca por pérdida: exige 15 min sin pérdida
  ≥ 1 % antes de contar los 10 min (grupo nuevo en `thor-alertas.test.yml`).

### Corregido
- `inventario-pruebas.md`: las referencias de línea a `validar-configs.yml` estaban desfasadas desde la 0.5.14.

## [0.5.15] - 2026-10-19

**Andvari vigilado:** un Andvari sellado, o cualquier contenedor de `/srv/infra` caído (Andvari, Bifröst, Hermod),
avisa ahora por Mimir. Hliðskjálf muestra los tres.

### Añadido
- **Vigilancia de Andvari y del resto de `/srv/infra`.** Hasta ahora, un Andvari sellado no avisaba a nadie.
  - **Thor** vigila los contenedores de `THOR_CONTENEDORES` (`andvari-openbao`, `bifrost-nats` y `hermod-rabbitmq`),
    aunque no sean del proyecto, y publica si Andvari está sellado (`yggdrasil_andvari_sellado`, con `bao status`).
  - **Mimir** avisa con `AndvariSellado` (crítica, 2 min): sin Andvari, el gateway responde 503 a todo lo cifrado.
    Avisa también con `ServicioDePlataformaCaido` (crítica, 5 min), que no se repite con un Andvari sellado.
  - **Hliðskjálf** muestra los tres. Con esto, `bifrost-nats` sale por fin en el tablero.
  - **Pruebas:** en `prueba-thor.sh`, un contenedor de fuera que no existe, el sello abierto, el sello cerrado
    aunque `bao status` salga con 2, y que sin respuesta no se publique nada. Hay además pruebas de `promtool` para
    las dos alertas.

## [0.5.14] - 2026-10-19

**Saga, el almacén de trazas de la plataforma** (Grafana Tempo 3.1, ADR-0008): 15 días en el SSD, consultadas
desde Odín, con una red propia para quien envía trazas. Abre el Gate 4 con su checklist y la fase 05 documentada.

### Añadido
- **Saga, el almacén de trazas de la plataforma (ADR-0008).** Es Grafana Tempo 3.1.0 en modo monolítico.
  - **Qué recibe y dónde guarda:** recibe OTLP/HTTP y guarda 15 días en el SSD (`/srv/rapido/saga`).
  - **Si falta el SSD:** sin él montado, Saga no arranca en vez de escribir en el HDD. El compose monta el directorio
    sin `create_host_path`, y `bootstrap-midgard.sh` solo lo crea si `/srv/rapido` está montado.
  - **Redes:** no publica puertos. Los emisores entran por una red propia, `yggdrasil_saga`, que no alcanza a Mimir
    ni a Odín. Odín la consulta y Mimir la lee por `heimdall`.
  - **Endurecida como el resto:** `read_only`, sin capacidades y con `mem_limit: 512m`, con `automemlimit`.
  - **En Odín:** la fuente de datos `Saga`, provisionada.
  - **Vigilancia:** el job `saga` de Mimir y la alerta `SagaCaida` (warning, 5 min), con su prueba de `promtool`.
  - **En el CI:** `tempo -config.verify` y Trivy sobre la imagen.
  - **Probado en local:** un span del gateway llegó por OTLP y se recuperó por su id. La fuente de datos de Odín
    pasó su comprobación. En reposo usa 21 MiB.
- **Gate 4 abierto y fase 05 documentada.** Nuevos documentos:
  - `.ai-dlc/gates/gate-4-deployment.md`, el checklist, en curso;
  - `docs/05-deployment/deployment.md`, con C4 Deployment, pipeline y sus controles de seguridad,
    rollback, runbook de recuperación e historial de despliegues;
  - `docs/04-testing/inventario-pruebas.md`, con todas las pruebas automatizadas y manuales vigentes,
    su trazabilidad y sus huecos.

  Salen de una auditoría documental del repositorio (con Fable), revisada contra el código.
- **Vista previa de Hliðskjálf en la tablet real** (`hlidskjalf/vista-previa.py` y `vista-previa.sh`).
  Sirve la página en desarrollo por `adb reverse`, con escenarios fijos en `hlidskjalf/escenarios/`
  (normal, wan2 caída, estrés y extremo). Un medidor en la página informa de cada fila recortada,
  tapada o fuera de la pantalla, y `probar` sale con 1 si se pierde algo. La URL de producción de la
  tablet se guarda y se restaura con `run-as`, sin imprimir el token. Es la herramienta con la que se
  midió la 0.5.13. El CI pasa ShellCheck al script y valida los escenarios.

### Cambiado
- **Documentación coherente con la v0.5.13** (auditoría documental del 2026-10-19). Los documentos
  de diseño y requisitos describían Gate 1 y no lo construido después. Ahora:
  - **Arquitectura y PRD.** El C4 incluye Thor, Bragi, ntfy y el host. Los objetivos de sondeo son 3
    ICMP cada 5 s y 3 TCP+TLS cada 15 s, y el quórum de caída es solo TLS. Las tablas recogen las
    alertas de Thor y Bragi y las recording rules que faltaban. RF04 adopta el SLO de alertado
    aceptado en Gate 3.
  - **ADR.** Notas de revisión en 0001-0006: Fenrir se integró y salió en la 0.5.3, sin el usuario
    `frigate`; ADR-0005 supersede el CD de ADR-0002; blackbox sin `NET_RAW`; 1880 y 1883 publicados.
  - **Threat model.** El DFD suma Thor, el NAS, ntfy, la tablet y `sync-host`. Se proponen T7-T10
    (bind mount del clon, respaldo con secretos, tema de ntfy, datos del host), con su DREAD
    pendiente de HITL. La clasificación de datos tiene sus filas.
  - **Cifras.** La suma de `mem_limit` es 1680 MB con Thor, y la RAM media de TA-12, 406 MiB.
  - **Nombres.** El repo del NVR es `higerotech/fenrir`. `naming.md` registra Bifröst, Hermod,
    Andvari y Bragi como servicios hermanos y deja anotado el doble uso de «Bifröst».
  - **Otros.** `repo-history.md` se regeneró: tenía 3 tags y ahora tiene 27. Las cabeceras de los
    gates quedan con su versión. `deploy/README.md` y `deploy/cd/README.md` están al día; el push de
    Nornas sí está conectado.
  - **`THROUGHPUT_RECEIVER=nornas` por defecto** en `.env.example`. Con `nulo`, una instalación nueva
    dejaba `WanThroughputBajo` en silencio. midgard ya usaba `nornas`.
- **DREAD de T7-T10 aceptado** (HITL del 2026-10-19). En T7 y T8 se corrigen las columnas de daño
  y reproducibilidad, que estaban intercambiadas; la media no cambia. El threat model añade
  «Detección en operación»: la señal de Thor y la alerta con que se medirá cada amenaza durante el
  uso. Están por implementar, y las puntuaciones se revisarán con 30 días de datos. El Gate 4 lo
  recoge como ítem pendiente.
- **Pendientes que la auditoría deja anotados** (van en PR aparte):
  - el jitter de RF01, que se implementa;
  - el umbral fijo de 800 del panel de throughput de Odín;
  - `SondaCaida`, que no cubre las sondas del hogar.

## [0.5.13] - 2026-10-19

**Hliðskjálf no pierde información en la tablet:** las alertas activas se ven siempre y, con varios
problemas a la vez, nada queda tapado sin avisar. Nombra los respaldos de Hermod y Andvari y avisa de
la batería de la tablet.

### Añadido
- **Hliðskjálf nombra los respaldos de Hermod y Andvari.** Thor ya publica los cuatro respaldos de midgard:
  Yggdrasil, Bifröst, Hermod y Andvari. Un respaldo sin nombre propio en el tablero sale con la inicial en
  mayúscula. El ejemplo de `/etc/default/yggdrasil-thor` del README trae sus respaldos y unidades.
- **Aviso de batería de la tablet en la cabecera**: si no carga, si baja con el cable puesto o si queda
  por debajo del 20 %. El WebView da `charging` con cualquier cosa enchufada: el 2026-10-19, con el USB del
  PC, decía «cargando» mientras bajaba del 17 al 15 %.

### Corregido
- **Las alertas activas no se veían en Hliðskjálf.** Con el SSD, los cuatro respaldos y 26 servicios, Host
  y Servicios llenaban la pantalla de 1280×800 y el panel de alertas, que solo recibía el alto sobrante,
  quedaba en 30 px: con `WanCaida` de wan2 activa, la tablet solo enseñaba el título. Ahora las alertas
  toman el alto de su contenido (tres como mucho, y una línea «y N alertas más») y Host se recorta por
  abajo. Para que quepa todo, las unidades del host en orden se resumen en una ficha (las que fallan
  siguen con su nombre en rojo), los respaldos van en una fila y los discos se rotulan «HDD sda».
- **Hliðskjálf ya no pierde información cuando hay varios problemas a la vez.** Probado en la tablet
  con cinco alertas, errores del SSD, el NAS al 2,8 %, un respaldo atrasado, Thor sin datos y once
  servicios caídos: antes Host perdía cuatro filas sin avisar, justo las que estaban mal. Ahora los
  respaldos tienen panel propio bajo las WAN, la frescura de Thor va en el título de Host y el detalle de
  cada disco solo nombra los contadores que no están a cero. Si aun así no cabe, Host junta lo sano en
  una fila «En orden», las alertas pasan a una línea, y un pie nombra lo que quede tapado. La línea
  «y N alertas más» dice cuáles son.
- **Una WAN caída enseñaba «0,0 ms» y velocidades vacías.** Ahora dice desde cuándo está caída, con la
  hora de su `WanCaida`, y deja la latencia y la pérdida en «—».

## [0.5.12] - 2026-10-19

**Thor y Hliðskjálf vigilan el SSD de datos de midgard y el respaldo de Bifröst**, y el segundo
despliegue de una release deja de recrear Sleipnir, Thor y sync.

### Añadido
- **Thor y Hliðskjálf vigilan el SSD de datos de midgard y el respaldo de Bifröst.** El SSD se cayó
  del bus el 2026-10-19 con SMART limpio: `smartctl` no lo habría visto.
  - **Errores del kernel por disco:** `yggdrasil_disco_errores_kernel_15m` cuenta los errores del
    enlace SATA del puerto del disco y los de E/S y ext4 del dispositivo. Probado contra el
    registro real del incidente: 55 líneas.
  - **Tipo de disco:** `yggdrasil_disco_rotacional` dice si es mecánico o SSD.
  - **Varios respaldos:** `yggdrasil_respaldo_ultimo_exito_timestamp_seconds` lleva ahora la etiqueta
    `respaldo`, uno por cada entrada de `THOR_RESPALDOS`.
  - **Alertas nuevas:** `DiscoErroresKernel` (crítica), `PuntoNoMontado` (crítica, para el SSD) y
    `RespaldoAtrasado` (30 h).
  - **Configuración del host:** la unidad lee `/etc/default/yggdrasil-thor` (discos, puntos,
    unidades y respaldos), que queda fuera del repositorio público. `THOR_DISCOS` admite rutas
    `by-id`.
  - **Hliðskjálf:** cada disco sale con su tipo, y en rojo si el kernel registra errores de su
    enlace. `/srv/rapido` se llama «SSD» y hay una fila por respaldo. El resumen conserva `respaldo`
    para la tablet que aún tenga el tablero viejo, y lee como `yggdrasil` la serie sin etiqueta de
    un Thor anterior.

### Corregido
- **El segundo despliegue de una release ya no recrea Sleipnir, Thor ni sync.** Cuando un commit
  cambia el Compose, el job `redespliegue` relanza `build` para que el receptor despliegue otra vez
  con el Compose nuevo. Ese relanzamiento reconstruía las imágenes y, como el build no es
  reproducible (las etiquetas OCI llevan la fecha), subía otro digest con el mismo tag `sha-<7>`.
  El receptor lo descargaba y recreaba todos los contenedores de esas imágenes.
  - **Cuándo pasó:** en las releases 0.5.8, 0.5.9 y 0.5.11.
  - **Efecto en la 0.5.11:** Sleipnir midió wan1 dos veces seguidas y `WanDegradada` llegó a
    `pending`.

  `build` comprueba ahora si la imagen del commit ya está en GHCR y, si está, no la reconstruye.
  El segundo despliegue solo recrea los servicios cuya configuración cambió.

## [0.5.11] - 2026-10-18

**Dos correcciones.** Thor deja de contar como servicios caídos los nombres temporales que Compose
pone durante un despliegue, y Sleipnir vuelve a medir con `speedtest-cli` e `iperf3`.

### Corregido
- **Thor ya no publica como caídos los contenedores que Compose renombra al recrear.** Durante
  un despliegue, Compose renombra el contenedor viejo a `<12 hex del id>_<nombre>` mientras
  levanta el nuevo. Una pasada de Thor en ese momento (v0.5.10, 2026-10-17) los publicó como
  servicios, y Hlidskjalf enseñó «4 servicios caídos» durante un minuto, dos de ellos
  inexistentes. Los otros dos, Ratatosk y Nornas, sí estaban recreándose. Thor descarta esos
  nombres temporales y `prueba-thor.sh` tiene el caso.
- **Sleipnir vuelve a medir en los modos `speedtest` e `iperf3`.** El hotfix 0.4.5 borró
  `medir_speedtest` y `medir_iperf3` al reescribir `medir_ookla`. Desde entonces esos dos modos
  fallaban en cada ciclo con `not found` y publicaban `medicion_ok=0`. midgard mide con `ookla`
  y no se vio afectado. Las dos funciones vuelven con dos correcciones:
  - **iperf3 ya no publica una latencia de 0 ms inventada.** No la mide, así que no publica
    `wan_throughput_latencia_ms`.
  - **Un fallo de iperf3 se detecta.** Antes el `|| return 1` miraba el estado de `jq`, no el de
    iperf3, y el error del servidor (por ejemplo, «server is busy») llega ahora al log.

  `IPERF3_SERVER` acepta `host:puerto`. Un `SLEIPNIR_MODO` desconocido ya no cae a `ookla` en
  silencio: no mide y lo dice en el log. La prueba nueva `deploy/sleipnir/tests/prueba-sleipnir.sh`
  corre el script entero en los tres modos y está en el CI.

## [0.5.10] - 2026-10-17

**Pérdida de WAN sin falsas alarmas.** La pérdida de cada WAN es la mediana de tres objetivos, así
que un destino que descarta ping ya no la infla, y la tablet distingue la pérdida que provoca la
medición de velocidad de Sleipnir.

### Cambiado
- **La pérdida de una WAN es la mediana de tres objetivos, no la media de dos.** Las sondas ICMP
  suman 208.67.222.222 (OpenDNS) a 1.1.1.1 y 8.8.8.8, y `wan:perdida_pct:5m` toma la mediana.
  Google descarta a ratos el ping a 8.8.8.8, aunque por TLS responde al 99,8 %. Con la media,
  wan1 sumó en 7 días 838 minutos de pérdida ≥ 1 % y salía en ámbar sin estar mal. La pérdida
  de un solo destino ya no cuenta como pérdida del enlace.
  - Por qué no basta con el mejor objetivo: perdía sensibilidad. Con un 5 % de pérdida real, la
    alerta disparaba en el 73 % de las simulaciones, frente al 94 % de la media. La mediana de
    tres dispara en el 97 %.
  - Se mantiene lo de TA-05: un objetivo caído del todo sigue fuera del cálculo. Si caen los
    tres, no hay serie y decide `WanCaida`, como antes.
  - Efecto en la latencia: es la media de los objetivos, y 208.67.222.222 queda a ~59 ms por
    wan1. La latencia de wan1 sube ~6 ms el día del cambio sin que el enlace cambie.
- Mimir lee Sleipnir cada 15 s en vez de cada 60 s, para que la marca de medición en curso
  llegue a tiempo.

### Añadido
- **Hlidskjalf distingue la pérdida que provoca Sleipnir.** Sleipnir satura el enlace unos 70 s
  al medir la velocidad, y las sondas ven pérdida y más latencia. Ahora publica
  `wan_throughput_medicion_en_curso{wan}` mientras mide. La tarjeta de esa WAN muestra
  «Sleipnir midiendo» y luego «tras medir la velocidad» durante los 5 min y medio en que la
  ventana arrastra la prueba, sin ponerse en ámbar por pérdida ni latencia. Una caída o una WAN
  fuera de la ruta se siguen viendo igual. Fue lo que la tablet enseñó como un 5 % en wan2 el
  2026-10-17 a las 00:28 UTC.

### Pruebas
- Nuevo `deploy/prometheus/tests/perdida.test.yml` en el CI, con cuatro casos:
  - un objetivo que pierde el 20 % no mueve la pérdida;
  - la pérdida real en los tres objetivos se ve entera;
  - un objetivo bloqueado (TA-05) no cuenta;
  - con los tres caídos no hay serie.
- La pérdida de Sleipnir en la tablet tiene su prueba de Node.

## [0.5.9] - 2026-10-16

**Hlidskjalf, el tablero de pared.** Una tablet en la pared muestra el estado de midgard: WAN,
alertas activas, salud del host y servicios, servido por Nornas con un token de solo lectura.

### Añadido
- **Hlidskjalf, el tablero de pared** (ADR-0007). Una Galaxy Tab 2 (Android 7.1, WebView
  Chromium 81, 1 GB de RAM) enseña de un vistazo el estado de midgard: cada WAN (en línea, en la
  ruta del balanceador, latencia, pérdida, última medición frente al SLO y disponibilidad de
  30 días), las alertas activas, la salud del host (disco, `/`, NAS y último respaldo) y los
  servicios del stack. La cabecera resume el peor estado, y si la tablet pierde la conexión la
  cabecera pasa a rojo y los datos se atenúan.
  - Nornas sirve la página (`GET /hlidskjalf/`, CSP por hash, sin dependencias) y el resumen
    (`GET /hlidskjalf/resumen`), que arma con **una** consulta instantánea a Mimir y las alertas
    activas de Gjallarhorn por la red interna: sin puertos nuevos y sin publicar Mimir.
  - El resumen exige `HLIDSKJALF_TOKEN`, un token de **solo lectura** distinto del del webhook;
    sin él, o con menos de 32 caracteres, responde 503.
  - `hlidskjalf/`: app Android kiosco (WebView a pantalla completa, pantalla siempre encendida,
    arranque con la tablet, opcionalmente pantalla de inicio). `construir.sh` la compila sin Gradle
    e `instalar.sh` la instala por adb y escribe la URL con el token por la entrada estándar, sin
    que pase por la línea de órdenes de ningún proceso.
  - Pruebas: `deploy/nornas/tests/hlidskjalf.test.mjs` (autorización, resumen con fuentes caídas,
    escape de HTML, CSP del flujo generado) y un job de CI que compila el APK.
- **Thor publica el estado de los servicios y el último respaldo** (`yggdrasil_servicio_ok`,
  `yggdrasil_respaldo_ultimo_exito_timestamp_seconds`), con el inventario del vigía de servicios.
  Solo se publican: el aviso sigue siendo del vigía, que no depende de la cadena de alertas.

### Cambiado
- `nornas-init` reemplaza todas las pestañas del fichero del flujo (Heimdall y Hlidskjalf), no
  solo la de Heimdall.
- `settings.js` de Nornas da a los nodos function dos funciones concretas, `consultarJson` (GET
  con tiempo máximo) y `secretoIgual` (comparación en tiempo constante), sin abrir
  `functionExternalModules`.

## [0.5.8] - 2026-10-16

**Métricas del host y paneles de 30 días que vuelven a tener datos.** Recoge la revisión de
Heimdall del 2026-10-16: Thor vigila el disco, el NAS y la ruta del balanceador, y las reglas de
SLO y disponibilidad vuelven a producir series.

### Añadido
- **Thor: métricas del host en Heimdall.** `yggdrasil-thor.timer` publica cada minuto el SMART del
  disco de midgard, el espacio de `/` y del NAS de respaldos y qué WAN tiene `wan-balancer` en la
  ruta; el servicio `thor` (httpd de la imagen de Sleipnir, solo en la red `heimdall`) lo sirve a
  Mimir. Nueve alertas en `rules/thor-alertas.yml`, entregadas por Nornas a ntfy:
  - **discrepancia con el balanceador** (acción 6 del RCA del 2026-10-06): `WanSanaFueraDeRuta`
    y `WanCaidaEnRuta`, 10 min, sin disparar cuando caen las dos WAN;
  - **disco**: `DiscoEmpeora` (sube un atributo de fallo en 24 h; los pendientes pasaron de 8 a
    16 entre el 5 y el 16 de octubre), `DiscoErroresDeCable` y `DiscoSmartFalla`;
  - **NAS** (96 % el 2026-10-16): `NasSeLlena` (tendencia de 7 días, lleno en < 14),
    `NasEspacioCritico` (< 3 %) y `NasNoMontado`;
  - `ThorSinMetricas`.
  Thor sustituye la reserva de `naming.md` para métricas del host. Pruebas: `prueba-thor.sh`
  (recolector con dobles) y `promtool test rules` de las nueve alertas.

### Cambiado
- **Nornas avisa de las discrepancias con el balanceador**: las alertas con etiqueta `wan` solo
  generaban push si el traductor las conocía por nombre.

### Corregido
- **Las reglas de 5 min dejaban sus series vacías.** Prometheus guarda la muestra de cada
  evaluación con la hora del hueco alineado del grupo y, si la evaluación arranca un instante
  antes, usa el anterior: con `interval: 5m` cada muestra nacía con más de 5 min de antigüedad,
  fuera del `lookback-delta`, y toda consulta instantánea salía vacía. Visto en midgard el
  2026-10-16 (la evaluación de las 15:59:20 se guardó como 15:54:21): los paneles «Disponibilidad
  30 días» de Odín sin datos y **`WanThroughputBajo` ciega**, porque comparaba contra un
  `wan:slo_throughput_mbps` vacío y su `for: 12h` se reiniciaba sin llegar nunca; esa semana la
  subida de wan2 bajó a 102 Mbps con un SLO de 400. El 2026-10-05 funcionaba: la alineación
  cambió con algún reinicio. Los grupos `heimdall_slo_throughput` y `heimdall_disponibilidad_30d`
  pasan a `interval: 1m`, y `deploy/prometheus/tests/intervalos.py` exige en el CI que dos
  intervalos de cualquier grupo quepan en el lookback.

## [0.5.7] - 2026-10-06

**Configuraciones renderizadas que siempre llegan al contenedor.** Hotfix del despliegue de la
`0.5.6`, que dio una `WanCaida` falsa de wan1 porque blackbox seguía leyendo una configuración
vieja.

### Corregido
- **blackbox y alertmanager montan su directorio de configuración, no el fichero.** Con
  `blackbox.yml` montado suelto, cualquier reemplazo atómico (`sed -i`, un editor, `git`) crea un
  inodo nuevo que el contenedor no ve, y las recargas siguen leyendo la versión vieja. El
  2026-10-06 un `sed -i` hecho en una prueba del guardián dejó a blackbox con la configuración de
  antes de la 0.5.6: ni las reconciliaciones del guardián ni el despliegue le llegaban, y la regla
  nueva de `wan:up` dio una `WanCaida{wan=wan1}` falsa durante 7 min. Es el mismo fallo que se
  corrigió para Prometheus en la 0.4.2. `deploy/tests/prueba-montaje-config.sh` (CI) lo reproduce
  con blackbox real y un control negativo con el fichero montado suelto.

## [0.5.6] - 2026-10-06

**Respaldo, avisos y una salud de WAN que mira TCP.** Recoge la revisión del 2026-10-05/06:
Yggdrasil no tenía respaldo, ninguna alerta llegaba a un teléfono y el incidente de wan2 del
2026-10-06 destapó tres fallos de criterio (sondas que no se reconciliaban, un único destino de
salud por WAN y ping que votaba con TCP roto).

### Añadido
- **Nornas publica las alertas en ntfy.** La salida push del flujo era un nodo `debug` también en
  producción: ninguna alerta de Heimdall llegaba a un teléfono. Ahora publica en el tema de
  `NTFY_URL` (vacía = sin push) por la API JSON de ntfy, que conserva las tildes de los títulos.
  Prioridad según la severidad (`critical` 4, `warning` 3) y la recuperación en 2.
- **Pruebas del flujo de Nornas** (`deploy/nornas/tests/`, `node --test` en el CI): avisos únicos,
  resoluciones, contrato MQTT de `WanCaida` y formato de ntfy, sin filtrar el tema.

- **Avisos por ntfy del respaldo nocturno.** Push inmediato si el respaldo falla (`OnFailure=`) y
  un vigía a las 08:00 hora de la casa que avisa si el último éxito tiene más de 26 h, para cubrir
  un temporizador que no se dispara. Va directo del host a ntfy, con el mismo tema que los avisos
  SMART (`/etc/yggdrasil-aviso.env` enlaza a `/etc/smartd-aviso.env`): la salida push de Nornas
  sigue sin conectar en producción, y el aviso no debe depender del stack que respalda.
- **Respaldo nocturno al NAS.** Hasta ahora Yggdrasil no tenía respaldo, y vive en un HDD con
  sectores pendientes y errores incorregibles. `yggdrasil-respaldo.timer` (22:30 hora de la casa,
  `Persistent=true`) archiva los seis volúmenes, el despliegue con su `.env` y la configuración
  del router en `/mnt/nas/respaldos/yggdrasil`, comprueba la suma en el NAS y conserva 14 días.
  Mimir y Odin se congelan unos 5 s para copiar una TSDB y una SQLite consistentes. Lo instala
  `bootstrap-midgard.sh` (paso 5c).
- **Observabilidad de Bragi en Heimdall** (ADR-0009 de `higerotech/bragi`): job `bragi` contra
  `bragi-metricas:9470` por la red `heimdall`, sin puertos publicados, y `rules/bragi-alertas.yml`
  con 8 alertas (caída en LAN y desde fuera, métricas ausentes, respaldo atrasado, transcodes,
  CPU anómala, memoria, y transcode coincidente con una WAN degradada). La especificación y sus
  pruebas unitarias viven en Bragi; aquí va una copia. Sin etiqueta `wan`, Nornas las entrega
  como aviso push sin cambios.
- **Bragi** reservado en `naming.md` para el servidor de medios Jellyfin, que vive en su propio repositorio (`higerotech/bragi`) por el mismo motivo que Fenrir: presupuesto de recursos y ciclo de vida propios.
- **Vigía de servicios.** `yggdrasil-vigia-servicios.timer` comprueba cada minuto los servicios
  permanentes del Compose (sacados del propio `docker-compose.yml`) y las unidades del host de las
  que depende el proyecto, y avisa por ntfy cuando uno sale de línea y cuando vuelve: dos fallos
  seguidos, un push por pasada, recordatorio cada 6 h, nada en los 10 min tras arrancar y solo
  Docker si cae Docker. Va directo del host a ntfy porque entre los vigilados está la propia
  cadena de alertas (Mimir, Gjallarhorn, Nornas). 21 pruebas con dobles en el CI.

### Cambiado
- **Un push por episodio de alerta.** Gjallarhorn reenvía el grupo entero en cada cambio y cada
  4 h, y Nornas avisaba de todas las alertas firing de cada lote. Ahora recuerda la huella de lo
  ya avisado y la olvida al resolverse (o a los 7 días, como recordatorio). Las alertas sin WAN,
  como las de Bragi, avisan también de su resolución.
- **Salud de cada WAN por mayoría de destinos TCP, igual en el balanceador, el guardián y
  Heimdall.** `wan-balancer` y `wan-watchdog` comprobaban un único ping por WAN (1.1.1.1 /
  1.0.0.1), y `wan:up` contaba 2 ICMP + 1 TLS. El 2026-10-06 el ISP2 dejó de llegar a 1.0.0.1
  (wan2 salió entera del multipath mientras Heimdall la veía sana) y, además, tenía un agujero
  negro de MTU y TCP roto hacia parte de internet mientras los ping pasaban. Ahora los tres
  deciden con la mayoría de tres comprobaciones HTTPS reales (www.gstatic.com, 1.1.1.1:443 y
  8.8.8.8:443): una WAN con ping y sin TCP queda fuera. Las sondas ICMP siguen midiendo pérdida y
  latencia. Las sondas TLS por WAN ya no fijan `server_name`: cada destino se verifica con su
  certificado (los de 1.1.1.1 y 8.8.8.8 llevan la IP como SAN). Pruebas: `promtool test rules`
  de `wan:up` con el caso del 2026-10-06 y `deploy/host/tests/prueba-quorum.sh`, que además
  exige que los tres usen los mismos destinos.

### Corregido
- **La reconciliación de sondas del guardián nunca funcionó en midgard.** `wan-watchdog.service`
  lleva `ProtectSystem=strict` sin `ReadWritePaths`, así que `/srv` era de solo lectura y
  `render.sh` no podía reescribir `blackbox.yml`. La primera vez que hizo falta, el 2026-10-06 tras
  un cambio de IP de wan2, el render falló, se agotó el cupo de remedios y `WanCaida{wan=wan2}`
  siguió disparada siendo falsa hasta arreglarlo a mano. La unidad abre ahora solo `blackbox/` y
  `alertmanager/`; el guardián llama a `render.sh --sin-recarga` (la recarga ya la hace él) y
  registra el motivo si el render falla, que antes iba a `/dev/null`.
- **Prueba de regresión en el CI**: `deploy/host/tests/prueba-sandbox-guardian.sh` ejecuta el
  render con las directivas de sandbox leídas de la propia unidad, con un control negativo que
  exige que falle sin `ReadWritePaths`. Ninguna prueba lo veía porque el CI ejecutaba `render.sh`
  fuera de systemd.

### Nota de operación
- **Recorte de MSS en `/etc/nftables.conf` de midgard** (fuera de este repo, 2026-10-06): la regla
  de clamp estaba al final de `chain forward`, detrás de los `accept`, y no se aplicaba nunca.
  Ahora va en cadenas `mangle` propias para la casa y para el host, con MSS fijo de 1440 en wan2
  por el agujero negro de MTU del ISP2. Detalle y comprobación en `deploy/host/README.md`.

## [0.5.5] - 2026-09-18

**Reglas de enrutamiento y sondas que se reconcilian solas.** Continúa la revisión del appliance
iniciada en la `0.5.4`, cerrando los casos restantes del mismo patrón: configuración que se aplica
una vez y nunca vuelve a comprobarse.

### Corregido
- **`wan-balancer` dejaba reglas de origen huérfanas en cada renovación de DHCP.** `setup_tables` borraba solo la regla de la IP **vigente** antes de reañadirla, así que las de IPs anteriores sobrevivían indefinidamente. Ocurrió el 2026-09-17: wan2 pasó de `192.168.2.8` a `.7` al recuperar carrier y las dos reglas quedaron conviviendo. Inofensivo mientras nadie tenga la IP vieja, pero si el ISP se la reasigna a otro equipo de esa red su tráfico saldría por esa WAN sin motivo, y se acumula una por renovación. `podar_reglas_origen` barre las reglas `from X lookup <tabla>` de una prioridad cuyo `X` ya no esté vigente; solo mira reglas con selector `from <dirección>`, de modo que las de `fwmark` (95) y los anclajes de clientes (90) quedan intactas.
- **IPv6 estaba peor: `setup_tables_v6` solo añadía reglas, nunca borraba.** Como `ip rule add` admite duplicados, se habría acumulado una regla idéntica **por cada vuelta del bucle, es decir cada 5 s**. Estaba dormido porque netplan lleva `dhcp6: false` y `accept-ra: false`, pero la bomba estaba puesta para el día que se active IPv6. Ahora calcula los prefijos vigentes una vez, poda los que ya no están en `lan` y borra antes de añadir.
- **Se retira el anclaje muerto de `192.168.10.21` a wan2.** Apuntaba a la MAC del NAS, pero esa MAC tiene IP fija configurada en el propio equipo (`dhcp_enable=0`, `192.168.10.30/24`) y el pool DHCP empieza en `.50`, así que **nadie tenía ni podía tener la `.21`**. La regla existía en el kernel sin coincidir con un solo paquete y el NAS nunca salió por wan2 como el anclaje pretendía. Decisión del owner: ya no aplica.

### Añadido
- **El guardián reconcilia la IP de las sondas de Heimdall.** Las sondas de blackbox llevan la IP de cada WAN **fija** en `blackbox.yml`, que solo se regenera al desplegar. Si DHCP le cambia la IP a una WAN entre despliegues, sus sondas quedan atadas a una dirección que ya no existe y fallan con `bind: Cannot assign requested address` **hasta el siguiente despliegue**; `wan-balancer` no se entera del problema porque él lee la IP en vivo. El 2026-09-17 eso mantuvo **`WanCaida{wan=wan2}` disparada 5 h 18 min siendo falso positivo**, con wan2 perfectamente sana. `reconciliar_sondas` compara cada minuto la IP viva de cada WAN con la escrita en `blackbox.yml` y, si difieren, ejecuta `render.sh` y recarga blackbox. **Corre siempre, también con la ruta y el DNS perfectos**, porque ese desfase se produce justo en ese escenario y la salida temprana del camino feliz nunca lo alcanzaría; por eso el `flock` pasa a tomarse antes de esa salida.
- `wan-watchdog.sh --estado` muestra ahora, por WAN, la IP viva frente a la de la configuración.

### Nota de operación
- El acoplamiento del guardián con Yggdrasil es deliberadamente flojo: las rutas salen por variables de entorno (`BLACKBOX_YML`, `RENDER_SH`, `RENDER_USER`) y, si los ficheros no existen, la reconciliación se salta en silencio. Aun así, `deploy/host/` es código de router que ahora conoce la disposición de Yggdrasil; lo correcto por ADR-0004 sería un temporizador propio del lado de Yggdrasil. Queda anotado como deuda consciente.

## [0.5.4] - 2026-09-17

**Resultado de la revisión completa del appliance del 2026-09-16/17.** Dos puntos ciegos de
monitorización, la causa raíz de un corte de 7 h y la corrección de una premisa errónea del SLO
de throughput.

> **Nota de versionado.** Se corta como *patch* aunque añade funcionalidad —sondas nuevas, una
> alerta nueva y un servicio de systemd nuevo—, que por SemVer estricto sería un *minor*.
> Decisión del owner (2026-09-17) para no gastar el `0.6.0`, que el proyecto reserva al cierre
> de Gate 4 por el mapeo gate→minor. Queda anotado aquí para que la desviación sea deliberada
> y no un descuido.

### Añadido
- **Sondas de la ruta real del hogar y alerta `HogarSinRuta`.** Las sondas por WAN fijan IP de origen, así que viajan por las tablas `wan1`/`wan2` que `wan-balancer` mantiene con default propio, y **ninguna pasa por `main`**, que es por donde salen la LAN, dnsmasq y los contenedores. El 2026-09-12, de 06:20 a 13:25 UTC, `main` se quedó sin ruta utilizable (dockerd: `dial udp 1.1.1.1:53: connect: network is unreachable`): **la casa estuvo 7 h sin internet, `hogar:up` valió 1 todo el rato y no se disparó ninguna alerta**. Se añaden los módulos `icmp_hogar` y `tls_hogar` (sin `source_ip_address`), los jobs `hogar_icmp`/`hogar_tls`, la recording rule `hogar:ruta_up` con el mismo quórum que `wan:up` (2 de 3), su disponibilidad a 30 días y la alerta `HogarSinRuta` (critical, `for: 2m`). Verificado en midgard reproduciendo el fallo con un `blackhole` en `main` para una IP aislada: `icmp_hogar` cayó a 0 mientras `icmp_wan1` e `icmp_wan2` seguían en 1.
- `hogar:ruta_up` es una serie **nueva**: `hogar:up` y la disponibilidad de 30 días ya reportada en Gate 3 no cambian. RF08 define la disponibilidad del hogar como "el tiempo con al menos una WAN operativa" y `hogar:up` implementa esa definición correctamente; lo que faltaba era medir el otro camino, no corregir el existente.
- **`wan-watchdog`: guardián de la ruta real de la casa** (timer de systemd, cada minuto). Segunda capa, independiente del balanceador, para lo que el arreglo de `wan-balancer` no puede cubrir: que la ruta exista y apunte bien pero el tráfico no pase, que `wan-balancer` esté colgado (systemd lo revive si muere, no si se cuelga) o que dnsmasq deje de resolver. Sondea la ruta real con `ping` **sin** `-I`, la resolución con `dig @127.0.0.1` y cada WAN por su tabla. Si `main` falla con alguna WAN sana reinicia `wan-balancer`; si la ruta va pero el DNS no, reinicia `dnsmasq`; **si las dos WAN están caídas no toca nada**, porque es un corte aguas arriba. Guardarraíles: `flock`, reintentos antes de declarar el fallo, cooldown de 3 remedios por hora y `--dry-run`/`--estado`. El camino feliz no escribe nada en el journal.
- **`deploy/host/`**: `wan-balancer.sh` y su unidad entran al repo —llevaban desde el principio solo en el appliance, sin versionar— junto al guardián, sus unidades, un `install-host.sh` idempotente y un README. No lo despliega Compose ni el receptor: es código del router.
- El guardián y `HogarSinRuta` son complementarios, no redundantes: el guardián remedia en ~20 s y la alerta tarda 2 min en dispararse, así que en el caso normal se arregla antes de avisar. Si la alerta llega igualmente, es que el remedio automático no funcionó — justo cuando quieres que te avisen.

### Cambiado
- **El SLO de throughput se evalúa contra el 80 % del nominal contratado con cada ISP, por WAN y por dirección.** La regla de Gate 0 siempre fue "el 80 % del nominal"; el "800 Mbps" era ese 80 % bajo la premisa de que ambos proveedores vendían 1 Gbps simétrico. El ISP2 es asimétrico 1:0.5 y garantiza el 80 % sobre esa condición, así que la subida de `wan2` contrata 500 Mbps y su umbral es 400. Los cuatro umbrales (`wan1` 800↓/800↑, `wan2` 800↓/400↑) dejan de estar escritos a mano en la alerta y pasan a la recording rule `wan:slo_throughput_mbps`, de modo que un cambio de plan con el proveedor sea un commit trazable. Enmendados con nota de revisión fechada el charter (0.1.3), el glosario (0.1.1) y el PRD (0.1.1), que daban por hecho el nominal simétrico. Medido en 7 d: wan1 964↓/941↑, wan2 942↓/475↑ — las cuatro series en objetivo.
- El techo de memoria de Odín (Grafana) sube de 256 a 512 MB: rozaba el 86 % del suyo (220 MiB) y un OOM kill se lleva por delante el dashboard. La suma de `mem_limit` queda en 1664 MB. No incumple RNF01, que acota la RAM **real** del stack (≤ 1.5 GB) y no la suma de techos: TA-12 midió 406 MiB de media y 554 de pico en 24 h. Aclarado en ADR-0006, la arquitectura, el baseline de configuración y el plan de pruebas, que lo enunciaban de forma ambigua.
- Las recording rules de las WAN acotan su selector de `job=~"blackbox_icmp_.*"` a `job=~"blackbox_icmp_wan[0-9]+"` (y análogo para `wan:up`). Sin ese cierre, cualquier job de sonda futuro sin etiqueta `wan` se colaría en los `by (wan)` como un grupo `wan=""`.
- El paso de ShellCheck del CI enumera los ficheros a mano: se añaden los tres de `deploy/host/`. Es la misma trampa que la 0.5.1 anotó con `promtool check rules`.

### Corregido
- **`wan-balancer` no reaplicaba nunca la ruta por defecto si el estado de las WAN no cambiaba.** `apply_default` solo corría al cambiar de estado, y como `check()` sondea con `ping -I <ip de la WAN>` —que entra por `ip rule from <ip> lookup wanN` y **nunca toca la tabla `main`**— las dos WAN podían estar sanas con `main` rota, el estado se quedaba en `11` y la ruta no se reparaba jamás. Es la causa raíz de las 7 h sin internet del 2026-09-12, que solo se arregló al reiniciar el servicio a mano porque al arrancar `up1=-1` fuerza la primera aplicación. Ahora cada vuelta verifica con `main_default_ok` que la ruta corresponde al estado y la reaplica si no; `ip route replace` es idempotente y solo se registra cuando de verdad repara algo.
- **`WanThroughputBajo` solo vigilaba la bajada** (`direccion="down"`), así que una caída de la subida de cualquiera de las dos WAN pasaba inadvertida. Ahora evalúa las dos direcciones.

### Diagnosticado, pendiente de arreglo
- **Una renovación de DHCP deja las sondas de esa WAN ciegas hasta el siguiente despliegue.** El 2026-09-17 wan2 cayó de verdad a las 14:48 UTC y al recuperar carrier DHCP le dio `192.168.2.7` en vez de `.8`. `wan-balancer` siguió el cambio (usa `wan_ip` dinámico) y la reincorporó al multipath a las 18:57, pero `blackbox.yml` lleva la IP fija renderizada por `render.sh`, que solo corre al desplegar: las sondas siguieron atándose a `.8` con `bind: Cannot assign requested address`. Resultado: **`WanCaida{wan=wan2}` encallada 5 h 18 min siendo falso positivo**, con wan2 sana. Resuelto en caliente con un re-render y recarga de blackbox; el arreglo de fondo —reconciliar la IP de forma continua, no solo al desplegar— queda pendiente.

## [0.5.3] - 2026-09-11

**Fenrir sale del appliance.** `midgard` queda como router y balanceador multi-WAN, y la plataforma deja de integrar el NVR. La decisión es de rendimiento y está medida, no intuida: sobre 24 h el appliance promedió **45,7 % de CPU con picos del 96,5 %**, y Frigate solo consumía **135 % de un núcleo — el 33,8 % de la máquina**, con el detector aportando ~30 de esos puntos. Es del orden de **tres cuartas partes de toda la carga** para un servicio que no es la función principal del equipo. Sin él, la media esperada baja al entorno del 12 %.

Lo que **no** motivó la retirada, y conviene dejarlo escrito para no repetir el diagnóstico: la memoria nunca fue un problema (máximo 38,1 % en 24 h, sin tocar swap), y el pico de E/S del 47 % de iowait que se observó era la **tormenta de arranque** tras el reinicio de las 01:17, no régimen permanente: ya asentado, el iowait era del 0,13 %.

### Eliminado
- Job de scrape `fenrir` y `rules/fenrir-alertas.yml` (las 7 alertas del NVR).
- Usuario `frigate` del broker, su ACL `readwrite frigate/#` y el secreto `MQTT_FRIGATE_PASSWORD`. El alta la hacía el propio Compose en cada arranque, así que el `passwd` se regenera sin él y no hay que tocarlo a mano.
- Los `topic read frigate/#` de `nornas` y de `iot`. **Ningún flujo de Nornas los consumía**: se provisionaron para un consumidor que nunca llegó a construirse, así que retirarlos no rompe nada.
- Referencias a Fenrir en el README de `deploy/`, en los comentarios del Compose y de `mosquitto.conf`, y el fichero de reglas de la lista explícita del CI.

> Los datos del NVR —35 GB de grabaciones y `frigate.db` con 1.185 eventos— se borraron del appliance por decisión expresa. No existía copia: el respaldo al NAS de ADR-0006 nunca llegó a montarse. Queda anotado aquí porque es irreversible y porque explica por qué no hay nada que restaurar.

## [0.5.2] - 2026-09-09

Hotfix sobre la 0.5.1, a partir de lo que se vio en las primeras horas de las alertas del NVR ya en marcha.

### Añadido
- `CpuNvrAlta`: CPU del appliance por encima del 70 % durante 15 min. Vigila `frigate_cpu_usage_percent{pid="frigate.full_system"}`, que es la **única** serie de esa métrica en escala 0-100 del sistema entero; las demás son por proceso y relativas a **un** núcleo —el detector marca 195,7 en un i3 de 4 hilos—, así que un umbral de 70 sobre ellas estaría disparando siempre. El umbral es 70 y no el 50 que fija RNF01 del NVR porque la media real ya es del 56 % (medido: min 40,8 / media 56,4 / max 75,0 en una hora): a 50 la alerta estaría encendida a todas horas y no distinguiría «seguimos fuera de presupuesto» de «esto ha empeorado». El incumplimiento de RNF01 se sigue por la medición del gate, no por una alerta permanentemente en rojo. La anotación manda comparar con la serie del detector antes de tocar nada: si la CPU de la máquina sube y la del detector no, el NVR es la víctima y no la causa.

### Cambiado
- `DetectorSaturado` pasa de `frigate_skipped_fps > 0` instantáneo a `avg_over_time(frigate_skipped_fps[10m]) > 0.5`, con `for: 10m`. El cambio se hizo esperando que dejara de saltar por picos —y **sigue saltando**: la media de 10 min es 0,88 en `cam_01` y 0,685 en `cam_02`, y en media hora **el 10-11 % de los frames no se analizan** en ambas cámaras. No era ruido: el detector por CPU del NVR está saturado de forma sostenida. La regla nueva es mejor igualmente, porque ahora distingue una racha de una saturación real, pero el diagnóstico no cambia y sigue en el tejado del proyecto del NVR (bajar `detect.fps` o acotar con `cpuset`).

## [0.5.1] - 2026-09-09

Hotfix sobre la 0.5.0. Fenrir (el NVR, `higerotech/fenrir`) llevaba desde su despliegue **sin ninguna alerta activa**: su job de scrape y sus reglas existían como especificación en aquel repositorio, pero nunca llegaron a este `prometheus.yml`. Va por hotfix y no por `develop` porque la alerta de disco protege al appliance entero, no solo al vídeo: `/srv` comparte volumen con la raíz y el grupo de volúmenes no tiene espacio libre (`VFree = 0`), así que llenarlo degrada también el enrutamiento.

### Añadido
- Job `fenrir` en `scrape_configs`: `/api/metrics` sobre `fenrir:5000` por `yggdrasil_heimdall`, a 30 s en vez de los 15 del resto (el NVR cambia despacio y el appliance ya va al 52 % de CPU sostenida). El 5000 no está publicado en ninguna interfaz y se alcanza solo por esa red, que es lo que mantiene intacta la amenaza T6 del NVR. Comprobado antes de escribirlo: el endpoint responde, manda `Content-Type: text/plain; version=0.0.4` —así que no necesita el `fallback_scrape_protocol` de Sleipnir— y publica las cinco métricas que usan las reglas.
- `rules/fenrir-alertas.yml`: 6 alertas del NVR (caída, cámara sin frames, disco al 85 % y al 92 %, detector saturado y memoria). Copia instalada; la especificación vive en el repositorio del NVR para que los umbrales sigan trazados a sus requisitos.
- El paso de `promtool check rules` del CI enumera los ficheros a mano: se añade el nuevo a esa lista, aunque `check config` ya lo cubra por el glob de `rule_files`.

### Corregido
- Las alertas de disco del NVR medían también la RAM. `frigate_storage_*` publica cuatro series y dos no son disco: `/tmp/cache` (tmpfs, 954 MB) y `/dev/shm` (128 MB). Sin filtrar, un `/dev/shm` al 90 % —115 MB, nada— habría anunciado «Almacenamiento del NVR al 90 %» y mandado al runbook del disco, con el problema real siendo de memoria. Se acota con `storage=~"/media/frigate/.*"`. Medido en este Prometheus: recordings 7,11 %, clips 7,11 %, tmpfs 4,05 %, shm 10,47 %. El defecto no se ve leyendo el YAML; hace falta ejecutar la expresión contra datos reales.
- Las anotaciones de esas alertas pasan de `summary` a `resumen`. El nodo *Alertmanager → estados MQTT* de Nornas hace `aviso(titulo, an.resumen)` para toda alerta sin etiqueta `wan`, que son las seis: con `summary` la notificación habría llegado con el cuerpo vacío —ni falla ni avisa—. Queda una arista conocida: el título dirá `Heimdall: FenrirCaido`, porque el prefijo está fijo en esa función del flujo.

### Observado al instalarlo
- `DetectorSaturado` entró en `pending` en la primera evaluación, y no es ruido: `frigate_skipped_fps` marcaba 0,2 en `cam_01` con picos de 2,2 en 15 minutos. Es el canario de T2 del NVR y llega junto al 52 % de CPU sostenida sobre su presupuesto del 50 %. La decisión (bajar `detect.fps` o acotar con `cpuset`) es del proyecto del NVR, no de la plataforma.

## [0.5.0] - 2026-09-09

**Cierre del Gate 3 (Testing).** Heimdall queda verificado sobre el sistema real desplegado en midgard.
No cambia código: recoge la evidencia de la verificación y aprueba el plan de pruebas. Las correcciones
que salieron de las pruebas se publicaron durante el gate, de la `0.4.3` a la `0.4.9`.

### Verificado
- **Aceptación (TA-01 a TA-14)**: despliegue continuo, sondeo por WAN, detección de caída y de degradación, quórum frente a falsos positivos, estado retenido en MQTT, throughput calibrado, dashboard y retención de 30 días, percentiles, disponibilidad, aptitud para llamadas, consumo de recursos, arranque tras corte de corriente y ciclo completo de recuperación.
- **Seguridad (TS-01 a TS-10)**: barrido completo de puertos, autenticación de Odín y Nornas, listas de control de acceso de Ratatosk, webhook con Bearer, contenedores sin root, secretos fuera del repositorio y digests de imágenes. Matriz OWASP del PRD verificada con casos, no declarada.
- **Rendimiento (RNF01)**: 26 muestras horarias sobre 24 h 31 min; 406 MiB de RAM de media y 554 en el pico, frente al límite de 1536; CPU de los contenedores en el 1,8 % de media, frente al 10 %.
- **Transiciones de `EnlaceWan`**: verificadas, incluida la inválida (Caído nunca pasa a Saludable sin Recuperando).

### Desviaciones aceptadas
- La latencia de alertado medida (≈ 2,5 min para una caída y ≈ 6 min para una degradación) pasa a ser el SLO, en lugar de los 2 y 5 min que fijaba el plan: la histéresis de `for` evita falsos positivos.
- TS-02 queda con evidencia indirecta del cortafuegos, a falta de un punto de observación fuera de la red.
- El riesgo del adaptador USB de `wan2` queda aceptado con vigilancia: en marcha es estable, pero la enumeración USB del arranque puede dejarlo colgado.
- Limitación conocida: Heimdall no registra su propia caída, porque sin muestras las reglas de disponibilidad no ven esa ventana.

## [0.4.9] - 2026-09-08

Hotfix sobre la 0.4.8, a partir de TA-13 (reinicio del appliance) en Gate 3.

### Añadido
- `yggdrasil-arranque.service`: unidad de systemd que converge el stack (`compose up -d`) tras cada arranque del appliance, con la etiqueta que el receptor dejó desplegada. `bootstrap-midgard.sh` la instala y la habilita.

### Corregido
- Tras el reinicio del 2026-09-08, Gjallarhorn no volvió a arrancar: Docker lo marcó `exited` (código 255) mientras restauraba los contenedores y no le reaplicó `restart: unless-stopped`, así que el sistema de alertas quedó caído sin que nada lo notificara. La unidad de arranque converge el proyecto entero sea cual sea el estado en que quedó cada contenedor.

## [0.4.8] - 2026-09-08

Hotfix sobre la 0.4.7, a partir de TS-07 (elevación de privilegios) en Gate 3.

### Corregido
- Huginn y Muninn (blackbox_exporter) corrían como root con `CAP_NET_RAW`. Pasan a `nobody` (65534) sin capacidades: el ICMP usa sockets no privilegiados, que el host permite con `net.ipv4.ping_group_range` (bootstrap). Verificado en midgard con un contenedor de prueba (`probe_success` 1 por `wan1`).

## [0.4.7] - 2026-09-08

Hotfix sobre la 0.4.6, a partir de TA-04 y TA-14 en Gate 3.

### Corregido
- Tras recuperarse una WAN, la ventana de 5 min de `wan:perdida_pct:5m` arrastraba los fallos del corte y `WanDegradada` y `WanNoAptaLlamadas` disparaban ≈ 5 min después de la recuperación con el enlace ya sano, lo que dejaba el estado en `degradado` en vez de `saludable`. Ambas alertas exigen ahora que la WAN lleve toda la ventana arriba (`min_over_time(wan:up[5m]) == 1`).
- Gjallarhorn agrupa con `group_interval: 1m` (antes 5m): las notificaciones de resolución salían en el siguiente lote del grupo y el estado publicado en MQTT iba hasta 5 min por detrás de Mimir (Recuperando llegó 3 min 15 s después de resolverse `WanCaida`).

## [0.4.6] - 2026-09-08

Hotfix sobre la 0.4.5, a partir de TA-05 (quórum) en Gate 3.

### Corregido
- `wan:perdida_pct:5m` promediaba los fallos de todos los objetivos ICMP, así que un solo objetivo inalcanzable (1.1.1.1 bloqueado en TA-05) contaba como 50 % de pérdida y disparaba `WanDegradada` y `WanNoAptaLlamadas` en ambas WAN aunque el enlace estuviera sano. La regla excluye ahora los objetivos sin ninguna respuesta en la ventana: la pérdida del enlace es la de los objetivos que sí responden.
- Las sondas ICMP se raspan cada 5 s (antes 15 s): con 120 muestras por ventana de 5 min la resolución de la pérdida es 0,8 %, coherente con el umbral del 1 %; a 15 s era 2,5 %.

## [0.4.5] - 2026-09-08

Hotfix sobre la 0.4.4, tras la primera medición de Sleipnir `0.2.0` en producción.

### Corregido
- Sleipnir `0.2.1`: la elección automática de servidor de Ookla puede caer en uno lento y simular una degradación del ISP (wan2: 312 Mbps contra M21 Telecom frente a 941 contra Thundernet y 939 contra MDS Telecom en el mismo minuto). `OOKLA_SERVER_ID` admite ahora varios IDs separados por coma: la sonda mide contra cada uno y publica el máximo por sentido y el mejor ping, y registra cada servidor en el log. Los mensajes de la sonda van a stderr para no contaminar el resultado capturado.

## [0.4.4] - 2026-09-08

Hotfix de CI/CD sobre la 0.4.3.

### Corregido
- El relanzamiento automático del workflow `build` (segundo despliegue cuando cambia el Compose) compartía grupo de concurrencia con la ejecución del push y la cancelaba en su último segundo: el `workflow_run` del push llegaba como `cancelled`, el receptor lo ignoraba y solo se desplegaba una vez, con el Compose anterior. El grupo incluye ahora el evento, así que ambas ejecuciones terminan y el receptor despliega dos veces como estaba previsto.

## [0.4.3] - 2026-09-07

Release de corrección desde `develop` durante Gate 3: las lecturas de throughput de Heimdall eran inservibles (calibración de TA-07).

### Corregido
- Sleipnir `0.2.0` mide con la CLI oficial de Ookla (`1.2.0`, pineada por sha256 en el `Dockerfile`) ligada a cada interfaz WAN; `speedtest-cli` daba 76–188 Mbps de bajada en el i3 frente a los 939 Mbps reales medidos en TA-07. `SLEIPNIR_MODO` pasa a `ookla` por defecto (`speedtest` e `iperf3` siguen disponibles) y `OOKLA_SERVER_ID` permite fijar servidor.
- Evidencia de la calibración de TA-07 en `docs/04-testing/test-plan.md`: techo de la cadena de medición ≥ 939 Mbps, dos muestras por WAN; `wan1` degradada a 16 Mbps de bajada tras la caída del ISP1 y recuperada a 940/940 a las 18:58 UTC.

### CI/CD
- El workflow `build` se relanza a sí mismo cuando un push a `main` cambia el Compose, para que el receptor despliegue una segunda vez con el Compose ya actualizado (PR #21).

## [0.4.2] - 2026-09-07

Hotfix sobre la 0.4.1, a partir de lo observado al desplegarla en midgard.

### Corregido
- Mimir no aplicaba `prometheus.yml` nuevo al recargar: el fichero estaba montado suelto y el checkout de `sync-host` lo sustituye por un inodo nuevo que el bind mount no sigue. Se monta el directorio `prometheus/` completo. Ratatosk y Nornas, cuyos ficheros de configuración solo se leen al arrancar, se recrean en cada despliegue del CD (`YGG_REV`).
- `nornas-init` se ejecutaba en paralelo a `sync-host` y leía el flujo del checkout anterior, así que la 0.4.1 no actualizó la pestaña de Heimdall. `sync-host` deja el marcador `deploy/.sync/rev` y `nornas-init` espera a que coincida con `IMAGE_TAG` antes de importar.
- Flujo de Nornas: si `WanDegradada` seguía activa al terminar la recuperación de una caída, el enlace quedaba `saludable` hasta el siguiente aviso (4 h). El traductor recuerda la degradación por WAN y al salir de Recuperando publica `degradado` cuando corresponde.

## [0.4.1] - 2026-09-07

Hotfix sobre la 0.4.0 tras la primera caída real detectada por Heimdall (ISP1, 2026-09-07 13:05 UTC).

### Corregido
- Flujo de Nornas: el estado del hogar se calculaba solo con las WAN de las que ya había habido alertas, así que la caída de `wan1` publicó `midgard/hogar/internet/estado = caido` con `wan2` sana. Ahora considera todas las WAN (`YGG_WANS`, por defecto `wan1,wan2`) y una WAN sin alertas cuenta como saludable. Una WAN caída publica además `apto_llamadas = no`, y al volver a saludable se restaura el último valor conocido del indicador.
- Mimir no ingería las métricas de Sleipnir: Prometheus 3 rechaza un objetivo sin `Content-Type` y busybox httpd no lo envía (`SondaCaida` activa desde el primer despliegue). El job `sleipnir` declara `fallback_scrape_protocol: PrometheusText0.0.4`.
- `nornas-init` reimporta la pestaña Heimdall cuando cambia la revisión del flujo (hash de `src/*.js` en el nodo de pestaña), conservando las demás pestañas del editor; antes solo importaba la primera vez.

## [0.4.0] - 2026-09-05

Release de arranque de Gate 3. Lleva a `main` el despliegue continuo (ADR-0005) y los servicios de plataforma Ratatosk y Nornas (ADR-0006); su primer despliegue automático en midgard es la primera prueba de aceptación (TA-01). Con esta release la convención de versiones se desplaza un menor: el cierre de Gate 3 cortará 0.5.0.

### Añadido
- Workflow `build`: si el commit cambia `docker-compose*.yml`, se relanza a sí mismo por `workflow_dispatch` para que el receptor haga un segundo despliegue con el Compose nuevo (compensa el desfase de un despliegue del Compose dentro del clon, observado al desplegar la 0.4.2). Documentado en `deploy/cd/README.md`.
- Gate 3 abierto: `docs/04-testing/test-plan.md` (estrategia en cuatro capas, alcance sobre la arquitectura, trazabilidad requisito ↔ prueba con `verifies`, casos TA-01..TA-14, seguridad TS-01..TS-10, transiciones de estado, calibración del techo de throughput y criterio de salida) y checklist `.ai-dlc/gates/gate-3-testing.md`.
- ADR-0006: Ratatosk (Mosquitto 2.0.22) y Nornas (Node-RED 4.1.14) pasan a ser servicios de plataforma desplegados por el Compose de Yggdrasil, ya que no existía broker ni Node-RED en midgard. Ratatosk con `allow_anonymous false`, una credencial por cliente (`nornas`, `frigate`, `iot`) generada al arrancar desde `.env`, ACL por tópico (control T3 propio) y límites; Nornas con editor autenticado (`settings.js`), secreto de credenciales estable y webhook de Alertmanager por la red interna; `nornas-init` importa el flujo de Heimdall por la Admin API e inyecta las credenciales MQTT. RNF01 sube a 1408 MB. El bootstrap completa las claves nuevas de `.env` sin tocar las existentes.
- ADR-0005: despliegue continuo con el receptor de `higerotech/despliegue-continuo` (supersede la sección CD de ADR-0002). `build-and-push.yml` publica `yggdrasil-sleipnir` y `yggdrasil-sync` en GHCR con tag `sha-<7>`; `deploy/docker-compose.cd.yml` añade las tareas `sync-host` (checkout del commit, render con las IPs de las WAN, recarga de blackbox) y `sync-net` (recarga de Mimir y Gjallarhorn); `deploy/cd/bootstrap-midgard.sh` prepara el appliance con sudo (sysctl, clon como `deploy`, `.env`, inventario del receptor) y `deploy/cd/README.md` documenta webhook, operación y rollback.
- Prerrequisitos verificados en midgard el 2026-09-05: Ubuntu 24.04.4, Docker 29.8 y Compose v5.5, `wan1`/`wan2` con `ip rule from`, docker0 en 172.17.0.1, receptor sano con túnel; pendientes `ping_group_range`, reglas nftables y la ausencia de Node-RED y Mosquitto (Nornas y Ratatosk).

### Cambiado
- `render.sh` tolera una WAN sin IPv4: conserva la última IP renderizada con aviso y solo aborta si no hay render previo. Motivado por la caída de `wan2` en midgard durante el bootstrap del 2026-09-05.
- Charter (0.1.2), PRD, `architecture.md` (C4 Container y notas), `threat-model.md` (filas MQTT y Node-RED, T3) y clasificación de datos: Ratatosk y Nornas dejan de ser "existentes" y pasan a servicios propios; `NORNAS_URL` por defecto `http://nornas:1880/heimdall/alertas`; Gjallarhorn ya no necesita `host.docker.internal`.
- Imagen de Sleipnir pasa a `ghcr.io/higerotech/yggdrasil-sleipnir` con `IMAGE_TAG`; `deploy/scripts/deploy.sh` queda como vía manual de contingencia.

## [0.3.0] - 2026-09-05

Gate 2 (Implementation) aprobado. Primeros artefactos ejecutables en `deploy/`, validados con las herramientas oficiales en local y en CI; imágenes re-pineadas tras el triaje de CVEs; documentación de la fase 03 con el historial del repo derivado del git log.

### Añadido
- Gate 2 (Implementation) aprobado por el owner: `config-baseline.md` y `cadena-suministro.md` en `approved`; política de triaje de CVEs y residual aceptados.
- `docs/03-implementation/config-baseline.md` (inventario de artefactos y trazabilidad a requisitos, pipeline de render, desviaciones respecto a Gate 1, validación equivalente a SAST, cadena de suministro, secretos y riesgos que entran a Gate 3, con `classDiagram` del traductor de Nornas), `cadena-suministro.md` (triaje de CVEs, residual por imagen, exposición real y política propuesta) y `repo-history.md` generado desde el git log con `scripts/generar-historial.py` (vistas de `main` y `develop`, tabla tag ↔ versión ↔ decisión y bitácora).
- `scripts/gitgraph_from_log.py` (copiado del skill AI-DLC) y `scripts/generar-historial.py`; escaneo semanal programado de Trivy en `validar-configs.yml`; historial de pines en `deploy/imagenes.md`.
- `deploy/docker-compose.yml` (Gate 2): Huginn y Muninn (blackbox_exporter v0.27.0, host-mode, `cap_add NET_RAW`), Sleipnir (imagen propia sobre alpine 3.22 pineada por digest), Mimir (Prometheus v3.5.0, retención 30 d), Gjallarhorn (Alertmanager v0.28.1) y Odín (Grafana 12.1.1, único puerto publicado en la IP LAN); `mem_limit` total 1088 MB (RNF01), `restart: unless-stopped` (RNF02), `no-new-privileges` y rootfs de solo lectura.
- Configuraciones del contrato: módulos blackbox `icmp_wan1/2` y `tls_wan1/2` con `source_ip_address`; scrape de Prometheus cada 15 s; recording rules `wan:perdida_pct:5m`, `wan:latencia_p90|p95|p99:5m`, `wan:up`, `hogar:up`, `wan:apto_llamadas`, `wan:disponibilidad:30d`, `hogar:disponibilidad:30d`; alertas `WanCaida`, `WanDegradada`, `WanNoAptaLlamadas`, `WanThroughputBajo`, `SleipnirSinMedicion`, `SondaCaida`; Alertmanager con inhibición por WAN, webhook Bearer a Nornas y receptor nulo para throughput hasta calibrar; datasource y dashboard `heimdall-sla` provisionados en Grafana.
- Sleipnir: `sleipnir.sh` alterna wan1/wan2 cada 3 h (speedtest-cli o iperf3 con bind a la IP de la WAN) y publica `wan_throughput_mbps{wan,direccion}` por HTTP en :9469.
- Flujo de Nornas `heimdall-alertas.json`: valida el token Bearer, traduce el webhook a `midgard/wan/<id>/estado`, `midgard/wan/<id>/apto_llamadas`, `midgard/hogar/internet/estado` y `midgard/wan/<id>/alerta`, y resuelve Recuperando → Saludable tras 5 min.
- `deploy/scripts/render.sh` (plantillas + IPs de las WAN + recarga en caliente) y `deploy/scripts/deploy.sh` (despliegue idempotente, ADR-0002); `deploy/.env.example` en rango RFC 5737; `deploy/README.md`; `deploy/imagenes.md` con digests.
- Workflow `validar-configs.yml`: compose config, promtool, amtool, blackbox `--config.check`, JSON, build de Sleipnir, ShellCheck, gitleaks y Trivy (informe) en cada PR que toque `deploy/`.
- Checklist `.ai-dlc/gates/gate-2-implementation.md`.

### Cambiado
- Imágenes re-pineadas tras el triaje de Trivy: Prometheus `v3.5.0` → `v3.14.0`, Alertmanager `v0.28.1` → `v0.34.0`, blackbox_exporter `v0.27.0` → `v0.28.0`, Grafana `12.1.1` → `12.4.10`; Sleipnir `0.1.1` con `apk upgrade` en el build. Los hallazgos HIGH/CRITICAL pasan de 41 a 123 por imagen a entre 2 y 6, salvo blackbox (40, sin release más nueva; mitigado por red).
- Desviaciones de implementación reflejadas en `architecture.md` (contenedor Sleipnir, `Rel` de scrape, quórum con TCP+TLS, percentiles sobre `probe_icmp_duration_seconds{phase="rtt"}`, métricas y alertas nuevas en los contratos), `threat-model.md` (T4 con token Bearer), PRD (host `www.gstatic.com:443` por TCP+TLS), glosario y ADR-0003 (nota de implementación sobre docker0): tercer objetivo por TCP+TLS (el prober http de blackbox no fija IP de origen); token en cabecera `Authorization: Bearer` en vez de URL; Sleipnir sirve su textfile por HTTP en lugar de node_exporter; latencia desde `probe_icmp_duration_seconds{phase="rtt"}`; puertos host-mode ligados a la IP de docker0.

## [0.2.0] - 2026-09-05

Gate 1 (Design) aprobado. Arquitectura y threat model en `approved`; los cuatro ADR en `accepted`; hallazgos de la revisión inicial cerrados.

### Cambiado
- ADR-0001 (stack de métricas) y ADR-0003 (host-mode selectivo) pasan a `accepted` (2026-09-05). Charter (0.1.1) y `naming.md`: Frigate/Fenrir se desarrolla en el proyecto independiente `nvr-frigate`; el presupuesto de RAM de Yggdrasil queda en ≤ 1.5 GB sin depender de Frigate.
- Gates movidos de `docs/gates/` a `.ai-dlc/gates/` y ADR de `docs/02-design/adr/` a `docs/00-project/adr/`, alineando el árbol con el estándar AI-DLC polyrepo de la organización.
- C4 Container: el boundary de la plataforma pasa a id `yggdrasil` y Heimdall queda como `Container_Boundary` propio, de modo que el id `heimdall` designa lo mismo que en el C4 Context; el slot de tecnología muestra Prometheus, Alertmanager, Grafana y Node-RED en vez de "Docker".
- Diagramas: "Odín" con acento en los DFD del PRD y del threat model; los elementos del requirementDiagram usan los nombres nórdicos (Huginn y Muninn, Sleipnir, Mimir, Gjallarhorn, Odín, Nornas) con la tecnología en `type`, según `naming.md`.

### Añadido
- Gate 1 (Design) aprobado por el owner: `architecture.md` y `threat-model.md` pasan a `approved`; ADR-0001..0004 en `accepted`.
- ADR-0004: frontera con Fenrir (Frigate NVR), proyecto independiente con métricas y monitoreo propios; la integración con Yggdrasil será una feature futura con su propio PRD y ADR.
- Trazabilidad de RF02, RF06, RF09 y RNF02 en el requirementDiagram del PRD; todos los requisitos quedan enlazados a un componente que los satisface. El diagrama se divide en dos vistas (medición y alertado; observabilidad, no funcionales y seguridad) para respetar el límite de ~12 nodos y renderizar legible.

## [0.1.0] - 2026-09-05

Primer corte: Gate 0 (Requirements) aprobado. Incluye las fases 00 y 01 en `approved` y los borradores de la fase 02 (arquitectura, threat model y ADRs) camino a Gate 1.

### Cambiado
- Plataforma renombrada a **Yggdrasil** (antes propuesta genérica); convención de nombres nórdica en `docs/00-project/naming.md`.
- Servicio F-001 renombrado **Heimdall**; componentes: Huginn/Muninn (sondas), Sleipnir (throughput), Mimir (Prometheus), Gjallarhorn (Alertmanager), Odín (Grafana), Nornas (Node-RED), Ratatosk (MQTT).
- Espacio de tópicos MQTT: `casa/...` → `midgard/...`.
- SLI de latencia: de p95 único a percentiles p90, p95 y p99 por WAN (glosario, PRD, contratos de métricas); el umbral SLO de pérdida queda confirmado en 1 % sobre 5 min (Gate 0 parcialmente validado el 2026-09-05).
- Umbrales SLO cerrados por el owner (2026-09-05): p95 < 500 ms para servicios estándar (Degradado) y < 200 ms para llamadas críticas (indicador `apto_llamadas`); throughput ≥ 800 Mbps por WAN (80 % del nominal). Máquina de estados, glosario y charter actualizados.

### Añadido
- Gate 0 (Requirements) aprobado por el owner: hosts de sondeo confirmados (1.1.1.1, 8.8.8.8, `https://www.gstatic.com/generate_204`); charter, glosario, clasificación de datos y PRD pasan a `approved`.
- `naming.md` con topología de mundos (Midgard edge, Asgard nube, Bifrost) y nombres reservados.
- Charter, glosario y clasificación de datos (fase 00).
- PRD `isp-sla-monitor` con escenarios de abuso, C4 Context, journey, requirementDiagram y threat assessment inicial (fase 01, hacia Gate 0).
- `architecture.md` con C4 Container, sequence, state, ER, class y contratos de métricas/MQTT (fase 02, hacia Gate 1).
- `threat-model.md` STRIDE + DREAD del servicio de monitoreo SLA.
- ADR-0001 (stack de métricas, proposed), ADR-0002 (placement en appliance local), ADR-0003 (network_mode host para sondas).
- `LICENSE` con la GNU Affero General Public License v3.0 (`AGPL-3.0`); referencia en README y charter.
- RF07 y tabla de umbrales SLO en el PRD; recording rules `wan:latencia_p90|p95|p99:5m` en `architecture.md`.
- Propósito del sondeo, RF08 (disponibilidad mensual por WAN y del hogar) y RF09 (SLO de throughput) en el PRD; hosts de sondeo por defecto; escenarios de latencia alta sin pérdida, cierre de mes y falso positivo de throughput.
- Contratos nuevos en `architecture.md`: recording rules `wan:up`, `hogar:up`, `wan:disponibilidad:30d`, `hogar:disponibilidad:30d` y `wan:apto_llamadas`; tabla de alertas (`WanCaida`, `WanDegradada`, `WanNoAptaLlamadas`, `WanThroughputBajo`); tópicos MQTT `midgard/wan/<id>/apto_llamadas` y `midgard/hogar/internet/estado`.
- Repositorio publicado en `higerotech/yggdrasil` con GitFlow: `README.md`, `.gitignore`, `.gitattributes` (LF) y `gitflow-guard.yml`; `main` protegida por ruleset (solo PR con merge commit desde `develop`, `release/*` o `hotfix/*`).

[Unreleased]: https://github.com/higerotech/yggdrasil/compare/v0.5.50...HEAD
[0.5.50]: https://github.com/higerotech/yggdrasil/compare/v0.5.49...v0.5.50
[0.5.49]: https://github.com/higerotech/yggdrasil/compare/v0.5.48...v0.5.49
[0.5.48]: https://github.com/higerotech/yggdrasil/compare/v0.5.47...v0.5.48
[0.5.47]: https://github.com/higerotech/yggdrasil/compare/v0.5.46...v0.5.47
[0.5.46]: https://github.com/higerotech/yggdrasil/compare/v0.5.45...v0.5.46
[0.5.45]: https://github.com/higerotech/yggdrasil/compare/v0.5.44...v0.5.45
[0.5.44]: https://github.com/higerotech/yggdrasil/compare/v0.5.43...v0.5.44
[0.5.43]: https://github.com/higerotech/yggdrasil/compare/v0.5.42...v0.5.43
[0.5.42]: https://github.com/higerotech/yggdrasil/compare/v0.5.41...v0.5.42
[0.5.41]: https://github.com/higerotech/yggdrasil/compare/v0.5.40...v0.5.41
[0.5.40]: https://github.com/higerotech/yggdrasil/compare/v0.5.39...v0.5.40
[0.5.39]: https://github.com/higerotech/yggdrasil/compare/v0.5.38...v0.5.39
[0.5.38]: https://github.com/higerotech/yggdrasil/compare/v0.5.37...v0.5.38
[0.5.37]: https://github.com/higerotech/yggdrasil/compare/v0.5.36...v0.5.37
[0.5.36]: https://github.com/higerotech/yggdrasil/compare/v0.5.35...v0.5.36
[0.5.35]: https://github.com/higerotech/yggdrasil/compare/v0.5.34...v0.5.35
[0.5.34]: https://github.com/higerotech/yggdrasil/compare/v0.5.33...v0.5.34
[0.5.33]: https://github.com/higerotech/yggdrasil/compare/v0.5.32...v0.5.33
[0.5.32]: https://github.com/higerotech/yggdrasil/compare/v0.5.31...v0.5.32
[0.5.31]: https://github.com/higerotech/yggdrasil/compare/v0.5.30...v0.5.31
[0.5.30]: https://github.com/higerotech/yggdrasil/compare/v0.5.29...v0.5.30
[0.5.29]: https://github.com/higerotech/yggdrasil/compare/v0.5.28...v0.5.29
[0.5.28]: https://github.com/higerotech/yggdrasil/compare/v0.5.27...v0.5.28
[0.5.27]: https://github.com/higerotech/yggdrasil/compare/v0.5.26...v0.5.27
[0.5.26]: https://github.com/higerotech/yggdrasil/compare/v0.5.25...v0.5.26
[0.5.25]: https://github.com/higerotech/yggdrasil/compare/v0.5.24...v0.5.25
[0.5.24]: https://github.com/higerotech/yggdrasil/compare/v0.5.23...v0.5.24
[0.5.23]: https://github.com/higerotech/yggdrasil/compare/v0.5.22...v0.5.23
[0.5.22]: https://github.com/higerotech/yggdrasil/compare/v0.5.21...v0.5.22
[0.5.21]: https://github.com/higerotech/yggdrasil/compare/v0.5.20...v0.5.21
[0.5.20]: https://github.com/higerotech/yggdrasil/compare/v0.5.19...v0.5.20
[0.5.19]: https://github.com/higerotech/yggdrasil/compare/v0.5.18...v0.5.19
[0.5.18]: https://github.com/higerotech/yggdrasil/compare/v0.5.17...v0.5.18
[0.5.17]: https://github.com/higerotech/yggdrasil/compare/v0.5.16...v0.5.17
[0.5.16]: https://github.com/higerotech/yggdrasil/compare/v0.5.15...v0.5.16
[0.5.15]: https://github.com/higerotech/yggdrasil/compare/v0.5.14...v0.5.15
[0.5.14]: https://github.com/higerotech/yggdrasil/compare/v0.5.13...v0.5.14
[0.5.13]: https://github.com/higerotech/yggdrasil/compare/v0.5.12...v0.5.13
[0.5.12]: https://github.com/higerotech/yggdrasil/compare/v0.5.11...v0.5.12
[0.5.11]: https://github.com/higerotech/yggdrasil/compare/v0.5.10...v0.5.11
[0.5.10]: https://github.com/higerotech/yggdrasil/compare/v0.5.9...v0.5.10
[0.5.9]: https://github.com/higerotech/yggdrasil/compare/v0.5.8...v0.5.9
[0.5.8]: https://github.com/higerotech/yggdrasil/compare/v0.5.7...v0.5.8
[0.5.7]: https://github.com/higerotech/yggdrasil/compare/v0.5.6...v0.5.7
[0.5.6]: https://github.com/higerotech/yggdrasil/compare/v0.5.5...v0.5.6
[0.5.5]: https://github.com/higerotech/yggdrasil/compare/v0.5.4...v0.5.5
[0.5.4]: https://github.com/higerotech/yggdrasil/compare/v0.5.3...v0.5.4
[0.5.3]: https://github.com/higerotech/yggdrasil/compare/v0.5.2...v0.5.3
[0.5.2]: https://github.com/higerotech/yggdrasil/compare/v0.5.1...v0.5.2
[0.5.1]: https://github.com/higerotech/yggdrasil/compare/v0.5.0...v0.5.1
[0.5.0]: https://github.com/higerotech/yggdrasil/compare/v0.4.9...v0.5.0
[0.4.9]: https://github.com/higerotech/yggdrasil/compare/v0.4.8...v0.4.9
[0.4.8]: https://github.com/higerotech/yggdrasil/compare/v0.4.7...v0.4.8
[0.4.7]: https://github.com/higerotech/yggdrasil/compare/v0.4.6...v0.4.7
[0.4.6]: https://github.com/higerotech/yggdrasil/compare/v0.4.5...v0.4.6
[0.4.5]: https://github.com/higerotech/yggdrasil/compare/v0.4.4...v0.4.5
[0.4.4]: https://github.com/higerotech/yggdrasil/compare/v0.4.3...v0.4.4
[0.4.3]: https://github.com/higerotech/yggdrasil/compare/v0.4.2...v0.4.3
[0.4.2]: https://github.com/higerotech/yggdrasil/compare/v0.4.1...v0.4.2
[0.4.1]: https://github.com/higerotech/yggdrasil/compare/v0.4.0...v0.4.1
[0.4.0]: https://github.com/higerotech/yggdrasil/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/higerotech/yggdrasil/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/higerotech/yggdrasil/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/higerotech/yggdrasil/releases/tag/v0.1.0

# ADR-0007: Hlidskjalf, tablero de pared servido por Nornas en una tablet kiosco

* **Estado:** accepted (2.0.0, aceptada por Jeremi el 2026-12-06)
* **Fecha:** 2026-10-16 (revisiones: 2026-10-25 y dos del 2026-12-06)
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 2.0.0
* **ID:** ADR-0007
* **Supersede / Superseded-by:** —
* **Controles OWASP afectados:** A01 (resumen de solo lectura con token propio), A03 (todo texto del servidor se escapa; CSP por hash), A05 (sin puertos nuevos en midgard; Mimir y Gjallarhorn siguen sin publicarse; desde la 1.1.0, Thor de nidavellir en su 9471, solo para midgard)

## Contexto
Se quiere ver el estado de midgard de un vistazo, en una tablet fija en la pared, sin abrir Odín
ni esperar a un push. La tablet disponible es una Samsung Galaxy Tab 2 10.1 (GT-P5100) con
LineageOS 14.1 no oficial: Android 7.1.2, ARMv7 de dos núcleos a 1 GHz, 916 MB de RAM y un WebView
Chromium 81 sin servicios de Google. Está en la Wi-Fi de la casa, en otra subred, y llega a midgard
por el router; desde ahí solo ve los puertos publicados en la IP LAN: Odín 3000, Nornas 1880 y
Ratatosk 1883. Mimir (9090) y Gjallarhorn (9093) no se publican (T2).

Lo que debe mostrar: estado de cada WAN (y si coincide con la ruta del balanceador), alertas
activas, salud del host (disco, NAS, respaldo) y servicios del stack. Los servicios y el respaldo
no estaban en Mimir: el vigía de servicios los mira en el host y avisa directo a ntfy.

## Decisión
- **Nornas sirve el tablero**, en una pestaña nueva de su flujo (`Hlidskjalf · tablero de pared`):
  - `GET /hlidskjalf/` devuelve una página estática (HTML, CSS y JS en línea, sin dependencias)
    con `Content-Security-Policy` que solo admite esos dos bloques por su hash SHA-256;
  - `GET /hlidskjalf/resumen` hace **una** consulta instantánea a Mimir con todas las series que se
    pintan y lee las alertas activas no silenciadas de Gjallarhorn, ambas por la red interna, y
    responde un JSON pequeño. La tablet no habla PromQL ni carga Grafana.
- **Token de solo lectura propio**, `HLIDSKJALF_TOKEN`, distinto del del webhook (T4): quien lo
  tenga ve el estado pero no puede inyectar alertas. Viaja como `Bearer`. Sin token configurado,
  o con uno de menos de 32 caracteres, el resumen responde 503: cerrado, no abierto. La página
  lo recibe una vez en el fragmento de la URL (`#t=`), que el navegador no envía al servidor, y lo
  guarda en `localStorage`.
- **Thor publica servicios y respaldo** (`yggdrasil_servicio_ok`,
  `yggdrasil_respaldo_ultimo_exito_timestamp_seconds`), con el mismo inventario que el vigía. Solo
  se publican: el aviso sigue en el vigía, que no depende de la cadena de alertas.
- **App Android mínima en la tablet** (`hlidskjalf/`): una actividad con un WebView a pantalla
  completa, pantalla siempre encendida, arranque con la tablet y opción de ser la pantalla de
  inicio. Se compila sin Gradle (aapt2, javac, d8, apksigner) y se instala por adb; la URL con el
  token se escribe en los datos privados de la app con `run-as`, por la entrada estándar.
- Nombre: **Hlidskjalf** (Hliðskjálf), el trono de Odín desde el que ve todos los mundos.

## Alternativas consideradas
| Opción | Pros | Contras | Riesgo de seguridad |
|---|---|---|---|
| Página en Nornas + resumen JSON + APK kiosco (elegida) | Sin puertos ni contenedores nuevos; cabe en la tablet; el diseño cambia con un despliegue, sin reinstalar | Nornas suma una ruta pública en la LAN; APK propio que mantener | Token de lectura en la LAN (Interno); APK `debuggable` |
| Odín (Grafana) en modo kiosco | Ya existe; paneles hechos | Grafana 12 no va fluido en Chromium 81 con 1 GB; exige sesión en la tablet | Credencial de Grafana guardada en la tablet |
| App Android nativa que consulte el resumen o MQTT | Más fluida; notificaciones locales | Cada cambio de diseño exige recompilar e instalar; MQTT no tiene el estado del host | Credencial MQTT en la tablet |
| Solo la página, en el navegador Lightning | Nada que instalar | Sin arranque automático ni kiosco; se cierra o navega fuera | Igual que la elegida |
| Publicar Mimir en la LAN | La tablet consultaría directo | Rompe T2 | API de Prometheus alcanzable desde la LAN |

## Consecuencias
- Positivas: estado de midgard visible sin abrir nada; la tablet solo recibe lo que dibuja; el
  tablero dice cuándo sus datos están viejos o una fuente no responde, en vez de quedarse en verde.
- Negativas / deuda asumida: `settings.js` expone dos funciones a los nodos function
  (`consultarJson` con tiempo máximo y `secretoIgual`), no los módulos enteros; el APK es
  `debuggable` para que `run-as` pueda escribir la URL, así que quien tenga adb autorizado en la
  tablet puede leer el token (adb ya permite mucho más en esa ROM `userdebug`); reinstalar exige la
  misma clave de firma, la de depuración del PC que compila; el recolector de Thor tarda unos
  700 ms (antes 300) por los `docker inspect`.
- Impacto en threat model: fila T6 (token del tablero) y nota en T2.
- Impacto en la clasificación de datos: el token es Restringido; lo que muestra el tablero es
  Interno y no sale de la LAN.
- Condiciones de revisión: si la tablet se cambia por un dispositivo con navegador moderno,
  reconsiderar Odín en kiosco; si el tablero se quiere ver fuera de casa, debe ir por WireGuard y
  nunca publicarse en las WAN.

## Revisión 2026-10-25 (1.1.0): otros hosts con Thor

**Contexto.** nidavellir (hgtech002, 192.168.10.2) entra en la LAN como segundo servidor y va a recibir a Bragi.
Se colgaba sin dejar rastro en el registro, y sus discos de datos tienen sectores ilegibles. Hlidskjalf y las
alertas de Thor solo veían midgard.

**Decisión.**
- **Thor corre también en nidavellir**, con el mismo `yggdrasil-thor.sh` y su configuración en
  `/etc/default/yggdrasil-thor`: sus discos por `by-id`, sin WAN (`THOR_WANS=""`) ni respaldos propios.
- **Lo sirve `yggdrasil-thor-http.service`** (busybox httpd) en el puerto 9471 de la LAN, porque nidavellir no
  tiene el Compose ni su red `heimdall`. **Es el primer puerto nuevo de este tablero, y no está en midgard.**
  - Solo admite a midgard: `IPAddressAllow=localhost 192.168.10.1` con `IPAddressDeny=any`, un filtro eBPF en
    el cgroup de la unidad. Mimir sale de su contenedor con la IP de midgard (masquerade de Docker).
  - No va en nftables: no choca con las reglas de Docker y viaja con la unidad.
  - Comprobado el 2026-10-25: midgard y Mimir leen `host.prom`; el PC, en la misma LAN, no obtiene respuesta.
- **Mimir lo recoge en el mismo job `thor`**, con la etiqueta `host="nidavellir"`. Las series de midgard
  siguen sin `host`, así que su historia y sus paneles no cambian.
- **Las alertas de Thor valen para los dos hosts** y nombran el host solo cuando lo hay. Las de las WAN y
  el espacio del NAS solo cuentan las series de midgard. Hay dos alertas nuevas:
  - `ServicioDeHostCaido`: nidavellir no tiene el vigía de servicios de midgard, que avisa directo a ntfy.
  - `HostReiniciado`: un arranque que nadie pidió es un apagón o un cuelgue que resolvió el watchdog.
- **Thor publica dos métricas nuevas en todos los hosts:** `yggdrasil_arranque_timestamp_seconds` y
  `yggdrasil_cpu_temperatura_celsius`.
- **El resumen trae `hosts`.** La consulta suma `up{job="thor"}`, para que un host colgado siga en la lista
  (a 0) en vez de desaparecer cuando sus series caducan.
- **En el tablero, cada host es un bloque dentro del panel de midgard** (antes «Host», ahora «Midgard»):
  - Abre con una cabecera que dice cómo está («encendido 7 h», «arrancó hace 4 min», «NO RESPONDE») y la
    temperatura del procesador.
  - Lo siguen sus discos, volúmenes y servicios, con la misma densidad del panel.
  - Un panel propio en la columna de las WAN no cabía: a 705 px de alto tapaba la segunda WAN.

**Alternativa descartada:** que midgard trajera `host.prom` por SSH con una clave limitada a `cat`. Evitaba
el puerto, pero sumaba una clave y un temporizador. La mudanza de Bragi necesitará además su propio puerto
de métricas (9470) en la LAN, con el mismo filtro.

**Impacto en el threat model:** nota en T2. El 9471 de nidavellir sirve Thor (Interno: discos, servicios y
temperatura), no la API de Prometheus, y solo a midgard.

## Revisión 2026-12-06 (1.2.0): la Galaxy Tab 2 deja de ser el objetivo

**Contexto.** Desde el 2026-12-06 en la pared hay una tablet T11620-6: Android 16, WebView Chromium 140, 1920×1200
físicos con `devicePixelRatio` 1,5. La V2 del tablero (proyecto YGGDRASIL en Linear, HIG-220) está pensada para
esa resolución, con unas 40 gráficas SVG. La Galaxy Tab 2 (Chromium 81, 1 GB) obligaba a:
- escribir ES2017;
- prescindir del `gap` de flexbox;
- recargar el WebView entero cada 6 h.

Mantener las dos tablets duplicaba las pruebas de layout.

**Decisión (Jeremi, 2026-12-06).** La Galaxy Tab 2 se retira y deja de probarse. El único objetivo es la T11620-6.
- La app mantiene `minSdk` 25: no hace falta subirlo, y el APK actual funciona en Android 16.
- El código de la V1 se queda como está. Lo nuevo puede usar lo que da Chromium 140.
- La recarga de 6 h se revisará con medidas en la tablet nueva (HIG-245).

**Consecuencias.**
- **Sin `navigator.getBattery`.** Chromium 140 solo lo da a páginas seguras, así que la app lo sustituye con
  `HlidskjalfBateria` (0.5.31).
- **Se cumple la condición de revisión de este ADR** («si la tablet se cambia por un dispositivo con navegador
  moderno, reconsiderar Odín en kiosco»). Se evalúa en el PRD de la V2 (HIG-223). Hasta entonces sigue la página
  de Nornas: Odín exige guardar una credencial de Grafana en la tablet, y esa razón no depende del navegador.

## Revisión 2026-12-06 (2.0.0): el Observability Wallboard de YGGDRASIL

**Aceptada por Jeremi el 2026-12-06** (HIG-225).

**Contexto.** La 1.x enseña **el estado de midgard ahora mismo**: la cabecera dice «MIDGARD», no hay historia y cada
alerta es una fila. Hoy el tablero cubre dos nodos (midgard y nidavellir), FAFNIR y los servicios de Hive. La V2
(PRD [F-002](../../01-requirements/hlidskjalf-v2.md), aprobado el 2026-12-06) lo convierte en el **Observability
Wallboard de YGGDRASIL**, con historia, incidentes correlacionados y un estado global. Cambia el alcance del tablero,
no solo su aspecto. Por eso es versión mayor.

**Decisión.**
- **Identidad.** Tres niveles separados, en toda la interfaz:
  - **YGGDRASIL** es el proyecto, la marca principal, con su isotipo
    ([identidad](../identidad/README.md));
  - **HLIDSKJALF / OBSERVABILITY WALLBOARD** es la interfaz, el identificador secundario;
  - **MIDGARD** y **NIDAVELLIR** son nodos, con una tarjeta cada uno, y dejan de dar nombre al tablero. **FAFNIR**
    conserva su identidad en «Protección de datos».
- **Filosofía:** «YGGDRASIL — Everything is connected. HLIDSKJALF — Observe everything. Prioritize what matters.» El
  tablero responde en 5 s qué está mal, por orden de gravedad. A 3 m el estado global se lee por color; a 1 m, el
  detalle (PRD 0.2.0).
- **Modo principal: wallboard.** Vista única y fija, sin navegación ni interacción más allá de la salida del kiosco
  que ya existe. Para investigar está Odín.
- **Resolución nativa 1920 × 1200 (16:10)** en la T11620-6. La página se maqueta en px de la maqueta y se escala con
  `zoom` en la raíz: 1 px de maqueta es 1 px físico ([sistema visual](../../02-design/hlidskjalf-v2-sistema-visual.md)).
  Como no hace falta cambiar el viewport de la app, la página V2 no depende de un APK nuevo.
- **Tablet:** solo la T11620-6. La Galaxy Tab 2 sigue retirada (1.2.0). `minSdk` 25 se mantiene.
- **Historia:** un endpoint aparte, `/hlidskjalf/historia`, con consultas fijas y caché por niveles
  ([ADR-0015](ADR-0015-historia-hlidskjalf.md)). El resumen de 15 s sigue como está.
- **Se mantiene de la 1.x:**
  - Nornas sirve la página y el resumen;
  - el token de solo lectura en el fragmento de la URL;
  - la CSP por hash, la página única sin framework y la app kiosco sin Gradle;
  - ningún puerto nuevo en midgard.
- **La identidad visual no renombra identificadores internos.** La tabla de lo que cambia y lo que no está en
  [`naming.md`](../naming.md#identidad-visual-hlidskjalf-v2) (0.6.0).
- **Se cierra la condición de revisión de la 1.2.0,** que pedía reconsiderar Odín en kiosco. Se descarta otra vez:
  - Odín sigue exigiendo una credencial de Grafana guardada en la tablet;
  - Grafana no tiene estado global ni incidentes correlacionados;
  - el PRD deja fuera expresamente sustituir a Odín.

**Alternativas consideradas.**
| Opción | Pros | Contras |
|---|---|---|
| Identidad visual sin renombrar nada interno (elegida) | Mimir conserva la historia; las alertas, los silencios, los paneles y la tablet siguen igual | Conviven el nombre de la interfaz y los internos (`yggdrasil-node-red`, `midgard/...` en MQTT, series de midgard sin `host`) |
| Renombrar también lo interno (`host="midgard"` en todas las series, paquete `com.higerotech.yggdrasil`, endpoints `/yggdrasil/*`) | Un solo vocabulario | Rompe 30 d de historia en Mimir y los silencios activos. Un paquete nuevo es otra app: hay que reinstalarla y volver a escribir el token. Ningún usuario lo ve |
| Mantener «MIDGARD» como nombre del tablero | Nada que cambiar | Uno de dos nodos daría nombre al tablero entero, y nidavellir quedaría como añadido |
| Odín en kiosco ahora que el navegador lo aguanta | Paneles hechos, historia nativa | Credencial de Grafana en la tablet; sin estado global ni incidentes; layout que cambia con los datos |

**Consecuencias.**
- **Positivas:**
  - el tablero se llama como lo que enseña;
  - cada nodo es una entidad más, y un tercer nodo cabe sin rediseñar la cabecera.
- **Negativas:**
  - la documentación y la interfaz dicen «HLIDSKJALF» y «YGGDRASIL», pero el código, las series y los contenedores
    siguen con sus nombres. `naming.md` es la referencia para traducir de unos a otros;
  - la etiqueta y el icono de la app cambian con el APK 0.2.0 (HIG-231), que hay que instalar por adb.
- **Threat model:** la identidad no cambia ninguna amenaza.
  - T6 deja de hablar del «estado de midgard»: el tablero enseña el de los dos nodos, con la misma clasificación
    (Interno).
  - La carga de las consultas de rango es de la ADR-0015 y se modela en HIG-228.
- **Clasificación de datos:** sin cambios. El token es Restringido y lo que se ve, Interno.
- **Condiciones de revisión:**
  - si un tercer nodo no cabe en la retícula de 1920 × 1200;
  - si el tablero se quiere ver fuera de casa: por WireGuard, nunca publicado en las WAN, como en la 1.x.

# Hlidskjalf, el Observability Wallboard de YGGDRASIL

Hlidskjalf (Hliðskjálf) es el trono desde el que Odín ve todos los mundos. Aquí es una tablet fija en la pared que
responde, a 3 m y de un vistazo, a una pregunta: **¿hay algo mal en casa ahora mismo?** Enseña las dos conexiones a
internet, los incidentes abiertos, los dos servidores (midgard y nidavellir) y el Pi (vanaheim), la protección de los datos y los
servicios. A 1 m enseña el detalle: cifras, tendencias y la historia de las últimas 24 h y de los últimos 30 días.
Decisión y alternativas en [ADR-0007](../docs/00-project/adr/ADR-0007-hlidskjalf-tablero-pared.md); requisitos en
el [PRD de la V2](../docs/01-requirements/hlidskjalf-v2.md).

| | |
|---|---|
| **En producción** | La V2 (`0.5.33`): la retícula nueva con historia, incidentes agrupados y protección de datos |
| **Tablet** | T11620-6, Android 16, la única soportada (ver [Tablet](#tablet)) |
| **Refresco** | El resumen cada 15 s y la historia cada 60 s |
| **Acceso** | Solo lectura, con un token en la URL que nunca sale de midgard ni de la tablet |

```mermaid
flowchart LR
    T["Tablet T11620-6<br/>app HLIDSKJALF, WebView"]
    N["Nornas :1880<br/>token Bearer"]
    M[("Mimir<br/>consultas instantáneas y de rango")]
    G["Gjallarhorn<br/>alertas y silencios"]
    H["Thor y Fáfnir, en cada host<br/>discos, espacio, servicios,<br/>respaldos, copias, ruta"]
    T -- "GET /hlidskjalf/ (la página)" --> N
    T -- "GET /hlidskjalf/resumen, cada 15 s" --> N
    T -- "GET /hlidskjalf/historia, cada 60 s" --> N
    N --> M
    N --> G
    H -- "métricas" --> M
```

Componentes y secuencia en [architecture.md](../docs/02-design/architecture.md#hlidskjalf-v2--componentes-estructura-y-comportamiento).

## Qué enseña

| Bloque | Qué enseña | Fuente |
|---|---|---|
| Cabecera | YGGDRASIL / HLIDSKJALF, el estado global (OPERACIÓN NORMAL, DEGRADADA, CRÍTICA o SIN DATOS) con su frase, la frescura, la fecha y la hora. Con el resumen v2, el estado es `estado_global` y la línea cuenta incidentes, avisos y hallazgos («2 incidentes · 1 hallazgo operacional»); con el v1, en la transición, sale de las alertas. La frescura dice con color y palabra si el resumen es fresco (hasta 30 s), va retrasado (hasta 60 s), es viejo o no hay conexión (desde el primer fallo, en gris como SIN DATOS: el rojo es solo para los incidentes críticos). Zonas de ancho fijo (HIG-229) | Resumen |
| KPI | internet de 30 días, WAN en línea, respaldos al día y servicios operativos, cada uno con el hueco de su tira de historia | Resumen |
| 01 / Conectividad | una tarjeta por WAN: estado, ruta, latencia p95, pérdida, disponibilidad de 30 días y la última medición de bajada y subida frente al SLO. Caída, en vez de las velocidades, desde cuándo (la hora de su `WanCaida`) | `wan:*`, Sleipnir, Thor, Alertmanager |
| 02 / Centro de incidentes | los incidentes (las alertas sin silenciar ni inhibir, agrupadas por entidad), de la más grave a la más leve, con su tendencia; después los avisos y los hallazgos. Tres caben en sus huecos y una línea nombra los demás | Alertmanager |
| 03 / Infraestructura y protección de datos | MIDGARD (SMART de cada disco, solo los contadores que no están a cero, y espacio de cada volumen), NIDAVELLIR (estado, CPU, discos, volúmenes y servicios), VANAHEIM (lo mismo, con la RAM y el uso de CPU en lugar de los discos) y PROTECCIÓN DE DATOS (lo que Fáfnir ve en riesgo o bajo política, y la edad y el resultado de cada respaldo, en ámbar si pasa de 26 h). La frescura de Thor va en la etiqueta de estado | Thor, Fáfnir |
| 04 / Ecosistema de servicios | una ficha por contenedor de midgard con su tira de 24 h; las unidades del host solo con ficha si fallan, las demás contadas en la cabecera | Thor (inventario del vigía) |

La página es la retícula de la V2, de 1920 × 1200 px de maqueta
([sistema visual](../docs/02-design/hlidskjalf-v2-sistema-visual.md)): cada bloque tiene posición y tamaño fijos, y
nada se mueve cuando llegan o faltan datos. Un bloque sin datos enseña su esqueleto atenuado, con «—», nunca en
verde. Las tiras y las tendencias salen de `/hlidskjalf/historia`: si la historia no llega, sus huecos quedan vacíos
y el resto del tablero sigue al día.

### Capturas

Hechas en la T11620-6 con la vista previa (`vista-previa.sh probar`), con datos de los escenarios, no de
producción. La cabecera de batería («Tablet sin cargar») es la de la tablet de verdad.

| Todo sano (`tablero-sano`) | Degradada, el estado del 06-dic (`resumen-v2-maqueta`) |
|---|---|
| ![OPERACIÓN NORMAL: las dos WAN en línea, sin incidentes y todos los servicios operativos](capturas/v2-sano.webp) | ![OPERACIÓN DEGRADADA: wan2 con pérdida, FAFNIR con redundancia insuficiente y el hallazgo SMART de sda](capturas/v2-degradada.webp) |

| wan1 caída (`tablero-wan1-caida`) | Sin datos de FAFNIR (`tablero-historia-parcial`) |
|---|---|
| ![OPERACIÓN CRÍTICA: WAN 01 caída desde hace 2 h, en rojo, y un incidente en el centro](capturas/v2-wan1-caida.webp) | ![PROTECCIÓN DE DATOS en gris, SIN DATOS, porque la historia no trae FAFNIR; el KPI también en gris](capturas/v2-sin-fafnir.webp) |

### Historia

| Nivel | Paso | Qué alimenta | Nornas la recalcula |
|---|---|---|---|
| 60 min | 1 min | latencia p95 y pérdida de cada WAN | cada minuto |
| 24 h | 30 min | tiras de las WAN y de los servicios; temperatura, espacio y SMART de los hosts; throughput; lo que Fáfnir ve en riesgo; los eventos (rachas de alertas) | cada 5 min |
| 30 d | 1 día | disponibilidad de internet y de cada WAN, resultado de los respaldos, servicios de los hosts y Fáfnir | cada hora |

Las consultas son de rango y fijas, y cada nivel tiene su caché en Nornas, que se renueva al ritmo de la tabla
([ADR-0015](../docs/00-project/adr/ADR-0015-historia-hlidskjalf.md)).

### Colores

| Color | Qué significa |
|---|---|
| Verde | Sano: OPERACIÓN NORMAL, una WAN en línea, un respaldo al día |
| Ámbar | Atención: degradado, un hallazgo, un respaldo de más de 26 h, Fáfnir con algo en riesgo |
| Rojo | Solo los incidentes críticos: una WAN caída, un servicio caído, un respaldo fallido, un disco sin montar |
| Gris | No se sabe: SIN DATOS, «Sin conexión», un hueco sin dato en una tira |

El estado nunca va solo por color: siempre lleva su palabra («● DEGRADADA») o el valor con su unidad. Perder la
conexión es no saber, no un incidente, y por eso es gris (decisión del 2026-12-07). Los tonos exactos y su validación
para daltonismo están en el [sistema visual](../docs/02-design/hlidskjalf-v2-sistema-visual.md).

Si la tablet se queda 60 s sin un resumen nuevo, la cabecera pasa a SIN DATOS y los bloques pasan a gris: los últimos
valores se leen, pero nunca enseña en verde algo que no sabe. También avisa de la batería de
la tablet si no carga, si baja con el cable puesto (el USB de un PC no le da corriente suficiente) o
si queda por debajo del 20 %. La batería la lee de `navigator.getBattery` y, si el WebView no la da,
de la app (`window.HlidskjalfBateria.estado()`, ver [Tablet](#tablet)).

Nada se pierde sin avisar. MIDGARD, NIDAVELLIR, VANAHEIM y PROTECCIÓN DE DATOS tienen un sitio fijo para cada cosa. La
matriz de servicios tiene 12 fichas: si hacen falta más, los que fallan van primero y la última ficha junta el
resto con sus nombres. Con
más de tres incidentes, los tres primeros pasan a dos líneas y los demás se nombran en una.

## Piezas

- `deploy/nornas/hlidskjalf/`: la página (`index.html`, `tablero.css`, `tablero.js`) y la fuente Inter
  (`inter-latin.woff2`, con su licencia en `LICENCIA-INTER.txt`). `compilar.py` mete el CSS, el JS y la fuente
  en base64 en el HTML, y calcula la CSP por hash, con `font-src data:` y sin orígenes externos. Lo usan
  `deploy/nornas/generar-flujo.py`, que la mete en el flujo, y la vista previa. Pruebas en
  `deploy/nornas/tests/hlidskjalf.test.mjs`.
- `hlidskjalf/fuente/subconjunto-inter.sh`: rehace `inter-latin.woff2` desde el zip oficial de Inter 4.1, en un
  contenedor con fontTools fijado. El resultado es el mismo byte a byte. Solo hace falta para cambiar los caracteres
  o los ejes. Después hay que regenerar el flujo:
  `bash hlidskjalf/fuente/subconjunto-inter.sh && python3 deploy/nornas/generar-flujo.py`.
- `deploy/nornas/src/hlidskjalf-*.js`: autorización y resumen (nodos function de Nornas). El resumen es la
  versión 2 desde HIG-235: el v1 de siempre más el estado global, los incidentes correlacionados, los avisos, los
  hallazgos y la frescura ([contratos](../docs/02-design/hlidskjalf-v2-contratos.md)). Desde HIG-233,
  `GET /hlidskjalf/historia` da la historia en tres niveles (60 min, 24 h y 30 d), con consultas de rango fijas y
  una caché por nivel ([ADR-0015](../docs/00-project/adr/ADR-0015-historia-hlidskjalf.md)). Desde HIG-236
  trae también los eventos de 24 h (rachas de `ALERTS`) y la tendencia de cada incidente.
- `hlidskjalf/app/`: la app Android «HLIDSKJALF», versión 0.2.1 (una actividad con WebView, `minSdk` 25),
  con el icono adaptativo del isotipo. La página se titula «YGGDRASIL | HLIDSKJALF» y lleva el favicon del
  isotipo en `data:` (HIG-231).
- `hlidskjalf/construir.sh` y `hlidskjalf/instalar.sh`.
- `hlidskjalf/vista-previa.py`, `hlidskjalf/vista-previa.sh` y `hlidskjalf/escenarios/`: probar el diseño
  en la tablet real con escenarios fijos (ver abajo).

## Tablet

**Tablet T11620-6**, la única que se soporta desde el 2026-12-06 (ADR-0007 1.2.0):
- Android 16 (API 36) y WebView Chromium 140.
- Pantalla de 1920×1200 a 240 dpi: la página ve 1280×800 px CSS con `devicePixelRatio` 1,5.
- Llega a midgard por la Wi-Fi de casa, con su cargador de pared.
- Se instala por adb inalámbrico (*Opciones de desarrollador → Depuración inalámbrica*). Esa opción se apaga al
  reiniciar la tablet y el puerto cambia cada vez que se activa.

La app sigue con `minSdk` 25. La Galaxy Tab 2 10.1 (GT-P5100, Android 7.1.2, WebView Chromium 81) **se retiró**
y ya no se prueba en ella. El código de la V1 sigue siendo ES2017, pero lo nuevo puede usar CSS y JavaScript
de Chromium 140.

En esta tablet `navigator.getBattery` no existe:
desde la 103, Chromium solo la da a páginas seguras, y el tablero se sirve por http en la LAN. Por eso
la app expone la batería de Android a la página (`Bateria.java`, `HlidskjalfBateria.estado()`, que
devuelve `{"nivel":0.46,"cargando":true,"enchufe":"ac"}`), y la página la consulta cada minuto
cuando no tiene `getBattery`. Solo lectura, y el WebView no sale del origen del tablero. Para que el
aviso funcione hacen falta las dos piezas: la app nueva en la tablet y la página nueva en midgard
(llega con la versión siguiente de Nornas).

## Compilar

Hace falta un JDK 17 y el SDK de Android con `platforms;android-25` y `build-tools;34.0.0`:

```sh
sdkmanager --sdk_root="$ANDROID_HOME" "platforms;android-25" "build-tools;34.0.0"
ANDROID_HOME=<sdk> bash hlidskjalf/construir.sh          # → hlidskjalf/build/hlidskjalf.apk
```

En Windows, `ANDROID_HOME` sin espacios (sirve la ruta corta 8.3 del perfil, `C:/Users/XXXXXX~1/...`): los `.bat`
del SDK se rompen con espacios. Se firma con la clave de depuración de `~/.android/debug.keystore`;
reinstalar encima exige la misma clave, así que conviene compilar siempre en el mismo PC. El CI
compila con una clave efímera, solo para comprobar que compila.

## Instalar

Con la tablet conectada por USB y la depuración autorizada. La URL lleva el token de solo lectura,
que nace y vive en el `.env` de midgard; esta orden lo lleva de midgard a la tablet por tuberías,
sin imprimirlo ni ponerlo en la línea de órdenes de ningún proceso:

```sh
ssh jalcala@midgard \
    "sudo sed -n 's/^HLIDSKJALF_TOKEN=//p' /srv/apps/yggdrasil/deploy/.env" \
  | sed 's|^|http://<IP LAN de midgard>:1880/hlidskjalf/#t=|' \
  | bash hlidskjalf/instalar.sh --inicio
```

- `--inicio` hace de Hlidskjalf la pantalla de inicio: el botón de inicio y el encendido vuelven al
  tablero. Sin él, la app se abre igual al arrancar la tablet.
- Para actualizar solo el APK y conservar la URL: `bash hlidskjalf/instalar.sh </dev/null`.
- **Salir del kiosco**: cinco toques seguidos en la esquina superior izquierda abren los Ajustes.
  Desde ahí, *Aplicaciones → Pantalla de inicio* devuelve el lanzador de siempre.
- **Recargar el tablero** (por ejemplo, tras un despliegue de Nornas): la acción `RECARGAR`, el botón de inicio y
  atrás, desde la app 0.2.1. Sin tocar nada, la app recarga sola cada 6 h.

  ```sh
  adb shell am start -a com.higerotech.hlidskjalf.RECARGAR -n com.higerotech.hlidskjalf/.Tablero
  ```

  Si la página que se ve ya es la del tablero, la app pasa por `about:blank` y vuelve a cargarla (HIG-253). Un
  `loadUrl` a la misma página solo cambia el fragmento `#t=`, y Chromium lo trata como una navegación dentro del
  mismo documento: hasta la 0.2.0 no se recargaba nada, ni llegaba el token nuevo de `instalar.sh`.
  `WebView.reload()` tampoco sirve: en el WebView 140 de la T11620-6 no inicia ninguna navegación. Con una app
  0.2.0 o anterior, la recarga es por CDP: `ANDROID_SERIAL=<tablet> node hlidskjalf/rendimiento.mjs recargar`.

  **Nunca con `am start -S` ni `am force-stop`.** En Android 16, parar a la fuerza la app que hace de
  pantalla de inicio y relanzarla deja el renderer del WebView rechazado y el tablero en negro. Se
  comprobó el 2026-12-06. `adb install -r` no lo provoca.

### Tablero en negro

En el logcat sale `ActivityManager: Unable to launch app com.higerotech.hlidskjalf/... process is bad`, y DevTools
no responde. Se arregla sin reiniciar la tablet, que además apagaría la depuración inalámbrica:

```sh
for p in com.higerotech.hlidskjalf \
         com.google.android.webview:sandboxed_process0:org.chromium.content.app.SandboxedProcessService0:0 \
         com.google.android.webview:sandboxed_process0:org.chromium.content.app.SandboxedProcessService0:1; do
  adb shell cmd activity clear-bad-process "$p" </dev/null
done
adb shell am start -a com.higerotech.hlidskjalf.RECARGAR -n com.higerotech.hlidskjalf/.Tablero
```

Si midgard no tiene aún el token (instalaciones anteriores a la 0.5.9), se crea dentro de midgard,
sin que pase por la pantalla ni por argumentos, y se recrea Nornas:

```sh
sudo -u deploy sh -c 'cd /srv/apps/yggdrasil/deploy &&
  grep -q "^HLIDSKJALF_TOKEN=." .env || { T=$(openssl rand -hex 32) awk "BEGIN{print \"HLIDSKJALF_TOKEN=\" ENVIRON[\"T\"]}" >> .env; }'
```

(`bootstrap-midgard.sh` lo hace solo en instalaciones nuevas: genera cualquier `*_TOKEN` que falte.)

## Probar sin tocar midgard

`adb reverse tcp:1880 tcp:1880` hace que el `127.0.0.1:1880` de la tablet llegue al PC. Con un
Node-RED local que importe el flujo (`deploy/nornas/init/importar-flujo.mjs`) y túneles SSH a Mimir
y Gjallarhorn (`HLIDSKJALF_MIMIR_URL`, `HLIDSKJALF_GJALLARHORN_URL`), la tablet enseña datos reales
servidos por la versión en desarrollo.

## Probar el diseño en la tablet

Para un cambio de la página (`deploy/nornas/hlidskjalf/`), sin Node-RED ni desplegar. `vista-previa.py`
sirve la página tal como está en disco, con la CSP del flujo, y un escenario fijo como resumen. Como historia sirve
la de la maqueta (`deploy/nornas/tests/fixtures/historia-v1-maqueta.json`), o la del campo `_historia` del escenario
(ruta relativa al escenario; con `null` responde 503 y las tiras salen en gris). La
página lleva además un medidor: a los 4 s compara cada bloque con la retícula, en px de maqueta, e informa de
lo que queda recortado, solapado o fuera de la pantalla. La tablet llega al PC por `adb reverse`.

```sh
python3 hlidskjalf/vista-previa.py                       # en otra terminal; puerto 8099
bash hlidskjalf/vista-previa.sh abrir                    # guarda la URL de producción y pasa a la vista previa
bash hlidskjalf/vista-previa.sh probar hlidskjalf/escenarios/estres.json
bash hlidskjalf/vista-previa.sh recorrer                 # los ocho de escenarios/tablero.lista, con su captura
bash hlidskjalf/vista-previa.sh cerrar                   # restaura la URL (la compara por SHA-256)
```

`probar` recarga la tablet con el escenario y guarda la captura en `hlidskjalf/build/vista-previa/`.
Imprime la caja de cada bloque, lo que no se ve entero y el contraste del texto más justo, y **sale con 1 si un bloque
se sale de la retícula, se pierde algo o un texto no llega a WCAG AA** (HIG-246; el esqueleto atenuado es una
excepción y se cuenta aparte). Cada `probar` carga una URL nueva (`?prueba=`), que también recarga con una app 0.2.0 o anterior.
`recorrer` hace `probar` con cada escenario de `escenarios/tablero.lista` (o de la lista que se le pase) y guarda
`tablero-<n>-<escenario>.png`; sale con 1 si alguno pierde algo. El informe dice también el estado de la cabecera, y
si el escenario trae `_espera` (`tablero-sin-conexion.json`), falla cuando la cabecera no llega a él. `abrir` y `probar`
se niegan a seguir si el servidor del puerto no es este `vista-previa.py` (lo dice su cabecera `X-Vista-Previa`): en
Windows, uno viejo puede seguir escuchando y el nuevo no arranca.
`abrir` copia `files/url`, que lleva el token, a `files/url.orig` con `run-as`, sin imprimirla.
`cerrar` la devuelve. Sin `cerrar`, la tablet se queda en la vista previa.

| Escenario | Qué tiene |
|---|---|
| `normal.json` | todo en orden |
| `deploy/nornas/tests/fixtures/resumen-v2-*.json` | los resúmenes v2 del contrato: degradado (la maqueta), crítico con silencio y avisos, y sin Gjallarhorn |
| `wan2-caida.json` | el resumen real del 2026-10-19, con wan2 caída. Su historia (`historia-wan2-caida.json`) es la de la maqueta con la caída de wan2 desde su `WanCaida` |
| `wan2-degradada.json` | wan2 con un 5,5 % de pérdida y su `WanDegradada`, como en la maqueta, y wan1 con Sleipnir midiendo |
| `incidentes-0.json`, `-1`, `-3` y `-6` | resúmenes v2 con 0, 1, 3 y 6 incidentes para el Centro de incidentes. El de 0 lleva el hallazgo de sda, y el de 6, un recordatorio, así que hay 7 filas y una línea nombra las 4 que no caben |
| `hosts-sano.json`, `hosts-smart.json`, `hosts-sin-datos.json` y `hosts-lleno.json` | las tarjetas MIDGARD y NIDAVELLIR (HIG-241): sanas; con contadores SMART en el HDD de cada host; sin Mimir, en esqueleto; y con el NAS al 98 %, medios al 92 % y el SSD de midgard sin montar. `hosts-lleno` trae su historia (`historia-hosts-lleno.json`), con el NAS subiendo del 95 al 98 % |
| `vanaheim-sano.json`, `-caido` y `-apretado` | las cuatro tarjetas de 03 (HIG-288), con el caso real del HDD sda de midgard (1375 no corregidos, 16 pendientes y 16 incorregibles): el Pi sano; el Pi que no responde; y lo más largo que puede salir, con los datos del Pi viejos, un servicio caído, su disco al 98 % y un equipo nuevo («zeta») que no responde en el pie de NIDAVELLIR |
| `vanaheim.lista` | los tres anteriores, `hosts-smart` (sin el Pi, en esqueleto), `hosts-sin-datos`, `hosts-lleno` y `proteccion-respaldo-viejo`, para `recorrer`. En las tarjetas de 03 el informe falla si un texto o un gráfico se corta, se pisa con otro o baja de 12 px. `estres` y `extremo` fallan ahí: con los dos discos de midgard enfermos a la vez, la línea de SMART ya se cortaba antes de HIG-288 |
| `proteccion-sana.json`, `-insuficiente`, `-respaldo-viejo` y `-respaldo-fallido` | PROTECCIÓN DE DATOS (HIG-242), cada uno con su historia: FAFNIR a cero y los respaldos al día; «personal» con 201,1 GB bajo política, como en Mimir; Yggdrasil sin intentos dos noches (40 h) y Bifröst con 31 h; y el intento de hoy fallido, con otro hace 10 días |
| `servicios-sano.json`, `-caido` y `-intermitente` | la matriz de servicios (HIG-243), cada uno con su historia: todo en orden sin un fallo en 24 h; Grafana (Odín) caído desde hace hora y media, con su incidente; y Mosquitto (Ratatosk) en marcha tras caer tres veces en 24 h |
| `estres.json` | cinco alertas, errores del SSD, NAS al 2,8 %, Bifröst con 31 h, Thor sin datos y cinco servicios caídos. Con este escenario la 0.5.12 perdía cuatro filas de Host |
| `extremo.json` | `estres.json` con once servicios caídos (cuatro filas de fichas) |
| `sin-conexion.json` | el servidor corta la conexión sin responder: SIN DATOS y «Sin conexión», los dos en gris |
| `tablero.lista` | los ocho escenarios del tablero completo (HIG-244), en orden: `tablero-sano`; la maqueta (`resumen-v2-maqueta.json`); `tablero-wan1-caida`; `tablero-sin-conexion`, que responde 10 s y después corta, y se mide a los 80 s, ya en SIN DATOS; `tablero-thor-viejo`, con midgard sin publicar desde hace 25 min; `incidentes-6`; `tablero-historia-parcial`, con la historia parcial del contrato; y `proteccion-respaldo-fallido`. Los recorre `vista-previa.sh recorrer` |
| `rendimiento-peor.json` | para medir ([Rendimiento](#rendimiento)): con `_rotar`, cada resumen es el escenario siguiente de `tablero.lista` (sin los que cortan la conexión), así que todo el tablero cambia cada 15 s. Nornas nunca hace eso |
| `rendimiento-real.json` | para medir: la maqueta con `_variar`, que mueve en cada resumen lo que se mueve en producción (latencias, edad de Thor, temperatura de la CPU, espacio libre y los tiempos que crecen). Es el escenario del soak |

Las alertas, los incidentes, los avisos y los hallazgos conservan su antigüedad: el servidor desplaza todo `desde` y
`hasta` lo mismo que `generado` hasta la hora actual, y las marcas de la historia (los eventos de 24 h), lo mismo que
su `generado_en`. Para un escenario con datos de hoy, el resumen de midgard se guarda en `build/`, con el
token dentro del contenedor:

```sh
ssh jalcala@midgard 'docker exec yggdrasil-node-red sh -c "wget -qO- --header \"Authorization: Bearer \$HLIDSKJALF_TOKEN\" http://127.0.0.1:1880/hlidskjalf/resumen"' \
  > hlidskjalf/build/vista-previa/hoy.json
```

El medidor también funciona en Chrome de escritorio sin interfaz.
`--window-size=1296,895 --force-device-scale-factor=1.5` da los 1280×800 px CSS de la tablet; con
`--window-size=1280,800`, la ventana se queda en 1264×705. El `zoom` reproduce la retícula a cualquier ancho, pero el tamaño que cuenta es el de
la tablet.

## Rendimiento

El presupuesto es el RNF03 del [PRD](../docs/01-requirements/hlidskjalf-v2.md): render de un refresco < 50 ms, heap
estable (±10 %) entre 1 h y 6 h y CPU del renderer en reposo < 5 %. Se midió en la T11620-6 con la V2 en la vista
previa (HIG-245, soak de 6 h del 2026-12-07 con `rendimiento-real.json`):

| Medida | Resultado | Presupuesto |
|---|---|---|
| Render del resumen (cada 15 s), de que llega hasta que el hilo queda libre | mediana 39,8 ms, máx 47,4 ms (54 refrescos trazados) | < 50 ms ✅ |
| Render de la historia (cada 60 s) | mediana 25,5 ms, máx 40,8 ms (11 refrescos) | < 50 ms ✅ |
| CPU del renderer en reposo, media de intervalos de 5 min | 2,7 % de un núcleo (máx 2,9 %) | < 5 % ✅ |
| Frames perdidos | 0 en 11 trazas de 75 s (unos 4.100 frames) | — |
| Memoria del proceso (PSS) entre 1 h y 6 h | renderer +0,6 %, app −1,7 % | — |
| Heap de JS tras GC entre 1 h y 6 h | 1.376 → 1.797 kB (+30,6 %); sin el código compilado, +2,2 % | ±10 % ✅ (ver abajo) |
| `process is bad` en el logcat | 0 | — |

Como referencia, la V1 en producción, medida igual durante 12 min el 2026-12-08:

| Medida | V1 (producción) | V2 (soak) |
|---|---|---|
| Render del resumen, mediana (máx) | 55,9 ms (60,8 ms) | 39,8 ms (47,4 ms) |
| CPU del renderer en reposo | 2,9 % | 2,7 % |
| PSS del renderer | 95 MB | 108 MB |
| Heap de JS tras GC | 0,8 MB | 1,4–1,8 MB |
| Frames perdidos | 0 en 3 trazas | 0 en 11 trazas |

La V2 pinta más deprisa que la V1, aunque enseña más: historia, tendencias y doce fichas. Gasta la misma CPU y
unos 13 MB más de memoria del proceso.

**El heap crece por código compilado, no por datos.** Una instantánea del heap a las 6 h, comparada con la de una
página recién cargada, da 475 kB más de código (V8 optimiza las funciones del tablero con las horas, por eso sube a
escalones y se queda plano entre ellos) y un 2,2 % más en todo lo demás: objetos, arrays, cadenas y DOM. La caché de
gráficos (`RECUERDO`) ocupa unos 14 kB. Jeremi aceptó el presupuesto con esa lectura (2026-12-07): el ±10 % está para
cazar fugas, y no la hay.

**Qué bajó el render.** La primera medida pasaba de 50 ms, y estos cambios de `tablero.js` lo dejaron dentro:

| Refresco | Antes | Después |
|---|---|---|
| Resumen, todo el tablero cambiando (`rendimiento-peor`) | 42–99 ms | 37–52 ms |
| Resumen, solo lo que cambia en producción (`rendimiento-real`) | 34–64 ms | 28–46 ms |
| Historia | 63–87 ms | 33–39 ms |

- `remendar()` cambia el DOM nodo a nodo desde una plantilla, en vez de reescribirlo con `innerHTML`.
- `ajustar()` escribe todos los cuerpos y mira el desborde una sola vez: un layout forzado, no cuatro.
- Las sparklines y las tiras se recuerdan por sus argumentos, y hay un `Intl.NumberFormat` por número de decimales.

El peor caso todavía puede llegar a 52 ms, pero Nornas nunca cambia todo el tablero de un resumen al siguiente.

**La recarga de 6 h no hace falta para la memoria.** Aun así, hace falta para que lleguen los despliegues, y recarga
desde la app 0.2.1 (ver [Instalar](#instalar), HIG-253).

**Cómo se mide.** `rendimiento.mjs` saca por adb la PSS y la CPU de la app y del renderer, y por CDP el heap tras una
recolección, los nodos y el render de cada refresco. Para el render envuelve el `fetch` de la página, sin trazar, y
cada 30 min graba 75 s de traza para las tareas y los frames. No lee la URL, que lleva el token:

```sh
python3 hlidskjalf/vista-previa.py &                                  # puerto 8099
bash hlidskjalf/vista-previa.sh probar hlidskjalf/escenarios/rendimiento-real.json
ANDROID_SERIAL=<nombre mDNS> REVERSO=8099 node hlidskjalf/rendimiento.mjs muestrear 365 5 6
node hlidskjalf/rendimiento.mjs informe                               # tabla, 1 h frente a 6 h, CPU, render y frames
```

- **`ANDROID_SERIAL` con el nombre mDNS** que da `adb devices` (`adb-<serie>-<id>._adb-tls-connect._tcp`), no
  ip:puerto: la depuración inalámbrica cambia de puerto en cada activación.
- **Android la apaga en cada cambio de red Wi-Fi.** Un salto de banda cuenta como cambio de red. El 2026-12-07,
  Smart Connect del punto de acceso llevaba la tablet de 2,4 a 5 GHz y de vuelta cada pocas horas, y cortó el soak
  dos veces. Desde entonces cada banda tiene su nombre y la tablet está en la de 2,4 GHz.
- **Para reactivarla, mejor el mosaico de ajustes rápidos.** Abrir Ajustes encima del tablero lo pausa: la CPU baja
  al 0,1 % y esas muestras no valen. Después, el botón de inicio vuelve al tablero.
- **Cada muestra rehace el `adb reverse`**, y una tablet perdida deja la muestra con su error sin parar la prueba.
  `INICIO` y `N0` continúan una prueba cortada.

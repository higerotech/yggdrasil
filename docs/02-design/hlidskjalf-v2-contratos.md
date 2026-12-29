# Hlidskjalf V2 — contratos JSON del resumen v2 y de la historia

* **Estado:** approved
* **Fecha:** 2026-12-28
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 0.7.0
* **Linear:** HIG-228 (hito «2 · Diseño», Gate 1 de la V2)
* **Requisitos:** RF02, RF03, RF04, RF05, RF06, RF07, RF08, RNF04, RNF06, RS01 y RS02 del [PRD F-002](../01-requirements/hlidskjalf-v2.md);
  [ADR-0015](../00-project/adr/ADR-0015-historia-hlidskjalf.md) (historia)

Este documento define lo que Nornas devuelve a la tablet en `GET /hlidskjalf/resumen` (versión 2) y en
`GET /hlidskjalf/historia` (versión 1). Los esquemas son la fuente de verdad; este texto explica las reglas que un
esquema no puede expresar: cómo se agrupan las alertas, cuándo cambia el estado global y qué es un hallazgo.

## 1. Ficheros

| Fichero | Qué es |
|---|---|
| [`deploy/nornas/contratos/hlidskjalf-resumen-v2.schema.json`](../../deploy/nornas/contratos/hlidskjalf-resumen-v2.schema.json) | Esquema del resumen v2 (JSON Schema 2020-12) |
| [`deploy/nornas/contratos/hlidskjalf-historia-v1.schema.json`](../../deploy/nornas/contratos/hlidskjalf-historia-v1.schema.json) | Esquema de la historia v1 |
| `deploy/nornas/tests/fixtures/resumen-v2-*.json` | La maqueta del 2026-12-06 (DEGRADADA), una WAN caída con un silencio y un aviso (CRÍTICA) y Gjallarhorn sin responder (SIN DATOS) |
| `deploy/nornas/tests/fixtures/historia-v1-*.json` | Historia completa con las dimensiones reales de Mimir, y la misma con un bloque fallido (`parcial`) |
| [`deploy/nornas/tests/esquema.mjs`](../../deploy/nornas/tests/esquema.mjs) | Validador mínimo, sin dependencias: las pruebas corren en la imagen de Node-RED, sin npm. Una palabra clave de JSON Schema que no conoce es un error |
| `deploy/nornas/tests/hlidskjalf.test.mjs` | Cinco pruebas nuevas, «contratos: …». Comprueban que los fixtures cumplen el esquema, que el esquema rechaza lo que no admite, que la página V1 sigue funcionando con el resumen v2, la coherencia de cada respuesta y el presupuesto de 50 KB |

Los fixtures son el contrato con datos: la implementación (hito 4) tiene que producir exactamente esa forma, y
`tablero.js` aprende a pintarla con ellos.

## 2. Versionado y compatibilidad

- **Cada respuesta lleva `version`.** El resumen pasa de 1 a 2. La historia nace en 1.
- **El resumen v2 es un superconjunto del v1.** Conserva todos los campos de la V1 con el mismo significado
  (`fuentes`, `hogar`, `wan`, `alertas`, `host`, `servicios` y `hosts`) y añade seis: `estado_global`, `contadores`,
  `incidentes`, `avisos`, `hallazgos` y `frescura`. La página V1 ignora lo que no conoce: la prueba la pinta con los
  tres fixtures del v2.
- **Qué sube la versión.** Quitar o renombrar un campo, o cambiar su tipo o su significado. Añadir un campo no la
  sube, pero hay que declararlo en el esquema: los dos tienen `additionalProperties: false`, así que la prueba falla
  si la implementación manda algo que el contrato no dice.
- **Lo que añade Vör** (HIG-295, 2026-12-28), sin subir la versión y sin cambiar la tablet:
  - `pia`: si el túnel responde, si el desvío está activo y cuántos equipos lleva.
  - `cpu_pct`, `memoria_pct` y `actualizacion`, en `host` y en cada `hosts`.
  - `respaldos` en cada `hosts`: los de ese host. Los de `host` siguen siendo solo los de midgard. Un host sin respaldos lleva la
    lista vacía, y uno que se intentó y nunca salió bien va con sus fechas a `null`.
  - Lo que Mimir no tiene va a `null`, como el resto.
- **Los campos de la V1 salen en el resumen v3,** cuando la página V2 esté desplegada y la V1 retirada.
- **Fechas.** Las marcas de Nornas son segundos desde 1970 (`generado`, `generado_en`, `inicio`). Las fechas que
  vienen de Gjallarhorn (`desde`, `hasta`) siguen en ISO 8601, como en la V1.

## 3. Correlación: la entidad de cada alerta

Un incidente agrupa las alertas activas de **la misma entidad** (taxonomía de HIG-221). La entidad se deduce de las
etiquetas de la alerta, en este orden; gana la primera regla que encaja. Antes de agruparlas, toda alerta con
`tipo="recordatorio"` sale aparte como **aviso**, sea cual sea su severidad (sección 5): nunca abre un incidente.

| # | Si la alerta tiene… | Entidad | Ejemplos reales (Mimir, 2026-12-06) |
|---|---|---|---|
| 1 | `wan` | `{tipo: "wan", id: <wan>}` | `WanCaida`, `WanDegradada`, `WanNoAptaLlamadas`, `WanThroughputBajo`, `SleipnirSinMedicion` |
| 2 | `coleccion` | `{tipo: "coleccion", id: <coleccion>}` | `FafnirColeccionSinCopias` |
| 3 | `disco` | `{tipo: "host", id: <host> o "midgard"}` | `DiscoEmpeora`, `DiscoErroresDeCable`, `DiscoErroresKernel`, `DiscoSmartFalla` |
| 4 | `nombre` (un contenedor o una unidad) | `{tipo: "servicio", id: <nombre>, host: <host> o "midgard"}` | `ServicioDeHostCaido`, `ContenedorCaido`, `UnidadFallida`, `BifrostCaido` |
| 5 | `servicio` igual a `thor` o `baldr` | `{tipo: "host", id: <host> o "midgard"}` | `NasNoMontado`, `HostReiniciado`, `ThorSinMetricas`, `BaldrConPendientes` |
| 6 | Cualquier otra | `{tipo: "servicio", id: <servicio>, host: <host> o null}` | `HiveSLOQuemaRapida` (hive), `LokiCaido`, `BragiCaido`, `ZitadelExternoCaido` |

- **`disco` va antes que `nombre`** (0.3.0). `DiscoEmpeora` y `DiscoErroresDeCable` restan dos series de
  `yggdrasil_smart_atributo`, y la resta conserva la etiqueta `nombre` del atributo (`Current_Pending_Sector`). Con
  `nombre` primero serían un servicio con ese nombre en vez de un incidente del host.

- **Las 39 series de `ALERTS` de los últimos 30 d llevan la etiqueta `servicio`,** así que la regla 6 siempre
  encuentra entidad.
- **Las series de midgard no llevan `host`**, así que en la entidad su host es `"midgard"`. Es lo mismo que hace la
  historia.
- **El `id` del incidente es `tipo:host:id`** (`wan::wan2`, `servicio:nidavellir:bragi-jellyfin`). Es estable
  mientras dura el incidente, y la tablet lo usa para no reordenar ni parpadear entre refrescos.
- **Severidad del incidente:** la mayor de sus alertas. Un incidente nunca es `info`.
- **`desde`:** el `startsAt` más antiguo de sus alertas.
- **Orden:** `critical` primero; a igual severidad, el más antiguo arriba.
- **Las alertas `info` de una entidad con incidente van en `impactos`** («no apta para llamadas»): no cuentan aparte
  y no son avisos.
- **Título:** la anotación `titulo` («WAN 02 degradada», «Redundancia insuficiente»), que llevan las 69 reglas desde
  HIG-251 (0.6.2). Si una regla no la tiene, se usa `resumen`, y si tampoco, el nombre de la alerta.

## 4. Estado global

| `estado_global.estado` | Cuándo (en el servidor) |
|---|---|
| `SIN_DATOS` | Gjallarhorn no respondió: no se sabe si hay incidentes. `motivo` lo dice |
| `CRITICA` | Algún incidente `critical` |
| `DEGRADADA` | Algún incidente, y ninguno `critical` |
| `NORMAL` | Sin incidentes. Puede haber avisos y hallazgos |

- **La tablet además pone SIN DATOS por su cuenta** si el último resumen tiene más de 60 s (PRD, escenario 6). El
  servidor no puede saber que la tablet perdió la red.
- **Es un refinamiento de la taxonomía de HIG-221.** Con Gjallarhorn caído, la V1 decía «Sin datos de Gjallarhorn»
  y el contrato lo mantiene. Pintar NORMAL sin saber si hay alertas sería ver en verde algo que no se sabe.
- Si solo falla Mimir, el estado global sigue siendo el de los incidentes, que vienen de Gjallarhorn. Los bloques
  que dependen de Mimir se atenúan por `frescura` y `fuentes`.
- **Los contadores siempre cuadran con las listas:** `incidentes`, `avisos` y `hallazgos` son sus longitudes.

## 5. Avisos y hallazgos

- **Aviso**, con `motivo`:
  - `info`: una alerta `info` activa, sin silenciar ni inhibir, de una entidad **sin** incidente;
  - `recordatorio`: una alerta con `tipo="recordatorio"` (`RecordatorioPagoNetUno`, `RecordatorioPagoServitel`), de
    cualquier severidad. Avisa de algo que hay que hacer, no de algo que falle, así que no degrada la cabecera
    (decisión de Jeremi del 2026-12-06).
  - Lleva su entidad, el motivo y la alerta.
- **Hallazgo por silencio:**
  - una alerta activa y **silenciada** en Gjallarhorn. Se pide con `silenced=true` y se cruza con
    `/api/v2/silences` por `status.silencedBy`;
  - lleva la alerta, el `comment` del silencio y su `endsAt`;
  - **no lleva `createdBy`**, para no exponer quién silencia;
  - el comentario es texto libre del servidor y la página lo escapa (RS02): un fixture lleva HTML a propósito;
  - si no se puede leer el silencio (falla `/api/v2/silences` o caduca entre las dos peticiones), la alerta cuenta
    como activa y entra en su incidente: es más seguro enseñar de más que esconder.
- **Hallazgo por contador:**
  - un disco con alguno de los atributos SMART que vigila `DiscoEmpeora` mayor que cero: reasignados (5), no
    corregidos (187), pendientes (197) e incorregibles (198);
  - para ese disco, `DiscoEmpeora` no está activa, ni silenciada ni sin silenciar.
  - **Eso es exactamente «estable en 24 h»:** `DiscoEmpeora` salta si el contador sube respecto al mínimo de 24 h.
    No hace falta ninguna consulta de rango: sale de las series que el resumen ya lee y de las alertas.
  - Si `DiscoEmpeora` está activa, el disco ya es parte de un incidente del host. Si está silenciada, es un hallazgo
    por silencio.
  - Lleva solo los atributos distintos de cero. `desde` va a `null`, porque Mimir no guarda cuándo empezó.
- **Con Gjallarhorn caído no hay hallazgos:** sin alertas no se puede saber si `DiscoEmpeora` está activa.

## 6. Frescura

Una entrada por fuente y entidad. `ok` es falso si la fuente no respondió o sus datos superan el umbral, que es el
mismo de la V1 y de las alertas.

| Fuente | Entidad | `hace_s` | Umbral | De dónde sale el umbral |
|---|---|---|---|---|
| `mimir` | — | `null` (se consulta en cada resumen) | — | — |
| `gjallarhorn` | — | `null` | — | — |
| `thor` | cada host | `yggdrasil_thor_timestamp_seconds` | 300 s | `ThorSinMetricas` y `tablero.js` |
| `sleipnir` | cada WAN | `wan_throughput_ultima_medicion_timestamp_seconds` | 28 800 s (8 h) | `SleipnirSinMedicion` |

## 7. Historia (`/hlidskjalf/historia`)

Tres niveles con su propia caché (ADR-0015). Cada nivel lleva estos campos:
- `generado_en`: cuándo se calculó. Puede ser anterior al de la respuesta, porque viene de la caché;
- `inicio`: la marca del primer punto;
- `paso` y `puntos`: fijos por nivel, y el esquema los exige con `const`;
- `parcial`;
- los bloques. Cada serie trae exactamente `puntos` valores, y los huecos van como `null`, nunca como 0.

| Nivel | Bloque | Consulta (ADR-0015) | Unidad | Etiquetas |
|---|---|---|---|---|
| 60m (60 × 60 s) | `wan_latencia_p95_ms` | `wan:latencia_p95:5m` × 1000 | ms, 1 decimal | `wan` |
| | `wan_perdida_pct` | `wan:perdida_pct:5m` | %, 1 decimal | `wan` |
| 24h (48 × 30 min) | `wan_up` | `avg_over_time(wan:up[30m])` | fracción 0–1 | `wan` |
| | `wan_throughput_mbps` | `last_over_time(wan_throughput_mbps[30m])` si cambió `wan_throughput_ultima_medicion_timestamp_seconds` en esa media hora | Mbps; `null` si no hubo medición | `wan`, `direccion` |
| | `disco_temperatura_c` | `avg_over_time(yggdrasil_smart_atributo{id="194"}[30m])` | °C | `host`, `disco` |
| | `cpu_temperatura_c` | `avg_over_time(yggdrasil_cpu_temperatura_celsius[30m])` | °C | `host` |
| | `fs_uso` | `1 - libre / tamaño` | fracción usada | `host`, `punto` |
| | `servicio_ok` | `min_over_time(yggdrasil_servicio_ok[30m])` | 0 o 1 | `host`, `tipo`, `nombre` |
| | `wan_perdida_pct` | `max_over_time(wan:perdida_pct:5m[30m])`: tendencia de un incidente de WAN | %, 1 decimal | `wan` |
| | `fafnir_en_riesgo_bytes` | `max_over_time(fafnir_coleccion_en_riesgo_bytes[30m])`: tendencia de un incidente de colección | bytes | `coleccion` |
| | `smart_contadores` | `max_over_time(yggdrasil_smart_atributo{id=~"5\|187\|197\|198"}[30m])`: tendencia de un incidente de disco | sectores | `host`, `disco`, `contador` |
| | `eventos` | `ALERTS{alertstate="firing"}` con paso de 60 s, convertido en rachas | — | entidad de la sección 3 |
| 30d (31 × 1 d) | `hogar_up` | `avg_over_time(hogar:up[1d])` | fracción | — |
| | `wan_up` | `avg_over_time(wan:up[1d])` | fracción | `wan` |
| | `fafnir_en_riesgo_bytes` | `max_over_time(fafnir_coleccion_en_riesgo_bytes[1d])` | bytes | `coleccion` |
| | `fafnir_bajo_politica_bytes` | `max_over_time(fafnir_coleccion_bajo_politica_bytes[1d])`: menos copias sanas de las que pide la colección; el último punto es el valor actual del KPI de protección | bytes | `coleccion` |
| | `servicios_host_ok` | `min by (host) (avg_over_time(yggdrasil_servicio_ok{tipo="contenedor"}[1d]))` | fracción | `host` |
| | `respaldo_resultado` | `last_over_time(yggdrasil_respaldo_resultado[1d])` si `yggdrasil_respaldo_ultimo_intento_timestamp_seconds` cae dentro de ese día | 1 (éxito), 0 (fallo) o `null` (sin intento ese día) | `host`, `respaldo` |

- **Alineación.** 60m y 24h empiezan en un múltiplo del paso. Los 30 puntos completos de 30d empiezan en una
  medianoche local de midgard (`desfase_utc_s` = −14 400), y el último punto es el día en curso: por eso hay 31 y
  `ultimo_parcial` vale `true`.
- **Host.** Las series de midgard, que no llevan `host`, salen como `host: "midgard"`.
- **Eventos.**
  - Una racha es un tramo continuo de `firing` de una alerta. Lleva `inicio`, `fin` (`null` si sigue activa),
    severidad y entidad.
  - La ventana son las últimas 24 h hasta el último minuto entero, aparte de la rejilla de 30 min.
  - `inicio` puede ser anterior a la ventana, porque la racha ya venía de antes. Entonces sale de
    `ALERTS_FOR_STATE` al empezar la ventana (el `activeAt` de Prometheus, cuando la alerta pasó a pendiente). Si
    esa consulta falla, `inicio` es el borde de la ventana; los eventos no pasan a `null` por eso.
  - `fin` es la primera evaluación en la que la alerta ya no estaba: `fin − inicio` es lo que duró. Muestras
    separadas por un minuto son la misma racha.
  - Van ordenadas por `inicio`. Si hubiera más de 500, quedan las 500 más recientes.
  - Dos series distintas pueden compartir alerta y entidad (hive-api y hive-webhook dan dos
    `HiveSLOPresupuestoAgotado` del servicio hive): son dos rachas.
  - Entran las `info`: la línea de 24 h enseña todos los cambios de estado (RF08).
- **Tendencia de un incidente** (RF03). La tablet la saca del bloque de 24 h de la entidad del incidente: WAN →
  `wan_perdida_pct`; colección → `fafnir_en_riesgo_bytes`; host con un disco en el incidente → `smart_contadores`
  de ese host. Es el máximo de cada media hora, para que un pico no se pierda. Un servicio usa su `servicio_ok`
  (mismo `host` y `nombre`) si la historia lo tiene; si no, como en los servicios de la regla 6, no tiene tendencia.
- **Respaldos** (HIG-234). Thor publica el resultado del último intento de cada respaldo, y la tira de 30 d da uno
  por día local: el último intento de ese día.
  - Un día sin intento es `null`, aunque Thor siga publicando el resultado anterior. Lo garantiza el filtro por la
    marca del intento.
  - La historia empieza vacía el día del despliegue: hasta entonces no hay métrica, la consulta da 0 series y el
    bloque sale `{series: []}`. La tablet enseña gris («sin datos»), nunca verde.
- **Fallos.**
  - Si falla una consulta, su bloque va a `null` (o `eventos: null`), el nivel lleva `parcial: true` y la respuesta
    también.
  - Si Mimir no responde, el nivel sale de la última caché buena con su `generado_en` antiguo.
  - La tablet enseña «sin historia» en el bloque nulo, nunca una línea plana.

## 8. Presupuesto y transporte

- **Historia:** el fixture completo, con 70 servicios, 4 discos, 5 volúmenes, 5 colecciones, 12 contadores SMART y
  57 rachas, ocupa **31,5 KB** compactado (32 233 bytes). Con los datos reales del 2026-12-07 (56 rachas, 13
  contadores) son 31 435 bytes. El presupuesto es de 50 KB (RNF04), y la prueba falla si un fixture lo supera.
- **Resumen v2:** unos 6 KB compactado con la maqueta, de los que 1,7 KB son las seis secciones nuevas.
- **Respuestas:** las dos llevan `Cache-Control: no-store` y pasan por `hlidskjalf-autorizar.js` (401 con un token
  incorrecto, 503 sin token configurado).
- **La historia es solo `GET` y no lee parámetros** (ADR-0015, RS01). Responde 200 aunque sea parcial: el fallo va
  dentro, por bloque.

```mermaid
classDiagram
    class ResumenV2 {
      version = 2
      generado
      estado_global
      contadores
    }
    class Incidente {
      id = tipo:host:id
      severidad critical|warning
      desde
      titulo
    }
    class Entidad {
      tipo wan|host|servicio|coleccion
      id
      host
    }
    class Alerta {
      nombre
      severidad
      titulo
      resumen
      desde
    }
    class Aviso
    class Hallazgo {
      origen silencio|contador
      titulo
    }
    class Frescura {
      fuente
      entidad
      ok
      hace_s
      umbral_s
    }
    ResumenV2 "1" --> "*" Incidente
    ResumenV2 "1" --> "*" Aviso
    ResumenV2 "1" --> "*" Hallazgo
    ResumenV2 "1" --> "*" Frescura
    Incidente --> Entidad
    Incidente "1" --> "1..*" Alerta : alertas
    Incidente "1" --> "*" Alerta : impactos info
    Aviso --> Entidad
    Aviso --> Alerta
    Hallazgo --> Entidad
```
*Eje estructura · fase 02 · evidencia Gate 1 (contrato del resumen v2; los campos de la V1 se omiten).*

## 9. Decisiones

- **Recordatorios de pago como avisos** (Jeremi, 2026-12-06). `RecordatorioPagoNetUno` y `RecordatorioPagoServitel`
  son `warning`. Con la regla de la sección 3 serían un incidente del servicio heimdall y pondrían la cabecera en
  DEGRADADA durante días, sin que nada esté degradado. Toda alerta con `tipo="recordatorio"` es un aviso con
  `motivo: "recordatorio"`. El PRD (0.2.2) y el glosario (0.2.2) recogen la excepción.

## Revisiones

> **2026-12-06 (0.1.0).** Primera versión (HIG-228).

> **2026-12-06 (0.2.0).** Los recordatorios son avisos (decisión de Jeremi). El aviso gana el campo obligatorio
> `motivo` (`info` o `recordatorio`). Cambia el contrato, pero la versión del resumen sigue en 2 porque aún no está
> implementada.

> **2026-12-06 (0.3.0).** Implementado en `deploy/nornas/src/hlidskjalf-resumen.js` (HIG-235): Nornas ya devuelve el
> resumen v2. Una regla nueva en la sección 3, `disco` → host, va antes que `nombre`: las alertas de SMART llevan el
> `nombre` del atributo. Con los datos reales del 2026-12-06 sale DEGRADADA, con 2 incidentes y 3 hallazgos (dos
> silencios de Hive y el SMART de sda); cumple el esquema y pesa 10 KB. Si `/api/v2/silences` no responde, las alertas
> silenciadas cuentan como activas: es más seguro enseñar de más que esconder.

> **2026-12-07 (0.3.1).** Historia implementada en `deploy/nornas/src/hlidskjalf-historia.js` (HIG-233).
> - **Throughput de 24 h.** Cuenta solo las medias horas en las que cambió la marca de la última medición de Sleipnir
>   (`and on (wan)`, porque la marca no lleva `direccion`). Sleipnir publica el último resultado en cada scrape:
>   con `max_over_time` salían las 48 medias horas llenas en vez de `null` donde no se midió.
> - **Etiquetas.** Cada consulta lleva un `by` explícito con las etiquetas de la tabla, para quitar `instance` y
>   `job` y garantizar una serie por combinación.
> - **Contra el Mimir real.** Las 12 consultas leen 2,48 M de muestras y evalúan en 245 ms. La respuesta cumple el
>   esquema y pesa 20 KB.
> - **Eventos.** Hasta HIG-236 van a `null` y el nivel de 24 h sale `parcial`.
>
> **2026-12-07 (0.4.0).** Eventos y tendencia de los incidentes (HIG-236).
> - **Eventos.** Los rellena `hlidskjalf-historia.js` con la regla de entidad del resumen; una prueba comprueba
>   que las dos dan la misma entidad a cada alerta.
> - **Bloques nuevos.** El nivel de 24 h gana tres: `wan_perdida_pct`, `fafnir_en_riesgo_bytes` y
>   `smart_contadores`, con la serie nueva `serie_smart` en el esquema. Añadir campos no sube la versión
>   (sección 2).
> - **Fixtures.** Pierden 19 rachas imposibles: 18 de «medios», que ya estaba activa todo el día, y una de
>   `HostReiniciado` pisada con la anterior.
> - **Contra el Mimir real.** Las 17 consultas leen 2,52 M de muestras y evalúan en 257 ms.

> **2026-12-07 (0.5.0).** Tira de respaldos de 30 d (HIG-234).
> - **Bloque nuevo.** `respaldo_resultado`, con la serie nueva `serie_respaldo` en el esquema: 1, 0 o `null` por
>   día local. Sale de las métricas de cada intento que Thor publica desde HIG-234.
> - **Contra el Mimir real.** Las 18 consultas leen 2,52 M de muestras y evalúan en 250 ms. La nueva da 0 series
>   hasta que Thor se despliegue. La respuesta cumple el esquema y pesa 31 KB.
> - **Filtro por día.** Comprobado con `ultimo_exito` como sustituta. Con margen de 86 400 s salen los 31 días; con
>   3 600 s, ninguno, porque el respaldo corre a las 02:37 UTC y el punto se evalúa al cerrar el día local.

> **2026-12-07 (0.6.0).** FAFNIR bajo política (HIG-238).
> - **Bloque nuevo.** `fafnir_bajo_politica_bytes` en el nivel de 30 d, con la serie `serie_coleccion` que ya existía.
>   Es la cifra del KPI de protección: los 201,1 GB de la maqueta son los de «personal», con menos copias de las que
>   pide la colección. `fafnir_en_riesgo_bytes` es solo lo que está en discos que fallan, y hoy vale 0.
> - **Consultas.** Pasan a 19. Contra el Mimir real, la nueva da 5 series y lee 219 000 muestras, como la de
>   `fafnir_en_riesgo_bytes`. El total sube de 2,52 M a 2,74 M, y el nivel de 30 d se recalcula una vez por hora.

> **2026-12-07 (0.6.1).** Centro de incidentes (HIG-240), sin cambios en el JSON.
> - **`titulo` en las reglas.** Pasa a HIG-251: son las 69 reglas y sus pruebas de promtool, otra clase de cambio que
>   la página. Mientras tanto, el título es el `resumen` de la alerta (sección 3).
> - **Tendencia de un servicio.** La tablet usa su `servicio_ok` de 24 h cuando la historia lo tiene (sección 7).

> **2026-12-07 (0.6.2).** `titulo` en las 69 reglas (HIG-251), sin cambios en el JSON.
> - **Forma:** unos 40 caracteres. Las WAN como en la maqueta («WAN 02 degradada»), los contenedores sin el prefijo
>   `yggdrasil-` y la alerta info `WanNoAptaLlamadas` sin la WAN, porque sale como impacto de su incidente.
> - **Pruebas:** las `exp_annotations` de promtool comparan el título renderizado.

> **2026-12-28 (0.7.0).** Campos para Vör, la terminal de Vanaheim (HIG-295): `pia`, `cpu_pct`, `memoria_pct`, `actualizacion` y los
> respaldos de cada host. La tablet no los usa. El resumen sigue en la versión 2.

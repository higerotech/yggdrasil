# PRD — Hlidskjalf V2: Observability Wallboard de YGGDRASIL

* **Estado:** approved (Jeremi, 2026-12-06)
* **Fecha:** 2026-12-06
* **Decisores:** Jeremi
* **Fase AI-DLC:** 01-requirements
* **Versión:** 0.2.3 (revisiones 2026-12-06 y 2026-12-08, al pie)
* **Gate:** 0 (V2)
* **Feature/Épica ID:** F-002 (Linear: proyecto YGGDRASIL, hito «1 · Requisitos y decisiones», HIG-223)
* **Nivel ASVS objetivo:** L1

## Problema y contexto
Hlidskjalf V1 ([ADR-0007](../00-project/adr/ADR-0007-hlidskjalf-tablero-pared.md)) es una tablet en la pared que
enseña **el estado de ahora**: WAN, respaldos, alertas activas, host y servicios. La V1 hace una consulta instantánea a
Mimir cada 15 s y no tiene historia. Desde la pared no se ve si la pérdida de wan2 lleva 9 min o 9 h, ni si el SMART
de un disco empeora o lleva semanas igual. Tampoco se ve si un servicio cayó tres veces anoche.

La V1 tiene además tres problemas de diseño:
- **Identidad.** La cabecera dice «MIDGARD», que es solo uno de los dos nodos.
- **Alertas sueltas.** Las enseña una a una. `WanDegradada` y `WanNoAptaLlamadas` de la misma WAN ocupan dos filas
  y cuentan como dos problemas, aunque son uno.
- **Silencios invisibles.** Un problema aceptado (silenciado) desaparece del todo.

La V2 convierte el tablero en el **Observability Wallboard de YGGDRASIL**, con cuatro cambios:
- historia de 60 min, 24 h y 30 d en cada bloque;
- incidentes correlacionados en vez de alertas sueltas;
- un estado global consolidado;
- la identidad visual de YGGDRASIL.

Parte de la especificación «YGGDRASIL — HLIDSKJALF Wallboard V2» y de dos maquetas a 1920 × 1200:
`HLIDSKJALF.svg` (el tablero) y `YGGDRASIL Identidad.svg` (la marca), las dos del 2026-12-06. Desde la revisión 0.2.1
están en el repo: [`hlidskjalf-v2-maqueta.svg`](../02-design/hlidskjalf-v2-maqueta.svg) y
[`identidad/fuentes/`](../00-project/identidad/fuentes/yggdrasil-identidad-original.svg).

> **YGGDRASIL — Everything is connected. HLIDSKJALF — Observe everything. Prioritize what matters.**

## Identidad y nomenclatura
| Nombre | Qué es | En la V2 |
|---|---|---|
| **YGGDRASIL** | El proyecto, la plataforma entera | Marca principal de la cabecera, con su isotipo |
| **HLIDSKJALF** | La interfaz de observabilidad | Identificador secundario: «HLIDSKJALF / OBSERVABILITY WALLBOARD» |
| **MIDGARD**, **NIDAVELLIR**, **VANAHEIM** | Nodos de infraestructura | Una tarjeta de host cada uno; dejan de dar nombre al tablero |
| **FAFNIR** | Dominio de protección y redundancia de datos ([ADR-0010](../00-project/adr/ADR-0010-fafnir-catalogo-almacenamiento.md)) | Conserva su identidad en «Protección de datos» |
| Servicios (Heimdall, Mimir, Nornas…) | Nombres mitológicos y técnicos ([naming.md](../00-project/naming.md)) | Se conservan |

**Qué cambia:** la cabecera, el título del navegador (`YGGDRASIL | HLIDSKJALF`), los metadatos de la página, la
etiqueta y el icono de la app Android, y la documentación.

**Qué no cambia:**
- labels de Prometheus, nombres de contenedores y servicios;
- los endpoints `/hlidskjalf/*` y las variables (`HLIDSKJALF_TOKEN`) y reglas existentes;
- el paquete `com.higerotech.hlidskjalf` y su actividad `.Tablero`;
- la URL de la tablet y el token en el fragmento.

## Objetivos / No-objetivos
- Objetivos:
  - Responder en **5 s** tres preguntas: ¿cuál es el estado global?, ¿qué está mal? y ¿los datos son frescos? **A 3 m**,
    el estado global y la gravedad, por color; **a 1 m**, el detalle (revisión 0.2.0).
  - Enseñar historia en cada bloque: 60 min para la latencia y la pérdida, 24 h para servicios, temperaturas,
    espacio y eventos, y 30 d para disponibilidad, KPI y FAFNIR.
  - Agrupar las alertas en **incidentes correlacionados** con su impacto, y separar avisos y hallazgos operacionales.
  - Un **estado global consolidado** con reglas explícitas.
  - Separar la identidad YGGDRASIL / HLIDSKJALF / nodos en toda la interfaz.
  - Layout **estable**: nada se mueve cuando llegan, cambian o faltan datos.
- No-objetivos:
  - Sustituir a Odín (Grafana). El tablero no tiene zoom, filtros ni consultas libres: para investigar está Odín.
  - Interacción táctil más allá de la salida del kiosco que ya existe.
  - Renombrar identificadores internos (ver «Identidad y nomenclatura»).
  - Ventanas de más de 30 d: la retención de Mimir es de 30 d.
  - Dar soporte a la Galaxy Tab 2: se retiró el 2026-12-06 (ADR-0007 1.2.0, HIG-220).
  - Un framework de interfaz. La página sigue siendo un HTML único con CSP por hash.

## Decisiones ya tomadas (Gate 0)
| Decisión | Resultado | Fecha | Linear |
|---|---|---|---|
| Tablet objetivo | Solo la T11620-6: Android 16, WebView Chromium 140, 1920 × 1200 a 240 dpi (1280 × 800 px CSS, `devicePixelRatio` 1,5). La Galaxy Tab 2 se retira | 2026-12-06 | HIG-220 |
| Tipografía | **Inter variable embebida**: un woff2 con subconjunto latino, en base64 dentro del CSS, con `font-src data:` en la CSP. Licencia OFL | 2026-12-06 | HIG-222 |
| Taxonomía y estado global | Ver «Taxonomía del estado global» | 2026-12-06 | HIG-221 |
| Especificación previa de observabilidad histórica | **No existe.** Este PRD parte de lo comprobado en Mimir el 2026-12-06 | 2026-12-06 | HIG-223 |

## Contexto del sistema (C4 Context)
```mermaid
C4Context
    title Diagrama de contexto — YGGDRASIL / Hlidskjalf V2
    Person(jeremi, "Administrador del hogar", "Mira la pared, decide si actuar e investiga en Odín")
    Enterprise_Boundary(casa, "Red doméstica") {
        System(hlid, "Hlidskjalf V2", "Tablet en la pared con el Observability Wallboard; página y resumen servidos por Nornas")
        System(obs, "Observabilidad de YGGDRASIL", "Mimir, Gjallarhorn, Thor, Heimdall, Sleipnir y FAFNIR en midgard y nidavellir")
        System(odin, "Odín", "Grafana: investigación con consultas libres")
    }
    Rel(jeremi, hlid, "Mira el estado global y los incidentes", "estado a 3 m, detalle a 1 m")
    Rel(hlid, obs, "Pide el resumen cada 15 s y la historia cada 60 s", "HTTP LAN, Bearer de solo lectura")
    Rel(jeremi, odin, "Investiga un incidente", "HTTPS LAN / WireGuard")
    Rel(odin, obs, "Consulta", "PromQL")
    UpdateElementStyle(hlid, $bgColor="#1168bd", $fontColor="#ffffff", $borderColor="#0b4884")
    UpdateLayoutConfig($c4ShapeInRow="3", $c4BoundaryInRow="1")
```
*Eje estructura · fase 01 · evidencia Gate 0.*

## Usuarios y escenarios
Un solo usuario, el administrador del hogar, que mira la pared de pasada. La tablet no es interactiva.

### Journey del usuario
```mermaid
journey
    title Mirar la pared y decidir
    section De pasada
      Ve el estado global y el color del separador: 5: Administrador
      Comprueba que los datos son frescos: 4: Administrador
    section Algo va mal
      Lee el incidente y su impacto: 4: Administrador
      Mira la tendencia para saber si empeora: 4: Administrador
      Decide si actuar ahora o esperar: 5: Administrador
    section Después
      Investiga en Odín si hace falta: 3: Administrador
      Silencia lo aceptado y pasa a hallazgo: 4: Administrador
```
*Eje trazabilidad · fase 01 · evidencia Gate 0.*

### Escenarios positivos
1. **Todo en orden.** La cabecera dice OPERACIÓN NORMAL, con el separador verde. Las tiras de 24 h y 30 d están en
   verde y el Centro de incidentes enseña «Sin incidentes · N h desde el último».
2. **wan2 degradada (el estado del 2026-12-06, que es la maqueta).** `WanDegradada{wan="wan2"}` y
   `WanNoAptaLlamadas{wan="wan2"}` forman **un** incidente, «WAN 02 degradada», con «Packet Loss 5,0 % · 9 min» e
   «Impacto: no apta para llamadas». La cabecera dice OPERACIÓN DEGRADADA y la tendencia de 60 min enseña desde cuándo.
3. **Hallazgo.** El SMART de sda (16 pendientes y 16 incorregibles, estable desde el 16-oct) aparece como hallazgo
   operacional, menos prioritario que los incidentes, y no cambia el estado global.
4. **Problema aceptado.** Jeremi silencia `FafnirColeccionSinCopias` en Gjallarhorn con el comentario «aceptado hasta
   comprar disco». La alerta pasa a hallazgo con ese comentario: deja de contar como incidente, pero sigue visible.
5. **Caída.** wan1 cae. El incidente es crítico, la cabecera dice OPERACIÓN CRÍTICA y la tarjeta WAN 01 dice desde
   cuándo, como la V1.
6. **Tablet sin conexión.** Pasados 60 s sin un resumen nuevo, la cabecera dice SIN DATOS y los bloques pasan a gris:
   los últimos valores se leen, pero sin colores de estado (revisión 0.2.3).
   Nunca se ve en verde algo que no se sabe.

### Escenarios negativos / abuso (requerido por Gate 0)
- **Token filtrado → lectura de la historia.** Quien tenga `HLIDSKJALF_TOKEN` hoy ve el estado; con la V2 vería
  además 30 d de historia: caídas, servicios y patrones de uso de la red. Se mantiene el token de solo lectura
  (Restringido, comparación en tiempo constante, 503 sin token), la historia **agregada en el servidor** y sin datos
  personales nuevos. Rotar el token sigue siendo el remedio.
- **Consultas de rango para cargar Mimir.** Un cliente con token pide historia en bucle o con rangos enormes. Por eso
  `/hlidskjalf/historia` no acepta parámetros: las consultas, las ventanas y los pasos viven en el servidor, y el
  resultado se guarda en caché 60 s (lo calcula una vez aunque haya varias tablets). Las consultas por minuto tienen
  presupuesto.
- **Pantalla congelada en verde.** El WebView se cuelga o pierde la red y la última imagen buena se queda en la pared.
  Por eso la frescura es visible siempre, y SIN DATOS entra a los 60 s. El renderer bloqueado por Android
  (`process is bad`, 2026-12-06) se vigila en la prueba larga.
- **Historia parcial presentada como completa.** Si falla una consulta de rango, el bloque marca «sin historia» o
  «parcial» en vez de dibujar una línea plana que parece estable.
- **Silencio usado para esconder.** Silenciar convierte un incidente en hallazgo, pero no lo hace desaparecer: sigue
  en pantalla con su comentario y su fecha de fin.
- **Texto inyectado desde una alerta.** Las anotaciones de las alertas y los comentarios de los silencios son texto
  del servidor. Se escapan siempre, como en la V1 (CSP por hash, sin `innerHTML` con datos).

## Taxonomía del estado global
Decidida por Jeremi el 2026-12-06 (HIG-221). Los términos están también en el [glosario](../00-project/glossary.md),
en el contexto acotado «Observabilidad de la pared».

| Término | Regla |
|---|---|
| **Incidente** | Una o más alertas `firing`, sin silenciar ni inhibir, de la **misma entidad**: una WAN, un host, un servicio o una colección de FAFNIR. Su severidad es la mayor de sus alertas. Una alerta `info` de la misma entidad entra en el incidente como impacto («no apta para llamadas») y no cuenta aparte como aviso |
| **Aviso** | Una alerta `severity=info` que no pertenece a ningún incidente, o un **recordatorio** (`tipo="recordatorio"`, como los de pago) de cualquier severidad. Se ve, pero **no cambia el estado global** |
| **Hallazgo operacional** | (a) Una alerta **silenciada** en Gjallarhorn, con el comentario y el fin del silencio. (b) Un contador de Thor **distinto de cero y estable**: sin subir en 24 h, la misma ventana que `DiscoEmpeora`. Si empeora, salta la alerta y pasa a incidente. No cambia el estado global |
| **Frescura** | Antigüedad del último resumen recibido y de los datos de cada fuente (Thor, Sleipnir). Los umbrales de la V1 se mantienen |

| Estado global | Cuándo | Separador de 3 px |
|---|---|---|
| OPERACIÓN CRÍTICA | Algún incidente `critical` | Crítico |
| OPERACIÓN DEGRADADA | Algún incidente `warning` y ninguno `critical` | Degradado |
| OPERACIÓN NORMAL | Sin incidentes; puede haber avisos y hallazgos | Saludable |
| SIN DATOS | El último resumen tiene más de 60 s | Sin datos |

La cabecera cuenta incidentes, avisos y hallazgos. Los avisos y los hallazgos solo aparecen si los hay, por ejemplo
«2 incidentes · 1 hallazgo operacional».

## Arquitectura conceptual de componentes
La especificación propone un árbol de componentes. En el repo se adapta como **una función de render por bloque**
en `tablero.js`, sin framework. Las medidas son las de la maqueta a 1920 × 1200.

| Componente | Bloque | Medida aprox. | Linear |
|---|---|---|---|
| `GlobalStatusHeader` (`YggdrasilBrand`, `HlidskjalfIdentifier`, `OperationalStatus`, `IncidentCounters`, `DataFreshnessIndicator`, `WallboardClock`) | Cabecera | 1920 × 88 + separador de 3 | HIG-229 |
| `GlobalKPISummary` | Fila de KPI: Internet 30 d, Conectividad, Protección de datos, Servicios | 4 × 450 × 130 | HIG-238 |
| `NetworkOverview` | 01 / CONECTIVIDAD: una tarjeta por WAN | 1086 × 188 cada una | HIG-239 |
| `IncidentCenter` | 02 / CENTRO DE INCIDENTES: hasta 3 incidentes, hallazgos y eventos de 24 h | 762 × 392 | HIG-240 |
| `InfrastructureOverview` (`MidgardHostCard`, `NidavellirHostCard` y la de Vanaheim) | 03 / INFRAESTRUCTURA | 450 × 250 cada una | HIG-241, HIG-288 |
| `DataProtectionOverview` | 03 / PROTECCIÓN DE DATOS: FAFNIR y respaldos | 450 × 250 | HIG-242 |
| `ServiceHealthMatrix` | 04 / ECOSISTEMA DE SERVICIOS: 6 × 2 fichas con barra de 24 h | — | HIG-243 |
| Primitivas compartidas | Sparkline, tira de segmentos, barra de uso (SVG) | — | HIG-237 |

## Inventario de datos por bloque
Series comprobadas en el Mimir de midgard el 2026-12-06 (HIG-224). La retención es de 30 d
(`storage.tsdb.retention.time=30d`), así que la ventana de 30 d queda justo en el borde. Los pasos son una propuesta:
los fija la [ADR-0015](../00-project/adr/ADR-0015-historia-hlidskjalf.md) en Gate 1.

| Bloque | Serie | Ventana | Paso propuesto | Fuente |
|---|---|---|---|---|
| KPI Internet | `hogar:disponibilidad:30d`, `hogar:up` | 30 d | 1 d | Reglas de Heimdall (15 s) |
| KPI Conectividad, tarjetas WAN | `wan:up`, `wan:latencia_p95:5m`, `wan:perdida_pct:5m`, `yggdrasil_wan_en_ruta` | 60 min, 24 h, 30 d | 1 min, 15–30 min, 1 d | Heimdall (15 s), Thor |
| Tarjetas WAN (throughput) | `wan_throughput_mbps`, `wan:slo_throughput_mbps` (wan1 900, wan2 360) | 24 h | por medición | Sleipnir |
| KPI Protección, FAFNIR | `fafnir_coleccion_en_riesgo_bytes` y otras `fafnir_*` | 30 d | 1 d | FAFNIR |
| Respaldos | `yggdrasil_respaldo_ultimo_exito_timestamp_seconds` | actual | — | Thor (60 s). **No hay historial de ejecuciones**: lo añade HIG-234 |
| Tarjetas de host | `yggdrasil_cpu_temperatura_celsius`, `yggdrasil_smart_atributo` (28 series), `yggdrasil_fs_libre_bytes` (5) | 24 h | 15–30 min | Thor (60 s) |
| KPI Servicios, matriz | `yggdrasil_servicio_ok` (70 series) | 24 h | 15–30 min | Thor (60 s) |
| Centro de incidentes | Alertas de Gjallarhorn (activas y silenciadas), `ALERTS` (87 series en 30 d) | actual, 24 h | por cambio de estado | Gjallarhorn, Mimir |

## Requisitos funcionales
| ID | Requisito |
|---|---|
| RF01 | **Cabecera global** de 1920 × 88 px, fondo `#141C26`, padding de 24 px y separador inferior de 3 px con el color del estado global. Tres zonas de ancho fijo: identidad (isotipo, YGGDRASIL, HLIDSKJALF / OBSERVABILITY WALLBOARD), estado operacional y contadores, y contexto temporal (hora, fecha, antigüedad de la actualización, frescura) |
| RF02 | **Estado global consolidado** según la taxonomía: CRÍTICA, DEGRADADA, NORMAL o SIN DATOS |
| RF03 | **Incidentes correlacionados**: agrupar por entidad las alertas activas, sin silenciar ni inhibir, con severidad, impacto, duración y tendencia. Hasta 3 en pantalla; si hay más, una línea nombra el resto con el color del peor |
| RF04 | **Avisos y hallazgos**: avisos según la taxonomía; hallazgos a partir de los silencios de Gjallarhorn y de los contadores estables de Thor, con un estilo menos prioritario que los incidentes |
| RF05 | **Historia por bloque** según el inventario: sparklines de 60 min y 24 h, tiras de segmentos de 24 h y 30 d, barras de uso con su sparkline |
| RF06 | **Endpoint de historia** `/hlidskjalf/historia`, aparte del resumen. Detrás de la misma autorización Bearer, sin parámetros del cliente, con caché de 60 s y `parcial: true` si falla alguna consulta |
| RF07 | **Resumen v2** en `/hlidskjalf/resumen`: añade el estado global, los contadores, los incidentes y la frescura por fuente. Sigue siendo compatible con la V1 mientras esté desplegada |
| RF08 | **Línea de eventos de 24 h** en el Centro de incidentes, a partir de `ALERTS`: un punto por cambio de estado, con el color de su severidad |
| RF09 | **Historial de respaldos**: Thor publica el resultado y la hora de cada intento, para la tira de ejecuciones |
| RF10 | **Identidad**: título `YGGDRASIL | HLIDSKJALF`, `application-name`, `theme-color` `#141C26`, favicon con el isotipo, etiqueta «HLIDSKJALF» e icono adaptativo en la app (`versionName` 0.2.0) |
| RF11 | **Isotipo** SVG vectorial, geométrico, monocromo, legible a distancia, independiente de los colores de estado |
| RF12 | **Tipografía** Inter variable embebida. Jerarquía: YGGDRASIL Bold de 32–36 px, identificador Medium de 13–15 px, estado Semibold de 20–22 px, reloj de 44–48 px con `tabular-nums`, metadatos de 14–16 px; **ningún texto por debajo de 12 px** |
| RNF01 | **Layout estable**: alturas y anchos fijos por bloque; un bloque sin datos enseña su esqueleto atenuado. Nada se pierde sin avisar: se mantiene la escalera de compresión de la V1 |
| RNF02 | **Resolución nativa** 1920 × 1200 (16:10) en la T11620-6. Escala con `zoom` en la raíz: 1 px de maqueta = 1 px físico ([sistema visual](../02-design/hlidskjalf-v2-sistema-visual.md), revisión 0.2.1) |
| RNF03 | **Rendimiento en la tablet**: render de un refresco < 50 ms, heap estable (±10 %) entre 1 h y 6 h, CPU del renderer en reposo < 5 % |
| RNF04 | **Carga en Mimir**: payload de la historia ≤ 50 KB y ≤ 20 consultas de rango por minuto, con el impacto en la CPU de Mimir medido antes y después |
| RNF05 | **Legibilidad**: texto con contraste WCAG AA sobre `#141C26` y `#090E15`; el estado nunca solo por color (texto o icono); paleta validada para daltonismo |
| RNF06 | **Degradación**: si falla la historia, el estado actual sigue en pantalla con la marca «sin historia» |
| RS01 | El token de solo lectura protege la historia igual que el resumen. Sin parámetros del cliente en las consultas de rango |
| RS02 | Todo texto del servidor (anotaciones, comentarios de silencios, nombres) se escapa. CSP por hash, sin `unsafe-inline`; solo se añade `font-src data:` |
| RS03 | Sin puertos, contenedores ni orígenes externos nuevos: la tablet no sale a Internet (fuentes y gráficas embebidas) |

## Trazabilidad de requisitos
Dos vistas, de unos 12 nodos cada una: la pantalla y los datos, y los no funcionales y la seguridad.

### Pantalla y datos (RF01–RF09)
```mermaid
requirementDiagram
    requirement RF01 {
      id: RF01
      text: Cabecera global con identidad estado y contexto temporal
      risk: medium
      verifymethod: demonstration
    }
    requirement RF02 {
      id: RF02
      text: Estado global consolidado segun la taxonomia
      risk: high
      verifymethod: test
    }
    requirement RF03 {
      id: RF03
      text: Incidentes correlacionados por entidad con impacto
      risk: high
      verifymethod: test
    }
    requirement RF04 {
      id: RF04
      text: Avisos y hallazgos desde silencios y contadores estables
      risk: medium
      verifymethod: test
    }
    requirement RF05 {
      id: RF05
      text: Historia de 60 min 24 h y 30 d por bloque
      risk: medium
      verifymethod: demonstration
    }
    requirement RF06 {
      id: RF06
      text: Endpoint de historia sin parametros con cache de 60 s
      risk: high
      verifymethod: test
    }
    requirement RF09 {
      id: RF09
      text: Historial de ejecuciones del respaldo
      risk: low
      verifymethod: test
    }
    element Tablero {
      type: "tablero.js, render por bloque"
    }
    element Resumen {
      type: "hlidskjalf-resumen.js en Nornas"
    }
    element Historia {
      type: "hlidskjalf-historia.js en Nornas"
    }
    element Thor {
      type: "yggdrasil-thor.sh"
    }
    Tablero - satisfies -> RF01
    Resumen - satisfies -> RF02
    Resumen - satisfies -> RF03
    Resumen - satisfies -> RF04
    Tablero - satisfies -> RF05
    Historia - satisfies -> RF06
    Thor - satisfies -> RF09
```
*Eje trazabilidad · fase 01 · evidencia Gate 0.*

### No funcionales y seguridad (RNF, RS)
```mermaid
requirementDiagram
    requirement RNF01 {
      id: RNF01
      text: Layout estable sin saltos y sin perder filas
      risk: high
      verifymethod: test
    }
    requirement RNF03 {
      id: RNF03
      text: Render bajo 50 ms y heap estable en la tablet
      risk: medium
      verifymethod: analysis
    }
    requirement RNF04 {
      id: RNF04
      text: Historia bajo 50 KB y 20 consultas de rango por minuto
      risk: medium
      verifymethod: analysis
    }
    requirement RNF05 {
      id: RNF05
      text: Contraste AA y estado nunca solo por color
      risk: medium
      verifymethod: inspection
    }
    requirement RS01 {
      id: RS01
      text: Token de solo lectura protege la historia
      risk: high
      verifymethod: test
    }
    requirement RS02 {
      id: RS02
      text: Texto del servidor escapado y CSP por hash
      risk: high
      verifymethod: test
    }
    element Medidor {
      type: "medidor de vista-previa y escenarios"
    }
    element CDP {
      type: "medicion en la tablet por DevTools"
    }
    element Autorizar {
      type: "hlidskjalf-autorizar.js"
    }
    element Pruebas {
      type: "hlidskjalf.test.mjs"
    }
    Medidor - satisfies -> RNF01
    CDP - satisfies -> RNF03
    Pruebas - satisfies -> RNF04
    Medidor - satisfies -> RNF05
    Autorizar - satisfies -> RS01
    Pruebas - satisfies -> RS02
```
*Eje trazabilidad · fase 01 · evidencia Gate 0.*

## Requisitos de seguridad (mapeados a OWASP ASVS)
| Req | ASVS | Nivel | OWASP Top 10 |
|---|---|---|---|
| RS01 Token de solo lectura (Bearer, comparación en tiempo constante, 503 sin token) también para `/hlidskjalf/historia` | V4 (Access Control) | L1 | A01 |
| RS01 Consultas de rango fijas en el servidor, sin parámetros del cliente; caché de 60 s | V13 (API) | L1 | A04 |
| RS02 Escape de todo texto del servidor; CSP por hash, sin `unsafe-inline` | V5 (Validation, Sanitization) / V14.4 (HTTP headers) | L1 | A03 |
| RS03 Sin orígenes externos: fuente embebida con `font-src data:` | V14 (Config) | L1 | A05 |
| Token fuera del repo (`.env` 600) y en los datos privados de la app | V6 (Stored Cryptography / secretos) | L1 | A05 |

## Threat assessment inicial
Delta sobre la fila T6 del [threat model](../02-design/threat-model.md): la V2 añade el endpoint de historia y la
lectura de los silencios de Gjallarhorn. Sigue sin puertos nuevos.

```mermaid
flowchart LR
    subgraph TB2 [Trust boundary: LAN]
      TAB([Tablet Hlidskjalf])
      IOT([Dispositivo de la LAN con el token robado])
    end
    subgraph TB1 [Trust boundary: red interna de Docker en midgard]
      NR[Nornas: autorizar, resumen e historia]
      NR -->|consulta instantánea| MI[(Mimir)]
      NR -->|query_range fijas, caché 60 s| MI
      NR -->|alertas y silencios| GJ[Gjallarhorn]
    end
    TAB -->|Bearer, cada 15 s y 60 s| NR
    IOT -.->|historia en bucle| NR
```
*Eje comportamiento (DFD) · fase 01 · insumo del threat model.*

```mermaid
quadrantChart
    title Riesgos DREAD iniciales de la V2
    x-axis Baja probabilidad --> Alta probabilidad
    y-axis Bajo impacto --> Alto impacto
    quadrant-1 Atender ya
    quadrant-2 Monitorear
    quadrant-3 Aceptar
    quadrant-4 Planear
    Pantalla congelada en verde: [0.45, 0.8]
    Historia parcial como completa: [0.5, 0.55]
    Consultas de rango cargan Mimir: [0.3, 0.45]
    Token filtrado lee 30 dias: [0.2, 0.5]
    Texto inyectado en anotaciones: [0.15, 0.6]
```
*Eje trazabilidad · fase 01 · evidencia Gate 0.*

## Criterios de aceptación
- **Prueba a 3 m y a 1 m.** Con la tablet en la pared y los escenarios normal, degradado, crítico y sin conexión:
  - **a 3 m**, Jeremi dice en 5 s el estado global y si hay algo crítico, por el separador y los tintes;
  - **a 1 m**, dice qué está mal y si los datos son frescos.
- **Layout estable.** Con los escenarios fijos de `hlidskjalf/escenarios/` (todo sano, el estado del 06-dic, wan1
  caída, sin conexión, Thor viejo, seis incidentes), el medidor no informa de ninguna fila recortada, tapada ni fuera
  de pantalla, y ningún bloque cambia de posición entre escenarios.
- **Frescura visible.** La antigüedad de la actualización está siempre en la cabecera. SIN DATOS entra a los 60 s sin
  resumen nuevo.
- **1920 × 1200 nativo.** Las capturas en la T11620-6 coinciden con la retícula de la maqueta.
- **Rendimiento y carga** dentro de RNF03 y RNF04, con las medidas en el PR.
- **Taxonomía probada.** Pruebas unitarias del resumen v2 para cada regla: agrupación por entidad, `info` dentro de
  un incidente, silencio que pasa a hallazgo, contador estable y precedencia del estado global.
- **Consultas probadas contra el Mimir real** antes de cada PR que las toque. Los dobles de las pruebas no ven la
  semántica de PromQL (hotfix 0.5.18).

## Métricas de éxito
- Tiempo para saber el estado global desde 3 m, y qué está mal desde 1 m: ≤ 5 s.
- Incidentes en pantalla frente a alertas activas. El 06-dic había cinco alertas activas (`WanDegradada` y
  `WanNoAptaLlamadas` de wan2, `FafnirColeccionSinCopias` y dos `HiveSLOPresupuestoAgotado`). Con la V2 se ven como
  tres incidentes (WAN 02, FAFNIR y Hive), más el SMART de sda como hallazgo, que en la V1 iba escondido en Host.
- Cero pantallas en verde con datos viejos: la frescura y SIN DATOS se prueban en cada escenario.
- Carga en Mimir medida y dentro del presupuesto tras una semana en producción.

## Dependencias y riesgos
- **Depende de:**
  - ADR-0015, historia: endpoint, pasos, caché y presupuesto (HIG-224);
  - ADR-0007 2.0.0 y `naming.md`, identidad (HIG-225);
  - el sistema visual: tokens, retícula y estrategia de escala (HIG-226);
  - el isotipo (HIG-227);
  - los contratos JSON (HIG-228);
  - y, para la tira de respaldos, el historial de ejecuciones de Thor (HIG-234).
- **Riesgo: la ventana de 30 d en el borde de la retención.** El primer día de la ventana puede salir incompleto.
  Mitigación: marcar como «sin datos» los días sin muestras, nunca como verdes.
- **Riesgo: rendimiento del WebView.** La V2 dibuja unas 40 gráficas SVG, frente a ninguna en la V1. Mitigación:
  medir en la tablet (RNF03) y revisar si la recarga de 6 h sigue haciendo falta.
- **Riesgo: renderer bloqueado por Android** (`process is bad`, 2026-12-06). Mitigación: nunca `am start -S` ni
  `force-stop`; vigilar el logcat en la prueba larga.
- **Riesgo: correlación que agrupa de más o de menos.** Mitigación: reglas por entidad explícitas y probadas, y
  escenarios con el estado real.

## Pendiente para Gate 1
- ADR-0015 con la secuencia tablet → Nornas → Mimir y el presupuesto de carga: [propuesta](../00-project/adr/ADR-0015-historia-hlidskjalf.md).
- Estrategia de escala: `zoom` CSS sobre la raíz, comprobado en la tablet ([sistema visual](../02-design/hlidskjalf-v2-sistema-visual.md)).
- Contratos JSON del resumen v2 y de la historia, y delta del threat model (fila T6).

## Revisiones

> **Revisión 2026-12-06 (0.2.0) — lectura a distancia.** La tablet tiene 207 ppp reales y unas 11″. Con la maqueta a
> tamaño nativo, a 3 m solo se distinguen los colores y el reloj: el estado global (22 px) se lee a unos 1,4 m y los
> metadatos (14 px) a 0,9 m. Jeremi decidió mantener la maqueta fiel. A 3 m el estado y la gravedad se leen por color
> (separador de la cabecera y tintes de los incidentes); a 1 m, el detalle. Ningún texto baja de 12 px. Cálculo y
> decisión en el [sistema visual](../02-design/hlidskjalf-v2-sistema-visual.md), sección 2.

> **Revisión 2026-12-06 (0.2.1).** Las maquetas entran en el repo (HIG-227) y RNF02 recoge la escala que fijó el
> sistema visual: `zoom` en la raíz. La identidad YGGDRASIL / HLIDSKJALF queda en la ADR-0007 2.0.0 y en `naming.md`
> 0.6.0 (HIG-225).

> **Revisión 2026-12-06 (0.2.2).** Los recordatorios (`tipo="recordatorio"`, hoy los de pago de Servitel y NetUno) son
> avisos aunque sean `warning`: no degradan la cabecera. Decisión de Jeremi; contrato en
> [hlidskjalf-v2-contratos.md](../02-design/hlidskjalf-v2-contratos.md) 0.2.0.

> **Revisión 2026-12-08 (0.2.3) — datos viejos en gris** (HIG-246). En el escenario 6, los bloques ya no se atenúan:
> pasan a gris. Con la opacidad, 134 textos quedaban por debajo de WCAG AA. En gris, los últimos valores se leen y
> ningún color dice un estado. Decisión de Jeremi.

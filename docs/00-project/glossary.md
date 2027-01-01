# Glosario / Lenguaje Ubicuo (DDD)

* **Estado:** approved
* **Fecha:** 2026-09-01
* **Decisores:** Jeremi
* **Fase AI-DLC:** 00-project
* **Versión:** 0.2.2 (revisiones 2026-12-06, al pie)
* **Contextos acotados:** Observabilidad SLA, Domótica/Eventos, Observabilidad de la pared

| Término | Definición | Contexto acotado (Bounded Context) |
|---|---|---|
| Enlace WAN | Conexión física/lógica a un ISP (`wan1` = Servitel, `wan2` = NetUno, cada una un puerto de la NIC PCIe Intel I340-T2) | Observabilidad SLA |
| Proveedor (ISP) | Empresa que da el servicio de una WAN; su contrato fija el SLO de throughput. **Servitel** en `wan1` (1000/1000 Mbps, 90 % garantizado) y **NetUno** en `wan2` (400/400 Mbps, 90 % garantizado; sustituyó a Silverdata hacia el 2026-10-19). Los documentos anteriores al 2026-10-30 los llaman ISP1 e ISP2 | Observabilidad SLA |
| Sonda (probe) | Medición activa (ICMP, TCP+TLS o prueba de velocidad de Ookla) forzada a salir por una WAN concreta vía source IP | Observabilidad SLA |
| SLI | Indicador medido: latencia (percentiles p90, p95 y p99), pérdida %, jitter (pendiente de implementar), Mbps, disponibilidad | Observabilidad SLA |
| SLO | Objetivo sobre un SLI, en ventana de 5 min: pérdida < 1 %, p95 < 500 ms para servicios estándar y p95 < 200 ms para llamadas críticas; throughput ≥ la garantía contratada con cada proveedor, por WAN y dirección (`wan:slo_throughput_mbps`: Servitel en wan1 900↓/900↑, NetUno en wan2 360↓/360↑). p90 y p99 se registran sin umbral, solo para seguimiento. Confirmados el 2026-09-05; umbral de throughput revisado el 2026-09-16 y el 2026-10-30 | Observabilidad SLA |
| Estado del enlace | Saludable / Degradado / Caído / Recuperando, derivado de los SLO | Observabilidad SLA |
| Apto para llamadas | Indicador por WAN: `si` cuando p95 < 200 ms y pérdida < 1 % en 5 min; no altera el estado del enlace | Observabilidad SLA |
| Disponibilidad mensual | Fracción del tiempo, en ventana de 30 días, en que una WAN no estuvo Caída; la del hogar cuenta el tiempo con al menos una WAN operativa | Observabilidad SLA |
| Techo de medición | Throughput máximo que la tarjeta de red (1 Gb/s por puerto) y el host pueden medir; límite del instrumento, no del ISP | Observabilidad SLA |
| Objetivo de sondeo | Host externo estable contra el que se mide: 1.1.1.1, 8.8.8.8 y 208.67.222.222 por ICMP (pérdida y latencia); `www.gstatic.com:443`, `1.1.1.1:443` y `8.8.8.8:443` por TCP+TLS (quórum de caída, 2 de 3). Confirmados en Gate 0, ampliados el 2026-10-06 y el 2026-10-17 | Observabilidad SLA |
| Alerta | Evento generado al violar un SLO, ruteado a notificación y publicado en `midgard/wan/<id>/alerta` | Observabilidad SLA |
| Tópico de estado | Tópicos MQTT retained `midgard/wan/<id>/estado`, `midgard/wan/<id>/apto_llamadas` y `midgard/hogar/internet/estado` que reflejan el estado de cada enlace y del hogar | Domótica/Eventos |
| YGGDRASIL / HLIDSKJALF | **YGGDRASIL** es el proyecto entero; **HLIDSKJALF**, su interfaz de observabilidad (el tablero de pared, «Observability Wallboard»); **MIDGARD**, **NIDAVELLIR** y **VANAHEIM** son nodos de infraestructura, no la identidad del proyecto. Es identidad de la interfaz: los identificadores internos no cambian ([naming.md](naming.md#identidad-visual-hlidskjalf-v2)) | Observabilidad de la pared |
| Incidente | Una o más alertas `firing`, sin silenciar ni inhibir, de la misma entidad (una WAN, un host, un servicio o una colección de FAFNIR). Su severidad es la mayor de sus alertas. Una alerta `info` de la misma entidad entra como impacto y no cuenta aparte | Observabilidad de la pared |
| Aviso | Alerta `severity=info` que no pertenece a ningún incidente, o un recordatorio (`tipo="recordatorio"`) de cualquier severidad. Se ve en el tablero, pero no cambia el estado global | Observabilidad de la pared |
| Hallazgo operacional | Condición aceptada o estable que pide revisión pero no empeora: una alerta silenciada en Gjallarhorn (con su comentario) o un contador de Thor distinto de cero que no ha subido en 24 h. Si empeora, salta la alerta y pasa a incidente. No cambia el estado global | Observabilidad de la pared |
| Estado global | OPERACIÓN CRÍTICA (algún incidente `critical`), DEGRADADA (algún incidente `warning`), NORMAL (sin incidentes) o SIN DATOS (el último resumen tiene más de 60 s) | Observabilidad de la pared |
| Frescura | Antigüedad del último resumen que recibió el tablero y de los datos de cada fuente (Thor, Sleipnir). El tablero la enseña siempre: nunca pinta en verde lo que no sabe | Observabilidad de la pared |

## Revisiones

> **Revisión 2026-09-16 — nominal contratado por dirección.** El SLO de throughput acordado en
> Gate 0 es *el 80 % del nominal*; el “800 Mbps” era ese 80 % bajo la premisa de que ambos ISP
> vendían 1 Gbps simétrico. El ISP2 es asimétrico 1:0.5 y garantiza el 80 % sobre esa condición,
> así que la subida de wan2 contrata 500 Mbps y su umbral es **400**, no 800. La regla de negocio
> no cambia; se corrige la premisa. Umbrales vigentes: **wan1 800↓/800↑, wan2 800↓/400↑**,
> codificados en la recording rule `wan:slo_throughput_mbps` en vez de escritos a mano en la
> alerta. La alerta pasa además a vigilar la subida, que hasta esa fecha no miraba nadie.
> Confirmado por el owner (Jeremi) el 2026-09-16.

> **Revisión 2026-10-19 — objetivos y sondas.** Los objetivos de sondeo son seis desde la 0.5.10.
> Las sondas ya no usan HTTP ni `speedtest-cli`. El jitter se marca como pendiente de
> implementar (decisión de Jeremi del 2026-10-19).

> **Revisión 2026-10-30 — proveedores con nombre y SLO = garantía contratada.** `wan1` es
> **Servitel** (1000/1000 Mbps simétrico) y `wan2` es **NetUno** (400/400 Mbps simétrico), que
> sustituyó a Silverdata (1000/500) hacia el 2026-10-19. Los dos garantizan el 90 % del plan, y el
> SLO de throughput pasa a ser esa garantía: **wan1 900↓/900↑, wan2 360↓/360↑**
> (`wan:slo_throughput_mbps`). El 80 % de Gate 0 era la garantía de Silverdata; la regla de negocio
> («el umbral es lo que el contrato garantiza») no cambia, cambian los contratos. Calibración sobre
> los 30 días previos: wan1 no habría alertado (una sola lectura de subida bajo 900, de 828 Mbps) y
> wan2 solo del 21 al 24-oct, cuando NetUno entregó 180–370 Mbps de bajada. Con el umbral anterior,
> `WanThroughputBajo` seguía disparada para wan2 a 420 Mbps de bajada, por encima de su plan. Los
> contactos de soporte de cada proveedor no van en el repo, que es público. Planes y garantías
> dados por el owner (Jeremi) el 2026-10-30.

> **Revisión 2026-12-06 — contexto «Observabilidad de la pared».** Se añaden la identidad YGGDRASIL /
> HLIDSKJALF y los términos del estado global de Hlidskjalf V2: incidente, aviso, hallazgo operacional,
> estado global y frescura ([PRD F-002](../01-requirements/hlidskjalf-v2.md)). Taxonomía decidida por el
> owner (Jeremi) el 2026-12-06.

> **Revisión 2026-12-06 (0.2.1).** YGGDRASIL / HLIDSKJALF enlaza la tabla de `naming.md` con lo que cambia y lo que
> no cambia nunca por la identidad visual (ADR-0007 2.0.0, HIG-225).

> **Revisión 2026-12-06 (0.2.2).** Aviso incluye los recordatorios de cualquier severidad (decisión de Jeremi, HIG-228).

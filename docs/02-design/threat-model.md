# Threat Model — Monitor SLA de Internet

* **Estado:** approved
* **Fecha:** 2026-09-01
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 0.4.0 (revisiones 2026-10-19, 2026-10-21, 2026-12-06 y 2026-12-26, al pie)
* **Gate:** 1
* **Alcance:** Servicio Monitor SLA (sondas, TSDB, dashboards, puente MQTT), tablero de pared, métricas del host (Thor), despliegue continuo, respaldo y avisos
* **Metodología:** STRIDE + DREAD
* **Clasificación de datos (ref):** `docs/00-project/data-classification.md`

## Diagrama de flujo de datos (DFD)
```mermaid
flowchart LR
    INET([Internet / objetivos de sondeo])
    subgraph TBH [Trust boundary: appliance - red interna Docker]
      BB[Huginn y Muninn - host mode] --> PROM[(Mimir TSDB)]
      SPD[Sleipnir - throughput] --> PROM
      PROM --> AM[Gjallarhorn]
      AM --> NR[Nornas]
      TH[Thor - httpd ro] --> PROM
      SY[sync-host - escribe el clon] -.-> CL[(Clon del repo)]
    end
    subgraph TBHOST [Trust boundary: host midgard]
      HS[yggdrasil-thor.sh y respaldo] -->|host.prom| TH
    end
    NAS[(NAS de respaldos - lleva secretos)]
    NTFY([ntfy - el tema es la credencial])
    HS -->|archivo diario, 700/600| NAS
    HS -->|avisos| NTFY
    NR -->|push| NTFY
    TAB([Tablet Hlidskjalf]) -->|token de lectura: resumen cada 15 s, historia cada 60 s| NR
    NR -.->|consultas fijas query y query_range| PROM
    subgraph TBL [Trust boundary: LAN]
      GF[Odín - Grafana]
      MQ[[Ratatosk MQTT]]
      IOT([Dispositivos IoT no confiables])
    end
    BB -->|ICMP y TCP+TLS por wan1 y wan2| INET
    GF -->|PromQL solo via red interna| PROM
    NR -->|estado retained| MQ
    IOT -.->|suscripcion autenticada| MQ
    ADM([Administrador]) -->|HTTPS LAN o WireGuard| GF
```
*Eje comportamiento (DFD) · fase 02 · insumo del STRIDE.*

## Análisis STRIDE
| Componente | Spoofing | Tampering | Repudiation | Info Disclosure | DoS | Elevation |
|---|---|---|---|---|---|---|
| Grafana | Login por defecto débil → credenciales fuertes, sin anónimo | Edición de dashboards → roles | Logs de acceso activos | Métricas de presencia → solo LAN/WG | Rate limit implícito LAN | Sin plugins no firmados |
| Prometheus | — | Escritura/borrado TSDB → puerto no publicado | — | API abierta → solo red interna | Cardinalidad de labels acotada | Contenedor no-root |
| Blackbox (host) | Objetivos suplantados (DNS) → objetivos por IP + HTTPS | Config de módulos → volumen ro | — | — | Frecuencia de sondas acotada | `nobody` con `cap_drop: [ALL]`; ICMP por `ping_group_range` (v0.4.8) |
| Alertmanager → Node-RED | Webhook falso → token Bearer en cabecera Authorization, solo por la red interna de Compose | Payload manipulado → validación en flujo | — | — | Agrupación/inhibición configuradas | — |
| MQTT (Ratatosk, 1883 y 8883 con TLS en la IP LAN) | Cliente anónimo → `allow_anonymous false`, credencial por cliente (`nornas`, `iot`, `frigate`) | Publicar estado falso → ACL: solo `nornas` escribe `midgard/#` (ADR-0006) | — | Suscripción abierta → ACL de lectura por usuario | Flood → `max_connections`, `max_queued_messages`, `message_size_limit` | Contenedor con rootfs de solo lectura |
| Nornas · Hlidskjalf (`/hlidskjalf/resumen` y `/historia`) | Lector sin token → Bearer propio (`HLIDSKJALF_TOKEN`), comparación en tiempo constante, 503 sin token | Consultas manipuladas → la tablet nunca construye PromQL: consultas, ventanas y pasos fijos en Nornas, sin parámetros (ADR-0015) | Datos viejos o parciales vistos como sanos → `frescura` por fuente, `generado_en` por nivel, `parcial` y huecos a `null` (T14) | Token robado lee 30 d de historia → historia agregada en el servidor, sin `createdBy` de los silencios (T6) | Historia en bucle → caché por niveles y una petición en vuelo por nivel: la carga de Mimir no depende de cuántas peticiones lleguen (T13) | Solo `GET`; no hay escritura |
| Node-RED (Nornas, editor 1880 en la IP LAN) | Editor sin login → `adminAuth` obligatorio con bcrypt | Flujos alterados → solo administradores autenticados | Auditoría del runtime activada | — | LAN/WireGuard únicamente | Sin `require` dinámico en functions; paleta instalable solo por admin (riesgo aceptado) |

## Amenazas priorizadas (DREAD)
```mermaid
quadrantChart
    title DREAD priorizado — Monitor SLA
    x-axis Baja probabilidad --> Alta probabilidad
    y-axis Bajo impacto --> Alto impacto
    quadrant-1 Atender ya
    quadrant-2 Monitorear
    quadrant-3 Aceptar
    quadrant-4 Planear
    Grafana credenciales debiles: [0.6, 0.8]
    API Prometheus expuesta a LAN: [0.5, 0.7]
    Estado falso publicado en MQTT: [0.4, 0.6]
    Webhook AM sin token: [0.5, 0.5]
    Speedtest satura enlace: [0.7, 0.3]
    Historia en bucle carga Mimir: [0.4, 0.4]
```

| ID | Amenaza | D | R | E | A | D | Score | Control / ADR |
|---|---|---|---|---|---|---|---|---|
| T1 | Acceso a Grafana con credenciales por defecto | 7 | 9 | 8 | 5 | 7 | 7.2 | Password fuerte + sin anónimo (RS01) |
| T2 | API de Prometheus alcanzable desde la LAN/IoT | 6 | 8 | 7 | 5 | 6 | 6.4 | No publicar 9090; solo red interna (ADR-0003). Desde HIG-273, la puerta de Vanaheim publica en el 9090 una parte: ver T15 |
| T3 | Dispositivo IoT publica estado falso en `midgard/wan/#` | 6 | 6 | 5 | 4 | 5 | 5.2 | ACL de Ratatosk por usuario/tópico, control propio desde ADR-0006 |
| T4 | Webhook Alertmanager→Node-RED falsificado | 5 | 6 | 5 | 4 | 5 | 5.0 | Token Bearer en cabecera + validación en flujo (implementado en Gate 2; el token no queda en logs de acceso) |
| T5 | Sonda de throughput degrada el servicio del hogar | 4 | 8 | 6 | 6 | 3 | 5.4 | Cada WAN cada 6 h (Sleipnir mide cada 3 h alternando), ~70 s por medición; Hlidskjalf y las reglas descuentan la pérdida que provoca. El «horario valle» previsto en Gate 1 no se implementó |
| T6 | Lectura del estado actual y de 30 d de historia de YGGDRASIL por `/hlidskjalf/resumen` y `/hlidskjalf/historia` desde la LAN (patrones de presencia y de uso de la red, caídas, comentarios de silencios) | 4 | 7 | 5 | 4 | 5 | 5.0 | Token de solo lectura propio (`HLIDSKJALF_TOKEN`, ≥ 32 caracteres, comparación en tiempo constante); sin token, 503; solo LAN, sin puerto nuevo; la página escapa todo texto y lleva CSP por hash (ADR-0007). Desde la V2: la historia va agregada en el servidor (sin muestras crudas), los silencios sin autor y el mismo token protege los dos endpoints; rotarlo sigue siendo el remedio (ADR-0015, [contratos](hlidskjalf-v2-contratos.md)) |
| T7 | `sync-host` escribe en el clon del repo (bind mount `..:/repo`): un contenedor comprometido podría alterar el código que se despliega | 8 | 3 | 4 | 3 | 4 | 4.4 | Contenedor de un solo uso como el usuario `deploy` (no root), rootfs de solo lectura y `no-new-privileges`; hace checkout del commit `IMAGE_TAG`, que fija el receptor a partir del webhook firmado (ADR-0005). Corre en host-mode (necesita ver las WAN para el render), así que tiene red. Aceptado (HITL 2026-10-19) |
| T8 | Archivo de respaldo en el NAS: lleva el `.env` y la configuración renderizada (secretos) | 9 | 2 | 2 | 3 | 4 | 4.0 | **Cifrado con `age` antes de salir de midgard (HIG-366)**: el export admite a toda la LAN y NFSv3 no autentica, así que el modo de los ficheros no protege. midgard solo tiene la clave pública; la privada, fuera de los hosts y del NAS y con segunda copia, porque perderla inutiliza el respaldo. Retención 14 días. Hasta instalarlo sigue vigente el 4.6 |
| T9 | El tema de ntfy es la credencial: quien lo conozca lee los avisos (incluidas caídas y respaldos) | 4 | 6 | 7 | 3 | 4 | 4.8 | Tema aleatorio en `/etc/yggdrasil-aviso.env` y en `.env` (600), fuera del repo; un solo fichero que rotar. Aceptado (HITL 2026-10-19) |
| T10 | Datos del host (Thor): número de serie de los discos e inventario de servicios | 2 | 4 | 4 | 3 | 3 | 3.2 | La salida de `smartctl` se guarda en `/var/cache/yggdrasil-thor` (0700), fuera de lo que se sirve; el contenedor monta el directorio en solo lectura y no publica puerto. Aceptado (HITL 2026-10-19) |
| T11 | Credenciales de PIA en midgard (`/etc/yggdrasil-pia.env`): quien las lea usa la cuenta de PIA de Jeremi | 5 | 3 | 3 | 2 | 3 | 3.2 | Fichero de root 600 que escribe Jeremi; `pia-tunel.sh` lo lee sin `source` y pasa usuario, contraseña y token a curl por descriptor, nunca como argumento; token y clave privada solo en memoria; `prueba-pia.sh` comprueba que no aparecen en la línea de órdenes ni en el journal (ADR-0009). Aceptado (HITL 2026-10-21) |
| T12 | PIA ve los metadatos de todo el tráfico del PC (destinos, volumen, horario) | 4 | 9 | 2 | 1 | 3 | 3.8 | Riesgo **aceptado** por Jeremi (HITL 2026-10-21, ADR-0009). El contenido sigue cifrado por cada aplicación (TLS). Puntuación aceptada (HITL 2026-10-21) |
| T13 | Quien tenga el token pide `/hlidskjalf/historia` en bucle para cargar Mimir y retrasar la evaluación de reglas y alertas | 4 | 8 | 6 | 3 | 4 | 5.0 | Sin parámetros del cliente: consultas, ventanas y pasos fijos en Nornas. Caché por niveles (60 s, 5 min y 1 h) con una sola petición en vuelo por nivel, como mucho 4 consultas a la vez y 5 s de límite: la carga de Mimir queda acotada (≤ 20 consultas de rango por minuto) y no depende de la tasa de peticiones. Límite de memoria de Mimir (768 MiB). Sin limitación por token en Nornas: una petición servida desde la caché no llega a Mimir, y el flujo de Nornas solo es alcanzable desde la LAN. Se mide la CPU de Prometheus antes y después (HIG-245) (ADR-0015) |
| T14 | La pared enseña datos viejos o una historia incompleta como si fueran actuales y sanos (WebView colgado, Mimir o Gjallarhorn caídos, consulta fallida) | 5 | 4 | 2 | 3 | 3 | 3.4 | La tablet pone SIN DATOS si el último resumen tiene más de 60 s; el servidor, si Gjallarhorn no responde. `frescura` por fuente con los umbrales de las alertas; `generado_en` en cada nivel de la historia; bloque fallido a `null` con `parcial: true`, y los huecos a `null`, nunca a cero ([contratos](hlidskjalf-v2-contratos.md), secciones 4, 6 y 7) |
| T15 | Un equipo de la LAN usa la puerta de Vanaheim para apagar Mimir (`/-/quit`), leer los logs de Loki o consultar métricas, haciéndose pasar por el Pi | 7 | 4 | 4 | 3 | 5 | 4.6 | nginx deja pasar solo `GET` de `query` y `query_range`, y `POST` de `push`, comparando la petición sin normalizar; el resto, 403 a todos, también al Pi. Solo entra la IP de `VANAHEIM_EMISOR`, y sin ella nadie. La IP del Pi está atada a su MAC en midgard (`vecino-pi`). Solo pasan consultas sencillas (una métrica y, como mucho, una función de tiempo de hasta 1 h), para que ninguna agote Mimir ni bloquee las alertas. A Loki solo le llega JSON sin comprimir, con 2 MB grandes en vuelo como máximo. Redes propias: no alcanza a Odín ni a Gjallarhorn. **Queda:** quien clone IP y MAC puede consultar métricas y escribir registros, no apagar ni leer Loki; mandando cientos de MB de registros seguidos puede tumbar Loki, que Hive comparte: se cierra con límites en Loki antes de que el Pi empiece a enviar (HIG-328, tarea aparte, decisión de Jeremi del 2026-12-26); y cualquiera de la LAN puede dejar al Pi sin puerta mientras la inunde de conexiones, sin afectar a Mimir ni a Loki. Aceptado (HITL 2026-12-26) |
| T16 | Quien escuche la LAN o robe la credencial MQTT de Fenrir publica eventos falsos de las cámaras o deduce cuándo hay gente en casa | 3 | 2 | 2 | 3 | 3 | 2.6 | MQTT con TLS por el 8883. Cuenta de solo escritura en `frigate/#`: no puede dar órdenes al NVR. Solo Nornas lee esos tópicos. Sin imágenes en el bus. Alerta antes de que caduque el certificado (ADR-0016) |

## Detección en operación (T7-T10)

Las puntuaciones de T7-T10 son una estimación de diseño: se revisarán con lo que mida el monitoreo
durante el uso. Cada amenaza tiene una señal que Thor publicará y una alerta. Estado: **por
implementar** (PR de código siguiente).

| Amenaza | Qué se vigila | Métrica prevista (Thor) | Alerta prevista |
|---|---|---|---|
| T7 | El clon de `/srv/apps/yggdrasil` no tiene cambios fuera de lo ignorado (`git status --porcelain` vacío) y su `HEAD` es el commit que el receptor dice haber desplegado (`current_tag`) | `yggdrasil_clon_coherente` (1/0) | `ClonAlterado` (critical, 10 min: tolera la ventana de un despliegue) |
| T8 | El directorio de respaldos del NAS sigue en 700 y cada archivo en 600 | `yggdrasil_respaldo_permisos_ok{respaldo}` (1/0) | `RespaldoPermisosAbiertos` (critical) |
| T9 | Nadie puede saber desde midgard quién lee un tema de ntfy: no hay detección técnica. Se mide la antigüedad del tema para rotarlo según una política | `yggdrasil_aviso_tema_edad_dias` | Ninguna; la rotación es manual. Revisar si el tema se ha compartido |
| T10 | La caché de `smartctl` sigue en 0700, y `host.prom`, que se sirve, no contiene números de serie | `yggdrasil_thor_cache_permisos_ok` (1/0) | `ThorCacheExpuesta` (warning) |

Criterio de revisión: con 30 días de estas series, cada amenaza conserva su puntuación o se
reevalúa. Algunos ejemplos: un `ClonAlterado` que salte fuera de un despliegue sube la
reproducibilidad de T7; unos permisos que se pierdan en el NAS (si el NAS fuerza el modo, por
ejemplo) suben la explotabilidad de T8.

## Controles y trazabilidad
- T1 → RS01 (PRD) · ASVS V2 · verificación por inspección en Gate 3.
- T2, T4 → ADR-0003 (topología de red de contenedores) · ASVS V13.
- T3 → `deploy/mosquitto/acl` (Ratatosk, ADR-0006) — control propio de la plataforma.
- T5 → RF02 y regla de scheduler — verificación por test de carga en Gate 3.
- T6 → ADR-0007 · `deploy/nornas/tests/hlidskjalf.test.mjs` (401/503, escape de HTML, CSP). Desde la V2, también ADR-0015 y los contratos (`deploy/nornas/contratos/`, pruebas «contratos: …»). T2 se mantiene: el tablero consulta Mimir y Gjallarhorn desde Nornas, por la red interna, sin publicarlos. Desde la ADR-0007 1.1.0, nidavellir sirve Thor (`host.prom`, Interno) en su 9471 de la LAN, filtrado en la unidad a la IP de midgard (`IPAddressAllow`); no es la API de Prometheus.
- T7 → ADR-0005 · `deploy/docker-compose.cd.yml`. T8 → `deploy/cd/README.md` (respaldo al NAS). T9 →
  `deploy/cd/README.md` (avisos por ntfy) y `data-classification.md`. T10 → `deploy/cd/README.md` (Thor).
- T11, T12 → ADR-0009 · `deploy/host/pia-tunel.sh` · `deploy/host/tests/prueba-pia.sh` · `data-classification.md`.
- T13 → ADR-0015 (caché por niveles, sin parámetros, presupuesto) · pruebas de la historia en `hlidskjalf.test.mjs` (hito 4) · medida de CPU en HIG-245.
- T15 → `deploy/puerta-vanaheim/` y su contrato (`tests/README.md`) · `deploy/host/vecino-pi.sh` · en vanaheim, ADR-0006 y THR-013, THR-014 y THR-026.
- T16 → ADR-0016 · `deploy/mosquitto/acl-tls` (HIG-344) · `deploy/mosquitto/mosquitto-tls.conf`, `yggdrasil-mqtt-tls.sh` y `CertificadoPorCaducar` (HIG-365) · recolector y job `fenrir` (HIG-355).
- T14 → [contratos de Hlidskjalf V2](hlidskjalf-v2-contratos.md) · fixtures `historia-v1-parcial` y `resumen-v2-sin-gjallarhorn` · PRD F-002, escenarios «Pantalla congelada en verde» e «Historia parcial».

> **Revisión 2026-10-19 — coherencia con la v0.5.13** (auditoría documental).
> - El DFD y el alcance suman Thor, el respaldo al NAS, ntfy, la tablet y la tarea `sync-host`.
> - Se proponen T7 a T10, con sus puntuaciones DREAD pendientes de que Jeremi las confirme. T7 es
>   la amenaza que ADR-0005 llamaba «T6».
> - Blackbox ya no lleva `NET_RAW` (v0.4.8).
> - Ratatosk ya no tiene el cliente `frigate` (0.5.3). Vuelve con HIG-344, solo de escritura (T16).
> - T5 deja de prometer un horario valle que nunca se implementó.

> **Revisión 2026-10-19 — DREAD de T7-T10 aceptado.** Jeremi acepta las puntuaciones. En T7 y T8 se
> corrigen las columnas de daño y reproducibilidad, que estaban intercambiadas (la media no
> cambia): alterar el código que se despliega y filtrar todos los secretos son daños altos (8 y 9),
> y los dos exigen un compromiso previo (reproducibilidad 3). Las puntuaciones se revisarán con las
> señales de «Detección en operación» tras 30 días de datos.

> **Revisión 2026-10-21 — túnel PIA (ADR-0009).** Se añaden T11, las credenciales de PIA en midgard, y T12,
> PIA como observador del tráfico del PC. Jeremi acepta el riesgo de T12. Las dos puntuaciones DREAD son
> propuestas y quedan pendientes de su confirmación.

> **Revisión 2026-10-21 (2) — DREAD de T11 y T12 aceptado.** Jeremi acepta las puntuaciones propuestas:
> T11 3,2 y T12 3,8.

> **Revisión 2026-12-06 — Hlidskjalf V2 (HIG-228).**
> - T6 amplía su alcance: con la historia, un token robado lee 30 d en vez del instante. El daño sube de 3 a 4
>   (4,8 → 5,0).
> - Entran T13, la carga de Mimir con historia pedida en bucle, y T14, los datos viejos o parciales vistos como sanos.
> - Nueva fila STRIDE para el tablero, y el DFD dibuja las consultas fijas de Nornas a Mimir.
> - Las puntuaciones de T6, T13 y T14 son propuestas, pendientes de que Jeremi las confirme.
> - Se arregla la tabla DREAD, que una línea en blanco partía en dos después de T6.

> **Revisión 2026-12-06 (2) — DREAD de T6, T13 y T14 aceptado.** Jeremi acepta las puntuaciones propuestas:
> T6 5,0, T13 5,0 y T14 3,4.

> **Revisión 2026-12-26 — puerta de Vanaheim (HIG-273).** Entra T15, el abuso de la puerta que da a Vanaheim consultas a
> Mimir y envíos a Loki. Jeremi acepta su puntuación, 4,6, con lo que queda abierto: el envío masivo a Loki, hasta HIG-328.
> El límite de memoria que cita T13 es el de Mimir, y pasa de 512 a 768 MiB.

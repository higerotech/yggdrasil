# ADR-0015: Historia en Hlidskjalf V2 — consultas de rango fijas, caché por niveles y presupuesto de carga en Mimir

* **Estado:** accepted (aceptada por Jeremi el 2026-12-06)
* **Fecha:** 2026-12-06
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 0.1.2
* **ID:** ADR-0015
* **Supersede / Superseded-by:** — (amplía la ADR-0007; implementa RF05, RF06, RF08, RNF04 y RNF06 del [PRD F-002](../../01-requirements/hlidskjalf-v2.md))
* **Controles OWASP afectados:** A01 (la historia va detrás del mismo token de solo lectura que el resumen), A04 (el
  cliente no elige consultas, ventanas ni pasos: no puede usar el tablero para cargar Mimir), A05 (sin puertos ni
  contenedores nuevos; Mimir sigue sin publicarse)

## Contexto
La V1 de Hlidskjalf hace **una consulta instantánea** a Mimir cada 15 s, en `hlidskjalf-resumen.js`. La V2 necesita
historia en cada bloque: sparklines de 60 min, tiras de 24 h y de 30 d, y los eventos de 24 h del Centro de
incidentes (PRD F-002, «Inventario de datos por bloque»).

**Series disponibles.** Comprobadas en el Mimir de midgard el 2026-12-06:

| Serie | Etiquetas útiles | Cadencia |
|---|---|---|
| `wan:up`, `wan:latencia_p95:5m`, `wan:perdida_pct:5m` | `wan` (2) | 15 s |
| `hogar:up` | — | 15 s |
| `wan_throughput_mbps` | `wan`, `direccion` (4 series) | por medición de Sleipnir |
| `yggdrasil_smart_atributo` | `host`, `disco`, `id`, `nombre` (28 series; la temperatura de cada disco es el `id="194"`) | 60 s (Thor) |
| `yggdrasil_cpu_temperatura_celsius` | `host` (2) | 60 s |
| `yggdrasil_fs_libre_bytes`, `yggdrasil_fs_tamano_bytes` | `host`, `punto` (5) | 60 s |
| `yggdrasil_servicio_ok` | `host`, `nombre`, `tipo` (contenedor o unidad; 70 series) | 60 s |
| `fafnir_coleccion_en_riesgo_bytes` | `coleccion`, `copias_minimas` (5) | por inventario |
| `ALERTS` | `alertname`, `alertstate`, `severity` y las de cada alerta | evaluación de reglas |

La retención es de 30 d (`storage.tsdb.retention.time=30d`): el día más antiguo de una ventana de 30 d puede salir
incompleto.

**Coste medido.** Cada consulta candidata se lanzó con `query_range` y `stats=all` contra el Mimir real el
2026-12-06. El «compacto» es lo que mandaría Nornas: etiquetas útiles y valores redondeados, sin marcas de tiempo
por punto.

| Consulta | Ventana / paso | Series | Muestras leídas | Evaluación | Compacto |
|---|---|---|---|---|---|
| `wan:latencia_p95:5m` | 60 min / 60 s | 2 | 122 | 0,1 ms | 0,8 KB |
| `wan:perdida_pct:5m` | 60 min / 60 s | 2 | 122 | 0,1 ms | 0,6 KB |
| `avg_over_time(wan:up[30m])` | 24 h / 30 min | 2 | 11 760 | 1,4 ms | 0,4 KB |
| `max_over_time(wan_throughput_mbps[30m])` | 24 h / 30 min | 4 | 23 512 | 2,8 ms | 1,7 KB |
| `avg_over_time(yggdrasil_smart_atributo{id="194"}[30m])` | 24 h / 30 min | 4 | 5 878 | 1,0 ms | 1,4 KB |
| `avg_over_time(yggdrasil_cpu_temperatura_celsius[30m])` | 24 h / 30 min | 2 | 2 939 | 0,8 ms | 0,6 KB |
| `yggdrasil_fs_libre_bytes / yggdrasil_fs_tamano_bytes` | 24 h / 30 min | 5 | 490 | 1,3 ms | 1,6 KB |
| `min_over_time(yggdrasil_servicio_ok[30m])` | 24 h / 30 min | 70 | 102 878 | 11,1 ms | 18,6 KB |
| `ALERTS{alertstate="firing"}` | 24 h / 5 min | 10 | 1 245 | 1,9 ms | 6,1 KB |
| `avg_over_time(hogar:up[1d])` | 30 d / 1 d | 1 | 169 801 | 15,5 ms | 0,1 KB |
| `avg_over_time(wan:up[1d])` | 30 d / 1 d | 2 | 339 602 | 44,5 ms | 0,3 KB |
| `max_over_time(fafnir_coleccion_en_riesgo_bytes[1d])` | 30 d / 1 d | 5 | 212 280 | **498 ms** | 0,9 KB |
| `min by (host) (avg_over_time(yggdrasil_servicio_ok{tipo="contenedor"}[1d]))` | 30 d / 1 d | 2 | **1 522 830** | 140,6 ms | 0,3 KB |
| **Total (13 consultas)** | | | **2 393 459** | ≈ 720 ms | **33,6 KB** |

**Conclusiones de la medida:**
- Las ventanas de 60 min y de 24 h son baratas.
- Las de 30 d leen el 94 % de las muestras y se llevan el 97 % del tiempo de evaluación.
- `ALERTS` con paso de 60 s en 24 h devuelve 105 KB crudos, pero solo 76 rachas de alerta: hay que mandar eventos,
  no la serie.

**Línea base de carga**, para comparar tras desplegar (5 lecturas de `docker stats`, 2026-12-06):
- Prometheus: 0,6–3,6 % de CPU sobre 4 núcleos, y 145–172 MiB de los 512 MiB de su límite.
- Nornas: 68 MiB de 256 MiB.
- Prometheus ya atiende unas 23 consultas por segundo, la mayoría evaluaciones de reglas.

## Decisión
**Un endpoint aparte, `/hlidskjalf/historia`, con consultas de rango fijas en el servidor, una caché por niveles en
Nornas y una respuesta compacta.**

1. **Endpoint.** Nodo function nuevo, `deploy/nornas/src/hlidskjalf-historia.js`.
   - Va detrás de la misma autorización Bearer que el resumen (`hlidskjalf-autorizar.js`: 401 con token malo, 503
     sin token configurado).
   - Solo `GET`, y **no lee parámetros**: las consultas, ventanas y pasos de la tabla siguiente viven en el código.
   - La tablet lo pide cada 60 s, aparte del resumen de 15 s. El estado actual nunca espera a la historia.

2. **Consultas y caché por niveles.** Cada nivel se recalcula cuando caduca su TTL, en el contexto del flujo: una
   sola vez aunque haya varias tablets.

   | Nivel | Consultas | Paso | TTL de la caché |
   |---|---|---|---|
   | 60 min | latencia p95 y pérdida por WAN | 60 s | 60 s |
   | 24 h | uptime por WAN, throughput, temperatura de discos y CPU, espacio, servicios, eventos de `ALERTS` | 30 min (`ALERTS`: 60 s) | 5 min |
   | 30 d | Internet del hogar, uptime por WAN, FAFNIR en riesgo, servicios por host | 1 d | 1 h |

   - **Una sola petición en vuelo por nivel.** Si llega otra petición mientras se calcula, espera al mismo resultado.
   - **Hasta 4 consultas a la vez**, con un tiempo límite de 5 s cada una.

3. **Alineación.**
   - El final de cada ventana se redondea a un múltiplo del paso, para que la caché y las tiras no bailen entre
     refrescos.
   - Los días de 30 d son **días locales** de midgard (UTC−4): se evalúan en las medianoches locales. El día en curso
     va como un segmento parcial aparte.

4. **Respuesta compacta.**
   - Por bloque van `inicio`, `paso`, `generado_en` y las series, con sus etiquetas útiles y una lista de valores. Los
     huecos van como `null`, nunca como cero.
   - `ALERTS` se convierte en el servidor en **eventos**: inicio, fin si terminó, `alertname`, `severity` y la entidad.
   - El contrato exacto está en los [contratos de Hlidskjalf V2](../../02-design/hlidskjalf-v2-contratos.md) (HIG-228).

5. **Presupuesto.**

   | Medida | Presupuesto | Estimado con esta decisión |
   |---|---|---|
   | Payload de la historia | ≤ 50 KB | ≈ 34 KB sin optimizar (medido); menos con eventos y tiras de 0/1 |
   | Consultas de rango por minuto | ≤ 20 | media ≈ 3,5, pico de 13 (cuando caducan los tres niveles a la vez) |
   | Muestras leídas por hora | — | ≈ 4,2 M, frente a ≈ 144 M si se recalculara todo cada 60 s |
   | Cálculo completo, peor caso | ≤ 2 s | ≈ 0,72 s de evaluación medida, más la red interna |
   | CPU de Prometheus | sin cambio apreciable sobre la línea base | se mide tras desplegar (HIG-245) |

6. **Sin reglas de grabación nuevas, por ahora.** Con el TTL de 1 h, las dos consultas caras de 30 d (FAFNIR y
   servicios) corren 24 veces al día. Pasan a regla de grabación si una de ellas supera 1 s de evaluación, o si la
   CPU media de Prometheus sube más de 2 puntos sobre la línea base.

7. **Degradación.** Nunca se inventa historia:
   - si falla una consulta, su bloque va con `historia: null` y la respuesta lleva `parcial: true`;
   - la tablet enseña «sin historia» en ese bloque y sigue pintando el estado actual;
   - si Mimir no responde, se sirve la última caché buena con su `generado_en`, así que la frescura se ve;
   - un día sin muestras (el borde de la retención, o el host apagado) es un segmento «sin datos», no uno verde.

```mermaid
sequenceDiagram
    autonumber
    participant T as Tablet (tablero.js)
    participant N as Nornas: autorizar + historia
    participant C as Caché del flujo
    participant M as Mimir
    T->>N: GET /hlidskjalf/historia (Bearer), cada 60 s
    N->>N: Valida el token (401 / 503)
    N->>C: ¿Niveles caducados?
    alt Nivel vigente
        C-->>N: Series en caché
    else Nivel caducado
        N->>M: query_range fijas (hasta 4 a la vez, 5 s de límite)
        alt Mimir responde
            M-->>N: Series
            N->>N: Compacta, eventos de ALERTS, alinea días locales
            N->>C: Guarda con su TTL y generado_en
        else Falla o se agota el tiempo
            N->>N: Sirve la última caché buena y marca parcial
        end
    end
    N-->>T: JSON compacto (≤ 50 KB), generado_en, parcial
    T->>T: Pinta la historia o «sin historia» por bloque
```
*Eje comportamiento · fase 02 · evidencia Gate 1.*

## Alternativas consideradas
| Alternativa | Por qué no |
|---|---|
| Meter la historia en el resumen de 15 s | Multiplica por 4 la carga y el tamaño de cada refresco, y una consulta lenta de 30 d retrasaría el estado actual |
| La tablet consulta Mimir directamente | Habría que publicar la API de Prometheus en la LAN, sin autenticación propia; rompe la ADR-0007 y la fila T2 del threat model |
| Parámetros del cliente (ventana, paso, serie) | Cualquier poseedor del token podría pedir rangos enormes en bucle (escenario de abuso del PRD) |
| Recalcular todo cada 60 s, sin niveles | ≈ 144 M de muestras por hora para datos de 30 d que cambian una vez al día |
| Reglas de grabación para todo desde el principio | Más reglas que mantener y probar sin una carga medida que lo justifique; quedan como condición de revisión |
| Paneles de Grafana embebidos o renderizados | Exige otra autenticación y orígenes en la CSP, pesa más en el WebView y no sigue la identidad visual de la V2 |

## Consecuencias
- **Positivas:**
  - la historia no frena el estado actual;
  - Mimir sigue sin publicarse;
  - la carga queda acotada por diseño y es independiente del número de tablets;
  - un fallo parcial se ve.
- **Negativas:**
  - Nornas guarda unas decenas de KB más en el contexto del flujo (la respuesta compacta de cada nivel);
  - la tira de 30 d se actualiza cada hora, no al minuto;
  - las consultas viven en código JavaScript y hay que probarlas contra el Mimir real antes de cada PR (hotfix
    0.5.18).
- **Pruebas:** `hlidskjalf.test.mjs` cubre la autorización (401/503), que se ignoran los parámetros, la caché por
  niveles, la única petición en vuelo, `parcial`, los huecos como `null` y la alineación a días locales.
- **Impacto en el threat model:** fila T6, porque la historia amplía lo que lee un token robado (30 d en vez del
  instante). La fila nueva sobre la carga de Mimir vía consultas de rango es la T13 (HIG-228).

## Condiciones de revisión
- Una consulta pasa de 1 s de evaluación, o la CPU media de Prometheus sube más de 2 puntos: reglas de grabación.
- Cambia la retención de Mimir: ventanas de 30 d y días incompletos.
- Más de una tablet, o más bloques con historia: revisar el presupuesto de payload.

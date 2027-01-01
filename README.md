# Yggdrasil

Plataforma doméstica de observabilidad. Corre en dos servidores de la casa: **midgard**, el appliance de pared
(Ubuntu Server 24.04, Mini-ITX), y **nidavellir**, el segundo servidor de la LAN. Vigila la conexión a internet, los
hosts, su almacenamiento y los servicios que alojan, y avisa cuando algo va mal. La documentación sigue la
metodología AI-DLC.

| Qué vigila | Cómo | Dónde se ve |
|---|---|---|
| **Internet**: las dos WAN, con latencia, pérdida, jitter, disponibilidad y throughput frente a la garantía de cada proveedor | Heimdall: sondas por WAN (Huginn y Muninn), medición de velocidad (Sleipnir) y reglas de SLO (Mimir) | Odín, Hlidskjalf y alertas |
| **Los hosts**: discos (SMART), espacio, temperatura, servicios, respaldos, ruta del balanceador y corriente | Thor, en midgard y en nidavellir | Odín, Hlidskjalf y alertas |
| **Los datos**: cuántas copias tiene cada colección y qué vive solo en un disco que falla | Fáfnir (ADR-0010) | Hlidskjalf (PROTECCIÓN DE DATOS) y alertas |
| **La plataforma y las apps alojadas**: Hive, morocota, Bragi, Andvari, Bifröst, Hermod | Reglas en Mimir, trazas en Saga (ADR-0008) y logs en Loki (ADR-0013) | Odín y alertas |
| **Apagones** | Thor, con canarios y un testigo en cada host (ADR-0014), y Baldr al volver la luz (ADR-0011) | Alertas |

Las alertas salen de Gjallarhorn hacia Nornas, que las manda por push (ntfy) y las publica en MQTT (Ratatosk). El
tablero de pared es **Hlidskjalf**: una tablet que enseña de un vistazo qué está mal ([`hlidskjalf/`](hlidskjalf/README.md)).

## Estado

- **Versión publicada:** `0.5.50` (2027-01-01), en producción con despliegue continuo desde la `0.4.0`.
- **Gate 4 (Deployment):** abierto desde el 2026-10-19 con su checklist (`.ai-dlc/gates/gate-4-deployment.md`). Su
  cierre cortará la `0.6.0`.
- **Hlidskjalf V2**, el Observability Wallboard: su Gate 0 (PRD) y su Gate 1 (diseño) se cerraron el 2026-12-06. La
  implementación está en `develop` (sin publicar) y queda el hito 6: rendimiento, accesibilidad, documentación y
  despliegue. En producción sigue la V1.

| Fase | Artefactos | Gate | Estado |
|---|---|---|---|
| 00-project | charter, glosario, clasificación de datos, convención de nombres, identidad | — | approved (2026-09-05) |
| 01-requirements | PRD F-001 Heimdall; PRD F-002 Hlidskjalf V2; PRD F-003 integración de Fenrir | Gate 0 | approved: `v0.1.0` (2026-09-05); V2, 2026-12-06 |
| 02-design | arquitectura C4, threat model STRIDE+DREAD, ADR-0001 a ADR-0016; sistema visual y contratos de la V2 | Gate 1 | approved: `v0.2.0` (2026-09-05); V2, 2026-12-06 |
| 03-implementation | `deploy/` (Compose, configuraciones, Sleipnir, Nornas, Thor, Fáfnir), baseline de configuración, triaje de CVEs, historial del repo | Gate 2 | approved: `v0.3.0` (2026-09-05) |
| 04-testing | plan de verificación sobre el despliegue en midgard; inventario de las pruebas automatizadas | Gate 3 | approved: `v0.5.0` (2026-09-09) |
| 05-deployment | despliegue continuo: C4 Deployment, pipeline, rollback, runbook y piloto de nidavellir | Gate 4 | en curso desde el 2026-10-19 |

### Decisiones de los gates

- **Gate 0** (`v0.1.0`): pérdida < 1 % en 5 min; latencia p95 < 500 ms para servicios estándar y < 200 ms como
  referencia para llamadas; throughput ≥ la garantía contratada por WAN y dirección (revisión del 2026-10-30: Servitel
  en wan1, 900↓/900↑; NetUno en wan2, 360↓/360↑); percentiles p90, p95 y p99 por WAN; disponibilidad mensual por
  proveedor y del hogar; sondeo a 1.1.1.1, 8.8.8.8 y `https://www.gstatic.com/generate_204`.
- **Gate 1** (`v0.2.0`): Prometheus + Grafana (ADR-0001), appliance local (ADR-0002), host-mode solo en las sondas
  (ADR-0003) y Fenrir en su propio proyecto, `higerotech/fenrir` (ADR-0004).
- **Gate 2** (`v0.3.0`): los artefactos ejecutables de `deploy/`, con las imágenes re-pineadas tras el triaje de CVEs.
- **Gate 3** (`v0.5.0`): RF01–RF09 verificados sobre el sistema real y el techo de throughput calibrado en
  ≥ 939 Mbps. El owner aceptó tres desviaciones: la latencia de alertado medida como SLO, TS-02 con evidencia indirecta
  y el riesgo del USB de `wan2`, con vigilancia.

### Versiones

El detalle de cada una está en el [CHANGELOG](CHANGELOG.md).

| Versión | Fecha | Qué trajo |
|---|---|---|
| `0.4.0` | 2026-09-05 | Despliegue continuo (ADR-0005), Ratatosk y Nornas como servicios de plataforma (ADR-0006) |
| `0.5.0` | 2026-09-09 | Cierre del Gate 3 |
| `0.5.1`–`0.5.5` | 2026-09-09 a 09-18 | Hotfixes y la revisión completa del appliance |
| `0.5.6`–`0.5.7` | 2026-10-06 | Respaldo nocturno, avisos por ntfy, vigía de servicios y salud de WAN por TCP, tras el incidente de wan2 |
| `0.5.8` | 2026-10-16 | Thor: métricas del host |
| `0.5.9`–`0.5.13` | 2026-10-16 a 10-19 | Hlidskjalf V1 (ADR-0007): el tablero de pared, la pérdida por mediana de tres objetivos, el SSD de datos y nada tapado sin avisar |
| `0.5.14`–`0.5.15` | 2026-10-19 | Saga (ADR-0008) y la vigilancia de Andvari y de `/srv/infra` |
| `0.5.16` | 2026-10-21 | Una WAN que pierde paquetes sale de la ruta, y el túnel WireGuard a PIA (ADR-0009) |
| `0.5.17`–`0.5.20` | 2026-10-25 a 10-26 | nidavellir en Hlidskjalf y en las alertas, Fáfnir (ADR-0010) y Bragi en nidavellir |
| `0.5.21`–`0.5.22` | 2026-10-28 | Baldr (ADR-0011) y la vigilancia de las piezas de Hive |
| `0.5.23`–`0.5.26` | 2026-11-01 a 11-02 | Reparto entre midgard y nidavellir (ADR-0012, propuesta): hive y morocota pasan a nidavellir. Los proveedores tienen nombre y su garantía es el SLO. Recordatorios de pago |
| `0.5.27`–`0.5.29` | 2026-11-19 a 11-20 | Eventos de seguridad de Hive, Loki y Gná (ADR-0013) y el SLO de Hive |
| `0.5.30`–`0.5.32` | 2026-12-06 | Apagones sin datos del UPS (ADR-0014), nidavellir se apaga en orden y la tablet nueva de Hlidskjalf |
| `0.5.33` | 2026-12-08 | Hlidskjalf V2: estado global, incidentes correlacionados, historia (ADR-0015) y protección de datos |
| `0.5.34` | 2026-12-14 | El guardián de las WAN rescata los adaptadores USB colgados |
| `0.5.35` | 2026-12-24 | Los medios de nidavellir pasan al NVMe y el WD se retira |
| `0.5.36` | 2026-12-24 | Thor vigila la temperatura y el desgaste de los discos NVMe |
| `0.5.37` | 2026-12-24 | Una clave de firma nueva en Hive avisa (`HiveClaveAnadida`) |
| `0.5.38` | 2026-12-25 | midgard y nidavellir se actualizan solos cada semana, sin reiniciar |
| `0.5.39` | 2026-12-25 | Una actualización de nftables ya no vacía el firewall de midgard |
| `0.5.40` | 2026-12-25 | nodepi (Raspberry Pi 3B) entra en la vigilancia, con alertas de subtensión y calor |
| `0.5.41` | 2026-12-26 | Destinos sin VPN y por una WAN fija, para la réplica del túnel de Hive; umbral de pérdida propio para wan2 |
| `0.5.42` | 2026-12-26 | El SLO de Hive no cuenta los fallos de la conexión de la casa; aviso si se queda sin medir |
| `0.5.43` | 2026-12-27 | Los túneles de Cloudflare avisan si pierden el relevo o se cortan a menudo |
| `0.5.44` | 2026-12-27 | El Pi de Vanaheim consulta Mimir y envía registros a Loki por una puerta propia, y nada más |
| `0.5.45` | 2026-12-27 | Ratatosk recibe los eventos de Fenrir por MQTT con TLS, con una cuenta que solo publica |
| `0.5.46` | 2026-12-27 | CPU, memoria y swap de los hosts en Mimir, con siete alertas para nidavellir |
| `0.5.47` | 2026-12-28 | Aviso si se para el servicio de Vanaheim en el Pi, y el respaldo de midgard cifrado |
| `0.5.48` | 2026-12-29 | El resumen de Hlidskjalf, con los datos que enseñará Vör, y el SLO de NetUno a 360 Mbps |
| `0.5.49` | 2027-01-01 | La tarjeta VANAHEIM en Hlidskjalf |
| `0.5.50` | 2027-01-01 | Alertas y panel de Fenrir, el grabador de las cámaras |

## Mapa del repo

| Ruta | Qué hay |
|---|---|
| `docs/00-project/` | Charter, glosario, clasificación de datos, `naming.md`, `identidad/` (isotipo) y `adr/` (las ADR) |
| `docs/01-requirements/` | PRD de Heimdall (`isp-sla-monitor.md`) y de Hlidskjalf V2 (`hlidskjalf-v2.md`), con escenarios de abuso y trazabilidad |
| `docs/02-design/` | `architecture.md` (C4), `threat-model.md`, y de la V2 el sistema visual, los contratos y la maqueta |
| `docs/03-implementation/` | Baseline de configuración, triaje de CVEs y `repo-history.md`, generado desde el git log |
| `docs/04-testing/` | `test-plan.md` (Gate 3) e `inventario-pruebas.md`, con todas las pruebas vigentes y sus huecos |
| `docs/05-deployment/` | `deployment.md` (C4 Deployment, pipeline, rollback y runbook) y `piloto-nidavellir.md` |
| `deploy/` | Lo que corre: Compose, configuraciones, reglas de Prometheus con sus pruebas, Sleipnir, Nornas, Thor, Fáfnir, Loki, Tempo, lo de nidavellir, los scripts del host y `cd/` (despliegue continuo). Ver [`deploy/README.md`](deploy/README.md) |
| `hlidskjalf/` | La app Android del tablero, la vista previa en la tablet real y sus escenarios. Ver [`hlidskjalf/README.md`](hlidskjalf/README.md) |
| `scripts/` | `generar-historial.py` y `gitgraph_from_log.py` (documentación viva del historial) |
| `.ai-dlc/gates/` | Checklists de los Gates 0 a 4 |
| `.github/workflows/` | Guardia de GitFlow hacia `main`, validación de `deploy/` (compose, promtool, amtool, blackbox, pruebas de Nornas, APK, gitleaks y Trivy) y publicación de imágenes en GHCR |
| `CHANGELOG.md` | Keep a Changelog 1.1.0 + SemVer 2.0.0 |

## Nombres de los servicios

Cada servicio lleva un nombre de la mitología nórdica cuya función refleja la técnica. El nombre real de la
tecnología va siempre en el slot de tecnología del C4 y en los `container_name` de Compose. La regla completa, los
mundos y los nombres reservados están en [`docs/00-project/naming.md`](docs/00-project/naming.md).

| Nombre | Tecnología | Función |
|---|---|---|
| Heimdall | Servicio Monitor SLA (conjunto) | Vigila los dos enlaces WAN |
| Huginn y Muninn | blackbox_exporter (wan1 / wan2) | Sondas ICMP y TCP+TLS por WAN |
| Sleipnir | CLI de Ookla (o iperf3) | Throughput periódico |
| Mimir | Prometheus | TSDB y reglas de SLO |
| Gjallarhorn | Alertmanager | Alertas |
| Odín | Grafana | Dashboards |
| Nornas | Node-RED | Automatización sobre eventos: push, MQTT y la API de Hlidskjalf |
| Ratatosk | Mosquitto (MQTT) | Bus de eventos (`midgard/...`) |
| Thor | Recolector en el host + httpd | Métricas de cada host: discos, espacio, ruta, servicios, respaldos y corriente |
| Hlidskjalf | Página en Nornas + app Android kiosco | El tablero de pared, el Observability Wallboard de YGGDRASIL (ADR-0007) |
| Fáfnir | Script de Python + SQLite | Catálogo del almacenamiento: copias por colección y lo que vive en un disco que falla (ADR-0010) |
| Saga | Grafana Tempo | Trazas de la plataforma, 15 días en el SSD (ADR-0008) |
| Loki | Grafana Loki | Logs de Hive y de su plataforma, 90 días en el SSD (ADR-0013) |
| Gná | Grafana Alloy, en nidavellir | Lleva a Loki los logs de Hive, leyendo Docker por un proxy de solo lectura (ADR-0013) |
| Baldr | Script + unidad de systemd | Protocolo tras un apagón: espera al NAS, reintenta, relanza los jobs perdidos y da el parte (ADR-0011) |

Yggdrasil vigila además piezas que viven en otros repos: Bifröst (bus de eventos), Hermod (mensajería), Andvari
(secretos, OpenBao) y Bragi (Jellyfin).

## Anonimización

Este repositorio es público y documenta la postura de seguridad de una casa concreta, así que **ningún dato real del
despliegue vive en él**. Los únicos hosts que aparecen son objetivos públicos de sondeo (1.1.1.1, 8.8.8.8,
208.67.222.222 y www.gstatic.com).

| Dato real | Dónde vive | Cómo aparece en el repo |
|---|---|---|
| IPs de `wan1` / `wan2` y de los hosts | `.env` (600, gitignored) | `${WAN1_IP}`, `${WAN2_IP}` |
| Credenciales de Grafana, MQTT (por cliente), del editor de Node-RED y tokens (Hlidskjalf, webhooks) | `.env` (gitignored); el passwd de Mosquitto se genera en el volumen | `CAMBIAR` |
| IPs públicas asignadas por cada ISP | Solo en la TSDB local | No aparecen |

Los valores de ejemplo usan `192.0.2.0/24`, el rango que RFC 5737 reserva para documentación.

## Flujo de trabajo (GitFlow)

| Rama | Rol | Origen | Destino |
|---|---|---|---|
| `main` | Solo releases; cada merge lleva tag `vX.Y.Z` alineado con `CHANGELOG.md` | — | — |
| `develop` | Integración (rama por defecto del repo) | `main` | — |
| `feature/*` | Trabajo diario | `develop` | PR → `develop` |
| `release/X.Y.Z` | Cierre de un gate o versión | `develop` | PR → `main`, tag, back-merge a `develop` |
| `hotfix/X.Y.Z` | Corrección urgente sobre lo publicado | `main` | PR → `main`, tag, back-merge a `develop` |

`main` está protegida por un ruleset: no admite push directo, borrado ni force-push, y solo se actualiza por pull
request con merge commit. El check **GitFlow: origen permitido hacia main** (`.github/workflows/gitflow-guard.yml`)
falla si la rama de origen no es `develop`, `release/*` o `hotfix/*`, o si viene de un fork.

Para usar la CLI `git flow` (AVH) con esta configuración:

```bash
git config gitflow.branch.master main
git config gitflow.branch.develop develop
git config gitflow.prefix.feature feature/
git config gitflow.prefix.release release/
git config gitflow.prefix.hotfix hotfix/
git config gitflow.prefix.versiontag v
git flow init -d
```

## Despliegue

Todo corre en los hosts de la casa con Docker Compose (ADR-0002). GitHub Actions valida y publica imágenes, pero no
empuja nada hacia la red doméstica. Desde la ADR-0005 el despliegue es continuo: cada push a `main` publica las imágenes
propias en GHCR, y midgard despliega ese SHA con healthcheck y rollback. Desde el 2026-11-03, el túnel del webhook de
despliegue está en nidavellir y midgard despliega con el reconciliador (ADR-0012). El detalle está en
[`deploy/cd/README.md`](deploy/cd/README.md). `deploy/scripts/deploy.sh` queda como vía manual de contingencia.

## Licencia

Este proyecto se distribuye bajo la **GNU Affero General Public License v3.0** (`AGPL-3.0`); el texto completo está en
`LICENSE`. Si despliegas una versión modificada que otros usen a través de la red, la AGPL obliga a ofrecerles el
código fuente correspondiente.

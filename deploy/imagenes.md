# Imágenes pineadas (cadena de suministro, A03)

Digests tomados de Docker Hub el 2026-09-05. El Compose pinea por tag inmutable de versión; la base
de Sleipnir se pinea además por digest en su `Dockerfile` porque `alpine:3.22` es un tag móvil.
Para actualizar: cambiar el tag, anotar el digest nuevo aquí, dejar que Trivy lo escanee en el PR
(`validar-configs.yml`) y registrar el cambio en el CHANGELOG. El triaje de vulnerabilidades y la
política de aceptación están en `docs/03-implementation/cadena-suministro.md`.

| Imagen | Tag | Digest del índice (multi-arch) | Digest linux/amd64 | Publicada | Uso |
|---|---|---|---|---|---|
| `prom/prometheus` | `v3.14.0` | `sha256:5ce7540c3c00ef4ab0c9d2c995c6a5b9c421f44b4a115d97a2c7af3b1c21cbb0` | `sha256:e906cef998316bbe319f98711e1b4d8613ad37e14b08ff831d7036e77b7464f9` | 2026-08-18 | Mimir |
| `prom/blackbox-exporter` | `v0.28.0` | `sha256:e753ff9f3fc458d02cca5eddab5a77e1c175eee484a8925ac7d524f04366c2fc` | `sha256:43027b43fb785b7c5adc53bd3b5dbc1a258270a2e8aff24f477b45c4e38dac68` | 2025-12-06 | Huginn y Muninn (última release publicada) |
| `prom/alertmanager` | `v0.34.0` | `sha256:690c7b525f4367aa91f73e2f91c632206d32e97c6384bdbf2fb7a861b420340d` | `sha256:268d4bf0e4bc0fe6dbdef6a59ce81a2918c88458bf8edf7dd0572ad372a093e6` | 2026-08-16 | Gjallarhorn |
| `grafana/grafana` | `12.4.10` | `sha256:c132a683b2430fff9115a29b2a79c8ab97540cdcc90846e3c81878c778ca3596` | `sha256:27e80e0f4fa3d423bcbbbb3418f2a6475833f94a2a88b6f2547c74830ce4286e` | 2026-09-01 | Odín (línea 12.x, mantenida) |
| `eclipse-mosquitto` | `2.0.22` | `sha256:212f89e1eaeb2c322d6441b64396e3346026674db8fa9c27beac293405c32b3c` | `sha256:54c90ecc78645241b6aa272b2a5ac8fc20b0eaf02cc4dd431c0cc8d2fd4447dd` | 2026-06-22 | Ratatosk (ADR-0006) |
| `nodered/node-red` | `4.1.14-22` | `sha256:427c7dce93108c57cca613e5c9fbfbda0e46fd69328f76735d9537915d0ce396` | `sha256:55e5cfe31b28a791b632913e1f8a280eacb8d7f14448300be5e10cb8ce3da922` | 2026-09-01 | Nornas y nornas-init (ADR-0006); línea 4.x sobre Node 22 |
| `grafana/tempo` | `3.1.0` | `sha256:3076b8dcdfb32fd6bc5ccef85e7b7313e6199b9cb84366257fc17ecb696db5fd` | `sha256:19dca9c0b1801209424a757cd5970d6ffd7cfc9a7f4966c2a6795fbe29b495a8` | 2026-09-29 | Saga (ADR-0008); distroless, usuario 10001 |
| `alpine/socat` | `1.8.1.3` | `sha256:466c8a0383e16463fabdb7df01008292fb78d07da60224a46cb5d3142ce122ed` | `sha256:f99efbac7d08cb97dc98c5b336fac195c58da9b2804eeec2d4a841365411eeba` | 2026-10-31 | Puerta de Saga en midgard y relé `saga` en nidavellir (ADR-0008 1.1.0). Pineada también por digest en el Compose: es una excepción a las dos semanas |
| `grafana/loki` | `3.7.9` | `sha256:0db216b630ae1f348a1584c67f3cead8b4c1fc839169a39501db664744158e28` | `sha256:569e5cab050b7705eb82080335ff9a8bd329650b358bb0d42131e3ced8d9492e` | 2026-10-20 | Loki (ADR-0013); usuario 10001 |
| `nginx` | `1.30.9-alpine-slim` | `sha256:2192246648c6f5e77d39051cc572201eca0eb006a4bad0347eeab4768415b682` | `sha256:f8c02640176dd66d41b71105439a3cfd2de635700ffc8d82838f01b303325a64` | 2026-12-12 | Puerta de Vanaheim (HIG-273); usuario 101. Pineada también por digest en el Compose |
| `grafana/alloy` | `v1.21.3` | `sha256:8ab871206bd2d8f89277f53abffee5f452a293980788d52f85fa183a87a505a4` | `sha256:5ed61e8ab102bdf590ea3d67c5e29dfb5837f5b4660a1d2a0db4b8160553e9e7` | 2026-10-28 | Gná en nidavellir (ADR-0013); corre como `alloy` (473). Pineada también por digest en `gna.yml` |
| `wollomatic/socket-proxy` | `1.13.2` | `sha256:ff95d6ff6c27853005ef85eb8f4ab5923dc3d2f1e055f98fb6aeeaceec3fe848` | `sha256:94e6021c1248305cbb477a819d8a57b4820be1cb0b2473898ea4472d1ce9f130` | 2026-10-24 | Proxy de solo lectura del socket de Docker para Gná (ADR-0013); `nobody`. Pineada también por digest en `gna.yml` |
| `alpine` | `3.22` | `sha256:14358309a308569c32bdc37e2e0e9694be33a9d99e68afb0f5ff33cc1f695dce` | `sha256:7c8cb692ae09657cbc4a3f3cbd0e8d5a2690ba38386aaaf252dbb060bf5eb2e6` | 2026-06-22 | Base de Sleipnir `0.2.0` (pineada por digest; `apk upgrade` en el build) |

Sleipnir `0.2.1` mide con la CLI oficial de Ookla `1.2.0` (`ookla-speedtest-1.2.0-linux-x86_64.tgz`, sha256 `5690596c54ff9bed63fa3732f818a05dbc2db19ad36ed68f21ca5f64d5cfeeb7`), descargada de `install.speedtest.net` en el build y verificada por hash antes de extraerla. Es un binario estático de código cerrado: Trivy no lo inspecciona, así que la garantía es el origen oficial, la versión y el hash pineados; para subirla, cambiar `OOKLA_VERSION` y `OOKLA_SHA256` en el `Dockerfile` con el hash calculado sobre la descarga. `speedtest-cli==2.1.3` (PyPI) sigue instalada como modo alternativo.

Imágenes propias publicadas por `build-and-push.yml` en cada push a `main` (ADR-0005): `ghcr.io/higerotech/yggdrasil-sleipnir` y `ghcr.io/higerotech/yggdrasil-sync`, tag `sha-<7>` del commit (más `latest`, que el receptor nunca usa). Ambas sobre la misma base alpine pineada por digest; Trivy las escanea en CI al construirse en el PR.

## Historial de pines
| Fecha | Cambio | Motivo |
|---|---|---|
| 2026-12-26 | Añadido `nginx:1.30.9-alpine-slim` (puerta de Vanaheim), por digest | HIG-273. Cumple las dos semanas y es la primera 1.30 sin avisos abiertos en nginx.org: la 1.30.8 tiene CVE-2026-137663, un uso de memoria liberada al descartar el cuerpo de una petición, que es lo que hace la puerta con cada `POST` que rechaza |
| 2026-11-20 | Añadidos `grafana/loki:3.7.9`, `grafana/alloy:v1.21.3` y `wollomatic/socket-proxy:1.13.2` | ADR-0013. Las últimas con dos semanas: Loki 3.7.10 (2026-11-13) y Alloy 1.22.0 (2026-11-13) no las tenían |
| 2026-11-02 | Añadido `alpine/socat:1.8.1.3` (puerta y relé de Saga), por digest | ADR-0008 1.1.0: hive emite desde nidavellir. **Excepción a las dos semanas, decisión de Jeremi:** la 1.8.1.1, la última con dos semanas, trae socat con CVE-2026-56123 (CRÍTICA, desbordamiento de heap; arreglada en socat 1.8.1.2) y libcrypto3 con CVE-2026-14456 (HIGH). La 1.8.1.3 es la primera imagen con el arreglo |
| 2026-10-19 | Añadido `grafana/tempo:3.1.0` (Saga) | ADR-0008. La 3.0.4, del 2026-10-16, no tenía dos semanas |
| 2026-09-05 | Pines iniciales: prometheus `v3.5.0`, blackbox `v0.27.0`, alertmanager `v0.28.1`, grafana `12.1.1` | Gate 2, PR #7 |
| 2026-09-05 | Añadidos `eclipse-mosquitto:2.0.22` (Ratatosk) y `nodered/node-red:4.1.14-22` (Nornas) | ADR-0006 |
| 2026-09-07 | Sleipnir `0.2.0`: CLI de Ookla `1.2.0` pineada por sha256; modo por defecto `ookla` | Calibración de TA-07: `speedtest-cli` daba 76–188 Mbps de bajada por CPU y elección de servidor; la CLI de Ookla ligada a la interfaz (`-I wanN`) midió 939 Mbps, coherente con iperf3 en LAN |
| 2026-09-05 | prometheus → `v3.14.0`, alertmanager → `v0.34.0`, blackbox → `v0.28.0`, grafana → `12.4.10`; Sleipnir `0.1.1` con `apk upgrade` | Triaje de Trivy: los pines de 2025 arrastraban CVEs de Go y `x/*` ya corregidos río arriba (de 41 a 123 hallazgos por imagen a entre 2 y 6, salvo blackbox) |

## Escaneo de vulnerabilidades
Trivy 0.66.0, CRITICAL/HIGH, `--ignore-unfixed`, en cada PR que toque `deploy/` y cada lunes
(disparo programado). Resumen tras el re-pineo del 2026-09-05:

| Imagen | Hallazgos | CRITICAL | Nota |
|---|---|---|---|
| `prom/prometheus:v3.14.0` | 2 por binario | 1 | `x/crypto` 0.55.0 y `grpc` 1.83.1 sin release upstream aún |
| `prom/alertmanager:v0.34.0` | 2 (`alertmanager`), 4 (`amtool`) | 1 | Ídem; `x/mod` solo en la CLI |
| `prom/blackbox-exporter:v0.28.0` | 40 | 3 | Última release (2025-12); Go `stdlib`, `x/crypto`, `grpc`, `x/net`; mitigado por red |
| `grafana/grafana:12.4.10` | 6 | 0 | OpenSSL pendiente de paquete Alpine; tempo/thrift no usados |
| `grafana/tempo:3.1.0` | 4 (2026-10-19) | 0 | Go `stdlib` 1.27.1 y `x/net` 0.58.0: denegaciones de servicio en `net/http`, HTTP/2 y `crypto/tls`, corregidas en Go 1.27.2 y `x/net` 0.60.0. Mitigado por red: sin puertos publicados, solo la alcanzan servicios propios por `heimdall` y `yggdrasil_saga`, y no usa TLS. Revisar con la próxima release de Tempo |
| `grafana/loki:3.7.9` | 1 (2026-11-20) | 0 | Go `golang.org/x/net` 0.61.0, corregido en 0.62.0. Mitigado por red: sin puertos publicados; a la API solo llegan Odín y Mimir por `heimdall`, y nidavellir por la puerta. Revisar con la próxima release de Loki |
| `grafana/alloy:v1.21.3` | 3 (2026-11-20) | 0 | `apt` y `libapt-pkg` 2.8.3 de la base Ubuntu (Alloy no los usa en marcha) y `golang.org/x/net` 0.61.0. Gná no escucha en ningún puerto: solo sale hacia su proxy y hacia la puerta de Loki. Revisar con la próxima release de Alloy |
| `wollomatic/socket-proxy:1.13.2` | 0 (2026-11-20) | 0 | — |
| `yggdrasil/sleipnir:0.1.1` | 2 | 0 | OpenSSL pendiente de paquete Alpine |

El residual, su exposición real y la política de aceptación están en `docs/03-implementation/cadena-suministro.md`.

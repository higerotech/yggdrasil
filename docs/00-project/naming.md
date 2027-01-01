# Convención de nombres — Yggdrasil

* **Estado:** approved
* **Fecha:** 2026-09-01
* **Decisores:** Jeremi
* **Fase AI-DLC:** 00-project
* **Versión:** 0.7.0
* **Tema:** Mitología nórdica (sucesor espiritual de Centinela)

## Regla
Cada servicio recibe un nombre del universo nórdico cuya función mitológica refleje su función técnica. El nombre técnico real siempre va en el slot de tecnología del C4 y en los `container_name` de Compose, para que el diagrama sea legible por terceros.

## Topología de mundos
| Mundo | Rol en la plataforma |
|---|---|
| **Yggdrasil** | La plataforma completa (el árbol que conecta todos los mundos) |
| **Midgard** | Tier edge: el appliance en la pared (captura y datos crudos) |
| **Vanaheim** | El centro de control y captura del mundo físico: la Raspberry Pi 3B (`nodepi`, alias DNS `vanaheim.casa.lan`), junto a midgard y en el UPS. El mundo de los Vanir, dioses de la naturaleza, el clima y la cosecha, del que viene Freyja → agua, clima, puertas, consumo y radio; repo `higerotech/vanaheim` (2026-12-25) |
| **Nidavellir** | El taller: segundo servidor de la LAN (`hgtech002`, 192.168.10.2, alias DNS `nidavellir.casa.lan`). El reino de los enanos herreros que forjaron Mjölnir y Gungnir → compilación, contenedores y cómputo con GPU (2026-10-25) |
| **Asgard** | Tier nube (futuro): dashboards y notificaciones escalables |
| **Bifrost** | El puente edge ↔ nube (hoy WireGuard). Ojo: «Bifröst» nombra también el bus de eventos de `/srv/infra/bifrost` (abajo) |

## Servicios actuales (F-001 Heimdall)
| Nombre | Tecnología | Función mitológica → técnica |
|---|---|---|
| **Heimdall** | Servicio Monitor SLA (conjunto) | El guardián del Bifrost que ve a cien leguas → vigila los dos enlaces WAN |
| **Huginn** y **Muninn** | Módulos blackbox_exporter (wan1/wan2) | Los cuervos de Odín que salen cada día y vuelven con noticias → sondas ICMP y TCP+TLS por WAN |
| **Sleipnir** | Sonda de throughput (CLI de Ookla; `speedtest` e `iperf3` como alternativas) | El caballo de ocho patas, el más veloz → mide la velocidad real |
| **Mimir** | Prometheus (TSDB + reglas) | El pozo de la sabiduría y la memoria → guarda y evalúa las métricas |
| **Gjallarhorn** | Alertmanager | El cuerno de Heimdall que suena cuando algo amenaza → alertas |
| **Odín** | Grafana | Desde su trono ve todos los mundos → dashboards |
| **Nornas** | Node-RED | Tejen el destino a partir de los hilos → automatización sobre eventos |
| **Ratatosk** | Mosquitto (MQTT) | La ardilla mensajera que recorre Yggdrasil → bus de eventos |
| **Thor** | Métricas del host (recolector + httpd de busybox) | La fuerza de la máquina → salud del disco, espacio del NAS, qué WAN lleva el balanceador en la ruta (2026-10-16), estado de los servicios y último respaldo |
| **Hlidskjalf** | Tablero de pared (página servida por Nornas + app Android kiosco en una tablet) | Hliðskjálf, el trono desde el que Odín ve todos los mundos → el Observability Wallboard de YGGDRASIL: qué está mal en los nodos, sus servicios y sus datos, de un vistazo (ADR-0007, 2026-10-16; 2.0.0, 2026-12-06) |
| **Vör** | Terminal tipo Glances en Vanaheim (Rust y ratatui), repo `higerotech/vanaheim` | La diosa a la que nada se le puede ocultar → el estado de la casa en una pantalla de terminal, con acciones protegidas por PIN. Segunda interfaz, junto a Hlidskjalf; usa su mismo resumen (2026-12-25) |
| **Urd** | Monitor del tanque de agua (Arduino Mega y servicio en Rust, en Vanaheim) | Urðarbrunnr, el pozo bajo la raíz de Yggdrasil del que las Nornas sacan agua → nivel, consumo y llegadas de agua del tanque. Nació en `higerotech/urd` (2026-10-18) y se fusionó en `higerotech/vanaheim` (2026-12-25) |
| **Fáfnir** | Catálogo del almacenamiento (script de Python + SQLite, en midgard y nidavellir) | El dragón que guarda el tesoro y sabe cada pieza que hay en él → inventaría el NAS y los discos, cuenta las copias de cada colección y avisa de lo que solo vive en un disco que falla (ADR-0010, 2026-10-25) |
| **Baldr** | Protocolo tras el arranque (script + unidad de systemd, en midgard y nidavellir) | El dios que vuelve del reino de los muertos → tras un apagón espera al NAS, reintenta lo que no volvió, relanza los jobs perdidos y da el parte (ADR-0011, 2026-10-28) |
| **Saga** | Grafana Tempo (trazas) | La diosa de la historia, que cada día bebe con Odín en Sökkvabekkr → guarda la historia de cada mensaje y se consulta desde Odín (ADR-0008, 2026-10-19) |
| **Loki** | Grafana Loki (logs) | El dios que cambia de forma y anda por todos los mundos → recibe lo que escribe cada servicio de Hive y se consulta desde Odín (ADR-0013, 2026-11-20) |
| **Gná** | Grafana Alloy (agente de logs, en nidavellir) | La mensajera de Frigg, que cabalga por cielo y mar llevando recados entre los mundos → lleva a Loki, en midgard, los logs de nidavellir (ADR-0013, 2026-11-20) |

## Identidad visual (Hlidskjalf V2)

Desde la ADR-0007 2.0.0, la interfaz tiene tres niveles de identidad. **Es una capa de presentación**: no renombra
nada que lean las máquinas.

| Nivel | En la interfaz | En la documentación | Qué es |
|---|---|---|---|
| Proyecto | **YGGDRASIL**, con su [isotipo](identidad/README.md) | Yggdrasil | La plataforma entera |
| Interfaz | **HLIDSKJALF / OBSERVABILITY WALLBOARD** | Hlidskjalf | El tablero de pared |
| Nodos | **MIDGARD**, **NIDAVELLIR**, **VANAHEIM** | Midgard, Nidavellir, Vanaheim | Una tarjeta de host cada uno |
| Dominio de datos | **FAFNIR** | Fáfnir | Protección y redundancia de datos |
| Servicios | Nombre mitológico en caja normal y la tecnología debajo («Gjallarhorn · Alertmanager») | Igual | Los de las tablas de arriba |

- **Mayúsculas:** solo en la interfaz, y solo para el proyecto, la interfaz, los nodos y FAFNIR.
- **Sin diacríticos en la interfaz:** HLIDSKJALF y FAFNIR. Así no dependen de los glifos de la fuente ni de la
  codificación. En la documentación siguen Hliðskjálf y Fáfnir donde ya estaban.

**Qué cambia con la identidad:**
| Dónde | Antes (V1) | Después (V2) | Issue |
|---|---|---|---|
| Cabecera del tablero | «MIDGARD» | Isotipo, YGGDRASIL y HLIDSKJALF / OBSERVABILITY WALLBOARD | HIG-229 |
| Título del navegador | `Hlidskjalf · midgard` | `YGGDRASIL \| HLIDSKJALF` | HIG-231 |
| Metadatos de la página | — | `application-name`, `theme-color` `#141C26` y favicon con el isotipo | HIG-231 |
| Etiqueta de la app Android | «Hlidskjalf» | «HLIDSKJALF» | HIG-231 |
| Icono de la app Android | Un ojo | El isotipo (adaptativo en Android 8+) | HIG-227 y HIG-231 |
| Documentación | «el estado de midgard» | «el Observability Wallboard de YGGDRASIL» | HIG-225 |

**Qué no cambia nunca por la identidad visual:**
| Identificador | Ejemplos | Por qué |
|---|---|---|
| Métricas y labels de Prometheus | `yggdrasil_*`, `job="thor"`, `host="nidavellir"`; las series de midgard siguen **sin** `host` | Un cambio corta 30 d de historia y rompe reglas, paneles y silencios |
| Nombres de reglas y alertas | `WanDegradada`, `CorrienteCaida`, `FafnirColeccionSinCopias` | Los silencios, las inhibiciones y las pruebas de `promtool` los usan |
| Contenedores y servicios del Compose | `yggdrasil-node-red`, `yggdrasil-prometheus`… | Los usan el despliegue, Thor (`THOR_CONTENEDORES`) y los runbooks |
| Endpoints | `/hlidskjalf/`, `/hlidskjalf/resumen`, `/hlidskjalf/historia` (ADR-0015) | La URL de la tablet lleva el token en el fragmento |
| Paquete y actividad de la app | `com.higerotech.hlidskjalf`, `.Tablero` | Un paquete nuevo es otra app: perdería sus datos privados (la URL con el token) y la firma |
| Variables de entorno | `HLIDSKJALF_TOKEN`, `HLIDSKJALF_MIMIR_URL`, `THOR_*`, `CORRIENTE_*` | Están en `.env` y en `/etc/default` de cada host |
| Tópicos MQTT | `midgard/wan/<id>/estado`… | Midgard es el mundo que los genera, no el nombre del tablero |
| Hostnames | `hgtech001`, `hgtech002` | El nombre nórdico es un alias (revisión 2026-10-25) |

## Otros servicios de midgard (fuera de Yggdrasil)
Proyectos hermanos que corren en el mismo appliance; Yggdrasil vigila su arranque y su respaldo
(Thor, `THOR_UNIDADES` y `THOR_RESPALDOS`), pero no los despliega.

| Nombre | Qué es | Dónde |
|---|---|---|
| **Bifröst** | Bus de eventos de la infraestructura de midgard | `/srv/infra/bifrost`, `bifrost-arranque.service` y `bifrost-respaldo.timer` |
| **Hermod** | Broker de mensajería (el mensajero de los dioses) | `/srv/infra/hermod`, `hermod-arranque.service` y `hermod-respaldo.timer` |
| **Andvari** | Gestor de secretos del appliance, OpenBao (el enano que guarda el tesoro) | repo `higerotech/andvari`, `/srv/infra/andvari` |
| **Bragi** | Servidor de medios Jellyfin | repo `higerotech/bragi`; Yggdrasil integra su salud (8 alertas) |

## Espacio de tópicos MQTT
Prefijo por mundo: `midgard/...` para lo generado en el edge (p. ej. `midgard/wan/wan1/estado`), reservado `asgard/...` para el tier nube.

## Nombres reservados (futuros servicios)
| Nombre | Candidato para |
|---|---|
| **Fenrir** | Frigate NVR (el lobo vigilante); proyecto independiente `higerotech/fenrir`. Se integró en la 0.5.1 y salió de midgard en la 0.5.3 (ADR-0004); vuelve en nidavellir (ADR-0016), aún sin desplegar |
| **Freyja** | Sensores IoT / Home Assistant si llegara |
| **Valhalla** | Archivo frío / respaldos de largo plazo (los respaldos diarios actuales van al NAS y se nombran por proyecto) |

Nota feliz: el ecosistema Grafana ya usa nombres nórdicos (Loki, Mimir), así que futuras adopciones encajan en el tema sin fricción.

## Revisiones

> **Revisión 2026-10-19.**
> - Se registran los servicios hermanos que Thor vigila: Bifröst, Hermod, Andvari y Bragi. Bragi
>   pasa de reservado a integrado (0.5.6).
> - **Pendiente de decidir (HITL):** «Bifröst» nombra a la vez el mundo puente edge ↔ nube y el bus
>   de eventos de `/srv/infra/bifrost`. Hay que elegir si se renombra uno de los dos.

> **Revisión 2026-10-25.**
> - Nuevo mundo **Nidavellir** para `hgtech002`, el segundo servidor de la LAN (decisión de Jeremi). El
>   hostname no cambia, como `hgtech001` en Midgard: el nombre nórdico es el alias del mundo en la
>   documentación y en el DNS de la casa (`cname` en dnsmasq de midgard, `nidavellir.casa.lan`).

> **Revisión 2026-10-25 (0.4.0).** Nuevo servicio **Fáfnir**, el catálogo del almacenamiento (decisión de Jeremi;
> alternativas descartadas: Brokkr y Mímisbrunnr, este último por parecerse a Mimir).

> **Revisión 2026-11-20 (0.5.0).** Loki pasa de reservado a integrado, y entra **Gná**, su agente en nidavellir
> (ADR-0013; decisión de Jeremi; alternativas descartadas: Hjúki y Bil, los niños que acarrean el agua de la luna).

> **Revisión 2026-12-06 (0.6.0).** Nueva sección «Identidad visual (Hlidskjalf V2)»: YGGDRASIL, HLIDSKJALF y los
> nodos en la interfaz, con la tabla de lo que cambia y de lo que no cambia nunca por la identidad visual
> (ADR-0007 2.0.0, HIG-225).

> **Revisión 2026-12-25 (0.7.0).** Nuevo mundo **Vanaheim** para la Raspberry Pi 3B (`nodepi`), y entran **Vör**, su
> terminal, y **Urd**, que se registra al fusionarse en el repo de Vanaheim (decisiones de Jeremi; alternativas
> descartadas: Alfheim y Jotunheim para el nodo, y Valaskjálf y Veðrfölnir para la terminal). Freyja sigue reservada.
> En Mimir el nodo lleva `host: vanaheim`: la etiqueta es el nombre del mundo, no el hostname.

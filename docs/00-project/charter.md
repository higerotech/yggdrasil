# Project Charter — Yggdrasil

* **Estado:** approved
* **Fecha:** 2026-09-01
* **Decisores:** Jeremi (owner)
* **Fase AI-DLC:** 00-project
* **Versión:** 0.1.4
* **Sponsor:** Jeremi
* **Owner del proyecto:** Jeremi
* **Nombre confirmado:** Yggdrasil (slug `yggdrasil`)
* **Licencia:** GNU AGPL v3.0 (`AGPL-3.0`), decidida el 2026-09-05

## Visión
Plataforma demo de IoT y domótica sobre el appliance doméstico (Ubuntu Server 24.04, Mini-ITX en pared) que monitorea los servicios de la casa; el primer servicio es el control de niveles de servicio (SLA) de los dos proveedores de internet.

## Alcance
- Incluye:
  - Servicio de monitoreo SLA por WAN (latencia, pérdida, jitter, throughput, disponibilidad) para ISP1 e ISP2, con dashboards y alertas.
  - Bus de eventos MQTT (Ratatosk) como columna vertebral de la plataforma, desplegado por Yggdrasil como servicio de plataforma (ADR-0006).
  - Nornas (Node-RED) para notificaciones y automatizaciones derivadas, también servicio de plataforma.
  - Base extensible para futuros servicios: sensores IoT y otros proyectos de midgard. Ya construidas sobre esa base: métricas del host (Thor), tablero de pared (Hlidskjalf, ADR-0007) y la observabilidad de Bragi. Fenrir (Frigate NVR, `higerotech/fenrir`, ADR-0004) se integró y salió del appliance en la 0.5.3.
- **No incluye (no-scope):**
  - Failover/enrutado dual-WAN (ya cubierto por el proyecto de routing nftables; aquí solo se observa).
  - Exposición de dashboards a internet público (solo LAN y WireGuard).
  - Cámaras Blink (sin RTSP/ONVIF local).

## Mapa mental del alcance
```mermaid
mindmap
  root((Yggdrasil))
    Servicios
      Monitor SLA ISP
      Domotica MQTT
      Integracion Fenrir futura
      Metricas del host
    Actores
      Administrador
      Dispositivos IoT
      ISP1 e ISP2
    Riesgos
      Recursos limitados 8GB
      Acceso remoto
      Privacidad de presencia
```

## Stakeholders
| Rol | Nombre | Responsabilidad |
|---|---|---|
| Sponsor / Owner / Operador | Jeremi | Decisiones, operación del appliance |
| Usuarios del hogar | Familia | Consumen internet y domótica |

## Restricciones y supuestos
- Hardware fijo: i3-3240, 8 GB DDR3, disco 456 GB; presupuesto de RAM para monitoreo ≤ 1.5 GB; Frigate se despliega y presupuesta desde el proyecto `nvr-frigate` (ADR-0004).
- WANs en una NIC PCIe Intel I340-T2 de dos puertos desde el 2026-12-28 (antes, adaptadores UE300 por USB); el throughput medible está acotado por el puerto de 1 Gb/s.
- Todo corre en Docker Compose sobre el appliance; sin dependencia de nube.

## Métricas de éxito del proyecto
- Detección de caída de un ISP en < 2 min con notificación al móvil (SLO de alertado aceptado en Gate 3: ≈ 2,5 min de punta a punta).
- Evidencia histórica exportable para reclamos al proveedor (≥ 30 días de retención).
- Media de disponibilidad mensual de internet del hogar (≥ 1 WAN operativa) y por ISP, calculada automáticamente.
- Cada ISP sostiene p95 < 500 ms y throughput ≥ la garantía contratada por dirección (Servitel en wan1 900↓/900↑, NetUno en wan2 360↓/360↑ — ver revisiones al pie); p95 < 200 ms como referencia para llamadas críticas.
- Consumo del stack de monitoreo dentro del presupuesto de RAM.

## Riesgos de alto nivel
- Contención de recursos en el appliance compartido con otros proyectos de midgard (Bragi, Bifröst, Hermod, Andvari). Con Frigate se materializó y Fenrir salió del appliance en la 0.5.3 (ADR-0004).
- Conflicto Docker ↔ nftables con las reglas de routing existentes.
- Fatiga de alertas por umbrales mal calibrados.

## Revisiones

> **Revisión 2026-09-16 — nominal contratado por dirección.** El SLO de throughput acordado en
> Gate 0 es *el 80 % del nominal*; el “800 Mbps” era ese 80 % bajo la premisa de que ambos ISP
> vendían 1 Gbps simétrico. El ISP2 es asimétrico 1:0.5 y garantiza el 80 % sobre esa condición,
> así que la subida de wan2 contrata 500 Mbps y su umbral es **400**, no 800. La regla de negocio
> no cambia; se corrige la premisa. Umbrales vigentes: **wan1 800↓/800↑, wan2 800↓/400↑**,
> codificados en la recording rule `wan:slo_throughput_mbps` en vez de escritos a mano en la
> alerta. La alerta pasa además a vigilar la subida, que hasta esa fecha no miraba nadie.
> Confirmado por el owner (Jeremi) el 2026-09-16.

> **Revisión 2026-10-19 — coherencia con la v0.5.13.**
> - El alcance recoge lo construido sobre la «base extensible»: Thor, Hlidskjalf y la
>   observabilidad de Bragi.
> - Fenrir se integró y salió de midgard (0.5.3).
> - La métrica de caída cita el SLO de alertado aceptado en Gate 3.
> - El jitter sigue en el alcance: se implementa tras la 0.5.13 (decisión de Jeremi, 2026-10-19).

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

# Gate 1 — Design (checklist)

* **Estado:** approved
* **Fecha:** 2026-09-01 (cerrado el 2026-09-05)
* **Fase AI-DLC:** 02-design
* **Versión:** 0.2.0

- [x] C4 Container + flujos (sequence) + entidad núcleo (state) + ER/class
- [x] Threat model STRIDE + DREAD con controles trazables
- [x] ADR-0001 stack de métricas (accepted por el owner el 2026-09-05)
- [x] ADR-0002 placement appliance local (accepted, proporcionalidad)
- [x] ADR-0003 red de contenedores host-mode selectivo (accepted por el owner el 2026-09-05)
- [x] Contratos: métricas Prometheus + tópicos MQTT
- [x] ADR-0004 frontera con Fenrir (Frigate): proyecto independiente `nvr-frigate` con métricas y monitoreo propios; el presupuesto de RAM de Yggdrasil se mantiene en ≤ 1.5 GB (RNF01) — 2026-09-05
- [x] **Aprobación del owner** (2026-09-05): `architecture.md` y `threat-model.md` en `approved`; `0.2.0` cortada vía `release/0.2.0`

**Gate 1 cerrado el 2026-09-05.** Versión `0.2.0` en CHANGELOG; tag `v0.2.0` en `main`. Siguiente: Gate 2 (Implementation) → `0.3.0`.

## Hlidskjalf V2 (F-002)

Gate 1 de la V2 del tablero (hito «2 · Diseño» en Linear). Abierto el 2026-12-06.

- [x] Sistema visual: escala por `zoom`, tokens validados para daltonismo y WCAG AA, retícula ([sistema visual](../../docs/02-design/hlidskjalf-v2-sistema-visual.md), HIG-226)
- [x] Identidad: isotipo, cortes, favicon e iconos de la app, aprobados por el owner el 2026-12-06 ([identidad](../../docs/00-project/identidad/README.md), HIG-227)
- [x] ADR-0007 2.0.0, Observability Wallboard de YGGDRASIL: accepted por el owner el 2026-12-06 (HIG-225)
- [x] Nombres: qué cambia con la identidad y qué no cambia nunca (`naming.md` 0.6.0)
- [x] Contratos JSON del resumen v2 y de la historia v1, con esquemas, fixtures y pruebas ([contratos](../../docs/02-design/hlidskjalf-v2-contratos.md), HIG-228)
- [x] Threat model 0.3.1: T6 ampliada, T13 y T14 nuevas, fila STRIDE del tablero; DREAD aceptado por el owner el 2026-12-06
- [x] Tipografía: Inter variable embebida, medida (53,2 KB en base64) y probada en el WebView 140 (HIG-222)
- [x] ADR-0015, historia con consultas fijas y caché por niveles: accepted por el owner el 2026-12-06 (HIG-224)
- [x] **Aprobación del owner** (2026-12-06): sistema visual y contratos en `approved`

**Gate 1 de Hlidskjalf V2 cerrado el 2026-12-06.** Sin versión propia: la V2 sale en la release que la despliegue
(HIG-248). Siguiente: hito «3 · Identidad y encabezado global» (HIG-229, HIG-230, HIG-231 y HIG-232).

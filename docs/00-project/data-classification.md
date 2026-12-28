# Clasificación de Datos

* **Estado:** approved
* **Fecha:** 2026-09-01
* **Decisores:** Jeremi
* **Fase AI-DLC:** 00-project
* **Versión:** 0.2.0
* **Owner de datos (DPO):** Jeremi
* **Regulación aplicable:** Ninguna formal (uso doméstico); criterio de privacidad del hogar

| Dato | Clasificación | Regulación | Cifrado en reposo | Cifrado en tránsito | Retención |
|---|---|---|---|---|---|
| Métricas de red (latencia, pérdida, Mbps por WAN) | Interno | — | No (disco local) | TLS solo en acceso remoto (WireGuard) | 30 días |
| IPs públicas asignadas por cada ISP | Confidencial | — | No | WireGuard | 30 días |
| Credenciales (Grafana, MQTT por cliente, editor de Node-RED, token del webhook) | Restringido | — | Sí (`.env` 600; passwd de Mosquitto generado en el volumen; credenciales de flujos cifradas) | LAN/WireGuard | Hasta rotación |
| Token de lectura del tablero de pared (`HLIDSKJALF_TOKEN`) | Restringido | — | Sí (`.env` 600; en la tablet, datos privados de la app) | LAN/WireGuard | Hasta rotación |
| Resumen del tablero de pared (estado de WAN, alertas, host y servicios) | Interno | — | No (no se guarda; la tablet solo lo pinta) | LAN | No se retiene |
| Patrones de uso/presencia derivables de tráfico | Confidencial | — | No | LAN/WireGuard | Implícita en métricas |
| Tema de ntfy (los avisos al móvil) | Restringido: el tema **es** la credencial | — | Sí (`/etc/yggdrasil-aviso.env` y `.env`, 600) | HTTPS | Hasta rotación |
| Archivo de respaldo en el NAS (volúmenes, `.env` y configuración renderizada) | Restringido | — | **Sí, con `age`** desde que se instale HIG-366; la clave privada no está en los hosts ni en el NAS. El export admite a toda la LAN (la interfaz del NAS solo permite un host o todos), así que el modo 700/600 no basta | NFS en la LAN | 14 días |
| Inventarios y catálogo de Fáfnir (nombres de ficheros personales, tamaños, fechas, huellas) | Interno | — | No (`/var/lib/fafnir` 0750; inventarios en `descargas/fafnir` del NAS) | NFS en la LAN | Se sobrescriben a diario |
| Salida de `smartctl` (número de serie de los discos) | Confidencial | — | No (`/var/cache/yggdrasil-thor`, 0700, fuera de lo servido) | No sale del host | Se sobrescribe en cada pasada |
| Métricas del host (Thor: discos, espacio, servicios, respaldos) | Interno | — | No | Red interna de Compose | 30 días |
| Credenciales de PIA (`PIA_USER`, `PIA_PASS`) | Restringido | — | Sí (`/etc/yggdrasil-pia.env`, root 600; las escribe Jeremi) | HTTPS hacia la API de PIA | Hasta rotación |
| Token de PIA y clave privada del túnel `pia0` | Restringido | — | No se escriben: solo en memoria de `pia-tunel.sh` | HTTPS (token) / no sale del host (clave) | Token 24 h; clave hasta el siguiente arranque del túnel |
| Logs de Hive y de su plataforma en Loki (ADR-0013): los de Hive solo llevan identificadores, rutas y recuentos (RS19 de Hive); los de Zitadel pueden llevar un correo o una IP; el audit de Andvari, valores con HMAC | Confidencial | RGPD por los datos de Zitadel | No (`/srv/rapido/loki`, dueño 10001, 0750) | En claro por la LAN, de Gná a la puerta de Loki, como las trazas de Saga | 90 días (decisión de Jeremi del 2026-11-20); sin borrado por API |
| Metadatos del tráfico del PC que sale por PIA (destinos, volumen, horario) | Confidencial | — | Fuera de nuestro control (PIA) | WireGuard hasta PIA | La que aplique PIA. Riesgo aceptado por Jeremi (T12, ADR-0009) |

Niveles: Público < Interno < Confidencial < Restringido.

Nota: las métricas agregadas de WAN pueden revelar patrones de presencia en casa; no exponerlas fuera de LAN/WireGuard.

> **Revisión 2026-10-21 — túnel PIA (ADR-0009).** Se añaden las credenciales y el token de PIA, la clave
> privada del túnel y los metadatos del tráfico del PC que pasan a ser visibles para PIA (T12, aceptado).

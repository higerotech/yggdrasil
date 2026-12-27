# PRD — Integración de Fenrir desde nidavellir

* **Estado:** approved (lo aprueba Jeremi al fusionar el PR de HIG-338)
* **Fecha:** 2026-12-27
* **Decisores:** Jeremi
* **Fase AI-DLC:** 01-requirements
* **Versión:** 0.1.0
* **Gate:** 0 (F-003)
* **Feature/Épica ID:** F-003 (Linear: proyecto FENRIR, HIG-338)
* **Nivel ASVS objetivo:** L1

## Problema y contexto

Fenrir, el NVR de la casa (`higerotech/fenrir`), se integró en la 0.5.1 y salió de midgard en la 0.5.3 porque su CPU no
cabía en el router. Vuelve en **nidavellir** (ADR-0009 de Fenrir). [ADR-0004](../00-project/adr/ADR-0004-frontera-fenrir.md)
pide tratar la vuelta como una feature nueva, con su PRD y su ADR.

La integración de septiembre no sirve tal cual: Mimir leía a Fenrir por la red de Compose, que ahora no comparten. Y la
cuenta MQTT que tenía dejaba parar la grabación a quien conociera su contraseña.

## Objetivos / No-objetivos

- Objetivos:
  - Saber en minutos que el NVR o una cámara han dejado de funcionar.
  - Que Nornas reciba los eventos de detección para las automatizaciones.
  - Que nadie pueda dar órdenes al NVR desde el bus.
- No-objetivos:
  - Desplegar Frigate desde Yggdrasil: la frontera de ADR-0004 se mantiene.
  - Llevar vídeo o imágenes por Ratatosk o a Odín.
  - Enseñar Fenrir en Hlidskjalf: se decide cuando el NVR lleve un mes estable.

## Contexto del sistema (C4 Context)

```mermaid
C4Context
    title Diagrama de contexto — Integración de Fenrir
    Person(jeremi, "Administrador del hogar", "Recibe avisos y consulta el dashboard")
    Enterprise_Boundary(casa, "Red doméstica") {
        System_Ext(fenrir, "Fenrir", "NVR en nidavellir, proyecto independiente")
        System(ygg, "Yggdrasil", "Ratatosk, Nornas, Mimir, Gjallarhorn y Odín en midgard; Thor en nidavellir")
    }
    Rel(fenrir, ygg, "Publica eventos y deja sus métricas en", "MQTT sobre TLS, fichero servido por Thor")
    Rel(ygg, jeremi, "Avisa a", "push")
    UpdateElementStyle(ygg, $bgColor="#1168bd", $fontColor="#ffffff", $borderColor="#0b4884")
    UpdateLayoutConfig($c4ShapeInRow="2", $c4BoundaryInRow="1")
```
*Eje estructura · fase 01 · evidencia Gate 0.*

## Escenarios

### Positivos
1. Una persona pasa ante una cámara: Nornas recibe el evento en menos de 3 s.
2. Frigate se para: llega un aviso al móvil en menos de 5 min.
3. Una cámara se desconecta: llega un aviso que dice cuál en menos de 10 min.

### Negativos y abuso (requeridos por Gate 0)
- **Alguien obtiene la contraseña MQTT de Frigate** y manda parar la grabación: la orden no llega a Frigate.
- **Un dispositivo IoT con su propia credencial** quiere saber si hay gente en casa: no puede leer `frigate/#`.
- **Un equipo de la LAN** pide las métricas del NVR: Thor solo responde a midgard.
- **Alguien escucha la LAN** para saber cuándo hay gente: los eventos van cifrados. El vídeo de las cámaras no, y es
  asunto de Fenrir.
- **Caduca el certificado** y dejan de llegar eventos: hay una alerta 30 días antes.
- **Fallo silencioso:** Frigate muere, el servidor de ficheros sigue respondiendo y todo parece sano: la alerta mira a
  Frigate y la edad del fichero, no el estado del servidor.

## Requisitos

| ID | Requisito | Se cumple cuando |
|---|---|---|
| RF01 | Fenrir publica en Ratatosk con un usuario propio | `frigate/events` y `frigate/available` llegan a Nornas |
| RF02 | Mimir recoge las métricas de Fenrir sin que publique su API | El job `fenrir` tiene datos y el puerto 5000 no responde en la LAN |
| RF03 | Avisar de NVR caído, cámara caída, disco, detector, CPU y memoria | Cada alerta tiene prueba de `promtool` y una de ellas llega al móvil |
| RF04 | Dashboard de Fenrir en Odín | Muestra datos reales |
| RS01 | El usuario `frigate` solo escribe en `frigate/#` | No recibe mensajes ni publica fuera de ahí |
| RS02 | Solo Nornas lee `frigate/#` | `iot` no recibe nada de esos tópicos |
| RS03 | El tráfico MQTT de Fenrir va cifrado | `frigate` solo entra por el 8883 con TLS y rechaza un certificado de otra autoridad |
| RNF01 | Sin contenedores nuevos en midgard | La suma de `mem_limit` no cambia |

## Datos

Los eventos dicen cuándo hay personas en casa: son metadatos de presencia, de clase Confidencial. No se guardan en Ratatosk
(sin retener, salvo `frigate/available`) ni llegan a Loki. Las métricas no identifican a nadie, pero el recuento de
detecciones por cámara también revela presencia, así que no se exporta.

## Tareas

| Tarea | Alcance |
|---|---|
| HIG-344 | Usuario `frigate`, ACL y secreto en Ratatosk (RF01, RS01, RS02) |
| HIG-365 | TLS en Ratatosk, autoridad propia y alerta de caducidad (RS03) |
| HIG-355 | Recolector, job, alertas y dashboard (RF02, RF03, RF04, RNF01) |

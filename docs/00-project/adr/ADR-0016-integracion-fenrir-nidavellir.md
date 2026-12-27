# ADR-0016: Fenrir desde nidavellir: cuenta MQTT de solo escritura y métricas por Thor

* **Estado:** accepted (la acepta Jeremi al fusionar el PR de HIG-338)
* **Fecha:** 2026-12-27
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 1.0.0
* **ID:** ADR-0016
* **Supersede / Superseded-by:** — (es la feature de integración que pedía ADR-0004; la frontera de ADR-0004 se mantiene)
* **Controles OWASP afectados:** A01 (ACL por cuenta), A05 (sin puertos nuevos), A09 (métricas y alertas del NVR)

## Contexto

El [PRD F-003](../../01-requirements/fenrir-integracion.md) pide que Fenrir publique eventos y métricas desde nidavellir.
Ratatosk y Mimir están en midgard. Hay dos precedentes: Ratatosk ya atiende a la LAN en el 1883 con usuario y contraseña,
y Bragi ya entrega sus métricas en un fichero que sirve Thor en nidavellir, solo a midgard.

Frigate se suscribe a `frigate/#` y obedece los tópicos que terminan en `/set`, además de `frigate/restart`. Con la ACL de
septiembre (`readwrite frigate/#`), su propia credencial bastaba para parar la grabación.

Prueba del 2026-12-27 con `eclipse-mosquitto:2.0.22` y la configuración de este repo, publicando `OFF` en
`frigate/cam_01/recordings/set` con la credencial de Frigate:

| ACL del usuario `frigate` | Órdenes que recibe Frigate | ¿Publica sus eventos? |
|---|---|---|
| `topic readwrite frigate/#` (septiembre) | 1 | Sí |
| `topic write frigate/#` (nueva) | **0** | Sí |

En la misma prueba, `nornas` e `iot` no pudieron publicar en `frigate/#`, `iot` no recibió nada, y `offline` llegó a Nornas
al cortar la sesión de Frigate.

## Decisión

**1. Ratatosk.** Vuelve el usuario `frigate`, con una ACL más estrecha que la de septiembre:

```
user nornas
topic readwrite midgard/#
topic read frigate/#

user frigate
topic write frigate/#

user iot
topic read midgard/#
```

La contraseña nace en midgard, va en `.env` como `MQTT_FRIGATE_PASSWORD` y no reutiliza la anterior. El 1883 sigue como
está: en la IP LAN, con autenticación y sin TLS.

**2. Mimir.** Un job `fenrir` lee `/fenrir.prom` cada 30 s del Thor de nidavellir, como `bragi`. El fichero lo escribe un
recolector de Fenrir, con una lista cerrada de series.

**3. Alertas.** `up{job="fenrir"}` solo dice que Thor responde. La caída del NVR se detecta con `fenrir_up == 0`, y un
recolector parado, con la edad de `fenrir_recolector_timestamp_seconds`. La especificación vive en Fenrir y se copia
aquí, como la de Bragi.

**4. Contrato.** Los tópicos y las series que Yggdrasil puede usar son los de ADR-0010 de Fenrir. Nornas solo consume
`frigate/available` y `frigate/events`.

## Alternativas consideradas

| Opción | Pros | Contras | Riesgo de seguridad |
|---|---|---|---|
| **ACL de solo escritura y fichero de Thor (elegida)** | Sin puertos ni contenedores nuevos; patrón probado con Bragi | El recolector se instala a mano en nidavellir; MQTT en claro | Bajo |
| Recuperar la ACL de septiembre | Cero diseño | La credencial de Frigate permite parar la grabación, y `iot` ve la presencia en casa | Alto |
| TLS en Ratatosk | Oculta credencial y metadatos | CA y renovación para un cliente; el vídeo de las cámaras va en claro por la misma LAN | Menor, con poca ganancia |
| Que Mimir lea la API de Frigate por la LAN | Sin recolector | Hay que publicar un puerto sin contraseña | Alto |

## Consecuencias

- **Positivas:** no hay superficie nueva en midgard, y la integración es más segura que la de septiembre.
- **Negativas:** Nornas no puede dar órdenes a Frigate. Si cae midgard se pierden los eventos de ese rato, aunque Fenrir
  sigue grabando.
- **Impacto en el threat model:** nueva T16.
- **Despliegue:** Ratatosk se recrea una vez. Los usuarios `nornas` e `iot` no cambian, y se comprueba que se reconectan.
- **Condición de revisión:** que haga falta dar órdenes a Frigate, o que otro servicio de fuera de midgard necesite
  Ratatosk; con dos o más, compensa revisar TLS.

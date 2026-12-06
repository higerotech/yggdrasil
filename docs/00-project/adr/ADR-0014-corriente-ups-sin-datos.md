# ADR-0014: Detectar los apagones con un UPS sin puerto de datos

* **Estado:** accepted
* **Fecha:** 2026-12-06
* **Decisores:** Jeremi
* **Fase AI-DLC:** 05-deployment
* **Versión:** 1.2.1
* **ID:** ADR-0014
* **Supersede / Superseded-by:** — (completa la ADR-0011, que asumía «midgard no tiene UPS»)
* **Controles OWASP afectados:** A05 (sin puertos ni contenedores nuevos; las IP de los equipos van en la configuración del host, no en el repositorio público), A09 (cada apagón queda en Mimir y avisa por ntfy)

## Contexto
El 2026-12-05 Jeremi conectó a un UPS **APC Easy UPS BVX de 1200 VA (650 W)** a midgard, nidavellir, el switch,
los dos módems, el punto de acceso Archer C80 y dos cámaras. El NAS va en otro UPS, con el PC. Hasta entonces,
cada apagón era un corte en seco (ADR-0011: varios desde septiembre, el más largo de 29 h).

La serie BVX **no tiene puerto de datos**: su USB solo carga teléfonos. Ni NUT, ni apcupsd ni el software de APC
pueden saber si va con batería ni cuánta le queda. Sin hacer nada, el UPS solo aplaza el corte: si el apagón dura
más que la batería, los dos hosts caen en seco igual que antes. La autonomía, estimada por la carga (unos
130 a 200 W), es del orden de 10 a 20 min; no está medida.

Como los módems, el switch y el punto de acceso van en el UPS, durante un apagón sigue habiendo internet mientras
la central del proveedor tenga luz, así que un aviso por ntfy llega.

## Decisión
**Detectar el apagón de forma indirecta y alargar la batería apagando primero lo que puede esperar.** En tres fases;
cada una solo se activa cuando la anterior lleva un tiempo sin falsos avisos.

1. **Detectar y avisar (v1.0.0).** Thor (`yggdrasil-thor.sh`, cada minuto, solo en midgard) hace ping a
   - los **canarios** (`THOR_CORRIENTE_CANARIOS`): equipos enchufados a la **pared**, fuera de cualquier UPS.
     Al principio, dos enchufes inteligentes sin carga en enchufes distintos;
   - el **testigo** (`THOR_CORRIENTE_TESTIGO`): el punto de acceso, que va en el UPS y por el que pasan los canarios.
     Desde la 1.2.0, el testigo de cada host es el otro host (ver [Revisión 1.2.0](#revisión-2026-12-06-120-el-archer-pasa-a-canario-y-los-hosts-son-testigos-cruzados)).

   **Ningún canario responde y el testigo sí: se fue la luz** (`CorrienteCaida`, crítica, tras dos pasadas). Si el
   testigo tampoco responde no se concluye nada, porque un punto de acceso caído también deja mudos a los canarios.
   Dos avisos mantienen sano el detector: `CorrienteCanarioMudo` (un canario calla mientras otro responde, 30 min)
   y `CorrienteTestigoCaido` (15 min).
2. **Apagar nidavellir en orden** tras unos minutos de apagón confirmado (v1.1.0). Es el que más consume, y lo que
   corre en él (Hive, morocota, Bragi) puede esperar. Sin él, midgard y la red duran bastante más. Al volver la luz,
   midgard lo enciende por Wake-on-LAN.
   - **Cada host decide por su cuenta** con `yggdrasil-corriente.sh`, cada 30 s, con los mismos canarios y el mismo
     testigo que Thor. Así no hay claves SSH entre hosts, y el apagado no depende de Mimir ni de los contenedores.
   - **nidavellir** (`CORRIENTE_APAGAR_TRAS_S=300`) se apaga con `systemctl poweroff` tras 5 min de apagón seguido.
     Hay dos salvaguardas: no se apaga si arrancó hace menos de 10 min (`CORRIENTE_ARRANQUE_MIN_S`), y tampoco
     mientras el testigo no responda.
   - **midgard** (`CORRIENTE_DESPERTAR_*`) envía el paquete mágico cuando la luz lleva 2 min estable y nidavellir no
     responde. Lo intenta 3 veces y luego registra que hay que encenderlo a mano. Solo lo hace tras un apagón: un
     nidavellir apagado a mano no se despierta. El estado vive en disco, así que si midgard muere con el UPS vacío,
     al arrancar sigue sabiendo que hubo un apagón.
   - **Arranca en `CORRIENTE_MODO=observar`**: solo registra en el journal lo que haría. Pasar a `actuar` es decisión
     de Jeremi, cuando la fase 1 lleve un tiempo sin falsos avisos.
   - **Wake-on-LAN en nidavellir:** `enp3s0` lo admite (`Supports Wake-on: g`), pero netplan lo deja apagado
     (`Wake-on: d`). `yggdrasil-wol@enp3s0.service` lo activa en cada arranque con `ethtool -s enp3s0 wol g`, sin
     tocar netplan. En la BIOS hay que activar el arranque por la tarjeta de red (Wake on LAN o «Power On by PCI-E»)
     y desactivar ErP, que corta la alimentación de la tarjeta en S5.
3. **midgard no se apaga solo.** Sigue enrutando hasta que el UPS se vacía. Si se apagara en orden y la luz
   volviera antes de agotar la batería, el UPS nunca cortaría su salida, la BIOS no vería «vuelve la corriente» y
   midgard se quedaría apagado hasta que alguien pulsara el botón. NUT lo resuelve ordenando al UPS que corte su
   salida; un UPS sin datos no lo admite. Requisito: «Restore on AC Power Loss = Power On» en la BIOS de los dos
   hosts (la de midgard volvió a valores de fábrica al cambiar la pila del CMOS el 2026-12-05).

## Revisión 2026-12-06 (1.2.0): el Archer pasa a canario y los hosts son testigos cruzados
Los enchufes inteligentes aún no están, y Jeremi enchufó el Archer C80 a la **pared**. Ya no puede ser testigo,
porque se apaga con la luz, así que pasa a ser el **único canario** hasta que lleguen los enchufes. Va por cable al
switch, así que no depende del wifi. Su IP queda reservada en dnsmasq.

Cada host usa al otro como testigo:

| Dónde | Canarios | Testigo |
|---|---|---|
| Thor y `yggdrasil-corriente` en midgard | el Archer | nidavellir |
| `yggdrasil-corriente` en nidavellir | el Archer | midgard |

Los dos hosts van en el UPS y llegan al Archer por el mismo switch. Si el testigo calla, lo que falla es ese camino,
así que la regla de siempre se mantiene: sin testigo no se concluye nada.

Se instaló en los dos hosts el 2026-12-06, en modo `observar`. Consecuencias de esta revisión:

- **Un solo canario.** Si el Archer se reinicia o se cuelga más de dos pasadas de Thor, salta un `CorrienteCaida`
  falso. `CorrienteCanarioMudo` no puede avisar, porque necesita otro canario que responda. Con el modo `observar`
  el coste es solo un aviso. En `actuar`, los 5 min de `CORRIENTE_APAGAR_TRAS_S` cubren un reinicio normal, pero no
  un cuelgue. **No se recomienda pasar a `actuar` con un solo canario.**
- **Sin wifi durante un apagón.** Con el Archer en la pared, el apagón deja sin wifi a toda la casa, Hlidskjalf
  incluido. midgard, nidavellir, el switch y los módems siguen en el UPS: la red cableada y la salida a internet
  aguantan, y el aviso de ntfy llega al móvil por datos.
- **El testigo de midgard se apaga en la fase 2.** En `actuar`, nidavellir se apaga a los 5 min de apagón. Desde ese
  momento midgard ve a su testigo mudo, y pasa esto:
  - `CorrienteCaida` se resuelve en pleno apagón y ntfy avisa de que se resolvió.
  - A los 15 min salta `CorrienteTestigoCaido`.
  - El despertar no se ve afectado: midgard da la luz por vuelta en cuanto el canario responde, y para eso no
    necesita testigo.

  **Resuelto en la 1.2.1:**
  - `CorrienteCaida` sigue disparada aunque el testigo calle, y solo se resuelve cuando responde un canario. Solo
    engancha la alerta disparada, no la pendiente: un switch que cae a la vez que los canarios sigue sin concluir
    nada.
  - `CorrienteTestigoCaido` calla mientras dura un `CorrienteCaida`. Su reloj de 15 min empieza al volver la luz,
    así que avisa si el Wake-on-LAN no devuelve a nidavellir.

Al llegar los enchufes, pasan a ser los canarios. Habrá que decidir entonces si el Archer vuelve al UPS como testigo,
y con él el wifi durante los apagones.

## Alternativas descartadas
| Alternativa | Por qué no |
|---|---|
| NUT o apcupsd con este UPS | El BVX no tiene puerto de datos |
| Cambiar ya a un UPS con USB HID (Back-UPS BX/BR, driver `usbhid-ups`) | Es la solución limpia, con carga y autonomía reales, pero supone una compra. Queda para cuando toque renovar el UPS; entonces esta ADR se reemplaza |
| El NAS como canario | Va en el otro UPS: no se apaga con la luz |
| Las cámaras como testigo | No están en la LAN de midgard; el punto de acceso sí, y es justo el camino de los canarios |
| Un solo canario | Un enchufe que se cuelga o se desconecta daría un apagón falso; en la fase 2, apagaría nidavellir sin motivo. Desde la 1.2.0 se acepta de forma temporal (el Archer), y solo en modo `observar` |
| midgard apaga a nidavellir por SSH (clave con `command=` forzado) | Una clave más que proteger y un acoplamiento entre hosts para algo que nidavellir puede decidir solo, viendo los mismos canarios |
| Apagar desde una alerta de Mimir (webhook de Gjallarhorn) | El apagado dependería de Prometheus, Alertmanager, Nornas y la red de contenedores, justo cuando falla la luz |
| midgard se apaga en orden y se despierta con `rtcwake` | Depende de que la BIOS admita despertar desde S5 por RTC y de una pila que aún se está probando. Más piezas para el mismo resultado que dejar que el UPS se vacíe |

## Consecuencias
- Hay que comprar dos enchufes inteligentes (p. ej. Tapo P100) y reservarles IP en dnsmasq. La del punto de acceso
  quedó reservada el 2026-12-06.
- Sin canarios ni testigo configurados, Thor no publica nada y las reglas no avisan: la versión se puede desplegar
  antes de tener los enchufes.
- Un apagón que tumba la central del proveedor deja la casa sin internet: `CorrienteCaida` se evalúa en midgard,
  pero el aviso no sale hasta que vuelva la conexión.
- Un falso apagón en modo `actuar` apaga nidavellir sin motivo. Ese riesgo es la razón del modo `observar`, de los
  dos canarios y del testigo. El coste acotado: midgard lo despierta en cuanto los canarios vuelven a responder.
- Revisar esta ADR al pasar a `actuar`, si hay falsos avisos o al cambiar de UPS.

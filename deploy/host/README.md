# Scripts de host de midgard

Código del **router**, no del stack de Yggdrasil. No lo despliega Compose ni el receptor de
despliegue continuo: se instala con `install-host.sh` y vive en `/usr/local/sbin`.

`wan-balancer.sh` llevaba desde el principio solo en el appliance. Entra al repo el 2026-09-17,
con el arreglo que se describe abajo, para que deje de haber código de producción sin versionar.

## Por qué existe el guardián

`wan-balancer` sondea cada WAN con `ping -I <ip de la WAN>`, que entra por la regla
`from <ip> lookup wanN` y **nunca toca la tabla `main`** — por donde salen la LAN, dnsmasq y los
contenedores. Eso es correcto para medir la salud del *enlace*, pero deja un punto ciego: las dos
WAN pueden estar perfectas mientras la casa no sale a internet.

El **2026-09-12, de 06:20 a 13:25 UTC**, `main` se quedó sin ruta utilizable (dockerd:
`dial udp 1.1.1.1:53: connect: network is unreachable`). La casa estuvo **7 h sin internet**,
Heimdall reportó `hogar:up = 1` todo el rato y no se disparó ninguna alerta. Se arregló a mano con
`systemctl restart dnsmasq wan-balancer`.

## Las dos capas

**1. `wan-balancer.sh` — causa raíz.** `apply_default` solo se ejecutaba al *cambiar* de estado. Con
las dos WAN sanas el estado se quedaba en `11` y la ruta no se reaplicaba jamás, así que un `main`
roto no se reparaba nunca. Ahora cada vuelta verifica con `main_default_ok` que la ruta por defecto
corresponde al estado actual y la reaplica si no (`ip route replace` es idempotente). Solo registra
cuando de verdad repara algo.

**2. `wan-watchdog.sh` — red de seguridad.** Cubre lo que el arreglo anterior no puede: que la ruta
exista y apunte bien pero el tráfico no pase igualmente, que el propio `wan-balancer` esté colgado
(systemd lo revive si muere, no si se cuelga) y que dnsmasq deje de resolver.

| Sondeo | Cómo | Qué detecta |
|---|---|---|
| Ruta real | `ping` **sin** `-I` | que la casa no sale por `main` |
| Resolución | `dig @127.0.0.1 www.gstatic.com` | dnsmasq atascado |
| Cada WAN | `ping -I <ip>` | si el problema es del ISP, para no remediar en balde |
| Sondas de Heimdall | IP viva vs. `blackbox.yml` | que una renovación de DHCP dejó las sondas ciegas |

Decisión: `main` rota con al menos una WAN sana → reinicia `wan-balancer` y reverifica. `main` bien
pero DNS caído → reinicia `dnsmasq` y reverifica. **Las dos WAN caídas → no toca nada**: es un corte
aguas arriba y reiniciar solo mete ruido.

Guardarraíles: `flock`, reintentos antes de declarar el fallo, y un cooldown de **3 remedios por
hora** — si se supera, registra crítico y *no* actúa, para no entrar en un bucle de reinicios.

**3. Reconciliación de las sondas de Heimdall.** Las sondas de blackbox llevan la IP de cada WAN
*fija* en `blackbox.yml`, que solo se regenera al desplegar. Si DHCP le cambia la IP a una WAN entre
despliegues, sus sondas quedan atadas a una dirección que ya no existe y fallan con
`bind: Cannot assign requested address` **hasta el siguiente despliegue**. El 2026-09-17 eso mantuvo
`WanCaida{wan=wan2}` disparada **5 h 18 min siendo falso positivo**, con wan2 perfectamente sana:
`wan-balancer` siguió el cambio de IP porque la lee en vivo, pero las sondas no.

El guardián compara cada minuto la IP viva de cada WAN con la que tiene escrita `blackbox.yml` y,
si difieren, ejecuta `render.sh` como el usuario `deploy` y recarga blackbox. **Este paso corre
siempre, incluso con la ruta y el DNS perfectos**, porque ese desfase se produce exactamente en ese
escenario y la salida temprana del camino feliz nunca lo alcanzaría.

`wan-watchdog.service` corre con `ProtectSystem=strict`, así que **solo puede escribir lo que
declara `ReadWritePaths`**: los directorios `blackbox/` y `alertmanager/` del despliegue, que son
los que reescribe `render.sh`. Hasta el 2026-10-06 la unidad no los declaraba y la reconciliación
fallaba con `Read-only file system` la primera vez que hizo falta. Si `render.sh` empieza a
escribir en otro sitio, o se cambian `BLACKBOX_YML` o `RENDER_SH`, hay que ampliar esa línea;
la prueba `tests/prueba-sandbox-guardian.sh` del CI lo detecta.

El acoplamiento con Yggdrasil es deliberadamente flojo: las rutas salen por variables de entorno
(`BLACKBOX_YML`, `RENDER_SH`, `RENDER_USER`) y, si los ficheros no existen, la reconciliación se
salta en silencio. Un appliance sin Yggdrasil sigue teniendo un guardián de router perfectamente
funcional.

**4. Rescate de adaptadores USB colgados (HIG-262).** Sin uso en midgard desde el 2026-12-28: las dos WAN van
en una NIC PCIe, y este paso se salta las interfaces que no son USB. Se conserva por si una vuelve a un
adaptador. Hasta entonces llegaban por adaptadores USB-Ethernet (r8152). El **2026-12-14**, el de wan2, que estaba en la tarjeta VL805, encadenó `Tx timeout`
y 51 resets USB, y a las 16:42 UTC se quedó **sordo**: enlace a 1 Gb/s, cero paquetes recibidos y el módem
sin contestar al ARP. `wan-balancer` la sacó bien, pero nadie la recuperó. Estuvo **47 min fuera** hasta
que se reautorizó el puerto USB a mano.

Cada minuto, para cada WAN de `WANS_USB` (por defecto las dos), el guardián da el adaptador por colgado
**solo si se cumplen las cuatro condiciones**:

| Condición | Cómo | Qué descarta |
|---|---|---|
| La WAN está caída | la misma mayoría TCP de `sondear_wan` | una WAN sana |
| Hay enlace | `/sys/class/net/<wan>/carrier` = 1 | módem apagado o cable fuera |
| No entra nada | 3 ping al gateway de su tabla y `rx_packets` no sube | un corte del ISP: el módem sigue contestando al ARP |
| El kernel la dio por colgada | `Tx timeout` o `NETDEV WATCHDOG` de esa interfaz en los últimos 60 min | un módem colgado |

La primera pasada solo deja una marca en `/run/wan-watchdog/sordo-<wan>` y lo registra. Si dos minutos
después sigue igual, desautoriza y reautoriza su puerto (`/sys/bus/usb/devices/<puerto>/authorized`), que
equivale a desenchufar y enchufar el adaptador. Después espera a que la interfaz vuelva con IPv4 y comprueba
que recibe. **No recarga el driver**, porque lo usan las dos WAN. Avisa por ntfy en los dos casos: si la
WAN vuelve y si no.

Guardarraíles:
- Como mucho **2 reconexiones por adaptador y hora**, con un cupo propio que no gasta el de los remedios
  de la ruta.
- Nunca reconecta un puerto que compartan las dos WAN.
- `--dry-run` solo dice qué haría.

Igual que la reconciliación de sondas, este paso **corre siempre**. Con un adaptador colgado, `wan-balancer`
saca esa WAN y la casa sale bien por la otra, así que la ruta y el DNS están perfectos justo cuando hace
falta el rescate.

Escribir en `/sys` funciona porque `ProtectSystem=strict` lo deja escribible. **No hay que añadir
`ProtectKernelTunables=yes` ni `PrivateDevices=yes`** a la unidad: `tests/prueba-sandbox-guardian.sh` lo
comprueba. `tests/prueba-rescate-usb.sh` prueba las cuatro condiciones, la marca, el cupo, el puerto
compartido, el aviso (sin que el tema de ntfy salga en el journal) y el dry-run.

Es un parche, no el arreglo. En la VL805 el adaptador volvió a dar `Tx timeout` minutos después de
reconectarlo. El arreglo de fondo fue sacar las WAN del USB con la NIC PCIe (ADR-0012).

## Salud de cada WAN: mayoría de destinos TCP

`wan-balancer` (cada 5 s), `wan-watchdog` y Heimdall (`wan:up`) deciden igual si una WAN está
sana: **responden al menos 2 de 3 comprobaciones HTTPS reales** hechas desde la IP de esa WAN
(`https://www.gstatic.com/generate_204`, `https://1.1.1.1/cdn-cgi/trace` y `https://8.8.8.8/`),
en paralelo y con 3 s de tope cada una. Los ping ya no votan.

Por qué TCP y no ping: el 2026-10-06 wan2 respondía a los ping (paquetes pequeños) mientras TCP
estaba roto hacia parte de internet y los paquetes de 1500 B se perdían sin aviso. Con un único
destino por WAN (era 1.0.0.1 para wan2) bastaba con que el ISP perdiera ese prefijo para sacar
la WAN entera del multipath; con mayoría de ping, una WAN sin TCP habría seguido dentro.

Cuando cambia el conjunto de destinos que fallan, `wan-balancer` lo registra
(`wan2: responden 2/3 destinos; fallan: ...`): un fallo parcial del ISP queda en el journal
aunque la WAN siga dentro. `tests/prueba-quorum.sh` prueba el criterio y exige que los tres
componentes usen los mismos destinos.

## Calidad de cada WAN: ventana de pérdida (2026-10-21)

La mayoría TCP dice si una WAN **está viva**, no si **sirve**. TCP retransmite, y una comprobación
HTTPS pasa en 3 s aunque el enlace pierda muchos paquetes. Del 19 al 21 de octubre wan2 perdió un
15-30 % de los ping y solo falló el 2 % de las comprobaciones TLS. Nunca sumaba los 3 fallos
seguidos que la sacaban, así que se quedó en el multipath con la mitad de los flujos de la casa,
una llamada de Slack entre ellos. Además, cuatro veces un corte de segundos en wan1 mandó la casa
entera por wan2.

Desde entonces, en cada chequeo (cada 5 s) `wan-balancer`:

- Manda un ping a cada objetivo ICMP de Heimdall (`1.1.1.1`, `8.8.8.8` y `208.67.222.222`) y lo
  apunta en una **ventana de 24 chequeos** (2 min). Solo cuenta si ese chequeo tuvo mayoría TCP:
  un corte ya lo detectan los fallos TCP, y sus ping retrasarían la vuelta.
- Cuenta los perdidos de los **dos mejores** objetivos (48 ping): uno solo que no conteste no saca
  la WAN, igual que la mediana de `wan:perdida_pct:5m`.

| Decisión | Antes | Ahora |
|---|---|---|
| Sacar la WAN | 3 chequeos TCP seguidos sin mayoría (15 s) | 2 chequeos TCP seguidos sin mayoría (10 s) **o** demasiados ping perdidos en la ventana: wan1 ≥ 3 de 48 (~6 %), wan2 ≥ 5 de 48 (~10 %, desde HIG-323) |
| Devolverla | 3 chequeos TCP con mayoría (15 s) | 6 chequeos TCP con mayoría (30 s) **y** ≤ 1 perdido con la ventana llena |
| Las dos fuera | se conservaba la última ruta | la menos mala: la que responde por TCP; si responden las dos, la que pierde menos (solo se cambia si la otra pierde 2 ping menos); en un corte de las dos, la actual |

Umbrales calibrados con 7 días de sondas ICMP de Heimdall, que van al mismo ritmo de 5 s. wan1
sana tiene ≤ 1 perdido en el 99,77 % de las ventanas y ≥ 3 en el 0,18 %, cortes reales incluidos.
wan2 el 21 de octubre tenía una mediana de 8 perdidos y un mínimo de 2.

**Umbral propio de wan2 (HIG-323, 2026-12-26).** Del 24 al 26 de diciembre wan2 salió de la ruta 151
veces (308 min) por 3 o 4 perdidos de 48 con TCP sano. El módem no perdía nada: la pérdida estaba en
la red de NetUno, y la casa no lo notaba. Con las mismas sondas de Heimdall, la ventana de wan2 no
pasó de 4 perdidos en esos días: con 5 no habría salido ninguna vez. Una degradación como la de
octubre (mediana 8, p10 5) la sigue sacando, unos 25 s más tarde que con 3. wan1 se queda en 3: sus
ventanas de 5 o más son cortes reales.

El journal dice por qué entra o sale cada WAN
(`wan2: fuera (TCP 9 ok/0 fallos seguidos, perdidos 4/48 ping en la ventana)`), y cuándo la ruta va
por la menos mala (`default: solo wan1 (las dos fuera; la menos mala: perdidos wan1 0, wan2 8)`).

Consecuencia para Heimdall: una WAN viva que pierde paquetes está fuera de la ruta aunque
`wan:up = 1`. `WanSanaFueraDeRuta` no la cuenta como discrepancia mientras tenga pérdida ≥ 1 % en
los últimos 15 min. `tests/prueba-perdida.sh` prueba la ventana, los umbrales, la WAN menos mala y
que `PERDIDA_ICMP` coincide con los objetivos de Heimdall.

Límite conocido: quitar una WAN de la ruta no mueve los flujos que ya salían por ella. Su NAT
apunta a la IP de esa WAN, así que esas conexiones se cortan y la aplicación reconecta por la otra.
Una llamada se recupera en unos segundos.

## Recorte de MSS (en `/etc/nftables.conf`, fuera de este repo)

El firewall vive en `/etc/nftables.conf` (proyecto de routing, con copia de trabajo idéntica en
`~/nftables-connmark.conf`). El 2026-10-06 se corrigió allí el recorte de MSS:

- La regla antigua estaba al **final** de `chain forward`, detrás de los `accept`: no se aplicaba
  nunca. Ahora va en cadenas propias con prioridad `mangle`, que corren antes del filtro:
  `mss_reenvio` (tráfico de la casa) y `mss_salida` (tráfico del propio host).
- wan2: **MSS fijo de 1440**. El camino del ISP2 descarta los paquetes de 1500 B sin devolver
  "fragmentation needed" (1480 pasan), y `rt mtu` no sirve porque toma el MTU de la interfaz.
  wan1 sigue con `rt mtu`.
- pia0: **`rt mtu`** (1380, así que MSS 1340), en la cadena `mss` de la tabla `inet yggdrasil_pia` que escribe
  `pia-tunel.sh`, no en este fichero. Aquí sí sirve `rt mtu`: la MTU de la interfaz es la del túnel. Faltó hasta
  el 2026-10-28: los equipos desviados anunciaban 1460, y el TLS con Resend (un balanceador de AWS) se colgaba
  al llegar el certificado, mientras el saludo SMTP pasaba.

Comprobación: `nft list chain inet router mss_reenvio` (los contadores suben) y un SYN capturado
en wan2 con `mss 1440`. Si el ISP2 cambia, volver a medir con `ping -M do -s <n> -I <ip de wan2>`.

## nftables se para sin `flush ruleset` (HIG-268)

El `nftables.service` de Ubuntu se para con `nft flush ruleset`, y eso vacía **todas** las tablas:

- las del router;
- las de Docker, con el NAT y el forward de los contenedores;
- `yggdrasil_pia`, la del túnel PIA.

El postinst del paquete nftables hace `try-restart` del servicio. Por eso cualquier actualización de nftables
(un `apt upgrade` manual o el apt automático diario, que en midgard no solo instala parches de seguridad)
dejaba a midgard sin las reglas de Docker y de PIA hasta reiniciarlos. Un `systemctl restart nftables` hecho a
mano tenía el mismo efecto.

`/etc/nftables.conf` ya es idempotente: borra y recrea solo sus tablas (`inet router`, `ip routernat`).
`install-host.sh` instala el drop-in `nftables-sin-flush.conf` en
`/etc/systemd/system/nftables.service.d/sin-flush.conf`, que deja `ExecStop=` vacío. Con él:

- `restart` y `try-restart` son una recarga de `/etc/nftables.conf` que no toca lo de los demás;
- `systemctl stop nftables` deja de abrir el firewall.

La actualización semanal (`deploy/cd/yggdrasil-actualizar.sh`) mantiene además su `policy-rc.d` temporal,
como defensa en profundidad.

Comprobación: `systemctl show -p ExecStop --value nftables` no imprime nada. La prueba
`tests/prueba-nftables-sin-flush.sh` lo demuestra con systemd y nft reales, en un espacio de red propio:

- sin el drop-in, `try-restart` se lleva una tabla ajena;
- con él, `try-restart`, `reload` y `stop` la respetan.

## Vecino fijo del Pi (`vecino-pi`, HIG-273)

midgard deja pasar al Pi de Vanaheim por su IP (la puerta de Vanaheim, `deploy/README.md`). Sin más, otro equipo de la
LAN podría contestar por ARP con esa IP y recibir lo que midgard le manda. `vecino-pi.sh` ata la IP a la MAC del Pi con
un vecino permanente en `lan`. **No protege de quien además clone la MAC.**

- La IP y la MAC salen de la reserva `dhcp-host=<mac>,nodepi,<ip>` de `/etc/dnsmasq.d/*.conf`. No se escriben en el repo.
- Si la reserva falta, se contradice o no es válida, no cambia nada, dice por qué y sale con error. `install-host.sh`
  avisa y sigue con lo demás.
- Se aplica al momento con `ip neigh`, y para los arranques con un drop-in en
  `/etc/systemd/network/10-netplan-lan.network.d/vecino-pi.conf`. Nunca recarga la red.
- `vecino-pi.timer` lo revisa cada minuto y lo repone si falta. Hace falta porque networkd no lee el drop-in hasta que
  arranca: si `lan` pierde el cable antes, borra el vecino. Cuando repone algo, lo dice en
  `journalctl -u vecino-pi.service`.

**Hace falta `dhcp-broadcast` en dnsmasq.** Sin él, dnsmasq escribe la entrada ARP al contestar a un DHCP y el vecino deja
de ser permanente. Lo provoca el propio Pi al pedir su IP, y cualquiera de la LAN que sepa la MAC del Pi, sin clonarla. El
temporizador lo repone en un minuto, pero el truco se puede repetir. Con `dhcp-broadcast`, las respuestas van por difusión
y dnsmasq no toca la tabla. Una vez, en midgard (el reinicio deja a la casa sin DNS alrededor de un segundo):

```bash
echo dhcp-broadcast | sudo tee /etc/dnsmasq.d/dhcp-broadcast.conf
sudo dnsmasq --test && sudo systemctl restart dnsmasq
```

`vecino-pi.sh` avisa si falta.

**Si se cambia la placa del Pi**, su MAC es otra y midgard deja de hablarle: actualiza la reserva y repite
`sudo vecino-pi.sh`.

Para deshacerlo, `sudo vecino-pi.sh --quitar`.

**Tras cambiar la IP del Pi o usar `--quitar`, reinicia midgard cuando se pueda.** Si había arrancado con el drop-in viejo,
networkd aún lo recuerda, y un corte de cable vuelve a fijar la IP retirada: el equipo que la herede no hablaría con
midgard hasta el arranque siguiente.

Comprobar: `ip neigh show dev lan nud permanent`.

Prueba: `bash deploy/host/tests/prueba-vecino-pi.sh`.

## Relación con la alerta `HogarSinRuta`

Son complementarios y el orden importa. El guardián corre cada minuto y remedia en ~20 s;
`HogarSinRuta` (Prometheus, `for: 2m`) tarda 2 min en dispararse. En el caso normal el guardián lo
arregla **antes** de que la alerta salte, y no molesta a nadie. Si la alerta llega igualmente, es
que el remedio automático no funcionó — y eso es exactamente cuando quieres que te avisen.

## Túnel PIA (`pia-tunel`, ADR-0009)

Todo el tráfico de los equipos elegidos sale por un túnel WireGuard a Private Internet Access, abierto desde
midgard y no desde el equipo. Hoy solo está el PC de Jeremi (decisión HITL del 2026-10-21).

**Por qué en midgard y no con la app en el PC.** La app envuelve todo en un único flujo UDP. El 21 de octubre
el multipath lo puso en wan2, que perdía un 20 %, y la llamada entera viajó por ahí. Desde midgard, los
paquetes exteriores del túnel salen por la ruta por defecto que mantiene `wan-balancer`. Si la WAN cambia,
WireGuard sigue al nuevo origen y la IP de salida, la de PIA, no cambia: las conexiones del equipo no se cortan.

| Pieza | Qué hace |
|---|---|
| `pia0` | WireGuard a una región de PIA, con MTU 1380 por el agujero negro de MTU de wan2 |
| Tabla `inet yggdrasil_pia` | Propia del servicio: no toca las del router ni las de Docker |
| Marca `0x10` | Todo el IPv4 de las MAC de `PIA_MACS` |
| Regla 87 (`lookup main suppress_prefixlength 0`) | La LAN y las redes de Docker siguen en local |
| Regla 88 (`lookup 300`) | El resto de lo marcado, al túnel |
| DNAT del puerto 53 al reenviador DNS (`192.168.10.1:5354`) | Un dnsmasq aparte, hijo de `pia-tunel.sh` y sin configuración propia (`--conf-file=/dev/null`). Los nombres de la casa (`casa.lan`, los nombres sin dominio y la inversa de la LAN) van al dnsmasq de midgard. El resto va al DNS de PIA por el túnel, con una ruta `/32` por `pia0` en la tabla `main`: el ISP sigue sin ver las consultas. Si el reenviador no arranca, el DNAT va directo al DNS de PIA, como antes del 2026-10-25, y los nombres de la casa dejan de resolver |
| `masquerade` por `pia0` | La salida a internet lleva la IP del túnel |
| Descarte de IPv6 hacia fuera | PIA solo da IPv4 |
| Sonda a `1.1.1.1` por `pia0` cada 5 s | 3 fallos seguidos: el desvío se retira y los equipos salen directo; se rehace el túnel con una clave nueva |

No hay kill switch: sin túnel, el equipo sale directo (R4 de la ADR). Cuando el desvío entra o sale, las
conexiones abiertas se cortan una vez, porque su NAT cambia, y las aplicaciones reconectan.

**Configuración** (no está en el repositorio, que es público):

- **`/etc/yggdrasil-pia.conf`** (644):
  - `PIA_MACS`: MAC de los equipos, separadas por comas o espacios.
  - `PIA_REGION`: un `id` de `serverlist.piaservers.net/vpninfo/servers/v6`. Por defecto, `us_florida`.
  - `PIA_DIRECTO_MACS` (opcional): de entre las MAC de `PIA_MACS`, las que salen directo, sin túnel, hacia los
    puertos y las redes de abajo (ADR-0009 1.2.0). Hoy, nidavellir: Hive, hacia Atlas y Meta.
  - `PIA_DIRECTO_PUERTOS` (opcional): los puertos TCP que salen directo, `n` o `n-m`, separados por comas. Para
    Atlas, `27015-27017`.
  - `PIA_DIRECTO_WAN` (opcional): destinos TCP que salen directo y siempre por una WAN concreta, como
    `red:puerto:wan1` o `red:puerto:wan2`, separados por comas (ADR-0009 1.3.0). Para la réplica del túnel de Hive,
    `198.41.192.0/24:7844:wan1,198.41.200.0/24:7844:wan2`. Si esa WAN no responde, ese destino no pasa a la otra:
    la réplica cuenta con su otra región.
- **`/etc/yggdrasil-pia-directo.txt`** (644): las redes IPv4 que salen directo para `PIA_DIRECTO_MACS`, una por línea.
  Lo instala `install-host.sh` desde `pia/directo.txt`, con las redes de Meta. El servicio relee los tres en cada
  vuelta, cada 5 s, y rehace la tabla si cambian.
- **`/etc/yggdrasil-pia.env`** (root 600): `PIA_USER` y `PIA_PASS`.
  - **Lo escribe Jeremi**, desde su terminal; Claude nunca ve la contraseña:

    ```bash
    ssh -t jalcala@192.168.10.1 'read -rp "Usuario PIA: " U; read -rsp "Contraseña PIA: " P; echo;
      sudo install -m 600 -o root -g root /dev/null /etc/yggdrasil-pia.env;
      { echo "PIA_USER=$U"; echo "PIA_PASS=$P"; } | sudo tee /etc/yggdrasil-pia.env >/dev/null; unset U P'
    ```

  - Comprobación sin revelar nada: `sudo awk -F= '{print $1, length($2)}' /etc/yggdrasil-pia.env`.
  - `pia-tunel.sh` lee el fichero sin `source`, porque la contraseña puede llevar cualquier carácter.
  - Usuario, contraseña y token llegan a curl por descriptores, y la clave privada a `wg` también: nunca van
    como argumento, que se ve con `ps`. Ni el token ni la clave se escriben en disco ni en el journal.
    `tests/prueba-pia.sh` lo comprueba.
- **Firewall:** `/etc/nftables.conf` necesita dos líneas. La vuelta ya la cubre `ct state established,related accept`.
  - En `chain forward`: `iifname "lan" oifname "pia0" accept`.
  - En `chain input`: `iifname "lan" ct status dnat meta l4proto { tcp, udp } th dport 5354 accept`. Solo deja
    pasar al reenviador las consultas que el DNAT del desvío llevó ahí, no las que le lleguen directas.

**Estado y alertas.**
- `pia-tunel.sh` escribe `/run/yggdrasil-pia/estado` (túnel, desvío, equipos, último handshake y región).
- Thor lo publica como `yggdrasil_pia_*`.
- `TunelPiaSinDesvio`: hay equipos configurados, pero salen directo.
- `TunelPiaCaido`: la unidad está parada.

```bash
sudo wg show pia0                       # handshake y tráfico
journalctl -t pia-tunel -n 20           # arriba / desvío activo / retirado, y por qué
cat /run/yggdrasil-pia/estado
sudo nft list table inet yggdrasil_pia
ip rule show priority 88
dig -p 5354 @192.168.10.1 hgtech002.casa.lan   # el reenviador: la casa y, para el resto, PIA
```

**Quitarlo:**
- Para dejar de usarlo: `sudo systemctl disable --now pia-tunel`. Al pararse retira el desvío y borra `pia0`.
- Para sacar un solo equipo: quita su MAC de `PIA_MACS`. El servicio lo nota en la siguiente vuelta, en 5 s.

## Instalación

```bash
sudo bash deploy/host/install-host.sh          # idempotente
```

Comprobaciones:

```bash
sudo /usr/local/sbin/wan-watchdog.sh --estado    # diagnóstico, nunca remedia
sudo /usr/local/sbin/wan-watchdog.sh --dry-run   # dice qué haría, sin tocar nada
systemctl list-timers wan-watchdog.timer
journalctl -t wan-watchdog -f
```

El camino feliz **no escribe nada** en el journal: si ves una línea de `wan-watchdog`, pasó algo.

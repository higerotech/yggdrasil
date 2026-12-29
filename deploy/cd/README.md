# Despliegue continuo en midgard (ADR-0005)

Cada push a `main` construye `yggdrasil-sleipnir` y `yggdrasil-sync` en GHCR con tag `sha-<7>`; el
receptor de `despliegue-continuo` recibe el `workflow_run` firmado y despliega ese SHA en
`/srv/apps/yggdrasil` con `deploy/docker-compose.cd.yml`. Las tareas `sync-host` y `sync-net`
hacen el checkout del commit, renderizan las plantillas y recargan los servicios.

## 1. Bootstrap del servidor (una vez, con sudo)

```bash
ssh jalcala@midgard
curl -fsSL https://raw.githubusercontent.com/higerotech/yggdrasil/main/deploy/cd/bootstrap-midgard.sh -o /tmp/bootstrap-midgard.sh
sudo bash /tmp/bootstrap-midgard.sh
```

Hace, de forma idempotente: `net.ipv4.ping_group_range` para ICMP sin root; clon del repo en
`/srv/apps/yggdrasil` como usuario `deploy`; `deploy/.env` con la IP LAN, la IP de docker0 y todos los
secretos que falten (`*_SECRET`, `*_TOKEN` y cualquier `CAMBIAR`) aleatorios (0600, nunca se sobrescribe); render y
validación inicial; entrada de Yggdrasil en `/etc/cd-receiver/apps.yml` con recarga del receptor;
e imprime las reglas nftables sugeridas sin aplicarlas. Revisa después `WAN1_IF`, `WAN2_IF` y
`NORNAS_URL` en el `.env`.

## 2. nftables (proyecto de routing)

El firewall del appliance es `/etc/nftables.conf` (tabla `inet router`, `input` con política
`drop`, recarga atómica con `nft -f` que no toca las tablas de Docker). Las sondas escuchan en la
IP de docker0 (9115, 9469) y solo Mimir debe alcanzarlas; Odín (3000) es un puerto publicado por
Docker en la IP LAN y ya lo cubre la regla de `forward` "LAN y VPN hacia contenedores". La regla
aplicada en `chain input` (2026-09-05), junto a la de DNS para contenedores:

```
ip saddr $DKR_NET tcp dport { 9115, 9469 } accept
```

`ping_group_range` quedó en `/etc/sysctl.d/90-yggdrasil.conf` el mismo día.

## 3. Webhook en GitHub (desde tu equipo)

El secreto vive en `/etc/cd-receiver/receiver.env` (root). Léelo con sudo y crea el hook sin que
pase por el repo ni por un log:

```bash
SECRET=$(ssh -t jalcala@midgard "sudo grep -oP 'WEBHOOK_SECRET=\K.*' /etc/cd-receiver/receiver.env" | tr -d '\r\n')
gh api repos/higerotech/yggdrasil/hooks -X POST \
  -f name=web -F active=true -f 'events[]=workflow_run' \
  -f config[url]=https://deploy.higerotech.com/webhook \
  -f config[content_type]=json -f config[secret]="$SECRET"
unset SECRET
```

**Desde el 2026-11-03 el túnel de `deploy.higerotech.com` está en nidavellir** (ADR-0012, revisión del
2026-11-03), y este webhook llega a su receptor, que lo ignora porque yggdrasil no está en su inventario.
midgard despliega con el reconciliador. Los webhooks de todos los repos comparten un único secreto, así
que el `WEBHOOK_SECRET` de los dos `receiver.env` debe ser **el mismo**: si no, la entrega da 401
«firma invalida» y GitHub no la reintenta. Compáralo por hash, sin imprimirlo:
`sudo grep '^WEBHOOK_SECRET=' /etc/cd-receiver/receiver.env | sha256sum` en cada host.

## 3b. Paquetes GHCR públicos (una vez por imagen)

Los paquetes nuevos de la organización nacen **privados** y el receptor hace `pull` anónimo, así que
el primer build publica `yggdrasil-sleipnir` y `yggdrasil-sync` pero el despliegue falla con
`error from registry: unauthorized` (ocurrió en la 0.4.0). Tras el primer build, en GitHub:
Organization → Packages → `yggdrasil-sleipnir` → Package settings → Change visibility → **Public**;
repetir para `yggdrasil-sync`. Conviene además enlazar cada paquete al repositorio (Manage
Actions access) para que futuras publicaciones hereden los permisos. **Relanzar el build no vuelve a
desplegar** (comprobado el 2026-12-27): el webhook llega a nidavellir, que lo ignora, y el reconciliador de
midgard no repite un commit que ya dio por decidido. Desde HIG-329, el receptor repite solo una descarga fallida,
hasta 5 veces; si se agotan, hace falta un commit nuevo en `main` o desplegar a mano. Comprobación:

```bash
TOK=$(curl -s 'https://ghcr.io/token?scope=repository:higerotech/yggdrasil-sync:pull' | jq -r .token)
curl -s -o /dev/null -w '%{http_code}
' -H "Authorization: Bearer $TOK" https://ghcr.io/v2/higerotech/yggdrasil-sync/manifests/latest   # 200 = público
```

## 4. Primer despliegue y operación

**Cambios en el Compose.** El receptor ejecuta `up -d` con el `docker-compose*.yml` del checkout anterior, porque
`sync-host` actualiza el clon durante ese mismo despliegue. Desde HIG-330 (ADR-0012 de `despliegue-continuo`) el receptor
lo detecta y lo aplica otra vez en el mismo despliegue: en el histórico sale `compose_reapplied: true`. Los ficheros de
configuración no lo necesitan. La puerta de Vanaheim puede arrancar con los suyos viejos, pero los vigila y se reinicia
sola en unos 10 s cuando llegan los nuevos.

El primer arranque de Odín migra su base SQLite y en el HDD de midgard tarda unos 3 min antes de
escuchar; por eso `health_timeout` es 300 s. Los despliegues siguientes responden en segundos. Si el
receptor marca `healthcheck agotado` con todos los contenedores `Up`, no es un fallo del stack.

El primer push a `main` que incluya este directorio dispara el workflow `build`; al terminar, el
receptor despliega. Comprobar:

```bash
curl -s http://127.0.0.1:9000/status | jq '.apps.yggdrasil'
journalctl -u cd-receiver -n 50 --no-pager
docker logs yggdrasil-sync-host --tail 20 && docker logs yggdrasil-sync-net --tail 5
docker compose -f /srv/apps/yggdrasil/deploy/docker-compose.cd.yml -p yggdrasil ps
```

Rollback manual: el receptor guarda el tag anterior; volver a lanzar el workflow del commit bueno no
sirve, por lo mismo que en 3b. Contingencia sin receptor: `deploy/scripts/deploy.sh` (con `IMAGE_TAG` de un SHA ya
publicado, o `docker compose build` para construir en local).

## Pendientes conocidos
- Ratatosk y Nornas son servicios del propio Compose desde ADR-0006; el bootstrap completa en `.env`
  las credenciales MQTT y del editor si faltan. La salida push publica en ntfy si `NTFY_URL` está en el `.env`; vacía, no manda push.
- El resultado de `sync-host`/`sync-net` no forma parte del healthcheck del receptor; revisar sus
  logs en el primer despliegue.

## Arranque del appliance

`bootstrap-midgard.sh` instala y habilita `yggdrasil-arranque.service`, que tras cada arranque
ejecuta `docker compose -f docker-compose.yml -p yggdrasil up -d --no-build` con la etiqueta que
el receptor tiene registrada en `/var/lib/cd-receiver/yggdrasil.json`.

Hace falta porque Docker no reaplica `restart: unless-stopped` a un contenedor que quedó en estado
`exited` durante un apagado sucio: en el reinicio del 2026-09-08 Gjallarhorn no volvió y el sistema
de alertas quedó caído en silencio. La unidad usa el Compose base a propósito, para no ejecutar en
el arranque los servicios de un solo uso `sync-host` y `sync-net`, que necesitan red hacia GitHub.

Comprobación: `systemctl is-enabled yggdrasil-arranque` y, tras un reinicio,
`systemctl status yggdrasil-arranque` más `docker compose -p yggdrasil ps`. Si `compose up` falla porque un
servicio aún no está sano, la unidad reintenta cada minuto (`Restart=on-failure`, 5 veces en 20 min).

### Baldr: protocolo tras el arranque (ADR-0011)

`yggdrasil-baldr.service` corre una vez tras cada arranque, en midgard y en nidavellir. Por orden:
1. espera a NTP, a Docker, al NAS y a los montajes de `BALDR_MONTAJES`, y reintenta los que fallaron;
2. reintenta las unidades `*-arranque` habilitadas que no terminaron bien, y arranca los contenedores con
   política de reinicio que murieron durante el arranque;
3. relanza los jobs de `BALDR_JOBS` que corrieron antes de que todo eso estuviera listo, o que fallaron;
4. en midgard (`BALDR_VERIFICAR=1`), a los 15 min del arranque, revisa las alertas y lo que Thor publica de
   los otros hosts, y manda un push con el resumen si hubo corte o si queda algo pendiente. Los
   recordatorios (`tipo: recordatorio`, p. ej. los pagos de Servitel y NetUno) no cuentan.

Instalación: `bootstrap-midgard.sh` (paso 5i) en midgard. En nidavellir, a mano:

```sh
sudo install -m 0755 deploy/cd/yggdrasil-baldr.sh /usr/local/sbin/yggdrasil-baldr.sh
sudo install -m 0644 deploy/cd/yggdrasil-baldr.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable yggdrasil-baldr.service
```

Configuración: `/etc/default/yggdrasil-baldr` a partir de `yggdrasil-baldr.ejemplo`, que trae la de los dos
hosts. Solo se declaran jobs idempotentes: tras un apagón pueden correr dos veces.

Tras un arranque:
- el parte: `cat /var/lib/yggdrasil-baldr/resumen`;
- el detalle de cada fase: `journalctl -u yggdrasil-baldr -b`;
- revalidar después de arreglar algo a mano: `sudo yggdrasil-baldr.sh verificar`, que solo verifica,
  no relanza nada ni avisa.

Thor publica el estado (`yggdrasil_baldr_*`) y avisan `BaldrConPendientes` y `BaldrSinTerminar`. Pruebas:
`bash deploy/cd/tests/prueba-baldr.sh`, que necesita `jq`.

## Respaldo nocturno

`bootstrap-midgard.sh` instala `yggdrasil-respaldar.sh` y `yggdrasil-respaldo.timer`. Cada noche,
a las 22:30 hora de la casa (02:30 UTC, `Persistent=true` por los apagones), deja en el NAS
`/mnt/nas/respaldos/yggdrasil/yggdrasil-<UTC>.tar.gz.age`, cifrado y con su `.sha256`, y conserva los **14** más
recientes. Cada uno ronda los 780 MB (2026-12-28).

| Contenido del archivo | Origen |
|---|---|
| `volumenes/<volumen>.tar` | los seis volúmenes `yggdrasil_*` |
| `despliegue.tar` | `/srv/apps/yggdrasil/deploy`, **con `.env` y la configuración renderizada** |
| `yggdrasil.json` | etiqueta desplegada según el receptor |
| `host/host.tar` | nftables, sysctl, netplan, `/etc/dnsmasq.d` (con las reservas de IP), `apps.yml` y las unidades y scripts de WAN y Yggdrasil |

Mimir y Odin se congelan con `docker pause` unos 5 s mientras se copian a disco local, para que la
TSDB y la SQLite queden consistentes. Ratatosk y Nornas se copian en caliente: congelarlos marca su
healthcheck como `unhealthy` durante varios minutos. La copia en el NAS se verifica contra la suma, y
la retención no borra nada si la subida del día no está verificada. El último éxito queda en
`/var/lib/yggdrasil-respaldo/ultimo-exito` (epoch). Cada intento, bueno o malo, deja en
`/var/lib/yggdrasil-respaldo/ultimo-intento` su inicio, su resultado (1 o 0) y su duración en segundos,
también si systemd lo para con TERM; el `trap` reanuda además lo que llegó a congelar (HIG-234).

El archivo lleva secretos y el NAS sirve la carpeta por NFS a toda la LAN, así que **la protección es el
cifrado** (HIG-366), no el modo de los ficheros, que sigue en 700 y 600. Se cifra con `age` en midgard, que solo
tiene la clave pública. Sin una clave pública válida el respaldo falla y avisa, y no sube nada en claro.

**La clave privada la guarda Jeremi** fuera de los hosts y del NAS, con una segunda copia. Si se pierde, ninguna copia se
puede abrir. Puesta en marcha, una sola vez:

```bash
sudo apt-get install -y age
echo 'age1...' | sudo tee /etc/yggdrasil-respaldo.pub          # solo la pública
sudo install -m 0755 deploy/cd/yggdrasil-respaldar.sh /usr/local/sbin/
sudo systemctl start yggdrasil-respaldo                         # y abrir esa copia con la privada, en otro equipo
sudo /usr/local/sbin/yggdrasil-respaldar.sh cifrar-antiguos     # solo después: cifra las que quedan en claro
```

Comprobación: `systemctl list-timers yggdrasil-respaldo.timer` y
`journalctl -u yggdrasil-respaldo -n 20`. A mano: `sudo systemctl start yggdrasil-respaldo`.

### Avisos por ntfy

`yggdrasil-respaldo-aviso.sh` manda dos avisos al tema de ntfy de la casa:

| Aviso | Cuándo | Qué lo dispara |
|---|---|---|
| **Respaldo Yggdrasil FALLO** | en el momento | `OnFailure=yggdrasil-respaldo-fallo.service` del respaldo |
| **Respaldo Yggdrasil atrasado** | 08:00 hora de la casa | `yggdrasil-respaldo-vigia.timer`, si el último éxito tiene más de 26 h |

El vigía cubre lo que `OnFailure` no ve: un temporizador que no llega a dispararse o un respaldo
que nunca termina. Si anoche falló, por la mañana llegan los dos: el segundo es el recordatorio.

Van **directos del host a ntfy**, como `smartd-ntfy`, y no por Gjallarhorn → Nornas: el aviso de un
respaldo no debe depender del stack que respalda. (La salida push de Nornas sí está conectada: con
`NTFY_URL` en el `.env`, publica las alertas en ntfy desde la 0.5.6.)

El tema de ntfy **es** la credencial: quien lo conozca lee los avisos. Se lee de
`/etc/yggdrasil-aviso.env` (`AVISO_URL=...`), que en midgard es un enlace a `/etc/smartd-aviso.env`,
así que al rotar el tema solo hay que tocar un fichero. `bootstrap-midgard.sh` crea el enlace si
existe el de smartd.

Comprobación del canal: `sudo /usr/local/sbin/yggdrasil-respaldo-aviso.sh prueba`.

Restauración, con el stack parado (`docker compose -p yggdrasil stop`):

```bash
# La clave privada no se copia al disco del host: se descifra en otro equipo, o en midgard con la clave en /dev/shm.
age -d -i <clave-privada> yggdrasil-<UTC>.tar.gz.age | tar -xz          # deja r/
tar -C /var/lib/docker/volumes/yggdrasil_mimir-datos/_data --numeric-owner -xpf r/volumenes/mimir-datos.tar
# ...igual con cada volumen; despliegue.tar va en /srv/apps/yggdrasil
```

## Vigía de servicios

`yggdrasil-vigia-servicios.timer` ejecuta cada minuto `yggdrasil-vigia-servicios.sh`, que avisa
por ntfy cuando un servicio sale de línea y cuando vuelve.

| Qué vigila | Caído si |
|---|---|
| Servicios **permanentes** del Compose (`restart` distinto de `no`), leídos de `docker-compose.yml` | el contenedor no existe, no está en marcha o su healthcheck da `unhealthy` |
| Unidades del host: `docker`, `wan-balancer`, `dnsmasq`, `cd-receiver` y los temporizadores del guardián y del respaldo | `systemctl is-active` distinto de `active` |

Un servicio nuevo del Compose entra solo; las tareas de un solo uso (`nornas-init`, `sync-*`)
quedan fuera. `paused` cuenta como en marcha, porque el respaldo congela Mimir y Odín unos
segundos. Las unidades que no existan en la máquina se saltan.

Contra el ruido: avisa tras **2 comprobaciones seguidas** en fallo (unos 2 min), no comprueba nada
en los **10 min** posteriores al arranque (Odín tarda ~400 s en el HDD), con Docker caído solo avisa
de Docker, junta todo en **un push por pasada** y recuerda cada **6 h** lo que siga caído. Si el push
falla, por ejemplo sin internet, se reintenta en la siguiente pasada.

Va directo del host a ntfy, con el mismo tema que los avisos del respaldo
(`/etc/yggdrasil-aviso.env`), porque entre los vigilados están Mimir, Gjallarhorn y Nornas: si cae
la cadena de alertas, una alerta que dependa de ella no la entrega nadie.

Ajustes por entorno de la unidad: `VIGIA_UNIDADES`, `VIGIA_UMBRAL`, `VIGIA_GRACIA_S`,
`VIGIA_RECORDAR_H`. Estado en `/var/lib/yggdrasil-vigia` (un fichero por servicio en fallo).
Pruebas: `bash deploy/cd/tests/prueba-vigia-servicios.sh` (dobles de docker, systemctl y curl).

## Actualización semanal de paquetes (HIG-267)

`yggdrasil-actualizar.timer` lanza `yggdrasil-actualizar.sh` los domingos de madrugada, hora de la casa:
**nidavellir a las 03:30 y midgard a las 04:15**. nidavellir va primero porque necesita internet, y por
tanto a midgard, para actualizarse. **No reinicia nunca**: si hace falta, llega un aviso y el reinicio lo
decides tú.

| Paso | Qué hace |
|---|---|
| Comprobaciones | Revisa que el host sea el de `ACT_HOST`, que no haya un `/usr/sbin/policy-rc.d` ajeno y que no estén en marcha el respaldo ni un despliegue (`yggdrasil-sync-host`). En midgard, además, el guardián tiene que ver ruta y DNS (`ruta_main=1 dns=1`; con una WAN basta). Espera hasta 30 min a que acabe el apt automático. |
| Simulación | `apt-get update --error-on=any` y `apt-get -s dist-upgrade`. Si iría a **quitar** algún paquete, no instala nada y avisa. |
| Actualización | `dist-upgrade` no interactivo, que conserva la configuración local (`--force-confold`). |
| Limpieza | `autoremove` solo si quita paquetes versionados de núcleo (`linux-image-6.8.0-155-generic`, cabeceras, módulos); si quitara otra cosa, lo salta y avisa. También borra las imágenes de Docker sin uso y la caché de compilación con más de 7 días (`ACT_EDAD_DOCKER`). |
| Lo pendiente | Mira `/run/reboot-required` y `needrestart -b` (servicios con librerías viejas). |

Durante la actualización:
- **Las reglas de nftables quedan protegidas.** El postinst de nftables hace `try-restart`, y su `ExecStop` es `nft flush ruleset`: en midgard borraría las reglas de Docker y de `yggdrasil_pia`. Mientras dura la actualización, un `/usr/sbin/policy-rc.d` temporal niega **solo** las acciones sobre nftables; Docker y el resto se reinician con normalidad. Al terminar se comparan las tablas de nftables, y si falta alguna el aviso lo dice en mayúsculas.
- **needrestart solo lista** (`NEEDRESTART_MODE=l`): no reinicia dnsmasq ni wan-balancer a mitad.
- **Los contenedores siguen en marcha si se actualiza Docker**, porque los dos hosts tienen `live-restore`.

Es la misma lección de la actualización manual de midgard del 2026-12-24.

**Avisos por ntfy**, directos del host como los del respaldo:

| Aviso | Cuándo |
|---|---|
| **Actualizacion semanal FALLO** (alta) | abortó o falló, con el motivo; no se ha reiniciado nada |
| **Actualizacion semanal: falta reiniciar** | existe `/run/reboot-required`; nombra los paquetes que lo piden y los servicios con librerías viejas |
| **Actualizacion semanal: revisar** | sin reinicio pendiente, pero con servicios con librerías viejas o un autoremove saltado |

Una semana sin nada pendiente no manda aviso. El estado queda en `/var/lib/yggdrasil-actualizar/`:
- `ultimo-intento`, con `<inicio> <1|0> <duración_s> <paquetes>`;
- `ultimo-exito`, en epoch.

Thor lo publica (`yggdrasil_actualizacion_*`) y avisan `ActualizacionFallida` y `ActualizacionAtrasada`.

Instalación. En midgard la hace `bootstrap-midgard.sh` (paso 5j). En nidavellir, a mano, con el drop-in que
adelanta la hora:

```sh
sudo install -m 0755 deploy/cd/yggdrasil-actualizar.sh /usr/local/sbin/yggdrasil-actualizar.sh
sudo install -m 0644 deploy/cd/yggdrasil-actualizar.service deploy/cd/yggdrasil-actualizar.timer /etc/systemd/system/
sudo install -D -m 0644 deploy/cd/yggdrasil-actualizar-nidavellir.conf /etc/systemd/system/yggdrasil-actualizar.timer.d/hora.conf
sudo systemctl daemon-reload && sudo systemctl enable --now yggdrasil-actualizar.timer
```

Configuración: `/etc/default/yggdrasil-actualizar`, a partir de `yggdrasil-actualizar.ejemplo`, que trae la de los
dos hosts.

Comprobación:
- el próximo disparo: `systemctl list-timers yggdrasil-actualizar.timer`;
- la última pasada: `journalctl -u yggdrasil-actualizar`;
- ensayo sin tocar nada: `sudo yggdrasil-actualizar.sh --seco`, que hace las comprobaciones y la simulación, pero no instala, no escribe estado y no avisa.

Pruebas: `bash deploy/cd/tests/prueba-actualizar.sh`.

## Mantenimiento con apagado (HIG-364)

`yggdrasil-mantenimiento.sh` sirve para apagar un host sin dañar datos y demostrar después que todo volvió. Lo lanzas
tú, nunca un temporizador. Está pensado para nidavellir; su primer uso es instalar el disco de Fenrir (HIG-342).

| Fase | Qué hace | ¿Cambia algo? |
|---|---|---|
| `inventario` | Guarda contenedores, montajes, discos con su SMART, unidades activas y `/etc/fstab`. Avisa de los contenedores que no volverían solos. | Solo escribe el inventario |
| `apagar` | Cierra los contenedores en orden y apaga. Con `--reiniciar`, reinicia. | **Sí** |
| `verificar` | Compara el host con el inventario. Sale con 1 si falta algo y dice cómo levantarlo. | No |
| `actualizar` | Lanza la actualización semanal de arriba y dice si hace falta reiniciar. No reinicia. | **Sí** |

`apagar` y `actualizar` admiten `--seco`: hacen las comprobaciones y muestran el plan sin parar ni instalar nada. El de
`actualizar` sí refresca las listas de apt.

**Procedimiento**

```sh
sudo yggdrasil-mantenimiento.sh inventario        # leer los avisos antes de seguir
sudo yggdrasil-mantenimiento.sh apagar --seco     # leer el plan
sudo yggdrasil-mantenimiento.sh apagar            # pide escribir el nombre del host
# ... trabajo con el equipo apagado; encenderlo a mano ...
sudo yggdrasil-mantenimiento.sh verificar
sudo yggdrasil-mantenimiento.sh actualizar --seco
sudo yggdrasil-mantenimiento.sh actualizar
sudo yggdrasil-mantenimiento.sh verificar
# solo si pide reiniciar
sudo yggdrasil-mantenimiento.sh inventario && sudo yggdrasil-mantenimiento.sh apagar --reiniciar
```

**Por qué no basta `docker stop` ni `poweroff`.** Todos los contenedores usan `unless-stopped`: uno parado con
`docker stop` no vuelve al arrancar, y Baldr no lo toca. Un `poweroff` directo avisa a todos los procesos a la vez, sin
orden y sin la señal que pide cada imagen. `apagar` para primero el demonio de Docker (con `live-restore` los
contenedores siguen vivos), manda a cada uno su señal, las bases de datos al final, y apaga. Al arrancar, Docker los
levanta todos.

**Salvaguardas de `apagar`**
- Solo actúa en el host de `MANT_HOST`. En midgard, un apagado por error dejaría la casa sin internet.
- Se niega sin un inventario de este arranque y de menos de 2 h, si algo ha cambiado desde entonces, o si hay un
  respaldo, un despliegue, Baldr o una actualización en marcha.
- Una aplicación que no cierra en 30 s se corta, como hace `docker stop`. Una base de datos **no se mata nunca**: si no
  cierra en 180 s, el apagado se cancela y Docker vuelve a arrancar.
- Si se corta la sesión ssh, sigue hasta el final. Ctrl-C lo cancela y vuelve a arrancar Docker.

**Qué esperar**
- Mientras nidavellir esté apagado, midgard avisará de que no responde. midgard no lo despierta: solo lo hace tras un
  apagón.
- `verificar` compara los discos por número de serie y los montajes por UUID: un disco nuevo puede hacer que `sda` pase a
  ser `sdb`, y eso no es un fallo.
- Un despliegue entre el inventario y `verificar` sale como «ha cambiado de imagen», sin contar como fallo.

El inventario queda en `/var/lib/yggdrasil-mantenimiento/<fecha>/`, solo legible por root. No guarda variables de
entorno ni etiquetas de los contenedores, y lleva números de serie: no se copia al repositorio. Para volver al `fstab`
anterior: `sudo cp /var/lib/yggdrasil-mantenimiento/ultimo/fstab /etc/fstab`.

Instalación en nidavellir:

```sh
sudo install -m 0755 yggdrasil-mantenimiento.sh /usr/local/sbin/
echo 'MANT_HOST=hgtech002' | sudo tee /etc/default/yggdrasil-mantenimiento
```

Pruebas: `bash deploy/cd/tests/prueba-mantenimiento.sh`. Usa un Docker de verdad dentro de un contenedor desechable,
con apagado y arranque incluidos.

## Thor: métricas del host

`yggdrasil-thor.timer` ejecuta cada minuto `yggdrasil-thor.sh`, que escribe
`/var/lib/yggdrasil-thor/host.prom` con lo que solo existe fuera de los contenedores. El servicio
`thor` del Compose (httpd de busybox de la imagen de Sleipnir, solo en la red `heimdall`) lo
sirve a Mimir, job `thor`.

| Métrica | Qué es |
|---|---|
| `yggdrasil_smart_atributo{disco,id,nombre}` | RAW de los atributos 5, 9, 187, 188, 193, 194, 197, 198 y 199 (`smartctl` cada 10 min) |
| `yggdrasil_smart_salud`, `yggdrasil_smart_lectura_ok` | `smartctl -H` da PASSED; la lectura funcionó |
| `yggdrasil_nvme_temperatura_celsius`, `_desgaste_porcentaje`, `_reserva_porcentaje`, `_errores_medio`, `_horas` `{disco}` | de un NVMe, que no tiene atributos ATA: su registro de salud (Temperature, Percentage Used, Available Spare, Media and Data Integrity Errors, Power On Hours) |
| `yggdrasil_disco_rotacional{disco}` | 1 si es mecánico, 0 si es SSD (`/sys/block/<disco>/queue/rotational`) |
| `yggdrasil_disco_errores_kernel_15m{disco}` | líneas del kernel de los últimos 15 min con errores del enlace SATA del puerto del disco (`exception`, `failed command`, resets, `disable device`) o de E/S y ext4 del dispositivo. Si `journalctl` falla no se publica |
| `yggdrasil_fs_montado`, `_tamano_bytes`, `_libre_bytes{punto}` | `/` y `/mnt/nas/respaldos` por defecto; `df` con timeout por si el NFS se cuelga |
| `yggdrasil_wan_en_ruta{wan}` | 1 si `wan-balancer` tiene esa WAN en la ruta por defecto |
| `yggdrasil_servicio_ok{tipo,nombre}` | 1 si el contenedor permanente está en marcha y sano (`tipo="contenedor"`, inventario del vigía más los del proyecto) o la unidad del host activa (`tipo="unidad"`); solo para el tablero, el aviso es del vigía |
| `yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo}` | último respaldo completado de cada respaldo de `THOR_RESPALDOS`; por defecto solo `yggdrasil` (`/var/lib/yggdrasil-respaldo/ultimo-exito`) |
| `yggdrasil_respaldo_ultimo_intento_timestamp_seconds`, `_resultado`, `_duracion_seconds{respaldo}` | inicio, resultado (1 éxito, 0 fallo) y duración del último intento, del fichero `ultimo-intento` junto al `ultimo-exito` de cada respaldo; si no existe o está mal formado, no se publica. Alimenta la tira de 30 d de Hlidskjalf |
| `yggdrasil_actualizacion_ultimo_intento_timestamp_seconds`, `_resultado`, `_duracion_seconds`, `_paquetes` | inicio, resultado (1 bien, 0 fallo o aborto), duración y paquetes de la última actualización semanal (`/var/lib/yggdrasil-actualizar/ultimo-intento`); sin el fichero o mal formado, no se publica |
| `yggdrasil_actualizacion_ultimo_exito_timestamp_seconds` | fin de la última actualización semanal correcta (`ultimo-exito`) |
| `yggdrasil_arranque_timestamp_seconds` | cuándo arrancó el host (`btime` de `/proc/stat`) |
| `yggdrasil_cpu_temperatura_celsius` | temperatura del procesador (`k10temp`, `coretemp` o, en una Raspberry Pi, `cpu_thermal`); sin sensor, no se publica |
| `yggdrasil_cpu_seconds_total{modo}`, `yggdrasil_cpu_nucleos` | segundos de CPU del host en `user`, `system` e `iowait`, y sus núcleos (`/proc/stat`). `idle` no se publica, porque puede retroceder. El uso en % es `host:cpu_pct:5m` |
| `yggdrasil_memoria_total_bytes`, `_disponible_bytes`, `yggdrasil_swap_total_bytes`, `_usado_bytes` | memoria y swap del host (`/proc/meminfo`; disponible es `MemAvailable`) |
| `yggdrasil_subtension_activa`, `yggdrasil_subtension_eventos_15m` | en una Raspberry Pi: si la tensión está ahora bajo el mínimo (`rpi_volt`) y cuántos `Undervoltage detected` dejó el kernel en 15 min; en un PC no se publican |
| `yggdrasil_cpu_limitada` | en una Raspberry Pi: 1 si va ahora con la frecuencia limitada por tensión o temperatura (`vcgencmd get_throttled`, bits 1-3) |
| `yggdrasil_corriente_canario_up{canario}` | 1 si responde a ping un equipo enchufado a la pared, fuera del UPS (`THOR_CORRIENTE_CANARIOS`, ADR-0014); sin canarios, no se publica |
| `yggdrasil_corriente_testigo_up` | 1 si responde el testigo, un equipo en el UPS al que se llega por el mismo camino que a los canarios (`THOR_CORRIENTE_TESTIGO`; desde la ADR-0014 1.2.0, nidavellir) |
| `yggdrasil_tunel_conexiones{nombre}` | conexiones registradas de cada túnel de Cloudflare de `THOR_TUNELES`, de `/ready` de cloudflared: cuatro si está entero (HIG-326). Con el contenedor parado o sin respuesta, no se publica |
| `yggdrasil_tunel_cortes_1h{nombre}` | conexiones que perdió el túnel en la última hora («Connection terminated» en su log); una caída completa son cuatro |
| `yggdrasil_tunel_lectura_ok{nombre}` | 1 si cloudflared dijo cuántas conexiones tiene |
| `yggdrasil_certificado_caducidad_timestamp_seconds{nombre}` | cuándo caduca el certificado que sirve ahora cada servicio de `THOR_CERTIFICADOS` (`nombre=ip:puerto`, HIG-365) |
| `yggdrasil_certificado_lectura_ok{nombre}` | 1 si el servicio enseñó su certificado |
| `yggdrasil_thor_timestamp_seconds` | última recolección |

Alertas (`prometheus/rules/thor-alertas.yml` y, las de CPU, memoria y raíz, `host-alertas.yml`; entregadas por Nornas a ntfy, salvo las que llevan `push: "no"`):

| Alerta | Cuándo |
|---|---|
| `WanSanaFueraDeRuta` | Heimdall ve la WAN sana y el balanceador la tiene fuera, 10 min; no cuenta si ha perdido ≥ 1 % en los últimos 15 min (el balanceador la saca por pérdida) |
| `WanCaidaEnRuta` | Heimdall la ve caída y el balanceador la mantiene, 10 min (salvo con las dos caídas) |
| `DiscoEmpeora` | sube en 24 h un atributo de los que anuncian fallo (5, 187, 197, 198); el 188 se publica pero no avisa: en Seagate su RAW empaqueta tres contadores |
| `DiscoErroresDeCable` | suben en 24 h los errores CRC del cable SATA (199) |
| `NvmeErroresDeMedio` | suben en 24 h los errores de medio e integridad de un NVMe (su equivalente de `DiscoEmpeora`) |
| `NvmeDesgastado` | un NVMe ha consumido el 80 % de su vida útil (Percentage Used) |
| `DiscoSmartFalla` | `smartctl -H` no pasa o no se puede leer, 30 min |
| `DiscoErroresKernel` | el kernel registra errores del enlace o de E/S del disco, al momento (crítica): un disco que se cae del bus puede tener SMART limpio |
| `NasSeLlena` | al ritmo de los últimos 7 días, el NAS se llena en menos de 14 |
| `NasEspacioCritico` | menos del 3 % libre, 30 min |
| `NasNoMontado` | el NAS no está montado o no responde, 30 min: el respaldo fallará |
| `PuntoNoMontado` | un punto de datos (ni `/` ni el NAS, p. ej. el SSD) no está montado, 5 min (crítica) |
| `RespaldoAtrasado` | un respaldo lleva más de 30 h sin completarse, 30 min; el aviso principal sigue siendo la vigía de cada respaldo |
| `RespaldoFallido` | el último intento de un respaldo salió con error, al momento; lleva `push: "no"`: el aviso por ntfy ya es el de `OnFailure`, y la alerta lo lleva a la tablet y a Grafana. Se apaga con el siguiente intento bueno |
| `ActualizacionFallida` | la última actualización semanal falló o abortó, al momento; `push: "no"`: el aviso con el motivo lo manda el propio script. Se apaga con la siguiente buena |
| `ActualizacionAtrasada` | más de 15 días sin una actualización semanal correcta, 1 h: dos domingos perdidos o un temporizador que no se dispara |
| `ServicioDeHostCaido` | un servicio de otro host (nidavellir) lleva 5 min caído, crítica: allí no hay vigía de servicios |
| `TunelSinConexiones` | un túnel de Cloudflare lleva 5 min sin conexiones. Con su réplica en marcha no se nota desde fuera: se ha perdido el relevo |
| `TunelInestable` | algún túnel del host perdió 16 conexiones o más en una hora, cuatro caídas completas; un aviso por host |
| `TunelSinLectura` | Thor lleva 15 min sin saber cuántas conexiones tiene un túnel |
| `CertificadoPorCaducar` | a un certificado de `THOR_CERTIFICADOS` le quedan menos de 30 días |
| `CertificadoSinLectura` | el servicio lleva 15 min sin enseñar su certificado: los clientes cifrados no pueden conectar |
| `HostReiniciado` | el host arrancó hace menos de 15 min: un apagón o un cuelgue que resolvió el watchdog |
| `BaldrConPendientes` | Baldr terminó dejando algo pendiente tras el último arranque; caduca a las 12 h, cuando ya avisan las alertas de cada cosa |
| `BaldrSinTerminar` | Baldr no terminó 3 h 10 min después del arranque |
| `UnidadFallida` | una unidad de systemd lleva 15 min en `failed` y no está en ninguna lista de servicios (un montaje del NAS, un respaldo) |
| `ContenedorCaido` | un contenedor con política de reinicio murió durante este arranque y lleva 10 min sin volver |
| `CorrienteCaida` | ningún canario responde y el testigo sí, dos pasadas (crítica): se fue la luz y todo va con el UPS (ADR-0014). Ya disparada, sigue aunque el testigo calle después (nidavellir apagado por la fase 2), hasta que responde un canario |
| `CorrienteCanarioMudo` | un canario no responde mientras otro sí, 30 min: el detector pierde una señal |
| `CorrienteTestigoCaido` | el testigo no responde, 15 min: sin él, `CorrienteCaida` no puede concluir nada. Calla durante un `CorrienteCaida` y cuenta desde que vuelve la luz |
| `HostSubtension` | la placa registra caídas de tensión 10 min seguidos: la fuente no da lo suficiente (Raspberry Pi) |
| `CpuCaliente` | el procesador lleva 15 min por encima de 80 °C |
| `HostCpuSobrePresupuesto`, `HostCpuSaturada` | solo nidavellir: CPU por encima del 50 % de media en 24 h, o del 85 % durante 30 min |
| `HostMemoriaBaja`, `HostMemoriaCritica`, `HostSwapEnUso` | solo nidavellir: menos de 4 GiB o de 1,5 GiB disponibles, o más de 256 MiB de swap |
| `RaizHostAlta`, `RaizHostCritica` | solo nidavellir: menos del 15 % o del 8 % libre en `/` |
| `ThorSinMetricas` | Mimir no recibe métricas frescas de Thor, 5 min; en otro host, que está colgado, apagado o sin red |

### Configuración del host

La unidad lee `/etc/default/yggdrasil-thor` si existe. Va en el host y no en el repositorio, que es
público: ahí se nombran los discos, y un `by-id` lleva el número de serie. Sin el fichero, Thor
vigila `/dev/sda`, `/` y el NAS. La etiqueta `disco` es siempre el nombre del kernel (`sda`, `sdb`),
también con una ruta `by-id`. Desde el 2026-11-02 la infraestructura de Hive (Bifröst, Hermod y Andvari) y
morocota corren en nidavellir (ADR-0012, fase 2), así que su vigilancia va en el Thor de ese host. En midgard
queda el SSD de datos y el respaldo de Yggdrasil:

```sh
# /etc/default/yggdrasil-thor de midgard (root, 644)
THOR_DISCOS="/dev/sda /dev/sdb"
THOR_PUNTOS="/ /mnt/nas/respaldos /srv/rapido"
THOR_RESPALDOS="yggdrasil=/var/lib/yggdrasil-respaldo/ultimo-exito"
THOR_UNIDADES="docker.service wan-balancer.service dnsmasq.service cd-receiver.service wan-watchdog.timer yggdrasil-respaldo.timer yggdrasil-respaldo-vigia.timer yggdrasil-vigia-servicios.timer vigilar-ssd.timer"

# añadido al /etc/default/yggdrasil-thor de nidavellir
THOR_RESPALDOS="bifrost=/var/lib/bifrost-respaldo/ultimo-exito hermod=/var/lib/hermod-respaldo/ultimo-exito andvari=/var/lib/andvari-respaldo/ultimo-exito morocota=/var/lib/morocota-respaldo/ultimo-exito"
THOR_CONTENEDORES="… andvari-openbao bifrost-nats hermod-rabbitmq hive-api hive-webhook hive-ingest hive-docs hive-tunel hive-portal hive-classifier hive-coordinator hive-responder hive-evaluator hive-notifier"
THOR_ANDVARI="andvari-openbao"
```

`THOR_UNIDADES` sustituye a la lista por defecto, no se suma: hay que repetirla entera. Hliðskjálf
pinta cada disco con su tipo (HDD o SSD), `/srv/rapido` como «SSD» y una fila por respaldo.

**Apagones (ADR-0014).** El UPS de los dos hosts no tiene puerto de datos, así que Thor deduce el apagón con
ping. Solo en midgard, y con IP reservadas en dnsmasq para los canarios (una concedida puede cambiar):

```sh
# añadido al /etc/default/yggdrasil-thor de midgard
THOR_CORRIENTE_CANARIOS="enchufe-sala=<ip> enchufe-cocina=<ip>"   # enchufados a la PARED, fuera de todo UPS
THOR_CORRIENTE_TESTIGO="<ip de nidavellir>"                        # en el UPS, por el mismo camino que los canarios
```

Los canarios deben estar en enchufes distintos y sin nada conectado. El testigo va en el UPS, y midgard tiene que
llegar a él por el mismo camino que a los canarios (el switch): si el testigo no responde, `CorrienteCaida` no
concluye nada. Sin estas variables, Thor no publica nada de esto.

Hasta que lleguen los enchufes, el único canario es el Archer C80, enchufado a la pared, y el testigo es nidavellir
(ADR-0014 1.2.0). Con un solo canario, un reinicio del Archer da un `CorrienteCaida` falso, y `CorrienteCanarioMudo`
no puede avisar.

**La infraestructura de `/srv/infra`.** Sus contenedores no son del proyecto, y el vigía de servicios no los mira. Thor
los vigila con estas dos variables:

- `THOR_CONTENEDORES` publica su salud como la del resto. Uno que no existe sale con 0.
- `THOR_ANDVARI` publica además `yggdrasil_andvari_sellado`, con `bao status`.

Mimir avisa con dos alertas críticas:

- **`AndvariSellado`**, con 2 minutos de margen: sin Andvari, el gateway no abre ninguna clave.
- **`ServicioDePlataformaCaido`**, con 5 minutos. No salta por un Andvari sellado, que ya tiene la suya.

Thor mira el contenedor una vez por minuto y cuenta como sano uno recién arrancado. Por eso un bucle de
reinicios vuelve a poner a cero el `for`: el 2026-10-28 `bifrost-nats` pasó 77 min reiniciándose, con su
almacén sin montar, y `ServicioDePlataformaCaido` tardó 33 min en dispararse. Para Bifröst está además
**`BifrostCaido`** (`rules/hive-alertas.yml`). Mira la misma salud del contenedor, pero avisa cuando hay al
menos una muestra mala en cada ventana de 5 min durante 6 min seguidos: un bucle de reinicios no la reinicia
y un fallo suelto no llega. Hasta el 2026-11-02 era una sonda de blackbox a `/healthz` en el loopback de
midgard; en nidavellir ese puerto no sale del host.

**Zitadel en nidavellir** (Hive, ADR-0029). En `rules/hive-alertas.yml`:

- **`ZitadelExternoCaido`**: `https://hive-auth.higerotech.com/debug/healthz` no responde `ok` desde fuera
  (job `zitadel_externo`). No salta sin ruta en la casa, porque ya avisa `HogarSinRuta`.
- **`ZitadelRespaldoAtrasado`** (más de 26 h sin éxito), **`ZitadelRespaldoFallido`** (la última pasada dejó
  `hive_idp_respaldo_resultado` a 0) y **`ZitadelRespaldoSinMetricas`**. Leen `hive_idp_respaldo.prom`, que el
  respaldo de Hive escribe en el directorio de Thor de nidavellir (job `hive_idp_respaldo`).
- Que nidavellir entero no responda lo dice `ThorSinMetricas`, con su etiqueta `host`.

**Los eventos de seguridad de Hive** (HIG-140, Gate 5). En nidavellir, `hive-seguridad.timer` de Hive cuenta cada
minuto en los logs de sus contenedores y escribe `hive_seguridad.prom` en el directorio de Thor (job
`hive_seguridad`). Qué cuenta cada evento, y la prueba que fija sus frases, está en
`docs/06-monitoring/eventos-de-seguridad.md` de Hive. El grupo `hive-seguridad` de `rules/hive-alertas.yml` avisa
por Nornas con la etiqueta `servicio: hive`:

| Alerta | Severidad | Cuándo |
|---|---|---|
| `HiveTokenRechazosRepetidos` | warning | 10 o más rechazos de `/oauth/token` en 10 min |
| `HiveTokenFrenado` | warning | El límite de `/oauth/token` frena a alguien |
| `HiveRutasDenegadas` | warning | 5 o más rutas denegadas en 10 min |
| `HiveClaveAnadida` | critical | Un cliente, o el operador por él, añade una clave de firma (HIG-259 de Hive) |
| `HiveWebhookRechazado` | warning | Un aviso al webhook sin firma de Meta o una verificación con el `verifyToken` equivocado |
| `HiveBotEnError` | critical | Meta rechaza el token de un bot, que pasa a ERR |
| `HiveDependenciaFallando` | critical | Hive no puede usar Andvari, Bifröst o MongoDB: fallos en cada ventana de 5 min durante 6 min |
| `HiveSeguridadSinMetricas` | warning | 10 min sin el fichero o con el contador parado; no salta con nidavellir entero caído |
| `HiveSeguridadContenedorSinLeer` | warning | 15 min sin poder leer el log de un contenedor |

Los umbrales salen de la pasada de prueba del 2026-11-16 sobre 48 h de producción: 4 rechazos de `/oauth/token` y
ningún otro evento. Lo que en uso normal no pasa nunca avisa a la primera, y los rechazos de tokens, que sí pasan,
avisan cuando se repiten. `HiveDependenciaFallando` coincide con `BifrostCaido` o `ServicioDePlataformaCaido` cuando
el contenedor está caído; lo que añade es el caso en que el contenedor está sano y Hive no puede usarlo.

Odín muestra los contadores en el dashboard **«Hive · seguridad»** (`grafana/dashboards-hive/hive-seguridad.json`,
carpeta Hive). Va en su propio directorio porque el proveedor de ficheros de Grafana recorre los subdirectorios, y
dentro de `grafana/dashboards/` lo cargaría también el de Heimdall.

Sin respuesta legible de `bao status` no se publica el sello: un 0 diría que está abierto.

**El túnel PIA (ADR-0009).** Con `pia-tunel.service` en marcha, Thor lee `/run/yggdrasil-pia/estado` y publica:

- `yggdrasil_pia_tunel_up`: si el túnel responde.
- `yggdrasil_pia_desvio_activo`: si los equipos de `PIA_MACS` salen por el túnel.
- `yggdrasil_pia_equipos`: cuántos equipos hay configurados.
- `yggdrasil_pia_handshake_timestamp_seconds`: el último handshake con PIA.
- `yggdrasil_pia_region_info{region}`: la región del túnel.

Un estado ilegible no publica nada. Avisan dos alertas warning:

- **`TunelPiaSinDesvio`:** hay equipos configurados, pero salen directo, durante 5 min.
- **`TunelPiaCaido`:** la unidad, que está en la lista por defecto de `THOR_UNIDADES`, lleva 5 min parada.

Detalle del túnel en `deploy/host/README.md`.

Para la revisión a 30 días de la ADR-0009, Thor publica además estos contadores:

- `yggdrasil_pia_sondas_total` y `yggdrasil_pia_sondas_perdidas_total`: solo cuentan con el desvío activo.
- `yggdrasil_pia_rtt_ms`.
- `yggdrasil_pia_levantamientos_total` y `yggdrasil_pia_rechazos_total`.

**Revisiones programadas de decisiones.** `bootstrap-midgard.sh` instala `revisar-adr-0009.sh` y su temporizador
`yggdrasil-revision-adr-0009.timer`, que se ejecuta el 2026-11-20 a las 09:00 (Caracas), con `Persistent`.

- Lee 30 días de Mimir, propone mantener la Fase 1, pasar a la Fase 2 o revertir, y lo manda por ntfy.
- También lo guarda en `/var/lib/yggdrasil-revisiones/`.
- Para verlo antes, sin efectos: `sudo /usr/local/sbin/revisar-adr-0009.sh`.
- Seguimiento en la issue #88.

La salida de `smartctl` lleva el número de serie del disco: se guarda en
`/var/cache/yggdrasil-thor` (0700), fuera del directorio que se sirve. El recolector escribe con `mv`
atómico y el contenedor monta el **directorio**, no el fichero (ver la 0.5.7).

Comprobación: `curl -s http://<IP de thor en yggdrasil_heimdall>:9471/host.prom` o, en Mimir,
`up{job="thor"}`. Pruebas: `bash deploy/cd/tests/prueba-thor.sh` y
`promtool test rules deploy/prometheus/tests/thor-alertas.test.yml`.

### Saga desde nidavellir (ADR-0008 1.1.0)

hive emite sus trazas desde nidavellir a `saga:4318`. Allí `saga` es un relé que reenvía a la puerta de Saga en
midgard (`yggdrasil-saga-puerta`, que llega con el despliegue de este repo). El relé se instala a mano, una vez.
nidavellir no tiene un clon de este repo, así que el fichero llega por `scp` y vive en `/srv/apps/yggdrasil-saga/`:

```bash
# desde el equipo con el clon
scp -i ~/.ssh/id_ed25519_hgtech001 deploy/nidavellir/saga-rele.yml jalcala@192.168.10.2:/tmp/saga-rele.yml
# en nidavellir
sudo install -D -m 0644 /tmp/saga-rele.yml /srv/apps/yggdrasil-saga/saga-rele.yml && rm /tmp/saga-rele.yml
sudo docker compose -f /srv/apps/yggdrasil-saga/saga-rele.yml -p yggdrasil-saga up -d
```

Para cambiar la imagen se repiten los tres pasos. `yggdrasil-saga-rele` está en `THOR_CONTENEDORES` de nidavellir
(«Thor en otro host», abajo): si cae, `ServicioDeHostCaido` lo nombra.

Comprobar desde nidavellir: `nc -zv 192.168.10.1 4318` conecta, y los logs de hive dejan de decir `saga`. Desde
otra máquina de la LAN, el mismo `nc` conecta pero socat cierra en el acto.

### Loki desde nidavellir (ADR-0013)

Loki guarda 90 días de logs de Hive y de su plataforma, y se consulta desde Odín (datasource «Loki»). Los manda Gná
(Grafana Alloy) desde nidavellir a la puerta de Loki en midgard (`yggdrasil-loki-puerta`, que solo acepta a
nidavellir). Gná no monta el socket de Docker: lo lee a través de `yggdrasil-gna-docker`, un proxy que solo deja
listar contenedores, inspeccionarlos y leer sus logs.

**En midgard, una vez.** Loki escribe en el SSD, en un directorio que hay que crear antes de que arranque. Lo hace
`bootstrap-midgard.sh` (paso 5f2); a mano:

```bash
sudo install -d -o 10001 -g 10001 -m 0750 /srv/rapido/loki
```

El receptor aplica los cambios del compose en el despliegue *siguiente* al que los trae. Tras la release que añade
Loki, hay que levantarlo a mano, o el vigía de servicios avisará de que falta. El job y las alertas de Mimir sí
llegan con la release, porque `sync-net` lo recarga:

```bash
cd /srv/apps/yggdrasil/deploy
sudo env IMAGE_TAG=sha-<7> docker compose -f docker-compose.cd.yml -p yggdrasil up -d --no-deps loki loki-puerta
sudo env IMAGE_TAG=sha-<7> docker compose -f docker-compose.cd.yml -p yggdrasil restart odin
```

Odín necesita el `restart`: Grafana solo lee el provisioning al arrancar, y su compose no cambia, así que ni el
despliegue ni el `up -d` lo recrean. Sin él, el datasource «Loki» no aparece. En el log de Odín debe salir
`inserting datasource from configuration` con `name=Loki`. Pasa lo mismo con cualquier datasource nuevo que llegue
por un directorio ya montado.

**En nidavellir, una vez.** No tiene un clon del repo: los ficheros llegan por `scp` y viven en
`/srv/apps/yggdrasil-gna/`.

```bash
# desde el equipo con el clon
scp -i ~/.ssh/id_ed25519_hgtech001 deploy/nidavellir/gna.yml deploy/nidavellir/gna/config.alloy jalcala@192.168.10.2:/tmp/
# en nidavellir
sudo install -D -m 0644 /tmp/gna.yml /srv/apps/yggdrasil-gna/gna.yml
sudo install -D -m 0644 /tmp/config.alloy /srv/apps/yggdrasil-gna/gna/config.alloy
rm /tmp/gna.yml /tmp/config.alloy
sudo docker compose -f /srv/apps/yggdrasil-gna/gna.yml -p yggdrasil-gna up -d
```

Para cambiar la configuración o la imagen se repiten los pasos. `yggdrasil-gna` y `yggdrasil-gna-docker` van en
`THOR_CONTENEDORES` de nidavellir («Thor en otro host», abajo): si caen, `ServicioDeHostCaido` los nombra. Si Gná sigue
en marcha pero no entrega, avisa `LokiSinLogs` en 2 h.

Comprobar:
- En nidavellir, `docker logs yggdrasil-gna` sin errores, y `docker logs yggdrasil-gna-docker` sin `blocked request`.
- En Odín, Explore con el datasource Loki: `{host="nidavellir"}` muestra los contenedores de Hive, de Andvari, de
  Bifröst y de Hermod, y ninguno más.
- En Mimir, `up{job="loki"}` vale 1 y `loki_distributor_lines_received_total` crece.

### La puerta de Vanaheim (HIG-273)

El Pi de Vanaheim consulta Mimir (9090) y envía sus registros a Loki (3101) por `yggdrasil-puerta-vanaheim`, un nginx que
solo admite la IP de `VANAHEIM_EMISOR`. Todo lo demás recibe 403.

**En midgard, una vez, antes de la release.** Añadir la IP del Pi al `.env`, que solo lee `deploy`:

```bash
cd /srv/apps/yggdrasil/deploy
sudo grep -c '^VANAHEIM_EMISOR=' .env                  # 0: aún no está
sudo tail -c1 .env | od -An -c                         # \n: si no, la línea nueva se pegaría a la última clave
echo "VANAHEIM_EMISOR=<IP del Pi>" | sudo tee -a .env > /dev/null
```

La release cambia el Compose, así que el receptor lo aplica dos veces en el mismo despliegue y la segunda levanta la puerta
sola. En esa segunda pasada **Mimir se recrea** (red nueva, topes de consulta y 768 MB): falta alrededor de un minuto de
métricas. En la 0.5.44 hubo que hacerlo a mano, porque el receptor aún no lo hacía (HIG-330). El vecino fijo
del Pi va aparte, con `install-host.sh` y `dhcp-broadcast` (`deploy/host/README.md`).

Comprobar:
- Desde el Pi, `curl -s -o /dev/null -w '%{http_code}' 'http://<IP de midgard>:9090/api/v1/query?query=up'` da 200.
- Desde otro equipo de la LAN, el mismo comando da 403.
- `docker logs yggdrasil-puerta-vanaheim` dice «solo entra VANAHEIM_EMISOR» y lista los rechazos, con la IP de quien los
  hizo. Si todos salen con la misma IP de Docker, midgard está cambiando el origen y la puerta no distingue al Pi.

El que envíe registros tiene que mandar JSON sin comprimir (`Content-Type: application/json`): con gzip o en el formato
binario de Loki, el que usan Alloy y Promtail, la puerta contesta 403. Con más de unos 2 MB
en vuelo contesta 500, y con más de 64 envíos a la vez, 429: hay que reintentar.

De las consultas pasan las sencillas: una métrica con etiquetas exactas y, como mucho, `rate`, `increase` o
`avg|max|min_over_time` de hasta 1 h. Para algo más complejo, una regla de grabación en `deploy/prometheus/rules/` y que
el Pi lea su resultado.

**Cerrarla o volver atrás.** Para cerrarla, vaciar `VANAHEIM_EMISOR` y recrearla con el tag desplegado:

```bash
sudo env IMAGE_TAG=sha-<7> docker compose -f docker-compose.cd.yml -p yggdrasil up -d --no-deps puerta-vanaheim
```

Si se vuelve a una versión anterior a la puerta, compose no la quita y sigue publicada:
`docker rm -f yggdrasil-puerta-vanaheim`.

### El MQTT de Fenrir: cuenta y certificado (HIG-344, HIG-365)

Fenrir publica desde nidavellir por el puerto 8883, con TLS (ADR-0016). Ratatosk lo abre si hay certificado en
`/etc/yggdrasil-mqtt/servidor` y `MQTT_FRIGATE_PASSWORD` en el `.env`; si falta algo, arranca solo con el 1883 y a Nornas
no le afecta. El usuario `frigate` solo existe en el 8883 y solo puede publicar en `frigate/#`.

**Contraseña.** Esto pone una nueva, sin mostrarla. Se hizo el 2026-12-27, para no reutilizar la de septiembre; sirve para
rotarla:

```bash
sudo bash -c '
set -euo pipefail
cd /srv/apps/yggdrasil/deploy; umask 077
antes=$(grep "^MQTT_FRIGATE_PASSWORD=" .env | sha256sum)
T=$(openssl rand -hex 24); [ ${#T} -eq 48 ]
n=$(mktemp .env.XXXXXX); trap "rm -f $n" EXIT
{ grep -v "^MQTT_FRIGATE_PASSWORD=" .env; echo "MQTT_FRIGATE_PASSWORD=$T"; } > "$n"
chown --reference=.env "$n"; chmod --reference=.env "$n"; mv "$n" .env
[ "$antes" != "$(grep "^MQTT_FRIGATE_PASSWORD=" .env | sha256sum)" ] && echo cambiada'
```

Para que valga hay que recrear Ratatosk (lo hace cada release) y poner la misma en Fenrir.

**Certificado, una vez, antes de la release.** `yggdrasil-mqtt-tls.sh` crea una autoridad propia de 10 años y un
certificado de 2 años para la IP LAN de midgard:

```bash
sudo install -m 0755 deploy/cd/yggdrasil-mqtt-tls.sh /usr/local/sbin/
sudo yggdrasil-mqtt-tls.sh crear
```

El fichero que necesita Fenrir es `/etc/yggdrasil-mqtt/ca/ca.crt`, que es público; allí se llama `plataforma-ca.crt`.
`ca.key` no sale de midgard: ni al contenedor, ni a git, ni al respaldo del NAS.

**Después de la release:**

```bash
sudo yggdrasil-mqtt-tls.sh estado                                 # «sirve este certificado»
docker logs yggdrasil-mosquitto 2>&1 | grep 'ratatosk:'           # «8883 con TLS abierto para frigate»
```

Cuando responda, añadir `THOR_CERTIFICADOS="ratatosk=<IP LAN de midgard>:8883"` a `/etc/default/yggdrasil-thor`. Thor mira
el certificado que sirve el broker, no el fichero.

**Renovar**, cuando avise `CertificadoPorCaducar` (30 días antes) o si cambia la IP de midgard:

```bash
sudo yggdrasil-mqtt-tls.sh renovar
```

Reinicia el broker, que tarda unos segundos, y comprueba que sirve el nuevo; si no, vuelve al anterior y termina con error.
Nornas y Fenrir se reconectan solos y no hay que copiarles nada.

**Si se pierde o se filtra `ca.key`**, o cuando la autoridad esté por caducar (el script se niega a emitir un certificado que
dure más que ella): mover `/etc/yggdrasil-mqtt` a otro sitio, `crear`, recrear Ratatosk
(`sudo -u deploy docker compose up -d --force-recreate ratatosk`, como en un despliegue manual) y copiar el `ca.crt` nuevo a
Fenrir. Hasta entonces Fenrir sigue grabando, pero no publica.

Pruebas: `bash deploy/mosquitto/tests/prueba-ratatosk.sh`.

### Thor en otro host (nidavellir)

Thor corre igual en un host sin el Compose de Yggdrasil (ADR-0007 1.1.0). Allí no hay contenedor `thor` ni
red `heimdall`: `host.prom` lo sirve `yggdrasil-thor-http.service` (busybox httpd) en el puerto 9471 de
la LAN. Solo admite a midgard, con `IPAddressAllow` en la propia unidad. Mimir lo recoge en el job `thor`
con la etiqueta `host`.

Instalación, con `smartmontools` ya instalado:

```sh
sudo install -m 0755 deploy/cd/yggdrasil-thor.sh /usr/local/sbin/yggdrasil-thor.sh
sudo install -m 0644 deploy/cd/yggdrasil-thor.service deploy/cd/yggdrasil-thor.timer \
    deploy/cd/yggdrasil-thor-http.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now yggdrasil-thor.timer yggdrasil-thor-http.service
```

La configuración de nidavellir, con los discos por `by-id` (llevan el número de serie: no van al repositorio):

```sh
# /etc/default/yggdrasil-thor (root, 644)
THOR_DISCOS="/dev/disk/by-id/ata-ADATA_SU650_<serie> /dev/disk/by-id/nvme-<modelo>_<serie>"
THOR_PUNTOS="/ /srv/medios/nvme"
THOR_WANS=""
THOR_UNIDADES="docker.service cd-receiver.service smartmontools.service yggdrasil-thor.timer hive-idp-vigia.timer hive-idp-respaldo.timer"
THOR_CONTENEDORES="cd-socket-proxy deploy-service-tunnel bragi bragi-tunel hive-idp hive-idp-db hive-idp-login hive-idp-proxy hive-idp-tunel hive-idp-tunel-replica andvari-openbao bifrost-nats hermod-rabbitmq hive-api hive-webhook hive-ingest hive-docs hive-tunel hive-tunel-replica hive-portal hive-classifier hive-coordinator hive-responder hive-evaluator hive-notifier yggdrasil-saga-rele yggdrasil-gna yggdrasil-gna-docker"
THOR_TUNELES="hive-tunel hive-tunel-replica hive-idp-tunel hive-idp-tunel-replica"
```

- Los `hive-idp*` son Zitadel (Hive, `deploy/idp`). Con ellos en la lista, `ServicioDeHostCaido` avisa del
  contenedor concreto que cae; `ZitadelExternoCaido` solo dice que no se llega desde fuera.
- Desde la fase 2 de ADR-0012 (2026-11-02), Hive, Andvari, Bifröst y Hermod corren aquí, con la misma lista que
  tenían en midgard. `yggdrasil-saga-rele` entra el 2026-11-03, y
  `yggdrasil-gna` y `yggdrasil-gna-docker` con Loki (ADR-0013). Los `morocota-*` no están: morocota tiene su propia
  vigilancia.
- `THOR_TUNELES` son los que tienen réplica. Thor les pregunta en el puerto 20241, el que cloudflared usa por defecto
  en un contenedor; `bragi-tunel` y `deploy-service-tunnel` lo cambian y no se pueden añadir así.
- `deploy-service-tunnel` (túnel de `deploy.higerotech.com`, `/srv/apps/deploy-tunnel`) entra en la lista
  el 2026-11-03, cuando pasa a nidavellir. En midgard no se vigilaba.

- `THOR_WANS=""` (vacía, no ausente): nidavellir no tiene `wan-balancer`. Sin ella publicaría las dos WAN fuera
  de la ruta.
- **Un host nuevo** necesita, además, su target en `prometheus/prometheus.yml` (job `thor`, con `labels: {host: …}`)
  y su IP en la reserva DHCP de midgard. El filtro de la unidad lleva la IP de midgard.

Comprobación desde midgard: `curl -s http://192.168.10.2:9471/host.prom | head`. Desde otro equipo de la LAN
no debe responder.

### Thor en una Raspberry Pi (nodepi, HIG-269)

`nodepi` es una Raspberry Pi 3 Model B (1 GB de RAM, Raspberry Pi OS 12 de 64 bits, sin escritorio), conectada
solo por cable y con su IP en la reserva DHCP de midgard. Thor corre igual que en nidavellir, servido por
`yggdrasil-thor-http.service` en el puerto 9471, con tres diferencias:

- **Sin discos SMART.** La tarjeta SD no tiene SMART: `THOR_DISCOS=""` (vacía, no ausente) no publica ningún disco.
- **La temperatura sale de `cpu_thermal`.**
- **La salud de la placa.** Lo que mata a una Pi es la subtensión, que corrompe la SD, y el calor:
  - `yggdrasil_subtension_activa`: la alarma de `rpi_volt`;
  - `yggdrasil_subtension_eventos_15m`: los `Undervoltage detected` del kernel en 15 min;
  - `yggdrasil_cpu_limitada`: los bits 1 a 3 del momento de `vcgencmd get_throttled`.

  Avisan `HostSubtension` y `CpuCaliente`.

Instalación, con `busybox` (ya viene en Raspberry Pi OS):

```sh
sudo install -m 0755 deploy/cd/yggdrasil-thor.sh /usr/local/sbin/yggdrasil-thor.sh
sudo install -m 0644 deploy/cd/yggdrasil-thor.service deploy/cd/yggdrasil-thor.timer \
    deploy/cd/yggdrasil-thor-http.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now yggdrasil-thor.timer yggdrasil-thor-http.service
```

```sh
# /etc/default/yggdrasil-thor (root, 644)
THOR_DISCOS=""
THOR_PUNTOS="/"
THOR_WANS=""
THOR_UNIDADES="ssh.service yggdrasil-thor.timer yggdrasil-actualizar.timer"
```

La actualización semanal se instala como en nidavellir, con su propio drop-in de hora
(`yggdrasil-actualizar-nodepi.conf`, domingos a las 03:50) y `ACT_HOST=nodepi` más `ACT_LIMPIAR_DOCKER=0` en
`/etc/default/yggdrasil-actualizar`.

**Hardware al incorporarla (2026-12-25):**
- **Subtensión:** registró 18 caídas en sus primeros 33 minutos. Necesita una fuente de 5,1 V y 2,5 A.
- **Calor:** llegó a 81,7 °C con la frecuencia limitada mientras instalaba paquetes. Conviene un disipador.

## Corriente: apagar nidavellir en un apagón (ADR-0014, fase 2)

El UPS de los dos hosts no tiene puerto de datos. `yggdrasil-corriente.timer` ejecuta cada 30 s
`yggdrasil-corriente.sh` en los dos hosts. Cada uno deduce el apagón por su cuenta, como Thor: ningún canario
(enchufado a la pared) responde y el testigo (en el UPS) sí. El testigo de cada host es el otro host (ADR-0014
1.2.0). Lo que hace cada uno depende de su `/etc/default/yggdrasil-corriente`:

| Host | Papel | Variables |
|---|---|---|
| nidavellir | `systemctl poweroff` tras 5 min de apagón seguido, para alargar la batería | `CORRIENTE_APAGAR_TRAS_S=300` |
| midgard | al volver la luz, 2 min estable, despierta a nidavellir por Wake-on-LAN si no responde (3 intentos) | `CORRIENTE_DESPERTAR_MAC`, `_IP`, `_BROADCAST` |

**Salvaguardas**
- Sin canarios o sin testigo, no hace nada.
- Con el testigo mudo no concluye nada y conserva el estado.
- nidavellir no se apaga si arrancó hace menos de 10 min (`CORRIENTE_ARRANQUE_MIN_S`).
- midgard solo despierta a nidavellir tras un apagón. Un nidavellir apagado a mano sigue apagado.
- midgard nunca se apaga solo (fase 3).

**Modo `observar` por defecto.** El script solo registra en el journal lo que haría:

```sh
journalctl -u yggdrasil-corriente --since -7d | grep -E 'apagón|apagaría|despertaría|vuelve la luz'
```

Pasar a `CORRIENTE_MODO=actuar` es decisión de Jeremi, cuando la fase 1 lleve un tiempo sin falsos avisos. Antes
conviene tener un segundo canario (ADR-0014 1.2.0).

```sh
# /etc/default/yggdrasil-corriente (root, 600), en los dos hosts; los mismos canarios que Thor
CORRIENTE_CANARIOS="enchufe-sala=<ip> enchufe-cocina=<ip>"
CORRIENTE_TESTIGO="<ip del otro host>"           # midgard: nidavellir; nidavellir: midgard
CORRIENTE_MODO=observar
# solo en nidavellir
CORRIENTE_APAGAR_TRAS_S=300
# solo en midgard
CORRIENTE_DESPERTAR_MAC="<mac de enp3s0 de nidavellir>"
CORRIENTE_DESPERTAR_IP="<ip de nidavellir>"
CORRIENTE_DESPERTAR_BROADCAST="<difusión de la LAN>"
```

**Wake-on-LAN en nidavellir.** netplan deja `enp3s0` con `Wake-on: d`. `yggdrasil-wol@enp3s0.service` lo pone en
`g` (paquete mágico) en cada arranque, sin tocar netplan. Además, en la BIOS hay que activar el arranque por la
tarjeta de red (Wake on LAN o «Power On by PCI-E») y desactivar ErP. Comprobación: `ethtool enp3s0 | grep Wake-on`
debe decir `g`.

Instalación (los dos hosts; `yggdrasil-wol@` solo en nidavellir):

```sh
sudo install -m 0755 deploy/cd/yggdrasil-corriente.sh /usr/local/sbin/
sudo install -m 0644 deploy/cd/yggdrasil-corriente.service deploy/cd/yggdrasil-corriente.timer /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now yggdrasil-corriente.timer
# nidavellir
sudo install -m 0644 deploy/cd/yggdrasil-wol@.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now yggdrasil-wol@enp3s0.service
```

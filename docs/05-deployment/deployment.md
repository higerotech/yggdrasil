# Despliegue — Yggdrasil en midgard

* **Estado:** review
* **Fecha:** 2026-10-19 (revisado el 2026-11-03: midgard despliega con el reconciliador, el túnel pasa a nidavellir; el 2026-12-06: tablet T11620-6; el 2026-12-27: cambios del Compose)
* **Decisores:** Jeremi
* **Fase AI-DLC:** 05-deployment
* **Versión:** 0.2.2
* **Gate:** 4
* **Entorno objetivo:** midgard (Ubuntu Server 24.04, i3-3240, 8 GB; router dual-WAN de la casa), un único entorno: no hay staging
* **Estrategia de release:** GitFlow; cada merge en `main` lleva tag `vX.Y.Z` y despliega solo, por SHA, con healthcheck y rollback (ADR-0005). Releases pequeñas y frecuentes (27 tags entre el 2026-09-05 y el 2026-10-19)
* **ADRs relacionadas:** ADR-0002 (placement), ADR-0003 (red), ADR-0005 (despliegue continuo), ADR-0006 (Ratatosk y Nornas), ADR-0007 (Hlidskjalf)

## Qué formaliza este documento

Yggdrasil se despliega de forma continua desde la `v0.4.0` (2026-09-05): esa release abrió Gate 3
y su primer despliegue automático fue la prueba TA-01. Desde entonces han entrado en producción
23 releases más sin que la fase 05 tuviera documento ni gate. Este documento recoge **cómo se
despliega de verdad** —leído de `deploy/cd/`, `deploy/scripts/` y los workflows, no de memoria—,
dónde corre cada pieza, qué hacer cuando algo sale mal y qué controles del pipeline existen y
cuáles no. Es la evidencia de Gate 4 (`.ai-dlc/gates/gate-4-deployment.md`).

## 1. Dónde corre cada cosa (C4 Deployment)

```mermaid
C4Deployment
    title Despliegue de Yggdrasil — midgard, GitHub y la casa
    Deployment_Node(github, "GitHub", "SaaS") {
        Container(actions, "GitHub Actions", "validar-configs, build, gitflow-guard", "Valida en cada PR; construye en cada push a main")
        ContainerDb(ghcr, "GHCR", "registro OCI", "yggdrasil-sleipnir y yggdrasil-sync, tag sha-7")
    }
    Deployment_Node(cf, "Cloudflare Tunnel", "deploy.higerotech.com, conector en nidavellir") {
        Container(hook, "Webhook workflow_run", "HTTPS, firma HMAC", "Va al receptor de nidavellir; a midgard ya no llega")
    }
    Deployment_Node(midgard, "midgard", "Ubuntu Server 24.04, Docker + Compose") {
        Deployment_Node(systemd, "systemd (host)", "unidades y temporizadores") {
            Container(receptor, "cd-receiver", "despliegue-continuo, reconciliador cada 300 s", "pull, up -d, healthcheck, rollback")
            Container(balancer, "wan-balancer", "bash, cada 5 s", "Multipath wan1/wan2 por mayoria TCP")
            Container(watchdog, "wan-watchdog.timer", "bash, cada minuto", "Ruta main, DNS, reconcilia sondas")
            Container(thorsh, "yggdrasil-thor.timer", "bash, cada minuto", "Escribe host.prom")
            Container(vigia, "yggdrasil-vigia-servicios.timer", "bash, cada minuto", "Aviso directo a ntfy")
            Container(respaldo, "yggdrasil-respaldo.timer", "bash, 22:30 Caracas", "tar de volumenes y despliegue al NAS")
            Container(arranque, "yggdrasil-arranque.service", "bash, al arrancar", "compose up -d con el tag del receptor")
        }
        Deployment_Node(hostnet, "network_mode host", "escuchan en docker0 172.17.0.1") {
            Container(blackbox, "Huginn y Muninn", "blackbox_exporter :9115", "ICMP y TLS con IP de origen por WAN")
            Container(sleipnir, "Sleipnir", "CLI de Ookla + httpd :9469", "Throughput, una WAN cada 3 h")
            Container(synchost, "sync-host", "yggdrasil-sync, un solo uso", "checkout del SHA, render, recarga blackbox")
        }
        Deployment_Node(heimdallnet, "red yggdrasil_heimdall", "bridge interno, sin puertos salvo los publicados en la IP LAN") {
            Container(mimir, "Mimir", "Prometheus :9090", "TSDB 30 d, reglas")
            Container(gjallarhorn, "Gjallarhorn", "Alertmanager :9093", "Rutas, inhibicion, webhook")
            Container(odin, "Odin", "Grafana, LAN :3000", "Dashboard y health_url")
            Container(ratatosk, "Ratatosk", "Mosquitto, LAN :1883 y :8883 TLS", "Bus MQTT con ACL")
            Container(nornas, "Nornas", "Node-RED, LAN :1880", "Flujo Heimdall, ntfy, Hlidskjalf")
            Container(thor, "Thor", "httpd :9471", "Sirve host.prom a Mimir")
            Container(syncnet, "sync-net", "yggdrasil-sync, un solo uso", "Recarga Mimir y Gjallarhorn")
        }
    }
    Deployment_Node(nas, "NAS", "NFS /mnt/nas/respaldos") {
        ContainerDb(archivo, "yggdrasil-UTC.tar.gz", "14 archivos, 700/600", "Volumenes, deploy con .env, config del router")
    }
    Deployment_Node(tablet, "Tablet T11620-6 en la pared", "Android 16, WebView 140, Wi-Fi") {
        Container(hlidskjalf, "Hlidskjalf", "APK kiosco", "GET /hlidskjalf/ y /resumen con Bearer de lectura")
    }
    System_Ext(isp1, "Servitel (wan1)", "1000/1000 Mbps")
    System_Ext(isp2, "NetUno (wan2)", "400/400 Mbps, adaptador USB")
    System_Ext(ntfy, "ntfy", "Tema privado de la casa")
    Rel(actions, ghcr, "push imagenes", "sha-7")
    Rel(actions, hook, "workflow_run firmado", "HTTPS")
    Rel(receptor, actions, "consulta el ultimo run correcto de build", "API de GitHub, cada 300 s")
    Rel(receptor, ghcr, "pull", "anonimo")
    Rel(synchost, github, "git fetch y checkout", "HTTPS")
    Rel(mimir, blackbox, "scrape", "host.docker.internal:9115")
    Rel(mimir, thor, "scrape", "thor:9471")
    Rel(blackbox, isp1, "sondea", "source wan1")
    Rel(blackbox, isp2, "sondea", "source wan2")
    Rel(nornas, ntfy, "push de alertas", "HTTPS")
    Rel(vigia, ntfy, "aviso directo", "HTTPS")
    Rel(respaldo, archivo, "escribe y verifica sha256", "NFS")
    Rel(hlidskjalf, nornas, "resumen", "HTTP LAN + Bearer")
    UpdateLayoutConfig($c4ShapeInRow="3", $c4BoundaryInRow="2")
```
*Eje estructura · fase 05 · evidencia Gate 4. Fuentes: `deploy/docker-compose.yml`, `docker-compose.cd.yml`, `deploy/cd/*.service|*.timer`, `deploy/host/*.service|*.timer`, ADR-0005.*

Notas de la topología:

- **Un solo host.** Todo lo de Yggdrasil corre en midgard; GitHub solo construye y avisa. No hay
  entorno de pruebas intermedio: la primera ejecución de un cambio en producción es el propio
  despliegue, y por eso las pruebas con dobles del CI (`docs/04-testing/inventario-pruebas.md`) y
  la vista previa de la tablet son el único colchón.
- **midgard despliega sin webhook desde el 2026-11-03.** El conector del túnel de
  `deploy.higerotech.com` pasó a nidavellir (contenedor `deploy-service-tunnel`,
  `/srv/apps/deploy-tunnel`), cuyo receptor despliega bragi y morocota. El receptor de midgard ya no
  recibe nada de fuera. Su reconciliador (ADR-0011 de `despliegue-continuo`, modo `desplegar`, con token
  de solo lectura) consulta cada 300 s el último run correcto de `build` de cada app y encola lo que
  falte. Un webhook de yggdrasil que llegue a nidavellir se ignora: «no esta en el inventario». El
  contenedor parado en midgard es la vuelta atrás (ADR-0012, revisión del 2026-11-03).
- **Dos regímenes de red** (ADR-0003): las sondas y `sync-host` en host-mode, ligadas a la IP de
  docker0; el resto en `yggdrasil_heimdall`, con solo 3000, 1880, 1883 y 8883 publicados en la IP LAN.
- **Lo que no despliega el receptor**: `deploy/host/` (router: balanceador y guardián) se instala
  con `install-host.sh`; las unidades de `deploy/cd/` (arranque, respaldo, vigía, Thor) y el certificado del MQTT las instala
  `bootstrap-midgard.sh` una vez, y **no se actualizan solas** con cada release: un cambio en esos
  scripts exige volver a ejecutar el bootstrap o `install-host.sh` en midgard (ver §3.5).

## 2. El pipeline, tal como está escrito

```mermaid
flowchart TD
    subgraph PR["Pull request hacia develop (o release/hotfix hacia main)"]
        A["Push a la rama"] --> B["validar-configs.yml"]
        B --> C1["configs: render, compose config, promtool check y test, intervalos.py, amtool, blackbox, node --check, suites Node, JSON y flujo, montaje, build sleipnir y sync, ShellCheck"]
        B --> C2["guardian: sandbox del guardián, quórum TCP, Thor, vigía, Sleipnir"]
        B --> C3["hlidskjalf: APK, ShellCheck, vista previa"]
        B --> C4["secretos: gitleaks sobre todo el historial"]
        B --> C5["imagenes: Trivy config e image (informe, no bloquea)"]
        C1 --> G{"¿todo verde?"}
        C2 --> G
        C3 --> G
        C4 --> G
        G -- no --> X["El PR no se puede fusionar"]
        G -- sí --> M["Merge en develop"]
    end
    M --> R["release/X.Y.Z o hotfix/X.Y.Z → PR hacia main"]
    R --> GG["gitflow-guard: origen develop, release/* o hotfix/*, sin forks"]
    GG --> MM["Merge en main + tag vX.Y.Z"]
    subgraph BUILD["build-and-push.yml (push a main)"]
        MM --> E{"¿ya existe ghcr sha-7 de este commit?"}
        E -- sí --> E1["No reconstruye (0.5.12)"]
        E -- no --> E2["buildx + push yggdrasil-sleipnir y yggdrasil-sync, tags sha-7 y latest"]
        E1 --> W["workflow_run success"]
        E2 --> W
    end
    W --> H["Reconciliador del cd-receiver de midgard: cada 300 s consulta el último run correcto de build y encola su SHA (el webhook va a nidavellir desde el 2026-11-03)"]
    subgraph MIDGARD["cd-receiver en midgard (apps.yml: compose_file deploy/docker-compose.cd.yml, rollback: true)"]
        H --> P["docker compose pull con IMAGE_TAG=sha-7"]
        P --> U["docker compose up -d (con el Compose del checkout ANTERIOR)"]
        U --> SH["sync-host: git checkout SHA, render.sh --sin-recarga, marca deploy/.sync/rev, POST blackbox /-/reload"]
        SH --> SN["sync-net: POST mimir y gjallarhorn /-/reload"]
        U --> NI["nornas-init: espera .sync/rev == IMAGE_TAG e importa el flujo"]
        U --> CC{"¿cambió docker compose config?"}
        CC -- sí --> CC1["Segunda pasada: pull + up -d con el Compose nuevo"]
        CC1 --> HC
        CC -- no --> HC{"GET health_url Odín /api/health en ≤ 300 s"}
        HC -- 200 --> OK["ok: current_tag = sha-7, previous_tag = el anterior"]
        HC -- agotado --> RB["Rollback automático: pull + up -d con previous_tag y su Compose, guardado en memoria"]
        RB --> RB2["sync-host hace checkout del commit anterior: las configuraciones vuelven con él"]
    end
```
*Eje comportamiento · fase 05 · evidencia Gate 4. Fuentes: `.github/workflows/validar-configs.yml`, `build-and-push.yml`, `gitflow-guard.yml`, `deploy/cd/apps.yggdrasil.yml`, `deploy/sync/sync.sh`, `deploy/docker-compose.cd.yml`, ADR-0005.*

Lo que conviene saber del dibujo:

- **Qué bloquea y qué no.** Cuatro jobs del CI bloquean el PR; `imagenes` (Trivy) es informe con
  `--exit-code 0` y es el único que corre también el lunes a las 06:17 UTC. `gitflow-guard` es el
  status check obligatorio del ruleset de `main`.
- **Hasta 7 minutos de espera.** Sin webhook, el despliegue empieza en el siguiente ciclo del
  reconciliador que pase después de `RECONCILE_GRACE` (120 s) desde que acabó `build`: entre 2 y 7
  minutos tras el merge en `main`. Antes era inmediato.
- **Cambios en el Compose.** El receptor levanta el stack con el `docker-compose*.yml` del checkout
  anterior, porque `sync-host` actualiza el clon durante ese mismo despliegue. Desde el 2026-12-27
  (HIG-330, ADR-0012 de `despliegue-continuo`) compara la configuración antes y después y, si cambió,
  la aplica otra vez. Antes lo hacía un segundo lanzamiento de `build`, que dejó de servir cuando
  midgard pasó a desplegar por el reconciliador (2026-11-03).
- **Healthcheck parcial.** El receptor solo mira Odín (`health_url`, 300 s por el primer arranque
  de Grafana en el HDD). El resultado de `sync-host`, `sync-net` y `nornas-init` **no** cuenta: si
  el render falla, el despliegue sale `ok` y las sondas siguen con la configuración vieja. Se lee en
  `docker logs yggdrasil-sync-host` (§3.1).
- **Las configuraciones viajan con el SHA.** Un rollback del receptor vuelve al tag anterior y
  `sync-host` hace checkout de ese commit: reglas, plantillas y dashboard vuelven también
  (ADR-0005). Lo que **no** vuelve: los volúmenes de datos, `deploy/.env` y las unidades del host.

## 3. Runbook

Todo lo que sigue se ejecuta en midgard por SSH (`jalcala@midgard`), salvo que se indique. Ninguna
orden imprime secretos; las que tocan `.env` o `receiver.env` solo cuentan o comparan.

### 3.1 Comprobar un despliegue

```sh
curl -s http://127.0.0.1:9000/status | jq '.apps.yggdrasil'          # estado, current_tag, previous_tag
journalctl -u cd-receiver -n 50 --no-pager
docker logs yggdrasil-sync-host --tail 20 && docker logs yggdrasil-sync-net --tail 5
docker compose -f /srv/apps/yggdrasil/deploy/docker-compose.cd.yml -p yggdrasil ps
```

`sync-host` debe terminar en `listo` tras `checkout <sha>: <mensaje>` y `blackbox recargado`;
`sync-net` con `mimir recargado` y `gjallarhorn recargado`. Si Grafana recién migrada agota el
healthcheck con todos los contenedores `Up`, no es un fallo del stack (`deploy/cd/README.md:75-77`).

### 3.2 Volver a una versión anterior (rollback)

Tres caminos, del más limpio al de contingencia:

1. **Automático.** `rollback: true` en `apps.yml` (`deploy/cd/apps.yggdrasil.yml:15`): si Odín no
   responde `200` en 300 s, el receptor vuelve a `previous_tag`. No hay que hacer nada; comprobar
   con §3.1 que `current_tag` es el anterior y que `sync-host` hizo checkout de ese commit.
2. ~~**Relanzar el build del commit bueno**~~ (`gh run rerun <id>`, lo que se hizo en TA-01,
   `docs/04-testing/test-plan.md:222-223`). **Desde el 2026-11-03 ya no sirve en midgard.** El
   webhook del rerun va a nidavellir, que lo ignora. El reconciliador tampoco lo recoge: elige el run
   correcto **creado** más reciente, y un rerun conserva la fecha de creación del run original, que es
   anterior al de la release mala. Además, un commit que ya se intentó no se repite (regla 3 de la
   ADR-0011 de `despliegue-continuo`). Para volver atrás sin GitFlow, usa la contingencia de abajo.
3. **Por GitFlow.** Si lo que hay que deshacer es el cambio y no solo el despliegue:
   `hotfix/X.Y.Z` desde `main` con el `git revert`, PR hacia `main`, tag y back-merge a `develop`.
   Es el camino que deja CHANGELOG y tags coherentes.

Contingencia **sin receptor** (`deploy/cd/README.md:89-91`, `deploy/scripts/deploy.sh`): en
midgard, como `deploy`, `cd /srv/apps/yggdrasil/deploy && IMAGE_TAG=sha-<7> ./scripts/deploy.sh`
con un SHA ya publicado en GHCR. `deploy.sh` hace `git pull --ff-only`, `render.sh`, `pull`,
`build sleipnir` y `up -d --remove-orphans`: trae **la punta de `main`**, no el commit del tag,
así que solo sirve para redesplegar lo último, no para volver atrás. Para volver atrás sin
receptor hay que hacer `git checkout <sha>` a mano antes de `render.sh` y `up -d`.

Lo que un rollback **no** deshace: una migración de datos de Grafana (volumen `odin-datos`), un
cambio en `deploy/.env`, o las unidades del host. Para eso está §3.3.

### 3.3 Restaurar desde el respaldo del NAS

El respaldo nocturno (`deploy/cd/yggdrasil-respaldar.sh`, 22:30 hora de Caracas, `Persistent=true`)
deja en `/mnt/nas/respaldos/yggdrasil/yggdrasil-<UTC>.tar.gz.age`, cifrado, y su `.sha256` los seis volúmenes
(`mimir-datos`, `odin-datos`, `gjallarhorn-datos`, `nornas-datos`, `ratatosk-datos`,
`sleipnir-datos`), `despliegue.tar` (`/srv/apps/yggdrasil/deploy` **con `.env`** y los renderizados),
`yggdrasil.json` (la etiqueta del receptor) y `host/host.tar` (nftables, sysctl, netplan, `apps.yml`
y las unidades y scripts de WAN y Yggdrasil). Conserva los 14 más recientes y no borra nada si la
subida del día no verificó su suma.

Restauración (`deploy/cd/README.md:163-169`), con el stack parado:

```sh
cd /mnt/nas/respaldos/yggdrasil && sha256sum -c yggdrasil-<UTC>.tar.gz.age.sha256   # primero la suma
docker compose -f /srv/apps/yggdrasil/deploy/docker-compose.yml -p yggdrasil stop
# Hace falta la clave privada de age, que guarda Jeremi: no está en midgard ni en el NAS
umask 077; mkdir -p /tmp/restaurar
age -d -i <clave-privada> yggdrasil-<UTC>.tar.gz.age | tar -xz -C /tmp/restaurar   # deja /tmp/restaurar/r/
tar -C /var/lib/docker/volumes/yggdrasil_mimir-datos/_data --numeric-owner -xpf /tmp/restaurar/r/volumenes/mimir-datos.tar
# ...igual con odin-datos, gjallarhorn-datos, nornas-datos, ratatosk-datos y sleipnir-datos
# despliegue.tar va en /srv/apps/yggdrasil (contiene deploy/ con .env: mantener 0600 y dueño deploy)
sudo systemctl start yggdrasil-arranque.service             # converge el stack con el tag registrado
```

**Este procedimiento no se ha ejecutado nunca** sobre midgard ni sobre una máquina de prueba. Es
uno de los ítems abiertos de Gate 4: hasta que se ensaye, el respaldo es una promesa.

Avisos del respaldo: `OnFailure=` manda push inmediato y `yggdrasil-respaldo-vigia.timer` avisa a
las 08:00 si el último éxito tiene más de 26 h; Thor publica además
`yggdrasil_respaldo_ultimo_exito_timestamp_seconds{respaldo}` y `RespaldoAtrasado` dispara a las
30 h. Comprobación del canal: `sudo /usr/local/sbin/yggdrasil-respaldo-aviso.sh prueba`.

### 3.4 Arranque tras un corte de luz

midgard no tiene UPS (apagones del 2026-09-08, 09-15 y otros). `yggdrasil-arranque.service`
(`deploy/cd/yggdrasil-arranque.sh`) espera a que Docker acepte peticiones, lee `current_tag` de
`/var/lib/cd-receiver/yggdrasil.json` y ejecuta
`IMAGE_TAG=<tag> docker compose -f docker-compose.yml -p yggdrasil up -d --no-build` con el Compose
**base** (sin `sync-*`, que necesitan red hacia GitHub). Existe porque Docker no reaplica
`restart: unless-stopped` a un contenedor que quedó `exited` en un apagado sucio: en el reinicio
del 2026-09-08 Gjallarhorn no volvió (TA-13, v0.4.9).

Desde la ADR-0011, **Baldr** (`yggdrasil-baldr.service`) hace el protocolo tras cada arranque, en midgard y
en nidavellir:
1. espera a NTP y al NAS;
2. reintenta los montajes y las unidades `*-arranque` que fallaron;
3. arranca los contenedores que murieron durante el arranque;
4. relanza los jobs de `BALDR_JOBS` que corrieron antes de tiempo o fallaron;
5. a los 15 min, verifica las alertas.

El resultado llega por push y queda en `/var/lib/yggdrasil-baldr/resumen`. `yggdrasil-arranque` reintenta
además por su cuenta (`Restart=on-failure`): el 2026-10-24 y el 2026-10-28 falló porque Nornas aún no
estaba sano.

Tras un arranque:

```sh
cat /var/lib/yggdrasil-baldr/resumen                     # el parte de Baldr (también llega por push)
journalctl -u yggdrasil-baldr -b                         # el detalle de cada fase
sudo yggdrasil-baldr.sh verificar                        # revalidar a mano tras arreglar algo (sin push)
sudo /usr/local/sbin/wan-watchdog.sh --estado            # ruta main, DNS, cada WAN, IP de las sondas
```

Si el parte deja algo pendiente, `BaldrConPendientes` lo muestra también en Hlidskjalf durante 12 h.

Riesgo conocido: la enumeración USB del arranque puede dejar colgado el adaptador de `wan2`
(aceptado con vigilancia en Gate 3). Si `wan2` no vuelve, `WanCaida` lo detecta y la casa sale por
`wan1`. El vigía de servicios no comprueba nada en los 10 min siguientes al arranque (Odín tarda
~400 s en el HDD).

### 3.5 Actualizar lo que el receptor no despliega

- Scripts y unidades de `deploy/cd/` (arranque, respaldo, avisos, vigía, Thor): volver a ejecutar
  `sudo bash /srv/apps/yggdrasil/deploy/cd/bootstrap-midgard.sh` (idempotente; no sobrescribe
  `.env`).
- Código del router (`deploy/host/`): `sudo bash /srv/apps/yggdrasil/deploy/host/install-host.sh`.
- `/etc/default/yggdrasil-thor` (discos, puntos, respaldos, unidades): a mano en midgard; vive fuera
  del repo porque lleva números de serie.
- La app de la tablet: `hlidskjalf/instalar.sh` por adb desde el PC que compila
  (`hlidskjalf/README.md`, «Instalar»); la página del tablero sí llega con el despliegue, porque la
  sirve Nornas.

## 4. Historial de despliegues (cutover)

No hubo un cutover único: la `v0.4.0` fue el arranque del despliegue continuo y desde entonces cada
tag es un despliegue. Fechas de `git log --tags --simplify-by-decoration`:

```mermaid
timeline
    title Releases desplegadas en midgard (tag = despliegue)
    section Gates 0 a 2 (solo documentos)
        2026-09-05 : v0.1.0 Gate 0 : v0.2.0 Gate 1 : v0.3.0 Gate 2
    section Gate 3 con el sistema en produccion
        2026-09-05 : v0.4.0 arranque del despliegue continuo, TA-01
        2026-09-07 : v0.4.1 a v0.4.8 hotfixes de Gate 3 (hogar, Mimir, Sleipnir Ookla, perdida, resoluciones, blackbox sin root)
        2026-09-08 : v0.4.9 unidad de arranque tras TA-13
        2026-09-09 : v0.5.0 cierre de Gate 3 : v0.5.1 y v0.5.2 alertas del NVR
        2026-09-10 : v0.5.3 Fenrir sale del appliance
    section Operacion y revision del appliance
        2026-09-17 : v0.5.4 ruta del hogar y guardian : v0.5.5 reglas y sondas que se reconcilian
        2026-10-05 : v0.5.6 respaldo, ntfy, vigia, salud TCP
        2026-10-06 : v0.5.7 montaje de configuraciones
        2026-10-16 : v0.5.8 Thor : v0.5.9 Hlidskjalf
        2026-10-17 : v0.5.10 perdida por mediana
        2026-10-18 : v0.5.11 Thor y Sleipnir corregidos
        2026-10-19 : v0.5.12 SSD y respaldos : v0.5.13 la tablet no pierde informacion
```
*Eje trazabilidad · fase 05 · evidencia Gate 4. Las fechas son las del tag en `git`; el CHANGELOG fecha la 0.5.6 el 2026-10-06 y el tag es del 05 (UTC).*

Lectura del historial: 24 despliegues en 44 días, 14 de ellos hotfixes o correcciones salidas de
operar el sistema (0.4.1–0.4.9, 0.5.1–0.5.3, 0.5.7, 0.5.11). Ningún despliegue ha necesitado el
rollback automático; tres han necesitado un segundo despliegue por el desfase del Compose
(0.5.8, 0.5.9 y 0.5.11, según `CHANGELOG.md`, sección 0.5.12).

## 5. Los siete controles de seguridad del pipeline

El estándar AI-DLC pide siete puertas en el CI/CD: SAST, SCA, secretos, licencias, contenedores,
IaC y DAST. Estado real en este repositorio:

| Control | Qué hay | Dónde | ¿Bloquea? | Qué falta |
|---|---|---|---|---|
| **SAST** | No hay código compilado que analizar; el equivalente acordado en Gate 2 es «configuración validada»: `docker compose config`, `promtool check`/`test`, `amtool check-config`, `blackbox --config.check`, `node --check`, `json.tool`, ShellCheck `-S warning`, flujo regenerado idéntico a `src/` | `validar-configs.yml` job `configs` | **Sí** | Un analizador del JavaScript de `deploy/nornas/src/` y de la app Java (`hlidskjalf/app/`) más allá de la sintaxis; ShellCheck no incluye `yggdrasil-arranque.sh` |
| **SCA** (dependencias) | Dependencias fijadas: `speedtest-cli==2.1.3` (pip), CLI de Ookla `1.2.0` por sha256, bases alpine por digest; Trivy `image` sobre las 6 imágenes de terceros | `deploy/sleipnir/Dockerfile`, `deploy/sync/Dockerfile`, job `imagenes` | **No** (`--exit-code 0`) | Política de bloqueo del punto 1 de `cadena-suministro.md` (CVE con fix publicado); escaneo de las imágenes propias construidas; no hay lockfile de Node porque Nornas no tiene dependencias propias |
| **Secretos** | gitleaks `v8.28.0` sobre todo el historial, `--redact`; `.env` y renderizados gitignored; TS-08 | job `secretos` | **Sí** | — |
| **Licencias** | Repo bajo AGPL-3.0 (`LICENSE`). Ninguna herramienta revisa las licencias de las imágenes ni del binario de Ookla (código cerrado, aceptado en `imagenes.md`) | — | **No existe** | Decidir si hace falta: el software de terceros son imágenes oficiales (Apache-2.0, EPL, AGPL en Grafana) y una CLI propietaria de uso gratuito. Al menos anotarlo en `cadena-suministro.md` |
| **Contenedores** | Imágenes por tag inmutable y digest anotado (`deploy/imagenes.md`), base propia por digest, `read_only`, `cap_drop ALL`, usuarios sin root, `no-new-privileges`; Trivy `image` HIGH/CRITICAL `--ignore-unfixed` semanal; TS-07 y TS-09 verificados en Gate 3 | `docker-compose.yml`, job `imagenes` | **No** (informe) | El mismo filtro bloqueante que SCA; `.trivyignore` con caducidad por CVE aceptado |
| **IaC** | `docker compose config -q` de los dos Compose (sintaxis) y Trivy `config` sobre `deploy/` (misconfiguraciones HIGH/CRITICAL); `prueba-montaje-config.sh` comprueba que las configuraciones se montan como directorio | job `configs` (bloquea la sintaxis), job `imagenes` (Trivy, informe) | **Parcial** | Trivy `config` con `--exit-code 1` una vez triado; las unidades de systemd (`deploy/cd/*.service`, `deploy/host/*.service`) solo se verifican por `prueba-sandbox-guardian.sh` (una de ellas) |
| **DAST** | No hay DAST en el pipeline. Equivalente manual TS-01…TS-10 (puertos, login, ACL, webhook sin Bearer, admin API) ejecutado el 2026-09-08 en Gate 3; `prueba-montaje-config.sh` levanta blackbox real pero prueba configuración, no superficie | `docs/04-testing/test-plan.md:268-347` | **No existe** | Repetir TS-01…TS-10 tras cambios de red o imagen (está en `inventario-pruebas.md` §2.1); TS-02 desde fuera de la red sigue pendiente desde Gate 3; valorar un `nmap` programado desde un equipo de la LAN |

En resumen: dos controles bloquean (SAST-equivalente y secretos), tres existen en modo informe o
parcial (SCA, contenedores, IaC), dos no existen (licencias, DAST). La decisión de qué se exige
para cerrar Gate 4 es de Jeremi y queda en la checklist.

## 6. Riesgos del despliegue que siguen abiertos

- **Un solo entorno.** Sin staging, el primer despliegue de cualquier cambio es producción. Lo
  compensan las pruebas con dobles, los despliegues pequeños y el rollback automático; no lo
  elimina.
- **El healthcheck no ve la mitad del despliegue.** `sync-host` puede fallar (sin IPv4 en una WAN
  y sin render previo, `.env` ausente, commit fuera de `origin/main`) y el receptor registra `ok`.
- **Rollback nunca ejercido** con un fallo real (TA-01 agotó el healthcheck sin `previous_tag`).
- **Restauración nunca ensayada** (§3.3).
- **Unidades del host fuera del CD**: un cambio en `deploy/cd/*.sh` o `deploy/host/` que se fusione
  en `main` no llega a midgard hasta que alguien ejecute el bootstrap o `install-host.sh`; nada
  avisa de esa deriva.
- **Dependencia de servicios externos en el camino de despliegue**: GitHub Actions, la API de GitHub
  (el reconciliador, con token de solo lectura en `receiver.env`) y GHCR (paquetes públicos, pull
  anónimo). Si alguno cae, no se despliega; el stack sigue funcionando y `deploy.sh` es la vía manual.
  Desde el 2026-11-03 Cloudflare Tunnel y nidavellir ya no están en el camino de midgard.
- **Sin forma de forzar un redespliegue en midgard por el receptor.** Con el webhook fuera, el
  receptor no tiene entrada para encolar un SHA a mano (`/status` y `/reload` no despliegan). Queda
  `deploy.sh` (§3.2). Deuda de `despliegue-continuo`: un endpoint local y autenticado para encolar.
- **Hardware**: HDD con sectores pendientes al alza, SSD de datos que se cayó del bus el 2026-10-19,
  adaptador USB de `wan2` que puede colgarse al arrancar, sin UPS. Thor y sus alertas los vigilan;
  no los arreglan. Desde el 2026-10-30 fallan **los dos** adaptadores de las WAN, en tres puertos de la
  tarjeta USB 3.0 VIA VL805 (`-71`, `Tx timeout`). ADR-0012 propone sustituirla por una NIC PCIe de dos
  puertos y mover aplicaciones a nidavellir tras un [piloto de una semana](piloto-nidavellir.md).

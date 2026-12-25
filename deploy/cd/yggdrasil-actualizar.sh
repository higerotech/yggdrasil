#!/usr/bin/env bash
# yggdrasil-actualizar.sh — actualizacion semanal de los paquetes del host, sin reiniciar (HIG-267).
# Lo lanza yggdrasil-actualizar.timer los domingos de madrugada: nidavellir primero, midgard despues.
#
#   1. Comprobaciones: el host es el esperado, no hay un policy-rc.d ajeno, no corre el respaldo ni un
#      despliegue, y en midgard el guardian ve ruta e internet. Espera a que acabe el apt automatico.
#   2. apt-get update y simulacion de dist-upgrade: si quitaria algun paquete, no toca nada.
#   3. dist-upgrade con un /usr/sbin/policy-rc.d temporal que niega SOLO las acciones sobre nftables. El
#      postinst de nftables hace `try-restart`, y su ExecStop es `nft flush ruleset`: en midgard borraria
#      las reglas de Docker y de yggdrasil_pia (leccion de la actualizacion manual del 2026-12-24). Al
#      terminar se comparan las tablas. needrestart en modo lista: no reinicia nada a mitad.
#   4. Limpieza: autoremove si solo quita nucleos y sus cabeceras o modulos; imagenes de Docker sin uso y
#      cache de compilacion con mas de ACT_EDAD_DOCKER.
#   5. No reinicia nunca. Si queda /run/reboot-required o servicios con librerias viejas, lo avisa por
#      ntfy: el reinicio lo decide el operador.
#
# Estado para Thor en ACT_ESTADO: ultimo-intento ("<inicio> <1|0> <duracion_s> <paquetes>") y
# ultimo-exito (epoch). Aviso por ntfy, directo del host como el del respaldo, si falla o si queda algo
# que decidir. El tema de ntfy es la credencial: se lee de AVISO_ENV y no se imprime.
#
# Uso: yggdrasil-actualizar.sh          actualiza
#      yggdrasil-actualizar.sh --seco   comprobaciones y simulacion; no instala, no escribe estado ni avisa
set -uo pipefail   # sin -e: cada paso decide si aborta; el trap EXIT deja el estado y avisa

MODO=${1:-real}
case "$MODO" in real|--seco) ;; *) echo "uso: $0 [--seco]"; exit 2 ;; esac

ESTADO=${ACT_ESTADO:-/var/lib/yggdrasil-actualizar}
AVISO_ENV=${AVISO_ENV:-/etc/yggdrasil-aviso.env}
HOST_ESPERADO=${ACT_HOST:-}                    # p. ej. hgtech001; vacio, no se comprueba
GUARDIAN=${ACT_GUARDIAN:-}                     # wan-watchdog.sh en midgard; vacio en nidavellir
POLICY=${ACT_POLICY_RC:-/usr/sbin/policy-rc.d}
REINICIO=${ACT_REINICIO:-/run/reboot-required}
OCUPADOS=${ACT_OCUPADOS:-yggdrasil-respaldo.service}
APT_AUTOMATICO=${ACT_APT_AUTOMATICO:-apt-daily.service apt-daily-upgrade.service}
ESPERA_APT_S=${ACT_ESPERA_APT_S:-1800}
ESPERA_PASO_S=${ACT_ESPERA_PASO_S:-30}
LIMPIAR_DOCKER=${ACT_LIMPIAR_DOCKER:-1}
EDAD_DOCKER=${ACT_EDAD_DOCKER:-168h}
MARCA_POLICY="# yggdrasil-actualizar: temporal"
HOST=$(hostname -s 2>/dev/null || hostname)

INICIO=$(date -u +%s)
resultado=0
motivo="sin terminar"
paquetes=0
notas=()
reinicio_pkgs=""
servicios=""

log() { echo "$*"; }
aborta() { motivo="$*"; log "ABORTO: $*"; exit 1; }

quita_policy() {   # solo el nuestro
    if [ -e "$POLICY" ] && grep -qF "$MARCA_POLICY" "$POLICY" 2>/dev/null; then rm -f "$POLICY"; fi
}

enviar() {   # enviar <titulo> <prioridad> <etiquetas> <mensaje>
    [ -r "$AVISO_ENV" ] || { log "aviso: no puedo leer $AVISO_ENV"; return 1; }
    local AVISO_URL=""
    # shellcheck disable=SC1090
    . "$AVISO_ENV"
    [ -n "$AVISO_URL" ] || { log "aviso: AVISO_URL vacio en $AVISO_ENV"; return 1; }
    curl -fsS -m 20 --retry 3 --retry-delay 10 --retry-all-errors \
        -H "Title: $HOST - $1" -H "Priority: $2" -H "Tags: $3" \
        -d "$4" "$AVISO_URL" >/dev/null || { log "aviso: no se pudo enviar ($1)"; return 1; }
    log "aviso: enviado ($1)"
}

termina() {
    local rc=$?
    trap - EXIT TERM INT
    quita_policy
    [ "$MODO" = --seco ] && exit "$rc"
    local fin dur
    fin=$(date -u +%s); dur=$((fin - INICIO))
    mkdir -p "$ESTADO"
    printf '%s %s %s %s\n' "$INICIO" "$resultado" "$dur" "$paquetes" > "$ESTADO/ultimo-intento.tmp" \
        && mv -f "$ESTADO/ultimo-intento.tmp" "$ESTADO/ultimo-intento"
    [ "$resultado" = 1 ] && echo "$fin" > "$ESTADO/ultimo-exito"

    if [ "$resultado" != 1 ]; then
        enviar "Actualizacion semanal FALLO" high "warning,package" \
            "$motivo
No se reinicio nada. Detalle: journalctl -u yggdrasil-actualizar" || true
        exit "$rc"
    fi
    local msg="Paquetes actualizados: $paquetes."
    [ -n "$reinicio_pkgs" ] && msg+="
Falta reiniciar (lo piden: $reinicio_pkgs)."
    [ -n "$servicios" ] && msg+="
Servicios con librerias viejas: $servicios"
    local n
    for n in "${notas[@]}"; do msg+="
$n"; done
    if [ -n "$reinicio_pkgs" ]; then
        enviar "Actualizacion semanal: falta reiniciar" default "package,arrows_counterclockwise" "$msg" || true
    elif [ -n "$servicios" ] || [ "${#notas[@]}" -gt 0 ]; then
        enviar "Actualizacion semanal: revisar" default "package" "$msg" || true
    fi
    log "$msg"
    exit "$rc"
}
trap termina EXIT
trap 'motivo="interrumpida por una senal (systemd la paro?)"; exit 143' TERM INT

# --- 1. Comprobaciones -------------------------------------------------------------------------
log "== comprobaciones ($MODO)"
if [ -n "$HOST_ESPERADO" ] && [ "$(hostname)" != "$HOST_ESPERADO" ]; then
    aborta "el host es $(hostname), no $HOST_ESPERADO"
fi
if [ -e "$POLICY" ]; then
    if grep -qF "$MARCA_POLICY" "$POLICY" 2>/dev/null; then
        log "quito el $POLICY que dejo una ejecucion anterior"
        quita_policy
    else
        aborta "ya existe $POLICY y no es de este script: no lo piso"
    fi
fi
for u in $OCUPADOS; do
    if systemctl is-active --quiet "$u"; then aborta "$u esta en marcha"; fi
done
if command -v docker >/dev/null && [ -n "$(docker ps -q --filter name=yggdrasil-sync-host 2>/dev/null)" ]; then
    aborta "hay un despliegue de Yggdrasil a medias (yggdrasil-sync-host en marcha)"
fi
if [ -n "$GUARDIAN" ]; then
    estado=$("$GUARDIAN" --estado 2>&1 | awk 'NR == 1')
    case "$estado" in
        *ruta_main=1*dns=1*) log "guardian: $estado" ;;
        *) aborta "sin ruta o sin DNS segun el guardian: $estado" ;;
    esac
fi
esperado=0
while :; do
    activos=""
    for u in $APT_AUTOMATICO; do
        if systemctl is-active --quiet "$u"; then activos+=" $u"; fi
    done
    [ -z "$activos" ] && break
    [ "$esperado" -ge "$ESPERA_APT_S" ] && aborta "el apt automatico sigue en marcha tras ${ESPERA_APT_S} s:$activos"
    [ "$esperado" = 0 ] && log "espero a que termine:$activos"
    sleep "$ESPERA_PASO_S"; esperado=$((esperado + ESPERA_PASO_S))
done
tablas_antes=$(nft list tables 2>/dev/null | sort)
log "tablas nft: $(echo "$tablas_antes" | tr '\n' ' ')"

# --- 2. Simulacion -----------------------------------------------------------------------------
apt-get -q -o "DPkg::Lock::Timeout=$ESPERA_APT_S" --error-on=any update >/dev/null || aborta "apt-get update fallo"
sim=$(apt-get -s dist-upgrade 2>&1) || aborta "la simulacion de dist-upgrade fallo: $(echo "$sim" | tail -n 2)"
quitaria=$(awk '/^Remv /{print $2}' <<<"$sim" | tr '\n' ' ')
instala=$(awk '/^Inst /{print $2}' <<<"$sim")
paquetes=$(grep -c . <<<"$instala")
log "simulacion: $paquetes paquetes: $(echo "$instala" | tr '\n' ' ')"
[ -z "$quitaria" ] || aborta "dist-upgrade quitaria paquetes, no instalo nada: $quitaria"
if [ "$MODO" = --seco ]; then
    sim_ar=$(apt-get -s autoremove 2>&1)
    log "autoremove quitaria: $(awk '/^Remv /{print $2}' <<<"$sim_ar" | tr '\n' ' ')"
    log "SECO: no instalo nada"
    exit 0
fi

# --- 3. Actualizacion --------------------------------------------------------------------------
if [ "$paquetes" -gt 0 ]; then
    log "== dist-upgrade de $paquetes paquetes"
    printf '%s\n' '#!/bin/sh' "$MARCA_POLICY: nftables no se reinicia durante la actualizacion" \
        'case "$*" in *nftables*) exit 101 ;; esac' 'exit 0' > "$POLICY"
    chmod 755 "$POLICY"
    DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1 \
        apt-get -y -q -o "DPkg::Lock::Timeout=$ESPERA_APT_S" \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold dist-upgrade
    rc=$?
    quita_policy
    [ "$rc" = 0 ] || aborta "apt-get dist-upgrade salio con $rc"
    tablas_despues=$(nft list tables 2>/dev/null | sort)
    [ "$tablas_despues" = "$tablas_antes" ] \
        || aborta "CAMBIARON LAS TABLAS NFT. Antes: $(echo "$tablas_antes" | tr '\n' ' '). Ahora: $(echo "$tablas_despues" | tr '\n' ' ')"
    log "tablas nft intactas"
fi

# --- 4. Limpieza -------------------------------------------------------------------------------
sim_ar=$(apt-get -s autoremove 2>&1) || aborta "la simulacion de autoremove fallo"
sobran=$(awk '/^Remv /{print $2}' <<<"$sim_ar")
if [ -n "$sobran" ]; then
    # Solo paquetes versionados de nucleo: linux-image-6.8.0-155-generic, linux-headers-6.8.0-151 (Ubuntu) o
    # linux-image-6.6.20+rpt-rpi-v8, linux-kbuild-6.6.20+rpt (Raspberry Pi OS)
    ajenos=$(grep -Ev '^linux-[a-z0-9.+-]*[0-9]+\.[0-9]+\.[0-9]+[-+]' <<<"$sobran" | tr '\n' ' ')
    if [ -n "$ajenos" ]; then
        notas+=("autoremove saltado: quitaria tambien $ajenos")
        log "autoremove saltado: $ajenos"
    else
        log "== autoremove: $(echo "$sobran" | tr '\n' ' ')"
        DEBIAN_FRONTEND=noninteractive apt-get -y -q -o "DPkg::Lock::Timeout=$ESPERA_APT_S" autoremove \
            || aborta "apt-get autoremove fallo"
    fi
fi
if [ "$LIMPIAR_DOCKER" = 1 ] && command -v docker >/dev/null; then
    # Si se actualizo docker, el demonio acaba de reiniciarse (live-restore: los contenedores siguen)
    for _ in $(seq 1 24); do docker info >/dev/null 2>&1 && break; sleep 5; done
    if img=$(docker image prune -a -f --filter "until=$EDAD_DOCKER" 2>&1); then
        log "imagenes: $(grep -i 'reclaimed' <<<"$img")"
    else
        notas+=("no se pudieron limpiar las imagenes de Docker: $(tail -n 1 <<<"$img")")
    fi
    if cache=$(docker builder prune -a -f --filter "until=$EDAD_DOCKER" 2>&1); then
        log "cache de compilacion: $(grep -i 'total' <<<"$cache")"
    else
        notas+=("no se pudo limpiar la cache de compilacion: $(tail -n 1 <<<"$cache")")
    fi
fi

# --- 5. Lo que queda por decidir ---------------------------------------------------------------
if [ -e "$REINICIO" ]; then
    reinicio_pkgs=$(sort -u "$REINICIO.pkgs" 2>/dev/null | tr '\n' ' ')
    reinicio_pkgs=${reinicio_pkgs% }
    [ -n "$reinicio_pkgs" ] || reinicio_pkgs="sin lista de paquetes"
fi
if command -v needrestart >/dev/null; then
    servicios=$(needrestart -b -r l 2>/dev/null | awk -F': ' '/^NEEDRESTART-SVC:/{print $2}' | sort -u | tr '\n' ' ')
    servicios=${servicios% }
fi
resultado=1
motivo=""
exit 0

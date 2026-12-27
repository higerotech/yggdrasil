#!/usr/bin/env bash
# prueba-mantenimiento-dentro.sh — la parte de prueba-mantenimiento.sh que corre dentro de docker:dind.
set -uo pipefail
S=/cd/yggdrasil-mantenimiento.sh
export STUB=/banco PATH=/banco/bin:$PATH MANT_CONF=/banco/conf
fallos=0

arranca_docker() {
    pgrep -x dockerd >/dev/null && return 0
    pgrep -x containerd >/dev/null || { setsid containerd >/banco/containerd.log 2>&1 </dev/null &
        for _ in $(seq 40); do [ -S /run/containerd/containerd.sock ] && break; sleep 0.25; done; }
    setsid dockerd --live-restore --containerd /run/containerd/containerd.sock >>/banco/dockerd.log 2>&1 </dev/null &
    for _ in $(seq 60); do docker info >/dev/null 2>&1 && return 0; sleep 0.5; done
    echo "dockerd no arranca"; tail -5 /banco/dockerd.log; return 1
}
comprueba() {   # comprueba <nombre> <codigo esperado> <texto que debe salir> -- orden...
    local n=$1 c=$2 t=$3 out rc; shift 4
    out=$("$@" 2>&1); rc=$?
    if [ "$rc" = "$c" ] && grep -qE -- "$t" <<<"$out"; then echo "ok   $n"
    else echo "MAL  $n (rc=$rc, esperaba $c y /$t/)"; sed 's/^/       /' <<<"$out"; fallos=$((fallos + 1)); fi
}
cierto() { local n=$1; shift; if "$@"; then echo "ok   $n"; else echo "MAL  $n"; fallos=$((fallos + 1)); fi; }
marcha() { docker ps --format '{{.Names}}' | sort | tr '\n' ' '; }
en_marcha() { [ "$(marcha)" = "$1 " ]; }
no_llamado() { ! grep -qE "$1" "$STUB/llamadas"; }
apagar() { echo "$1" | bash "$S" apagar "${@:2}"; }

preparar() {
    mkdir -p "$STUB/bin" "$STUB/estado"
    cat > "$STUB/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB/llamadas"
case "$*" in
  "stop docker.socket docker.service") pkill -x dockerd; while pgrep -x dockerd >/dev/null; do sleep 0.2; done ;;
  "start docker.socket docker.service") [ -e /run/mascara/docker ] && exit 1; bash /cd/tests/prueba-mantenimiento-dentro.sh arranca ;;
  "mask --runtime"*) touch /run/mascara/docker ;;
  "unmask --runtime"*) rm -f /run/mascara/docker ;;
  "is-active docker.service") pgrep -x dockerd >/dev/null && echo active || echo inactive ;;
  "is-active "*) echo active ;;
  is-enabled*) echo enabled ;;
  "show -p RequiredBy --value docker.service") echo "datos-arranque.service" ;;
  "show -p ActiveState,SubState yggdrasil-baldr.service") cat "$STUB/estado/baldr" 2>/dev/null; true ;;
  "list-units --type=service --state=activating"*) cat "$STUB/estado/ocupado" 2>/dev/null; true ;;
  "list-units --type=service --state=running"*) cat "$STUB/estado/servicios" ;;
  "list-units --type=service --state=active"*) echo "datos-arranque.service loaded active exited x" ;;
  "list-units --type=timer"*) echo "copia.timer loaded active waiting x" ;;
  "list-units --failed"*) cat "$STUB/estado/fallidas" 2>/dev/null; true ;;
  list-unit-files*) printf '%s enabled enabled\n' ssh.service cron.service datos-arranque.service copia.timer ;;
  poweroff|reboot) [ -e "$STUB/estado/no-apaga" ] && exit 1; docker ps >/dev/null 2>&1 && echo DOCKER-VIVO >> "$STUB/llamadas"; true ;;
  "start yggdrasil-actualizar.service") true ;;
  start*) true ;;
esac
EOF
    cat > "$STUB/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *-J*) cat "$STUB/estado/montajes.json" ;;
  *) [ -e "$STUB/estado/nas-caido" ] && echo autofs || echo nfs ;;
esac
EOF
    printf '#!/usr/bin/env bash\ncat "$STUB/estado/discos.json"\n' > "$STUB/bin/lsblk"
    printf '#!/usr/bin/env bash\ncat "$STUB/estado/smart-$(basename "$2")" 2>/dev/null || echo "result: PASSED"\n' > "$STUB/bin/smartctl"
    printf '#!/usr/bin/env bash\nprintf "Inst uno\\nInst dos\\n"\n' > "$STUB/bin/apt-get"
    printf '#!/usr/bin/env bash\necho "ACT $* host=${ACT_HOST:-}" | tee -a "$STUB/llamadas"\n' > "$STUB/bin/actualizar"
    chmod +x "$STUB"/bin/*
    printf '%s\n' "ssh.service x" "cron.service x" > "$STUB/estado/servicios"
    echo '{"filesystems":[{"target":"/","uuid":"U1","fstype":"ext4","fsroot":"/"},{"target":"/srv/x","uuid":"U2","fstype":"ext4","fsroot":"/"},{"target":"/snap/a","uuid":null,"fstype":"squashfs","fsroot":"/"}]}' > "$STUB/estado/montajes.json"
    echo '{"blockdevices":[{"name":"sda","serial":"SERIE1","model":"DISCO UNO","size":"200G","type":"disk"},{"name":"loop0","serial":null,"model":null,"size":"1M","type":"loop"}]}' > "$STUB/estado/discos.json"
    printf '%s\n' "# nota" "UUID=U1 / ext4 defaults 0 1" "nas:/x /tmp nfs ro 0 0" > "$STUB/fstab"
    echo "ACT_HOST=banco" > "$STUB/act-conf"
    printf '%s\n' MANT_HOST=banco MANT_DIR=/banco/inv MANT_FSTAB=/banco/fstab MANT_REINICIO=/banco/estado/reinicio \
        MANT_ESPERA_S=20 MANT_PLAZO_APP_S=3 'MANT_PLAZO_DATOS_S=${PLAZO:-20}' \
        MANT_ACTUALIZAR=/banco/bin/actualizar MANT_ACTUALIZAR_CONF=/banco/act-conf > "$STUB/conf"
    : > "$STUB/llamadas"
    arranca_docker || exit 1
    for i in /postgres.tar /alpine.tar; do docker load -q -i "$i" >/dev/null || exit 1; done
    docker run -d --name datos-db --restart unless-stopped -e POSTGRES_PASSWORD=SECRETO-DE-PRUEBA \
        --health-cmd 'pg_isready -U postgres' --health-interval 2s postgres:18-alpine >/dev/null || exit 1
    docker run -d --name app --restart unless-stopped alpine:3.22 sh -c 'trap "exit 0" TERM; while :; do sleep 0.2; done' >/dev/null
    docker run -d --name terca --restart unless-stopped alpine:3.22 sleep infinity >/dev/null   # PID 1 sin manejador: ignora SIGTERM
    docker run -d --name suelta alpine:3.22 sleep infinity >/dev/null                            # sin politica
    docker run --name inicial alpine:3.22 true >/dev/null
    for _ in $(seq 60); do [ "$(docker inspect -f '{{.State.Health.Status}}' datos-db)" = healthy ] && return 0; sleep 1; done
    echo "la base de prueba no arranca"; docker logs --tail 5 datos-db; return 1
}

antes() {
    comprueba "apagar sin inventario se niega" 2 "no hay inventario" -- bash "$S" apagar --seco
    comprueba "inventario avisa del que no volveria solo" 0 "suelta no volveria solo" -- bash "$S" inventario
    docker rm -f suelta >/dev/null
    comprueba "verificar falla si desaparece un contenedor" 1 "contenedor suelta: ya no existe" -- bash "$S" verificar
    sleep 1
    comprueba "inventario limpio" 0 "Nada que revisar" -- bash "$S" inventario
    cierto "el inventario no guarda variables de entorno" bash -c '! grep -rq SECRETO /banco/inv'
    cierto "el inventario es solo de root" [ "$(stat -c %a /banco/inv)" = 700 ]
    cierto "guarda el fstab" cmp -s /banco/inv/ultimo/fstab /banco/fstab
    comprueba "verificar sin cambios" 0 "esta en su sitio" -- bash "$S" verificar

    # Diferencias provocadas, una a una
    docker stop -t 1 app >/dev/null
    comprueba "contenedor parado" 1 "contenedor app: exited" -- bash "$S" verificar
    comprueba "apagar se niega si algo cambio" 2 "Ha cambiado" -- apagar banco
    docker start app >/dev/null
    cp $STUB/estado/montajes.json /tmp/m; sed -i 's/U2/U9/' $STUB/estado/montajes.json
    comprueba "montaje con otro disco debajo" 1 "montaje /srv/x" -- bash "$S" verificar
    cp /tmp/m $STUB/estado/montajes.json
    touch $STUB/estado/nas-caido
    comprueba "NAS que no responde" 1 "montaje /tmp \(NAS\)" -- bash "$S" verificar
    rm $STUB/estado/nas-caido
    cp $STUB/estado/discos.json /tmp/d
    sed -i 's/"name":"sda"/"name":"sdb"/; s/\[{/[{"name":"sda","serial":"NUEVO","model":"DISCO DOS","size":"1T","type":"disk"},{/' $STUB/estado/discos.json
    comprueba "disco nuevo y el viejo renombrado: no es un fallo" 0 "disco nuevo: DISCO DOS" -- bash "$S" verificar
    echo "result: FAILED!" > $STUB/estado/smart-sda
    comprueba "disco nuevo con SMART malo" 1 "disco nuevo sda: SMART" -- bash "$S" verificar
    rm $STUB/estado/smart-sda
    sed -i 's/SERIE1/OTRO/' $STUB/estado/discos.json
    comprueba "disco que no aparece" 1 "disco DISCO UNO de 200G" -- bash "$S" verificar
    cp /tmp/d $STUB/estado/discos.json
    sed -i '/cron/d' $STUB/estado/servicios
    comprueba "servicio que no arranco" 1 "unidad cron.service: no esta activa" -- bash "$S" verificar
    echo "cron.service x" >> $STUB/estado/servicios
    echo "rota.service x" > $STUB/estado/fallidas
    comprueba "unidad fallida" 1 "unidad rota.service: fallida" -- bash "$S" verificar
    rm $STUB/estado/fallidas

    # Guardas de apagar
    echo "datos-respaldo.service loaded activating start x" > $STUB/estado/ocupado
    comprueba "apagar se niega con una copia en marcha" 2 "en marcha: datos-respaldo" -- apagar banco
    comprueba "actualizar tambien" 2 "en marcha: datos-respaldo" -- bash "$S" actualizar
    rm $STUB/estado/ocupado
    comprueba "otro host" 2 "este host es banco, no otro" -- env MANT_CONF=/dev/null MANT_HOST=otro bash "$S" apagar --seco
    comprueba "sin MANT_HOST" 2 "falta MANT_HOST" -- env MANT_CONF=/dev/null bash "$S" apagar --seco
    sed -i 's/^fecha .*/fecha 1000/' /banco/inv/ultimo/meta
    comprueba "inventario viejo" 2 "haz otro" -- apagar banco
    sleep 1; bash "$S" inventario >/dev/null
    mkdir -p $STUB/malo
    cat > $STUB/malo/docker <<'EOF'
#!/usr/bin/env bash
case "$*" in *StopSignal*) /usr/local/bin/docker "$@" | head -1; exit 1 ;; *) exec /usr/local/bin/docker "$@" ;; esac
EOF
    chmod +x $STUB/malo/docker
    comprueba "si no lee todos los contenedores, se niega" 2 "no pude leer todos" -- env PATH="$STUB/malo:$PATH" bash "$S" apagar --seco
    comprueba "modo de prueba" 0 "SECO: no he parado nada" -- bash "$S" apagar --seco
    comprueba "el plan deja los datos para el final, con su senal" 0 "3\. Cerrar 1 de datos.*datos-db\(SIGINT\)" -- bash "$S" apagar --seco
    comprueba "sin confirmar no para nada" 1 "No confirmado" -- apagar no
    cierto "hasta aqui nadie paro Docker ni el host" no_llamado '^(stop|mask|poweroff|reboot)'

    # Actualizar
    comprueba "actualizar en modo de prueba" 0 "ACT --seco host=banco" -- bash "$S" actualizar --seco
    cierto "el modo de prueba no lanza la unidad" no_llamado '^start yggdrasil-actualizar'
    touch $STUB/estado/reinicio
    comprueba "actualizar dice que falta reiniciar" 0 "HACE FALTA REINICIAR" -- bash "$S" actualizar
    cierto "y no reinicia" no_llamado '^(poweroff|reboot)'
    rm $STUB/estado/reinicio

    # Un contenedor de datos que no cierra a tiempo: SIGSTOP a su proceso
    kill -STOP "$(docker inspect -f '{{.State.Pid}}' datos-db)"
    ( sleep 14; pkill -CONT -x postgres ) &
    comprueba "datos que no cierran: se cancela" 1 "CANCELADO: no cerraron en 4 s: datos-db" -- env PLAZO=4 bash -c "echo banco | bash $S apagar"
    cierto "cancelado: el host no se apaga" no_llamado '^poweroff'
    wait
    for _ in $(seq 30); do en_marcha "app datos-db terca" && break; sleep 1; done
    cierto "cancelado: Docker levanta todo otra vez" en_marcha "app datos-db terca"
    comprueba "verificar espera a que la base se recupere" 0 "esta en su sitio" -- bash "$S" verificar
    touch $STUB/estado/no-apaga
    comprueba "si poweroff falla, vuelve atras" 1 "CANCELADO: systemctl poweroff fallo" -- apagar banco
    rm $STUB/estado/no-apaga; : > $STUB/llamadas
    comprueba "tras volver atras, todo en su sitio" 0 "esta en su sitio" -- bash "$S" verificar

    # Apagado de verdad
    comprueba "apagar" 0 "las corto: terca" -- apagar banco
    cierto "llama a poweroff, con Docker ya parado" bash -c 'grep -qx poweroff /banco/llamadas && ! grep -q DOCKER-VIVO /banco/llamadas'
    cierto "no queda ningun proceso de los contenedores" bash -c '! pgrep -x postgres >/dev/null'
    return "$fallos"
}

despues() {
    arranca_docker || return 1
    comprueba "tras arrancar: vuelve todo solo" 0 "esta en su sitio" -- bash "$S" verificar
    cierto "los mismos contenedores en marcha" en_marcha "app datos-db terca"
    local l; l=$(docker logs datos-db 2>&1)
    cierto "Postgres cerro limpio la ultima vez" bash -c 'tail -n 12 <<<"$1" | grep -q "database system was shut down at"' _ "$l"
    echo "ActiveState=activating" > $STUB/estado/baldr
    comprueba "avisa si Baldr no ha terminado" 1 "Baldr no ha terminado" -- env MANT_CONF=/dev/null MANT_DIR=/banco/inv MANT_FSTAB=/banco/fstab MANT_ESPERA_S=0 bash "$S" verificar
    return "$fallos"
}

case "${1:-}" in
    arranca) arranca_docker ;;
    preparar|antes|despues) "$1" ;;
    *) echo "uso: lo lanza prueba-mantenimiento.sh"; exit 2 ;;
esac

#!/usr/bin/env bash
# prueba-puerta.sh — la puerta de Vanaheim funcionando, con el compose, el nginx, el Mimir y el Loki reales (HIG-273).
#
# escenario.py saca del compose real otro con nombres y direcciones propios (RFC 5737). Los clientes entran por la red
# de la puerta y no por el puerto publicado, porque Docker Desktop cambia ahí la IP de origen. Fases:
#   1. la puerta sola, sin Mimir ni Loki; y las dos sin emisor (vacía y sin definir), en las que no entra nadie
#   2. llegan Mimir y Loki: empieza a servir sin reiniciarse
#   3. a la vez: lo permitido, los ataques a Mimir y a Loki, los ajenos, las redes y los puertos publicados
#   4. el límite de consultas
#   5. Mimir congelado (plazo de 10 s), y Loki y Mimir recreados con otra dirección
#
# Necesita Docker y python3. Uso: bash deploy/puerta-vanaheim/tests/prueba-puerta.sh
set -uo pipefail

TMP=""
PROYECTO=prueba-puerta-vanaheim
limpia() {
    [ -n "$TMP" ] && [ -f "$TMP/escenario.json" ] && {
        docker unpause prueba-puerta-mimir >/dev/null 2>&1
        compose escenario.json down -v --remove-orphans --timeout 1 >/dev/null 2>&1
    }
    [ -n "$TMP" ] && rm -rf "$TMP"
}
trap limpia EXIT
TMP=$(mktemp -d)
# shellcheck source=comun.sh
. "$(dirname "$0")/comun.sh"

compose() { local f=$1; shift; docker compose -p "$PROYECTO" -f "$(ruta "$TMP/$f")" "$@"; }

PUERTA=192.0.2.10; VACIA=192.0.2.11; SIN_DEFINIR=192.0.2.12
MIMIR=192.0.2.20; LOKI=198.51.100.22; LOKI_NUEVO=198.51.100.23; MIMIR_NUEVO=192.0.2.21

fallos=0
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
# sonda <contenedor> <orden> [args]: lanza sonda.py en un cliente
sonda() { local c=$1; shift; docker exec "prueba-puerta-$c" python -u /p/sonda.py "$@"; }

# Trabajos en paralelo: cada uno escribe en su fichero y `recoge` los enseña en orden.
trabajos=(); pids=()
lanza() {  # lanza <título> <orden...>
    local t=$1 f="$TMP/salida-${#trabajos[@]}"; shift
    "$@" > "$f" 2>&1 &
    pids+=($!); trabajos+=("$t")
}
recoge() {
    local i r
    for i in "${!trabajos[@]}"; do
        [ -n "${trabajos[$i]}" ] || continue
        r=0; wait "${pids[$i]}" || r=$?
        echo "-- ${trabajos[$i]}"
        cat "$TMP/salida-$i"
        [ "$r" = 0 ] || mal "${trabajos[$i]} (salió con $r)"
        trabajos[i]=""
    done
}
# Cuándo arrancó y cuántas veces se ha reiniciado: si cambia, la puerta no aguantó
vida() { docker inspect -f '{{.Id}} {{.State.StartedAt}} {{.RestartCount}} {{.State.Running}} {{.State.OOMKilled}}' "prueba-puerta-$1"; }

prepara_env
for e in emisor vacia sin-definir; do
    rinde "$e" docker-compose.yml "base-$e.json" || { echo "FALLO el compose no es válido ($e):"; cat "$TMP/base-$e.json.err"; exit 1; }
done
cp -r "$AQUI/../../prometheus" "$TMP/prometheus"
chmod -R a+rX "$TMP"                     # Mimir no es root y tiene que poder leer su configuración
python3 "$TESTS/escenario.py" "$(ruta "$TMP/base-emisor.json")" "$(ruta "$TMP/base-vacia.json")" \
    "$(ruta "$TMP/base-sin-definir.json")" "$(ruta "$TMP")" "$TESTS" "$(ruta "$TMP/prometheus")" || exit 1

compose escenario.json down -v --remove-orphans --timeout 1 >/dev/null 2>&1   # restos de una ejecución cortada
compose escenario.json pull --quiet > "$TMP/pull.log" 2>&1 || { echo "FALLO de entorno: docker pull"; cat "$TMP/pull.log"; exit 1; }

fase() { echo "== $1 [${SECONDS} s]"; }
fase "1. La puerta sola: arranca sin Mimir ni Loki, y sin emisor no entra nadie"
compose escenario.json up -d --no-deps pi ajeno vecino testigo senuelo > "$TMP/up.log" 2>&1 \
    || { echo "FALLO de entorno: no arrancan los clientes"; cat "$TMP/up.log"; exit 1; }
compose escenario.json up -d --no-deps puerta-vanaheim puerta-vacia puerta-sin-definir > "$TMP/up.log" 2>&1 \
    || { echo "FALLO la puerta no arranca"; cat "$TMP/up.log"; exit 1; }
for p in "$PUERTA" "$VACIA" "$SIN_DEFINIR"; do lanza "escucha en $p" sonda testigo abre "$p" 9090 3101; done
recoge
if [ "$fallos" != 0 ]; then
    for c in puerta-vanaheim puerta-vacia puerta-sin-definir; do
        echo "-- log de $c"; docker logs "prueba-puerta-$c" 2>&1 | tail -n 5
    done
    exit 1
fi
antes=$(vida puerta-vanaheim)
lanza "el Pi, sin nadie detrás" sonda pi sin-nadie-detras "$PUERTA"
lanza "un ajeno, sin nadie detrás" sonda ajeno cerrada "$PUERTA" "un ajeno"
for p in "$VACIA" "$SIN_DEFINIR"; do
    lanza "$p (sin emisor), desde el Pi" sonda pi cerrada "$p" "el Pi"
    lanza "$p (sin emisor), desde un ajeno" sonda ajeno cerrada "$p" "un ajeno"
done
recoge

fase "2. Llegan Mimir y Loki"
compose escenario.json up -d --no-deps mimir loki > "$TMP/up.log" 2>&1 \
    || { echo "FALLO de entorno: no arrancan Mimir y Loki"; cat "$TMP/up.log"; exit 1; }
sonda testigo listos "$MIMIR" "$LOKI" || exit 1
sonda pi sirve "$PUERTA" 30 "con Mimir y Loki recién llegados" || mal "la puerta no los encuentra al llegar"

fase "3. Lo permitido, los ataques, los ajenos, las redes y los puertos"
sonda testigo foto "$MIMIR" "$LOKI" || mal "ENTORNO: no se leen los contadores de Mimir y Loki"
vida_mimir=$(vida mimir)
SENUELO=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' prueba-puerta-senuelo)
# Desde el host, por el puerto publicado: el origen no es el Pi, así que contesta la puerta y dice que no.
publicado() {
    local c
    c=$(curl -s -o /dev/null --noproxy '*' --max-time 10 -w '%{http_code}' "$@" || true)
    if [ "$c" = 403 ]; then echo "ok    publicado: $1 -> 403"; else echo "FALLO publicado: $1 -> $c (se espera 403)"; return 1; fi
}
# Las redes se miran desde dentro de la red de la propia puerta
desde_red_de() {
    local c=$1; shift
    docker run --rm --name "prueba-puerta-red-$c-$2" --network "container:prueba-puerta-$c" -v "$TESTS:/p:ro" \
        "$(docker inspect -f '{{.Config.Image}}' prueba-puerta-pi)" python /p/sonda.py conecta "$@"
}
proceso() {
    local u
    u=$(docker top prueba-puerta-puerta-vanaheim -eo pid,uid,comm) || return 1
    u=$(awk 'NR > 1 && ($2 == 0 || $2 == "root")' <<<"$u")
    if [ -z "$u" ]; then echo "ok    ningún proceso de la puerta corre como root"; else echo "FALLO procesos de root: $u"; return 1; fi
}
lanza "lo que el Pi necesita" sonda pi permitido "$PUERTA"
lanza "ataques al 9090 desde el Pi" sonda pi ataques-mimir "$PUERTA" "$MIMIR"
lanza "ataques al 3101 desde el Pi" sonda pi ataques-loki "$PUERTA"
lanza "un ajeno cuya IP empieza igual que la del Pi" sonda ajeno origen "$PUERTA" "$EMISOR"
lanza "el vecino de IP del Pi" sonda vecino origen "$PUERTA" "$EMISOR"
lanza "otro contenedor de las redes de la puerta" sonda testigo origen "$PUERTA" "$EMISOR"
lanza "puertos de más" sonda testigo solo-dos-puertos "$PUERTA"
lanza "control: Mimir alcanza heimdall" desde_red_de mimir "$SENUELO" 3000 si
lanza "la puerta no alcanza Grafana" desde_red_de puerta-vanaheim "$SENUELO" 3000 no
lanza "la puerta no alcanza Alertmanager" desde_red_de puerta-vanaheim "$SENUELO" 9093 no
lanza "puerto 9090 publicado" publicado "http://$IP_LAN:9090/api/v1/query?query=1"
lanza "puerto 3101 publicado" publicado "http://$IP_LAN:3101/loki/api/v1/push" -X POST -d '{}'
lanza "usuario de los procesos" proceso
recoge
echo "-- lo que dicen Mimir y Loki tras los ataques"
sonda testigo compara "$MIMIR" "$LOKI" || mal "a Mimir o a Loki les llegó algo que no debía"
if [ "$(vida mimir)" = "$vida_mimir" ]; then echo "ok    Mimir sigue vivo y sin reiniciarse"; else mal "Mimir se reinició o se paró"; fi

fase "4. Límite de consultas"
sonda pi rafaga "$PUERTA" || mal "límite: ráfaga"
lanza "un ajeno inunda el 9090" sonda ajeno inunda "$PUERTA" 6
lanza "ritmo sostenido" sonda pi ritmo "$PUERTA"
marca="marca-$RANDOM$RANDOM"
lanza "envíos a Loki: tamaño, llegada y sin límite" sonda pi cuerpos "$PUERTA" "$marca"
recoge
sonda testigo esta-en-loki "$LOKI" "$marca" || mal "el envío del Pi no llegó a Loki"

fase "5. Mimir congelado, y los dos recreados con otra dirección"
docker pause prueba-puerta-mimir >/dev/null || mal "ENTORNO: docker pause"
lanza "plazo de 10 s" sonda pi plazo "$PUERTA"
compose mudanza.json up -d --no-deps loki > "$TMP/up.log" 2>&1 || { mal "ENTORNO: no se recrea Loki"; cat "$TMP/up.log"; }
recoge
docker unpause prueba-puerta-mimir >/dev/null
compose mudanza.json up -d --no-deps mimir > "$TMP/up.log" 2>&1 || { mal "ENTORNO: no se recrea Mimir"; cat "$TMP/up.log"; }
sonda testigo listos "$MIMIR_NUEVO" "$LOKI_NUEVO" || mal "ENTORNO: no vuelven"
sonda pi sirve "$PUERTA" 30 "con Mimir y Loki en otra dirección" || mal "la puerta se quedó con la dirección vieja"

for c in puerta-vacia puerta-sin-definir; do
    case "$(vida $c)" in *" 0 true false") ;; *) mal "$c se reinició: $(vida $c)" ;; esac
done
if [ "$(vida puerta-vanaheim)" = "$antes" ] && [[ $antes == *" 0 true false" ]]; then
    echo "ok    la puerta no se ha reiniciado en toda la prueba"
else
    mal "la puerta se reinició: $antes -> $(vida puerta-vanaheim)"
    docker logs prueba-puerta-puerta-vanaheim 2>&1 | tail -n 5
fi

echo
if [ "$fallos" = 0 ]; then echo "todas las pruebas pasan [${SECONDS} s]"; else echo "$fallos grupo(s) fallan"; exit 1; fi

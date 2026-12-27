#!/usr/bin/env bash
# prueba-puerta.sh — la puerta de Vanaheim funcionando, con el compose, el nginx, el Mimir y el Loki reales (HIG-273).
#
# escenario.py saca del compose real otro con nombres y direcciones propios (RFC 5737). Los clientes entran por la red
# de la puerta y no por el puerto publicado, porque Docker Desktop cambia ahí la IP de origen. Fases:
#   1. la puerta sola, sin Mimir ni Loki; y las dos sin emisor (vacía y sin definir), en las que no entra nadie
#   2. llegan Mimir y Loki: empieza a servir sin reiniciarse
#   3. las consultas que no son sencillas: 403, y a Mimir no le llega ninguna
#   4. a la vez: lo permitido, los ataques a Mimir y a Loki, los ajenos, las redes y los puertos publicados
#   5. el límite de consultas
#      y, mientras, otras dos puertas a las que se les cambian los ficheros en marcha
#   6. Mimir congelado (plazo de 10 s), y Loki y Mimir recreados con otra dirección
#
# Necesita Docker y python3. Uso: bash deploy/puerta-vanaheim/tests/prueba-puerta.sh
set -uo pipefail

TMP=""; fallos=0
trap limpia EXIT
# shellcheck source=comun.sh
. "$(dirname "$0")/comun.sh"
TMP=$(mktemp -d)

PUERTA=192.0.2.10; VACIA=192.0.2.11; SIN_DEFINIR=192.0.2.12; CAMBIA=192.0.2.13; ROTA=192.0.2.14
MIMIR=192.0.2.20; LOKI=198.51.100.22; LOKI_NUEVO=198.51.100.23; MIMIR_NUEVO=192.0.2.21

levanta completo

fase "1. La puerta sola: arranca sin Mimir ni Loki, y sin emisor no entra nadie"
compose escenario.json up -d --no-deps pi ajeno vecino testigo senuelo > "$TMP/up.log" 2>&1 \
    || { echo "FALLO de entorno: no arrancan los clientes"; cat "$TMP/up.log"; exit 1; }
compose escenario.json up -d --no-deps puerta-vanaheim puerta-vacia puerta-sin-definir puerta-cambia puerta-rota > "$TMP/up.log" 2>&1 \
    || { echo "FALLO la puerta no arranca"; cat "$TMP/up.log"; exit 1; }
for p in "$PUERTA" "$VACIA" "$SIN_DEFINIR" "$CAMBIA" "$ROTA"; do lanza "escucha en $p" sonda testigo abre "$p" 9090 3101; done
recoge
if [ "$fallos" != 0 ]; then
    for c in puerta-vanaheim puerta-vacia puerta-sin-definir puerta-cambia puerta-rota; do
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

# En un despliegue, compose recrea la puerta antes de que lleguen los ficheros nuevos: tiene que enterarse ella sola.
# Dos puertas más, cada una con su copia de los ficheros. Tarda, así que corre a la vez que las fases 4 y 5.
toca() {  # toca <copia> <patrón de ficheros> <programa de sed>: los cambia como un despliegue, con ficheros nuevos
    local antes
    antes=$(cat "$TMP/puerta-$1"/$2 2>/dev/null | cksum)
    sed -i "$3" "$TMP/puerta-$1"/$2
    chmod -R a+rX "$TMP/puerta-$1"
    [ "$(cat "$TMP/puerta-$1"/$2 | cksum)" != "$antes" ] || { echo "FALLO la prueba no encuentra qué cambiar en $2 (busca un 403)"; return 1; }
}
cambio_que_vale() {
    toca cambia '*.conf' 's/403/418/g' || return 1
    sonda pi cambia-a "$CAMBIA" 418 30 || return 1
    # Ahora, un programa de arranque que ni se deja leer: si se reiniciara con él, ya no volvería
    no_vale cambia '*.sh' '$a if then (' "$CAMBIA" 418
}
cambio_que_no_vale() {
    no_vale rota '*.conf' '$a esto no es nginx {' "$ROTA" 403 || return 1
    toca rota '*.conf' '$d; s/403/418/g' || return 1
    echo "      y con el fichero ya corregido:"
    sonda pi cambia-a "$ROTA" 418 30
}
# Lo que se busca en el registro es que diga que no valen: ni «válida» a secas, ni un [error] de nginx por una petición.
# Con LC_ALL=C y (á|a), da igual el idioma del sistema.
NO_VALEN='emerg|syntax error|inv(á|a)lid|no (es|son) v(á|a)lid|no vale'
# El registro va a un fichero y se busca ahí: con pipefail, `docker logs | grep -q` falla a veces aunque encuentre la
# línea, porque grep sale antes de que docker termine de escribir.
registro() { docker logs "prueba-puerta-puerta-$1" > "$TMP/registro-$1" 2>&1; }
no_vale() {  # no_vale <copia> <patrón de ficheros> <programa de sed> <ip> <código de los rechazos>
    local antes lineas r=0
    # Antes de cambiar nada: el aviso puede llegar nada más hacerlo. Por líneas y no por la hora, que en Docker Desktop
    # no es la de esta máquina.
    antes=$(vida "puerta-$1")
    registro "$1" || { echo "FALLO de entorno: docker logs"; return 1; }
    lineas=$(wc -l < "$TMP/registro-$1")
    toca "$1" "$2" "$3" || return 1
    sonda pi sigue-en "$4" "$5" 22 || r=1
    [ "$(vida "puerta-$1")" = "$antes" ] || { echo "FALLO con ficheros que no valen, se reinicia"; r=1; }
    registro "$1" || { echo "FALLO de entorno: docker logs"; return 1; }
    tail -n "+$((lineas + 1))" "$TMP/registro-$1" > "$TMP/registro-$1-nuevo"
    if LC_ALL=C grep -aiqE "$NO_VALEN" "$TMP/registro-$1-nuevo"; then
        echo "ok    y en su registro dice que no valen"
    else
        echo "FALLO en su registro no dice que los ficheros nuevos no valen. Dice:"; r=1
        cat "$TMP/registro-$1-nuevo"
    fi
    return "$r"
}
fase "3. Las consultas que no son sencillas, sin nadie más preguntando"
sonda pi prohibidas "$PUERTA" "$MIMIR" || mal "pasa alguna consulta que no es sencilla"

cambio_que_vale > "$TMP/cambio-1" 2>&1 & pid_vale=$!
cambio_que_no_vale > "$TMP/cambio-2" 2>&1 & pid_no_vale=$!

fase "4. Lo permitido, los ataques, los ajenos, las redes y los puertos"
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
lanza "lo que el Pi necesita" sonda pi permitido "$PUERTA" "$AHORA"
lanza "consultas sencillas" sonda pi permitidas "$PUERTA" "$MIMIR" "$AHORA"
lanza "ataques al 9090 desde el Pi" sonda pi ataques-mimir "$PUERTA" "$MIMIR"
lanza "ataques al 3101 desde el Pi" sonda pi ataques-loki "$PUERTA"
lanza "un ajeno cuya IP empieza igual que la del Pi" sonda ajeno origen "$PUERTA" "$EMISOR"
lanza "el vecino de IP del Pi" sonda vecino origen "$PUERTA" "$EMISOR"
lanza "otro contenedor de las redes de la puerta" sonda testigo origen "$PUERTA" "$EMISOR"
lanza "puertos de más" sonda testigo solo-dos-puertos "$PUERTA"
lanza "control: Mimir alcanza heimdall" desde_red_de mimir "$SENUELO" 3000 si
lanza "la puerta no alcanza Grafana" desde_red_de puerta-vanaheim "$SENUELO" 3000 no
lanza "la puerta no alcanza Alertmanager" desde_red_de puerta-vanaheim "$SENUELO" 9093 no
lanza "puerto 9090 publicado" publicado "http://$IP_LAN:9090/api/v1/query?query=up"
lanza "puerto 3101 publicado" publicado "http://$IP_LAN:3101/loki/api/v1/push" -X POST -d '{}'
lanza "usuario de los procesos" proceso
recoge
echo "-- lo que dicen Mimir y Loki tras los ataques"
sonda testigo compara "$MIMIR" "$LOKI" || mal "a Mimir o a Loki les llegó algo que no debía"
if [ "$(vida mimir)" = "$vida_mimir" ]; then echo "ok    Mimir sigue vivo y sin reiniciarse"; else mal "Mimir se reinició o se paró"; fi

fase "5. Límite de consultas"
sonda pi rafaga "$PUERTA" || mal "límite: ráfaga"
lanza "un ajeno inunda el 9090" sonda ajeno inunda "$PUERTA" 6
lanza "ritmo sostenido" sonda pi ritmo "$PUERTA"
marca="marca-$RANDOM$RANDOM"
lanza "envíos a Loki: tamaño, llegada y sin límite" sonda pi cuerpos "$PUERTA" "$marca"
recoge
sonda testigo esta-en-loki "$LOKI" "$marca" || mal "el envío del Pi no llegó a Loki"

echo "-- ficheros cambiados en marcha: unos que valen, y luego un arranque roto"
wait "$pid_vale" || mal "la puerta no aplica sola los ficheros nuevos, o no aguanta un arranque roto"
cat "$TMP/cambio-1"
echo "-- ficheros cambiados en marcha: unos que no valen, y luego corregidos"
wait "$pid_no_vale" || mal "la puerta no aguanta unos ficheros que no valen, o no los aplica al corregirlos"
cat "$TMP/cambio-2"

fase "6. Mimir congelado, y los dos recreados con otra dirección"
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

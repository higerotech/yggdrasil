#!/usr/bin/env bash
# prueba-corriente.sh — pruebas de yggdrasil-corriente.sh (ADR-0014, fase 2) con ping, systemctl y python3 simulados.
# No apaga nada ni envía paquetes. Direcciones de documentación (RFC 5737). Uso: bash deploy/cd/tests/prueba-corriente.sh
set -uo pipefail

AQUI=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$AQUI/../yggdrasil-corriente.sh"
T=""
trap '[ -n "$T" ] && rm -rf "$T"' EXIT
T=$(mktemp -d)
mkdir -p "$T/bin" "$T/proc"

# ping ... <ip>: responde si la IP está en $STUB/responden
cat > "$T/bin/ping" <<'EOF'
#!/usr/bin/env bash
grep -qxF -- "${*: -1}" "$STUB/responden" 2>/dev/null
EOF
# systemctl poweroff: queda en $STUB/apagados
cat > "$T/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$STUB/apagados"
EOF
# python3 - <mac> <difusion>: el Wake-on-LAN queda en $STUB/wol (el programa llega por stdin y se descarta)
cat > "$T/bin/python3" <<'EOF'
#!/usr/bin/env bash
cat > /dev/null
echo "$2 $3" >> "$STUB/wol"
EOF
chmod +x "$T/bin/"*

CANARIOS="enchufe-sala=192.0.2.11 enchufe-cocina=192.0.2.12"
TESTIGO=192.0.2.1
NIDAVELLIR=192.0.2.2
MAC=02:00:5e:10:00:02

fallos=0
ok()  { echo "ok   $1"; }
mal() { echo "FALLO $1"; fallos=$((fallos + 1)); }
cuenta() { if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi; }
estado() { awk -v k="$1" '$1 == k {print $2}' "$T/estado" 2>/dev/null; }

# luz | apagon | ciego (sin testigo) | luz-sin-nidavellir: qué responde
hay() {
    case "$1" in
        luz)                printf '%s\n' 192.0.2.11 192.0.2.12 "$TESTIGO" "$NIDAVELLIR" ;;
        luz-sin-nidavellir) printf '%s\n' 192.0.2.11 192.0.2.12 "$TESTIGO" ;;
        apagon)             printf '%s\n' "$TESTIGO" ;;
        ciego)              : ;;
    esac > "$T/responden"
}
# pasada <segundo> [VAR=valor ...]: una ejecución del script en ese instante. La salida queda en $T/salida.
pasada() {
    local t=$1; shift
    env PATH="$T/bin:$PATH" STUB="$T" CORRIENTE_ESTADO="$T/estado" CORRIENTE_PROC="$T/proc" CORRIENTE_AHORA="$t" \
        CORRIENTE_CANARIOS="$CANARIOS" CORRIENTE_TESTIGO="$TESTIGO" "$@" bash "$SCRIPT" > "$T/salida" 2>&1
}
limpiar() { rm -f "$T/estado" "$T/apagados" "$T/wol"; }
echo 99999.5 > "$T/proc/uptime"   # lleva mucho arrancado

# --- nidavellir: se apaga tras CORRIENTE_APAGAR_TRAS_S de apagón ------------------------------------
NIDA=(CORRIENTE_APAGAR_TRAS_S=300 CORRIENTE_MODO=actuar)

limpiar; hay luz
pasada 1000 CORRIENTE_CANARIOS="" "${NIDA[@]}"
[ ! -f "$T/estado" ] && ok "sin canarios: no hace nada ni escribe estado" || mal "sin canarios: no hace nada ni escribe estado"
pasada 1000 CORRIENTE_TESTIGO="" "${NIDA[@]}"
[ ! -f "$T/estado" ] && ok "sin testigo: no hace nada" || mal "sin testigo: no hace nada"

pasada 1000 "${NIDA[@]}"
[ "$(estado observacion)" = luz ] && [ "$(estado apagon_inicio)" = 0 ] && ok "con luz: estado luz" || mal "con luz: estado luz"

hay apagon
pasada 1030 "${NIDA[@]}"
[ "$(estado apagon_inicio)" = 1030 ] && grep -q "apagón: ningún canario responde" "$T/salida" \
    && ok "apagón: anota el inicio y lo registra" || mal "apagón: anota el inicio y lo registra"
pasada 1200 "${NIDA[@]}"
[ "$(cuenta "$T/apagados")" = 0 ] && ok "apagón de 170 s (< 300): no apaga" || mal "apagón de 170 s (< 300): no apaga"
pasada 1330 "${NIDA[@]}"
[ "$(cat "$T/apagados" 2>/dev/null)" = poweroff ] && ok "apagón de 300 s, modo actuar: systemctl poweroff" \
    || mal "apagón de 300 s, modo actuar: systemctl poweroff"
pasada 1360 "${NIDA[@]}"
[ "$(cuenta "$T/apagados")" = 1 ] && ok "no pide el apagado dos veces en el mismo apagón" || mal "no pide el apagado dos veces en el mismo apagón"

hay luz
pasada 1400 "${NIDA[@]}"
grep -q "vuelve la luz tras 370 s" "$T/salida" && [ "$(estado apagon_inicio)" = 0 ] && [ "$(estado apagado_pedido)" = 0 ] \
    && ok "vuelve la luz: lo registra y limpia el apagón" || mal "vuelve la luz: lo registra y limpia el apagón"

# Un canario vivo basta para que haya luz
limpiar; printf '%s\n' 192.0.2.12 "$TESTIGO" > "$T/responden"
pasada 1000 "${NIDA[@]}"; pasada 2000 "${NIDA[@]}"
[ "$(estado apagon_inicio)" = 0 ] && [ "$(cuenta "$T/apagados")" = 0 ] && ok "un canario vivo: hay luz" || mal "un canario vivo: hay luz"

# Sin testigo no se concluye nada: ni apaga ni empieza un apagón
limpiar; hay ciego
pasada 1000 "${NIDA[@]}"; pasada 2000 "${NIDA[@]}"
[ "$(estado apagon_inicio)" = 0 ] && [ "$(cuenta "$T/apagados")" = 0 ] && ok "testigo mudo: no concluye apagón" \
    || mal "testigo mudo: no concluye apagón"
grep -q "no sé si hay luz" "$T/salida" && mal "testigo mudo: lo registra solo al cambiar" || ok "testigo mudo: lo registra solo al cambiar"

# Apagón en curso y el testigo calla un rato: conserva el inicio, no apaga mientras no sabe, y apaga al volver a saber
limpiar; hay apagon
pasada 1000 "${NIDA[@]}"; hay ciego; pasada 1400 "${NIDA[@]}"
[ "$(estado apagon_inicio)" = 1000 ] && [ "$(cuenta "$T/apagados")" = 0 ] && ok "testigo mudo en pleno apagón: conserva el inicio y no apaga" \
    || mal "testigo mudo en pleno apagón: conserva el inicio y no apaga"
hay apagon; pasada 1430 "${NIDA[@]}"
[ "$(cuenta "$T/apagados")" = 1 ] && ok "el testigo vuelve y el apagón sigue: apaga" || mal "el testigo vuelve y el apagón sigue: apaga"

# Modo observar (por defecto): solo lo registra
limpiar; hay apagon
pasada 1000 CORRIENTE_APAGAR_TRAS_S=300; pasada 1300 CORRIENTE_APAGAR_TRAS_S=300
[ "$(cuenta "$T/apagados")" = 0 ] && grep -q "observar: apagaría este host" "$T/salida" \
    && ok "modo observar por defecto: registra que apagaría y no apaga" || mal "modo observar por defecto: registra que apagaría y no apaga"
pasada 1330 CORRIENTE_APAGAR_TRAS_S=300
grep -q "observar: apagaría" "$T/salida" && mal "modo observar: lo registra una sola vez" || ok "modo observar: lo registra una sola vez"

# Recién arrancado: espera aunque el apagón dure
limpiar; hay apagon; echo 120.0 > "$T/proc/uptime"
pasada 1000 "${NIDA[@]}"; pasada 1400 "${NIDA[@]}"
[ "$(cuenta "$T/apagados")" = 0 ] && grep -q "arrancó hace 120 s" "$T/salida" && ok "arrancado hace 2 min: no apaga" || mal "arrancado hace 2 min: no apaga"
echo 99999.5 > "$T/proc/uptime"

# Configuración rota: no hace nada
limpiar; hay apagon
pasada 1000 CORRIENTE_MODO=apagar CORRIENTE_APAGAR_TRAS_S=0
rc=$?
[ "$rc" != 0 ] && [ ! -f "$T/estado" ] && ok "modo desconocido: sale con error sin tocar nada" || mal "modo desconocido: sale con error sin tocar nada"
pasada 1000 CORRIENTE_MODO=actuar CORRIENTE_APAGAR_TRAS_S=5m
[ ! -f "$T/estado" ] && [ "$(cuenta "$T/apagados")" = 0 ] && ok "CORRIENTE_APAGAR_TRAS_S no numérico: no hace nada" \
    || mal "CORRIENTE_APAGAR_TRAS_S no numérico: no hace nada"
printf '%s\n' "apagon_inicio x" "hubo_apagon 1" > "$T/estado"
pasada 1000 "${NIDA[@]}"
[ "$(estado apagon_inicio)" = 1000 ] && ok "estado corrupto: se trata como 0" || mal "estado corrupto: se trata como 0"

# --- midgard: despierta a nidavellir cuando vuelve la luz ------------------------------------------
MID=(CORRIENTE_MODO=actuar "CORRIENTE_DESPERTAR_MAC=$MAC" "CORRIENTE_DESPERTAR_IP=$NIDAVELLIR" CORRIENTE_DESPERTAR_BROADCAST=192.0.2.255)

limpiar; hay apagon
pasada 1000 "${MID[@]}"; pasada 2000 "${MID[@]}"
[ "$(cuenta "$T/apagados")" = 0 ] && ok "midgard sin CORRIENTE_APAGAR_TRAS_S: nunca se apaga" || mal "midgard sin CORRIENTE_APAGAR_TRAS_S: nunca se apaga"
hay luz-sin-nidavellir
pasada 2030 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 0 ] && ok "luz hace 0 s: aún no despierta" || mal "luz hace 0 s: aún no despierta"
pasada 2150 "${MID[@]}"
[ "$(cat "$T/wol" 2>/dev/null)" = "$MAC 192.0.2.255" ] && ok "luz estable 120 s y nidavellir mudo: Wake-on-LAN a la difusión" \
    || mal "luz estable 120 s y nidavellir mudo: Wake-on-LAN a la difusión"
pasada 2180 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 1 ] && ok "respeta la pausa entre intentos" || mal "respeta la pausa entre intentos"
pasada 2270 "${MID[@]}"; pasada 2390 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 3 ] && ok "tres intentos" || mal "tres intentos"
pasada 2510 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 3 ] && grep -q "me rindo" "$T/salida" && [ "$(estado hubo_apagon)" = 0 ] \
    && ok "tras tres intentos se rinde y lo registra" || mal "tras tres intentos se rinde y lo registra"
pasada 2900 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 3 ] && ok "rendido: no vuelve a intentarlo" || mal "rendido: no vuelve a intentarlo"

# nidavellir vuelve solo (Restore on AC Power Loss): no hace falta despertarlo
limpiar; hay apagon; pasada 1000 "${MID[@]}"; hay luz; pasada 1100 "${MID[@]}"; pasada 1300 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 0 ] && [ "$(estado hubo_apagon)" = 0 ] && ok "nidavellir responde: no envía nada y cierra" \
    || mal "nidavellir responde: no envía nada y cierra"

# nidavellir apagado sin apagón (a mano): no se despierta
limpiar; hay luz-sin-nidavellir; pasada 1000 "${MID[@]}"; pasada 5000 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 0 ] && ok "sin apagón previo: no despierta a nadie" || mal "sin apagón previo: no despierta a nadie"

# midgard murió con el UPS vacío y arranca con el apagón aún en su estado
limpiar; printf '%s\n' "apagon_inicio 1000" "hubo_apagon 1" "luz_desde 0" "observacion apagon" > "$T/estado"
hay luz-sin-nidavellir; pasada 9000 "${MID[@]}"; pasada 9130 "${MID[@]}"
[ "$(cuenta "$T/wol")" = 1 ] && ok "midgard vuelve tras vaciarse el UPS: despierta a nidavellir" || mal "midgard vuelve tras vaciarse el UPS: despierta a nidavellir"

# Modo observar: solo lo registra
limpiar; hay apagon; pasada 1000 "${MID[@]:1}"; hay luz-sin-nidavellir; pasada 1100 "${MID[@]:1}"; pasada 1300 "${MID[@]:1}"
[ "$(cuenta "$T/wol")" = 0 ] && grep -q "observar: despertaría" "$T/salida" && ok "modo observar: registra que despertaría y no envía" \
    || mal "modo observar: registra que despertaría y no envía"

# MAC mal formada: no despierta
limpiar; hay apagon; pasada 1000 "${MID[@]}" CORRIENTE_DESPERTAR_MAC=02:00:5e:10:00; hay luz-sin-nidavellir
pasada 1100 "${MID[@]}" CORRIENTE_DESPERTAR_MAC=02:00:5e:10:00; pasada 1300 "${MID[@]}" CORRIENTE_DESPERTAR_MAC=02:00:5e:10:00
[ "$(cuenta "$T/wol")" = 0 ] && grep -q "mal formados" "$T/salida" && ok "MAC mal formada: no despierta y lo dice" || mal "MAC mal formada: no despierta y lo dice"

echo
[ "$fallos" -eq 0 ] && echo "todas las pruebas pasan" || { echo "$fallos prueba(s) fallan"; exit 1; }

// Nodo function "Historia de midgard" del tablero Hlidskjalf (HIG-233, ADR-0015): consultas de rango
// fijas a Mimir, agregadas en tres niveles (60 min, 24 h y 30 d), cada uno con su propia caché en el
// contexto del nodo. La respuesta sigue contratos/hlidskjalf-historia-v1.schema.json.
//
// - No lee parámetros: las consultas, las ventanas y los pasos viven aquí. Quien tenga el token no
//   puede usar el tablero para pedirle a Mimir rangos enormes en bucle.
// - Un nivel se recalcula cuando caduca su TTL, una sola vez aunque lleguen varias peticiones: las
//   que llegan mientras se calcula esperan al mismo resultado. Como mucho 4 consultas a la vez.
// - Nunca se inventa historia: los huecos van como null, nunca como 0. Si falla una consulta, su
//   bloque va a null y el nivel lleva `parcial`. Si fallan todas las de un nivel (Mimir no responde),
//   se sirve la última caché buena con su `generado_en`, que deja ver su edad.
// - Eventos de 24 h (HIG-236): `ALERTS{alertstate="firing"}` con paso de 60 s, convertido aquí en
//   rachas con la entidad de la sección 3 de los contratos (la misma regla que el resumen v2). La
//   tendencia de cada incidente sale de los bloques de 24 h de su entidad: pérdida de la WAN, bytes en
//   riesgo de la colección o contadores SMART de los discos del host.
const consultar = global.get("consultarJson");
const MIMIR = env.get("HLIDSKJALF_MIMIR_URL") || "http://mimir:9090";
const DESFASE_UTC_S = -14400;   // los días de la tira de 30 d son días locales de midgard (UTC−4)
const A_LA_VEZ = 4;
const LIMITE_MS = 5000;
const TTL_PARCIAL_S = 60;       // un nivel parcial se reintenta pronto aunque su TTL sea de 1 h

const r1 = (v) => Math.round(v * 10) / 10;
const r4 = (v) => Math.round(v * 1e4) / 1e4;
const entero = (v) => Math.round(v);

// Las consultas de la ADR-0015 (sección 7 de los contratos), con un `by` explícito: deja solo las
// etiquetas útiles (sin `instance` ni `job`) y garantiza una serie por combinación. Las series de
// midgard no llevan `host`: salen como host "midgard".
const NIVELES = {
    "60m": {
        paso: 60, puntos: 60, ttl: 60,
        bloques: {
            wan_latencia_p95_ms: { q: "max by (wan) (wan:latencia_p95:5m) * 1000", etiquetas: ["wan"], redondeo: r1 },
            wan_perdida_pct: { q: "max by (wan) (wan:perdida_pct:5m)", etiquetas: ["wan"], redondeo: r1 },
        },
    },
    "24h": {
        paso: 1800, puntos: 48, ttl: 300, eventos: true,
        bloques: {
            wan_up: { q: "avg by (wan) (avg_over_time(wan:up[30m]))", etiquetas: ["wan"], redondeo: r4 },
            // Sleipnir publica el último resultado en cada scrape: solo cuenta la media hora en la que
            // cambió la marca de su última medición (que lleva `wan`, no `direccion`). El resto, null.
            wan_throughput_mbps: {
                q: "max by (wan, direccion) (last_over_time(wan_throughput_mbps[30m]) and on (wan) (changes(wan_throughput_ultima_medicion_timestamp_seconds[30m]) > 0))",
                etiquetas: ["wan", "direccion"], redondeo: r1,
            },
            disco_temperatura_c: { q: 'avg by (host, disco) (avg_over_time(yggdrasil_smart_atributo{id="194"}[30m])) or avg by (host, disco) (avg_over_time(yggdrasil_nvme_temperatura_celsius[30m]))', etiquetas: ["host", "disco"], redondeo: r1 },
            cpu_temperatura_c: { q: "avg by (host) (avg_over_time(yggdrasil_cpu_temperatura_celsius[30m]))", etiquetas: ["host"], redondeo: r1 },
            fs_uso: { q: "1 - max by (host, punto) (yggdrasil_fs_libre_bytes) / max by (host, punto) (yggdrasil_fs_tamano_bytes)", etiquetas: ["host", "punto"], redondeo: r4 },
            servicio_ok: { q: "min by (host, tipo, nombre) (min_over_time(yggdrasil_servicio_ok[30m]))", etiquetas: ["host", "tipo", "nombre"], redondeo: entero },
            // Tendencia de los incidentes (HIG-236): el máximo de cada media hora, para que un pico no se pierda
            wan_perdida_pct: { q: "max by (wan) (max_over_time(wan:perdida_pct:5m[30m]))", etiquetas: ["wan"], redondeo: r1 },
            fafnir_en_riesgo_bytes: { q: "max by (coleccion) (max_over_time(fafnir_coleccion_en_riesgo_bytes[30m]))", etiquetas: ["coleccion"], redondeo: entero },
            smart_contadores: { q: 'max by (host, disco, id) (max_over_time(yggdrasil_smart_atributo{id=~"5|187|197|198"}[30m]))', etiquetas: ["host", "disco", "contador"], redondeo: entero },
        },
    },
    "30d": {
        paso: 86400, puntos: 31, ttl: 3600, local: true,
        bloques: {
            hogar_up: { q: "avg(avg_over_time(hogar:up[1d]))", etiquetas: [], redondeo: r4 },
            wan_up: { q: "avg by (wan) (avg_over_time(wan:up[1d]))", etiquetas: ["wan"], redondeo: r4 },
            fafnir_en_riesgo_bytes: { q: "max by (coleccion) (max_over_time(fafnir_coleccion_en_riesgo_bytes[1d]))", etiquetas: ["coleccion"], redondeo: entero },
            // Bytes con menos copias sanas de las que pide su colección (HIG-238): el KPI de protección y su tira.
            // FAFNIR publica una vez al día (06:00), así que el último punto es el valor actual.
            fafnir_bajo_politica_bytes: { q: "max by (coleccion) (max_over_time(fafnir_coleccion_bajo_politica_bytes[1d]))", etiquetas: ["coleccion"], redondeo: entero },
            servicios_host_ok: { q: 'min by (host) (avg_over_time(yggdrasil_servicio_ok{tipo="contenedor"}[1d]))', etiquetas: ["host"], redondeo: r4 },
            // Tira de ejecuciones (HIG-234): el resultado del último intento que EMPEZÓ ese día (time() es
            // la medianoche final del día); un día sin intento no tiene punto, y sale null («sin datos»).
            respaldo_resultado: {
                q: "max by (host, respaldo) (last_over_time(yggdrasil_respaldo_resultado[1d]) and on (host, respaldo) (last_over_time(yggdrasil_respaldo_ultimo_intento_timestamp_seconds[1d]) > time() - 86400))",
                etiquetas: ["host", "respaldo"], redondeo: entero,
            },
        },
    },
};
// Valores que admite el esquema en las etiquetas con forma fija: una serie que no cuadra se descarta.
const VALIDAS = { wan: /^wan[0-9]+$/, direccion: /^(down|up)$/, tipo: /^(contenedor|unidad)$/, respaldo: /^[a-z0-9_-]+$/ };

// Rejilla de un nivel. 60m y 24h acaban en el último múltiplo del paso. En 30d cada punto es un día
// local que empieza a medianoche y se evalúa al final del día (`[1d]` mira hacia atrás); el último es
// el día en curso, que se evalúa a la medianoche siguiente y solo ve las muestras hasta ahora.
function rejilla(def, ahora) {
    const fin = def.local
        ? Math.floor((ahora + DESFASE_UTC_S) / def.paso) * def.paso - DESFASE_UTC_S
        : Math.floor(ahora / def.paso) * def.paso;
    return { inicio: fin - (def.puntos - 1) * def.paso, evaluacion: def.local ? def.paso : 0 };
}

const corto = (v) => String(v).slice(0, 100);
const numero = (v) => { const n = Number(v); return Number.isFinite(n) ? n : null; };
// La matriz de query_range, en series con sus etiquetas útiles y exactamente `puntos` valores.
function series(resultado, b, def, inicio, evaluacion) {
    const salida = [];
    for (const s of resultado) {
        const m = s.metric || {};
        const etiquetas = {};
        for (const e of b.etiquetas) {
            etiquetas[e] = e === "host" ? corto(m.host || "midgard")
                : e === "contador" ? CONTADORES[m.id] || null
                : m[e] === undefined ? null : corto(m[e]);
        }
        if (Object.entries(etiquetas).some(([e, v]) => v === null || (VALIDAS[e] && !VALIDAS[e].test(v)))) continue;
        const valores = new Array(def.puntos).fill(null);
        for (const [t, v] of s.values || []) {
            const i = Math.round((Number(t) - evaluacion - inicio) / def.paso);
            const n = numero(v);
            if (i >= 0 && i < def.puntos && n !== null) valores[i] = b.redondeo(n);
        }
        salida.push({ ...etiquetas, valores });
    }
    // Orden estable entre refrescos: midgard primero y después por etiquetas
    const clave = (s) => b.etiquetas.map((e) => (e === "host" && s.host === "midgard" ? "" : s[e])).join("\u0000");
    return salida.sort((x, y) => (clave(x) < clave(y) ? -1 : clave(x) > clave(y) ? 1 : 0));
}

// --- Eventos (HIG-236) ---
const CONTADORES = { 5: "reasignados", 187: "no_corregidos", 197: "pendientes", 198: "incorregibles" };
const GRAVEDAD = { critical: 0, warning: 1, info: 2 };
const PASO_EVENTOS = 60;
const MAX_EVENTOS = 500;   // maxItems del esquema: si hubiera más, quedan las más recientes
// Igual que en hlidskjalf-resumen.js: la tablet empareja los eventos con los incidentes por entidad,
// así que la regla y el recorte de los id tienen que ser los mismos (lo prueba hlidskjalf.test.mjs).
const recortar = (t, n = 300) => { const s = String(t === undefined || t === null ? "" : t); return s.length > n ? s.slice(0, n - 1) + "…" : s; };
function entidad(l) {
    const host = l.host || null;
    const id = (v) => recortar(v, 100);
    if (l.wan) return { tipo: "wan", id: id(l.wan), host: null };
    if (l.coleccion) return { tipo: "coleccion", id: id(l.coleccion), host: null };
    if (l.disco) return { tipo: "host", id: id(host || "midgard"), host: null };
    if (l.nombre) return { tipo: "servicio", id: id(l.nombre), host: host || "midgard" };
    if (l.servicio === "thor" || l.servicio === "baldr") return { tipo: "host", id: id(host || "midgard"), host: null };
    return { tipo: "servicio", id: id(l.servicio || l.alertname), host };
}
// Las etiquetas de una alerta, sin el nombre de la serie ni el estado: ALERTS y ALERTS_FOR_STATE coinciden.
const firma = (m) => JSON.stringify(Object.keys(m).filter((k) => k !== "__name__" && k !== "alertstate").sort().map((k) => [k, m[k]]));

// Rachas: tramos seguidos de `firing` de cada alerta. Una racha que sigue al final de la ventana tiene
// `fin` null; si no, `fin` es la primera evaluación en la que ya no estaba. Una que ya venía de antes de
// la ventana toma su inicio de ALERTS_FOR_STATE (el `activeAt` de Prometheus, cuando pasó a pendiente)
// si lo hay; si no, el borde de la ventana.
function rachas(resultado, activaDesde, desde, hasta) {
    const salida = [];
    for (const s of resultado) {
        const m = s.metric || {};
        if (!m.alertname) continue;
        const ts = (s.values || []).map(([t]) => Number(t)).filter(Number.isFinite).sort((a, b) => a - b);
        for (let i = 0; i < ts.length;) {
            let j = i;
            while (j + 1 < ts.length && ts[j + 1] - ts[j] <= PASO_EVENTOS * 1.5) j++;
            let inicio = ts[i];
            const antes = ts[i] <= desde ? activaDesde.get(firma(m)) : undefined;
            if (antes !== undefined && antes < inicio) inicio = Math.floor(antes);
            salida.push({
                alerta: recortar(m.alertname, 100),
                severidad: m.severity in GRAVEDAD ? m.severity : "warning",
                entidad: entidad(m),
                inicio,
                fin: ts[j] >= hasta ? null : ts[j] + PASO_EVENTOS,
            });
            i = j + 1;
        }
    }
    salida.sort((x, y) => (x.inicio - y.inicio) || x.alerta.localeCompare(y.alerta));
    return salida.slice(-MAX_EVENTOS);
}

// Ejecuta las tareas con un máximo de A_LA_VEZ en vuelo.
async function enLotes(tareas) {
    const resultados = new Array(tareas.length);
    let siguiente = 0;
    const trabajador = async () => {
        while (siguiente < tareas.length) { const i = siguiente++; resultados[i] = await tareas[i](); }
    };
    await Promise.all(Array.from({ length: Math.min(A_LA_VEZ, tareas.length) }, trabajador));
    return resultados;
}

const consultaRango = (q, desde, hasta, paso) =>
    `${MIMIR}/api/v1/query_range?query=${encodeURIComponent(q)}&start=${desde}&end=${hasta}&step=${paso}`;

// Calcula los niveles pedidos con un solo grupo de hasta A_LA_VEZ consultas.
async function calcular(nombres, ahora) {
    const tareas = [];
    const planes = nombres.map((nombre) => {
        const def = NIVELES[nombre];
        const { inicio, evaluacion } = rejilla(def, ahora);
        const bloques = {};
        const errores = [];
        for (const [clave, b] of Object.entries(def.bloques)) {
            tareas.push(async () => {
                try {
                    const r = await consultar(consultaRango(b.q, inicio + evaluacion, inicio + evaluacion + (def.puntos - 1) * def.paso, def.paso), LIMITE_MS);
                    if (!r || r.status !== "success" || !r.data || r.data.resultType !== "matrix") throw new Error("respuesta inesperada");
                    bloques[clave] = { series: series(r.data.result, b, def, inicio, evaluacion) };
                } catch (e) {
                    bloques[clave] = null;
                    errores.push(`${clave}: ${e.message}`);
                }
            });
        }
        const plan = { nombre, def, inicio, bloques, errores, consultas: Object.keys(def.bloques).length };
        if (def.eventos) {
            // Las últimas 24 h hasta el último minuto entero, aparte de la rejilla de 30 min
            const hasta = Math.floor(ahora / PASO_EVENTOS) * PASO_EVENTOS;
            const desde = hasta - 86400;
            const activaDesde = new Map();
            let firing = null;
            plan.consultas += 1;
            tareas.push(async () => {
                try {
                    const r = await consultar(consultaRango('ALERTS{alertstate="firing"}', desde, hasta, PASO_EVENTOS), LIMITE_MS);
                    if (!r || r.status !== "success" || !r.data || r.data.resultType !== "matrix") throw new Error("respuesta inesperada");
                    firing = r.data.result;
                } catch (e) {
                    errores.push(`eventos: ${e.message}`);
                }
            });
            // Solo afina el inicio de las rachas que ya venían de antes: si falla, se queda el borde
            tareas.push(async () => {
                try {
                    const r = await consultar(`${MIMIR}/api/v1/query?query=${encodeURIComponent("ALERTS_FOR_STATE")}&time=${desde}`, LIMITE_MS);
                    for (const s of (r && r.data && r.data.result) || []) {
                        const v = numero(s.value && s.value[1]);
                        if (v !== null) activaDesde.set(firma(s.metric || {}), v);
                    }
                } catch (e) { /* sin activeAt: el inicio es el borde de la ventana */ }
            });
            plan.eventos = () => (firing === null ? null : rachas(firing, activaDesde, desde, hasta));
        }
        return plan;
    });
    await enLotes(tareas);
    return planes.map(({ nombre, def, inicio, bloques, errores, consultas, eventos }) => {
        const ordenados = Object.fromEntries(Object.keys(def.bloques).map((k) => [k, bloques[k]]));
        const nivel = { generado_en: ahora, inicio, paso: def.paso, puntos: def.puntos, parcial: false, bloques: ordenados };
        if (eventos) nivel.eventos = eventos();
        if (def.local) nivel.ultimo_parcial = true;
        nivel.parcial = errores.length > 0 || Object.values(ordenados).some((v) => v === null) || nivel.eventos === null;
        return { nombre, nivel, errores, todosFallan: errores.length === consultas };
    });
}

const ahora = Math.floor(Date.now() / 1000);
// estado = { cache: { nivel: { nivel, vence } }, vuelo: Promise | null, aviso: texto del último fallo }
const estado = context.get("historia") || { cache: {}, vuelo: null, aviso: null };
context.set("historia", estado);

const caducados = () => Object.keys(NIVELES).filter((n) => !estado.cache[n] || estado.cache[n].vence <= ahora);
// Una sola petición en vuelo: las demás esperan al mismo cálculo antes de mirar la caché.
while (estado.vuelo) await estado.vuelo.catch(() => {});
const pendientes = caducados();
if (pendientes.length) {
    estado.vuelo = (async () => {
        const calculados = await calcular(pendientes, ahora);
        const fallos = [];
        for (const { nombre, nivel, errores, todosFallan } of calculados) {
            const anterior = estado.cache[nombre];
            if (todosFallan && anterior) {
                // Mimir no responde: la última caché buena, con su generado_en; se reintenta en la próxima
                anterior.vence = ahora;
            } else {
                estado.cache[nombre] = { nivel, vence: ahora + (nivel.parcial && errores.length ? TTL_PARCIAL_S : NIVELES[nombre].ttl) };
            }
            fallos.push(...errores.map((e) => `${nombre} ${e}`));
        }
        // Un aviso por cambio, no uno por petición (la tablet pide cada 60 s)
        const aviso = fallos.length ? `Hlidskjalf: la historia salió incompleta (${fallos.join("; ")})` : null;
        if (aviso !== estado.aviso) node.warn(aviso || "Hlidskjalf: la historia vuelve a estar completa");
        estado.aviso = aviso;
    })();
    try { await estado.vuelo; } finally { estado.vuelo = null; }
}

const niveles = Object.fromEntries(Object.keys(NIVELES).map((n) => [n, estado.cache[n].nivel]));
msg.payload = {
    version: 1,
    generado_en: ahora,
    parcial: Object.values(niveles).some((n) => n.parcial),
    desfase_utc_s: DESFASE_UTC_S,
    niveles,
};
msg.statusCode = 200;
msg.headers = { "Cache-Control": "no-store" };
return msg;

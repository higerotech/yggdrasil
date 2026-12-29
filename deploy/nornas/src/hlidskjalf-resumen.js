// Nodo function "Resumen de midgard" del tablero Hlidskjalf: una consulta instantánea a Mimir con
// todas las series que pinta la tablet, más las alertas y los silencios de Gjallarhorn, convertidos
// en un JSON pequeño. La tablet no habla PromQL ni carga Grafana: recibe solo lo que dibuja. Si una
// fuente no responde, su sección va vacía y `fuentes` lo dice; el tablero lo muestra en vez de dar
// por buena una pantalla en verde.
//
// Thor corre también en otros hosts (nidavellir): sus series llevan la etiqueta `host` y las de
// midgard no. `host` y `servicios` son de midgard, como siempre; cada otro host va en `hosts`, con
// sus discos, volúmenes y servicios aparte (los dos tienen un sda).
//
// Resumen v2 (HIG-235, docs/02-design/hlidskjalf-v2-contratos.md): conserva todo el v1 y añade el
// estado global, los incidentes (alertas agrupadas por entidad), los avisos, los hallazgos
// operacionales (silencios y contadores SMART estables) y la frescura de cada fuente.
const consultar = global.get("consultarJson");
const MIMIR = env.get("HLIDSKJALF_MIMIR_URL") || "http://mimir:9090";
const GJALLARHORN = env.get("HLIDSKJALF_GJALLARHORN_URL") || "http://gjallarhorn:9093";

const SERIES = [
    "wan:up", "wan:perdida_pct:5m", "wan:latencia_p95:5m", "wan:disponibilidad:30d", "wan:slo_throughput_mbps",
    "hogar:up", "hogar:disponibilidad:30d",
    "wan_throughput_mbps", "wan_throughput_ultima_medicion_timestamp_seconds", "wan_throughput_medicion_en_curso",
    "yggdrasil_wan_en_ruta", "yggdrasil_thor_timestamp_seconds",
    "yggdrasil_smart_atributo", "yggdrasil_smart_salud", "yggdrasil_smart_lectura_ok",
    "yggdrasil_nvme_temperatura_celsius", "yggdrasil_nvme_horas",
    "yggdrasil_fs_montado", "yggdrasil_fs_tamano_bytes", "yggdrasil_fs_libre_bytes",
    "yggdrasil_disco_rotacional", "yggdrasil_disco_errores_kernel_15m",
    "yggdrasil_servicio_ok", "yggdrasil_respaldo_ultimo_exito_timestamp_seconds",
    "yggdrasil_arranque_timestamp_seconds", "yggdrasil_cpu_temperatura_celsius",
    // Lo que enseña Vör y la tablet no (HIG-295)
    "yggdrasil_pia_tunel_up", "yggdrasil_pia_desvio_activo", "yggdrasil_pia_equipos",
    "host:cpu_pct:5m", "yggdrasil_memoria_total_bytes", "yggdrasil_memoria_disponible_bytes",
    "yggdrasil_actualizacion_ultimo_exito_timestamp_seconds", "yggdrasil_actualizacion_resultado",
    "yggdrasil_respaldo_resultado",
];
// Atributos SMART que enseña el tablero (los que publica Thor y vigila DiscoEmpeora, más contexto).
const SMART = { 5: "reasignados", 187: "no_corregidos", 197: "pendientes", 198: "incorregibles", 199: "errores_cable", 194: "temperatura_c", 9: "horas" };
// Los que vigila DiscoEmpeora: distintos de cero y sin la alerta, son un hallazgo (contratos, sección 5)
const VIGILADOS = ["reasignados", "no_corregidos", "pendientes", "incorregibles"];
const GRAVEDAD = { critical: 0, warning: 1, info: 2 };
const UMBRAL_THOR_S = 300;        // ThorSinMetricas y tablero.js
const UMBRAL_SLEIPNIR_S = 28800;  // SleipnirSinMedicion, 8 h

// `up` de Thor: un host colgado no tiene series (caducan a los 5 min), pero su `up` sigue, a 0.
// `or` compara las etiquetas sin el nombre: `up{instance,job}` coincide con
// `yggdrasil_thor_timestamp_seconds{instance,job}` y se descartaba justo con el host en marcha (0.5.17).
// La etiqueta `serie` lo hace distinto.
const consulta = `{__name__=~"${SERIES.join("|")}"} or label_replace(up{job="thor"}, "serie", "up", "", "")`;
// Todas las alertas, también las silenciadas e inhibidas: una silenciada es un hallazgo, y una
// DiscoEmpeora silenciada sigue diciendo que ese disco no es un hallazgo por contador.
const [prom, am, sil] = await Promise.allSettled([
    consultar(`${MIMIR}/api/v1/query?query=${encodeURIComponent(consulta)}`, 5000),
    consultar(`${GJALLARHORN}/api/v2/alerts?active=true&silenced=true&inhibited=true&unprocessed=false`, 5000),
    consultar(`${GJALLARHORN}/api/v2/silences`, 5000),
]);

const ahora = Math.round(Date.now() / 1000);
const mimirOk = prom.status === "fulfilled" && prom.value && prom.value.status === "success";
const series = mimirOk ? prom.value.data.result : [];
const num = (v) => { const n = Number(v); return Number.isFinite(n) ? n : null; };
// `host` del filtro: el de la serie, o "" para las de midgard, que no lo llevan.
const de = (nombre, filtro = {}) => series.filter((s) => s.metric.__name__ === nombre &&
    (s.metric.host || "") === (filtro.host || "") &&
    Object.entries(filtro).every(([k, v]) => k === "host" || s.metric[k] === v));
const valor = (nombre, filtro) => { const s = de(nombre, filtro)[0]; return s ? num(s.value[1]) : null; };
const hace = (ts) => (ts === null ? null : Math.max(0, ahora - ts));

const wans = [...new Set(series.filter((s) => s.metric.wan && /^wan[0-9]+$/.test(s.metric.wan)).map((s) => s.metric.wan))].sort();
const wan = wans.map((w) => {
    const latencia = valor("wan:latencia_p95:5m", { wan: w });
    return {
        wan: w,
        up: valor("wan:up", { wan: w }),
        en_ruta: valor("yggdrasil_wan_en_ruta", { wan: w }),
        perdida_pct: valor("wan:perdida_pct:5m", { wan: w }),
        latencia_p95_ms: latencia === null ? null : Math.round(latencia * 10000) / 10,
        disponibilidad_30d: valor("wan:disponibilidad:30d", { wan: w }),
        bajada_mbps: valor("wan_throughput_mbps", { wan: w, direccion: "down" }),
        subida_mbps: valor("wan_throughput_mbps", { wan: w, direccion: "up" }),
        slo_bajada_mbps: valor("wan:slo_throughput_mbps", { wan: w, direccion: "down" }),
        slo_subida_mbps: valor("wan:slo_throughput_mbps", { wan: w, direccion: "up" }),
        medicion_hace_s: hace(valor("wan_throughput_ultima_medicion_timestamp_seconds", { wan: w })),
        sleipnir_midiendo: valor("wan_throughput_medicion_en_curso", { wan: w }),
    };
});

const discosDe = (host) => [...new Set(de("yggdrasil_smart_lectura_ok", { host }).map((s) => s.metric.disco))].sort().map((d) => {
    const f = { host, disco: d };
    const disco = { disco: d, lectura_ok: valor("yggdrasil_smart_lectura_ok", f), salud: valor("yggdrasil_smart_salud", f) };
    for (const [id, clave] of Object.entries(SMART)) disco[clave] = valor("yggdrasil_smart_atributo", { ...f, id });
    // Un NVMe no tiene atributos ATA: su temperatura y sus horas salen de su registro de salud (HIG-266)
    if (disco.temperatura_c === null) disco.temperatura_c = valor("yggdrasil_nvme_temperatura_celsius", f);
    if (disco.horas === null) disco.horas = valor("yggdrasil_nvme_horas", f);
    disco.rotacional = valor("yggdrasil_disco_rotacional", f);
    disco.errores_kernel = valor("yggdrasil_disco_errores_kernel_15m", f);
    return disco;
});
const fsDe = (host) => de("yggdrasil_fs_montado", { host }).map((s) => s.metric.punto).sort().map((p) => ({
    punto: p,
    montado: valor("yggdrasil_fs_montado", { host, punto: p }),
    tamano_bytes: valor("yggdrasil_fs_tamano_bytes", { host, punto: p }),
    libre_bytes: valor("yggdrasil_fs_libre_bytes", { host, punto: p }),
}));
const serviciosDe = (host) => de("yggdrasil_servicio_ok", { host })
    .map((s) => ({ tipo: s.metric.tipo, nombre: s.metric.nombre, ok: num(s.value[1]) }))
    .sort((a, b) => (a.tipo === b.tipo ? a.nombre.localeCompare(b.nombre) : a.tipo === "contenedor" ? -1 : 1));
const temperatura = (host) => { const t = valor("yggdrasil_cpu_temperatura_celsius", { host }); return t === null ? null : Math.round(t); };
// Para Vör (HIG-295): en %, con un decimal
const decima = (v) => (v === null ? null : Math.round(v * 10) / 10);
const usoDe = (host) => {
    const total = valor("yggdrasil_memoria_total_bytes", { host });
    const disponible = valor("yggdrasil_memoria_disponible_bytes", { host });
    const exito = valor("yggdrasil_actualizacion_ultimo_exito_timestamp_seconds", { host });
    return {
        cpu_pct: decima(valor("host:cpu_pct:5m", { host })),
        memoria_pct: total > 0 && disponible !== null ? decima(100 * (1 - disponible / total)) : null,
        actualizacion: { ultimo_exito: exito, hace_s: hace(exito), resultado: valor("yggdrasil_actualizacion_resultado", { host }) },
    };
};
const discos = discosDe("");
const fs = fsDe("");
// Un respaldo por etiqueta `respaldo` (Yggdrasil, Bifrost...). Sin etiqueta es el de Yggdrasil:
// así lo publicaba Thor antes de admitir varios.
const respaldosDe = (host) => de("yggdrasil_respaldo_ultimo_exito_timestamp_seconds", { host })
    .map((s) => {
        const ts = num(s.value[1]);
        return { nombre: s.metric.respaldo || "yggdrasil", ultimo_exito: ts, hace_h: ts === null ? null : Math.floor(hace(ts) / 3600) };
    })
    .sort((a, b) => (a.nombre === "yggdrasil" ? -1 : b.nombre === "yggdrasil" ? 1 : a.nombre.localeCompare(b.nombre)));
// De uno que nunca salió bien solo hay su resultado. Los de midgard no lo llevan: la tablet los pinta y no cambia (HIG-295)
const sinExito = (host) => de("yggdrasil_respaldo_resultado", { host })
    .filter((s) => !de("yggdrasil_respaldo_ultimo_exito_timestamp_seconds", { host, respaldo: s.metric.respaldo }).length)
    .map((s) => ({ nombre: s.metric.respaldo || "yggdrasil", ultimo_exito: null, hace_h: null }));
const respaldos = respaldosDe("");
const respaldo = respaldos.find((r) => r.nombre === "yggdrasil") || { ultimo_exito: null, hace_h: null };
const servicios = serviciosDe("");
// Los otros hosts, por su `up` de Thor: sigue ahí (a 0) aunque el host esté colgado.
const hosts = [...new Set(series.filter((s) => s.metric.__name__ === "up" && s.metric.host).map((s) => s.metric.host))].sort().map((h) => ({
    nombre: h,
    up: valor("up", { host: h }),
    thor_hace_s: hace(valor("yggdrasil_thor_timestamp_seconds", { host: h })),
    arranque_hace_s: hace(valor("yggdrasil_arranque_timestamp_seconds", { host: h })),
    cpu_temperatura_c: temperatura(h),
    discos: discosDe(h),
    fs: fsDe(h),
    servicios: serviciosDe(h),
    respaldos: respaldosDe(h).concat(sinExito(h)),
    ...usoDe(h),
}));
const thorHaceS = hace(valor("yggdrasil_thor_timestamp_seconds"));

// --- Gjallarhorn: alertas, silencios y su reparto ---------------------------------------------
const amOk = am.status === "fulfilled" && Array.isArray(am.value);
const silOk = sil.status === "fulfilled" && Array.isArray(sil.value);
const todas = amOk ? am.value.filter((a) => a && a.labels && a.labels.alertname) : [];
const silencios = new Map((silOk ? sil.value : []).map((s) => [s.id, s]));
const estado = (a) => a.status || { state: "active", silencedBy: [], inhibitedBy: [] };
const inhibida = (a) => (estado(a).inhibitedBy || []).length > 0;
// El silencio de una alerta, si se puede leer. Si no (falló /silences o caducó entre las dos
// peticiones), la alerta cuenta como activa: es más seguro enseñar de más que esconder (RS de
// «silencio usado para esconder», PRD).
const silencioDe = (a) => {
    const ids = estado(a).silencedBy || [];
    if (!ids.length || inhibida(a)) return null;
    const s = ids.map((id) => silencios.get(id)).find(Boolean);
    return s && s.comment !== undefined && s.endsAt ? s : undefined;
};
const activas = todas.filter((a) => !inhibida(a) && !silencioDe(a));
const silenciadas = todas.filter((a) => silencioDe(a));

const corto = (t, n = 300) => { const s = String(t === undefined || t === null ? "" : t); return s.length > n ? s.slice(0, n - 1) + "…" : s; };
const severidad = (a) => (a.labels.severity in GRAVEDAD ? a.labels.severity : "warning");
const anotacion = (a, k) => (a.annotations && a.annotations[k]) || null;
const alerta = (a) => ({
    nombre: a.labels.alertname,
    severidad: severidad(a),
    titulo: corto(anotacion(a, "titulo") || anotacion(a, "resumen") || a.labels.alertname),
    resumen: corto(anotacion(a, "resumen") || a.labels.alertname),
    desde: a.startsAt,
});
const porGravedad = (x, y) => (GRAVEDAD[x.severidad] - GRAVEDAD[y.severidad]) || String(x.desde).localeCompare(String(y.desde));
const porAntiguedad = (x, y) => String(x.desde).localeCompare(String(y.desde));

// Entidad de una alerta (contratos, sección 3): gana la primera regla que encaja. `disco` va antes
// que `nombre`: DiscoEmpeora y DiscoErroresDeCable llevan el `nombre` del atributo SMART
// (Current_Pending_Sector) y son del host, no de un servicio con ese nombre.
function entidad(l) {
    const host = l.host || null;
    const id = (v) => corto(v, 100);
    if (l.wan) return { tipo: "wan", id: id(l.wan), host: null };
    if (l.coleccion) return { tipo: "coleccion", id: id(l.coleccion), host: null };
    if (l.disco) return { tipo: "host", id: id(host || "midgard"), host: null };
    if (l.nombre) return { tipo: "servicio", id: id(l.nombre), host: host || "midgard" };
    if (l.servicio === "thor" || l.servicio === "baldr") return { tipo: "host", id: id(host || "midgard"), host: null };
    return { tipo: "servicio", id: id(l.servicio || l.alertname), host };
}
const clave = (e) => `${e.tipo}:${e.host || ""}:${e.id}`;

// Recordatorios: siempre avisos, sea cual sea su severidad. Nunca abren un incidente.
const recordatorio = (a) => a.labels.tipo === "recordatorio";
const grupos = new Map();
for (const a of activas.filter((x) => !recordatorio(x))) {
    const e = entidad(a.labels);
    const g = grupos.get(clave(e)) || { entidad: e, alertas: [], info: [] };
    (severidad(a) === "info" ? g.info : g.alertas).push(alerta(a));
    grupos.set(clave(e), g);
}
const incidentes = [...grupos.entries()].filter(([, g]) => g.alertas.length).map(([id, g]) => {
    const alertas = g.alertas.sort(porGravedad);
    return {
        id,
        entidad: g.entidad,
        severidad: alertas[0].severidad,
        desde: alertas.map((x) => x.desde).sort()[0],
        titulo: alertas[0].titulo,
        alertas,
        impactos: g.info.sort(porAntiguedad),
    };
}).sort(porGravedad);
const avisos = activas.filter(recordatorio).map((a) => ({ entidad: entidad(a.labels), motivo: "recordatorio", alerta: alerta(a) }))
    .concat([...grupos.values()].filter((g) => !g.alertas.length)
        .flatMap((g) => g.info.map((x) => ({ entidad: g.entidad, motivo: "info", alerta: x }))))
    .sort((x, y) => porAntiguedad(x.alerta, y.alerta));

// Hallazgos: silencios (con su comentario y su fin, sin `createdBy`) y contadores SMART estables.
// Sin Gjallarhorn no hay hallazgos: no se sabe si DiscoEmpeora está activa.
const hallazgosSilencio = silenciadas.map((a) => {
    const s = silencioDe(a);
    const x = alerta(a);
    return { origen: "silencio", entidad: entidad(a.labels), titulo: x.titulo, desde: x.desde,
        silencio: { alerta: x, comentario: corto(s.comment), hasta: s.endsAt }, contador: null };
}).sort((x, y) => porAntiguedad(x, y));
const empeora = new Set(todas.filter((a) => a.labels.alertname === "DiscoEmpeora").map((a) => `${a.labels.host || ""}/${a.labels.disco}`));
const tipoDisco = (d) => (d.rotacional === 1 ? "HDD" : d.rotacional === 0 ? "SSD" : "Disco");
const hallazgosContador = !amOk ? [] : [{ host: "", discos }].concat(hosts.map((h) => ({ host: h.nombre, discos: h.discos })))
    .flatMap(({ host, discos: ds }) => ds.map((d) => {
        const atributos = {};
        for (const k of VIGILADOS) if (d[k] > 0) atributos[k] = d[k];
        if (!Object.keys(atributos).length || empeora.has(`${host}/${d.disco}`)) return null;
        return { origen: "contador", entidad: { tipo: "host", id: host || "midgard", host: null },
            titulo: `${tipoDisco(d)} ${d.disco} requiere revisión`, desde: null, silencio: null, contador: { disco: d.disco, atributos } };
    }))
    .filter(Boolean);
const hallazgos = hallazgosSilencio.concat(hallazgosContador);

const estadoGlobal = !amOk ? { estado: "SIN_DATOS", motivo: "Gjallarhorn no responde: no se sabe si hay incidentes" }
    : { estado: incidentes.some((i) => i.severidad === "critical") ? "CRITICA" : incidentes.length ? "DEGRADADA" : "NORMAL", motivo: null };

const entero = (v) => (v === null ? null : Math.round(v));
const fresca = (h, umbral) => mimirOk && h !== null && h <= umbral;
const frescura = [
    { fuente: "mimir", entidad: null, ok: mimirOk, hace_s: null, umbral_s: null },
    { fuente: "gjallarhorn", entidad: null, ok: amOk, hace_s: null, umbral_s: null },
    { fuente: "thor", entidad: "midgard", ok: fresca(thorHaceS, UMBRAL_THOR_S), hace_s: entero(thorHaceS), umbral_s: UMBRAL_THOR_S },
    ...hosts.map((h) => ({ fuente: "thor", entidad: h.nombre, ok: fresca(h.thor_hace_s, UMBRAL_THOR_S), hace_s: entero(h.thor_hace_s), umbral_s: UMBRAL_THOR_S })),
    ...wan.map((w) => ({ fuente: "sleipnir", entidad: w.wan, ok: fresca(w.medicion_hace_s, UMBRAL_SLEIPNIR_S), hace_s: entero(w.medicion_hace_s), umbral_s: UMBRAL_SLEIPNIR_S })),
];

// Lista plana de la V1: activas, sin silenciar ni inhibir, la de siempre
const alertas = activas
    .map((a) => ({
        nombre: a.labels.alertname,
        severidad: a.labels.severity || "warning",
        wan: a.labels.wan || null,
        resumen: corto(anotacion(a, "resumen") || a.labels.alertname),
        desde: a.startsAt,
    }))
    .sort((a, b) => ((GRAVEDAD[a.severidad] ?? 1) - (GRAVEDAD[b.severidad] ?? 1)) || String(a.desde).localeCompare(String(b.desde)));

msg.payload = {
    version: 2,
    generado: ahora,
    fuentes: { mimir: mimirOk, gjallarhorn: amOk },
    hogar: { up: valor("hogar:up"), disponibilidad_30d: valor("hogar:disponibilidad:30d") },
    wan,
    alertas,
    host: {
        thor_hace_s: thorHaceS,
        arranque_hace_s: hace(valor("yggdrasil_arranque_timestamp_seconds")),
        cpu_temperatura_c: temperatura(""),
        discos,
        fs,
        // `respaldo` (solo el de Yggdrasil) queda para la tablet que aún tenga cargado el tablero viejo
        respaldo: { ultimo_exito: respaldo.ultimo_exito, hace_h: respaldo.hace_h },
        respaldos,
        ...usoDe(""),
    },
    servicios,
    hosts,
    pia: {
        tunel_up: valor("yggdrasil_pia_tunel_up"),
        desvio_activo: valor("yggdrasil_pia_desvio_activo"),
        equipos: valor("yggdrasil_pia_equipos"),
    },
    estado_global: estadoGlobal,
    contadores: { incidentes: incidentes.length, avisos: avisos.length, hallazgos: hallazgos.length },
    incidentes,
    avisos,
    hallazgos,
    frescura,
};
// Un aviso por cambio de estado de cada fuente, no uno por consulta (la tablet pide cada 15 s).
const antes = context.get("fuentes") || { mimir: true, gjallarhorn: true, silencios: true };
const motivo = (r, otro) => (r.status === "rejected" ? r.reason.message : otro);
if (antes.mimir !== mimirOk) node.warn(mimirOk ? "Hlidskjalf: Mimir responde de nuevo" : `Hlidskjalf: Mimir no respondió (${motivo(prom, "respuesta sin datos")})`);
if (antes.gjallarhorn !== amOk) node.warn(amOk ? "Hlidskjalf: Gjallarhorn responde de nuevo" : `Hlidskjalf: Gjallarhorn no respondió (${motivo(am, "respuesta inesperada")})`);
if (amOk && antes.silencios !== silOk) node.warn(silOk ? "Hlidskjalf: los silencios de Gjallarhorn se leen de nuevo"
    : `Hlidskjalf: no se pudieron leer los silencios (${motivo(sil, "respuesta inesperada")}); las alertas silenciadas cuentan como activas`);
context.set("fuentes", { mimir: mimirOk, gjallarhorn: amOk, silencios: amOk ? silOk : antes.silencios });
msg.statusCode = 200;
msg.headers = { "Cache-Control": "no-store" };
return msg;

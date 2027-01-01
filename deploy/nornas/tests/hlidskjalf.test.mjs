// Pruebas de Hlidskjalf, el tablero de pared: los nodos function del resumen (src/hlidskjalf-*.js),
// las herramientas que settings.js da al sandbox, el pintado de la página (hlidskjalf/tablero.js)
// y la CSP del flujo generado. Ejecutar dentro de la imagen de Node-RED (settings.js necesita
// bcryptjs): node --test deploy/nornas/tests/flujo.test.mjs deploy/nornas/tests/hlidskjalf.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import { validar } from "./esquema.mjs";

const require = createRequire(import.meta.url);
const leer = (ruta) => readFileSync(new URL(ruta, import.meta.url), "utf8");
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
// Edades en segundos: entre montar los datos y ejecutar el nodo puede pasar un segundo.
const casi = (real, esperado, msj) => assert.ok(Math.abs(real - esperado) <= 2, `${msj}: ${real} frente a ${esperado}`);

process.env.NORNAS_CREDENTIAL_SECRET ||= "prueba";
process.env.NORNAS_ADMIN_PASSWORD ||= "prueba";
const { functionGlobalContext: herramientas } = require("../settings.js");
const tablero = require("../hlidskjalf/tablero.js");

// Ejecuta un nodo function como Node-RED: cuerpo asíncrono con env, global, context y node simulados.
function nodo(fichero, { entorno = {}, globales = herramientas } = {}) {
    const cuerpo = new AsyncFunction("msg", "env", "global", "context", "node", leer(`../src/${fichero}`));
    const ctx = new Map();
    const registro = { avisos: [] };
    const sim = {
        env: { get: (k) => entorno[k] },
        global: { get: (k) => globales[k] },
        context: { get: (k) => ctx.get(k), set: (k, v) => ctx.set(k, v) },
        node: { warn: (t) => registro.avisos.push(t), status: () => {} },
    };
    return { ejecutar: (msg) => cuerpo(msg, sim.env, sim.global, sim.context, sim.node), registro };
}

const TOKEN = "a".repeat(64);
const peticion = (auth) => ({ req: { headers: auth ? { authorization: auth } : {} } });

test("autorizar: sin HLIDSKJALF_TOKEN el tablero queda cerrado (503), no abierto", async () => {
    for (const entorno of [{}, { HLIDSKJALF_TOKEN: "corto" }]) {
        const [ok, err] = await nodo("hlidskjalf-autorizar.js", { entorno }).ejecutar(peticion("Bearer corto"));
        assert.equal(ok, null);
        assert.equal(err.statusCode, 503);
    }
});

test("autorizar: token incorrecto o ausente → 401; correcto → pasa", async () => {
    const n = nodo("hlidskjalf-autorizar.js", { entorno: { HLIDSKJALF_TOKEN: TOKEN } });
    for (const auth of [null, "Bearer " + "b".repeat(64), "Bearer " + TOKEN.slice(1), TOKEN, "Basic " + TOKEN]) {
        const [ok, err] = await n.ejecutar(peticion(auth));
        assert.equal(ok, null, String(auth));
        assert.equal(err.statusCode, 401);
    }
    const [ok, err] = await n.ejecutar(peticion("Bearer " + TOKEN));
    assert.ok(ok);
    assert.equal(err, null);
    assert.equal(ok.headers["Cache-Control"], "no-store");
});

test("herramientas: secretoIgual compara en tiempo constante sin romperse con longitudes distintas", () => {
    assert.equal(herramientas.secretoIgual("abc", "abc"), true);
    assert.equal(herramientas.secretoIgual("abc", "abd"), false);
    assert.equal(herramientas.secretoIgual("abc", "abcd"), false);
    assert.equal(herramientas.secretoIgual("ñ", "n"), false);
});

test("herramientas: consultarJson devuelve el JSON, falla con HTTP de error y respeta el tiempo máximo", async () => {
    const servidor = createServer((req, res) => {
        if (req.url === "/ok") { res.setHeader("Content-Type", "application/json"); res.end('{"a":1}'); }
        else if (req.url === "/lento") setTimeout(() => res.end("{}"), 2000);
        else { res.statusCode = 500; res.end("x"); }
    });
    await new Promise((r) => servidor.listen(0, "127.0.0.1", r));
    const base = `http://127.0.0.1:${servidor.address().port}`;
    try {
        assert.deepEqual(await herramientas.consultarJson(`${base}/ok`), { a: 1 });
        await assert.rejects(herramientas.consultarJson(`${base}/error`), /HTTP 500/);
        const t0 = Date.now();
        await assert.rejects(herramientas.consultarJson(`${base}/lento`, 200));
        assert.ok(Date.now() - t0 < 1500, "corta por tiempo");
    } finally {
        servidor.closeAllConnections();
        servidor.close();
    }
});

// --- Resumen -------------------------------------------------------------------------------
const AHORA = Math.round(Date.now() / 1000);
const s = (nombre, etiquetas, valor) => ({ metric: { __name__: nombre, ...etiquetas }, value: [AHORA, String(valor)] });
const SERIES = [
    s("wan:up", { wan: "wan1" }, 1), s("wan:up", { wan: "wan2" }, 0),
    s("yggdrasil_wan_en_ruta", { wan: "wan1" }, 1), s("yggdrasil_wan_en_ruta", { wan: "wan2" }, 1),
    s("wan:latencia_p95:5m", { wan: "wan1" }, 0.01234), s("wan:perdida_pct:5m", { wan: "wan1" }, 0),
    s("wan:disponibilidad:30d", { wan: "wan1" }, 0.971),
    s("wan_throughput_mbps", { wan: "wan1", direccion: "down", job: "sleipnir" }, 912.4),
    s("wan_throughput_mbps", { wan: "wan2", direccion: "up", job: "sleipnir" }, 102),
    s("wan:slo_throughput_mbps", { wan: "wan2", direccion: "up" }, 400),
    s("wan_throughput_ultima_medicion_timestamp_seconds", { wan: "wan1", direccion: "down" }, AHORA - 3600),
    s("wan_throughput_medicion_en_curso", { wan: "wan1", job: "sleipnir" }, 0),
    s("wan_throughput_medicion_en_curso", { wan: "wan2", job: "sleipnir" }, 1),
    s("hogar:up", {}, 1), s("hogar:disponibilidad:30d", {}, 0.9997),
    s("yggdrasil_thor_timestamp_seconds", { job: "thor" }, AHORA - 30),
    s("yggdrasil_smart_lectura_ok", { disco: "sda" }, 1), s("yggdrasil_smart_salud", { disco: "sda" }, 1),
    s("yggdrasil_smart_atributo", { disco: "sda", id: "197", nombre: "Current_Pending_Sector" }, 16),
    s("yggdrasil_smart_atributo", { disco: "sda", id: "1", nombre: "Raw_Read_Error_Rate" }, 99),
    s("yggdrasil_fs_montado", { punto: "/mnt/nas/respaldos" }, 1),
    s("yggdrasil_fs_tamano_bytes", { punto: "/mnt/nas/respaldos" }, 3.93e12),
    s("yggdrasil_fs_libre_bytes", { punto: "/mnt/nas/respaldos" }, 1.857e11),
    s("yggdrasil_fs_montado", { punto: "/" }, 1),
    // el SSD de datos: se cayó del bus con SMART limpio
    s("yggdrasil_smart_lectura_ok", { disco: "sdb" }, 1), s("yggdrasil_smart_salud", { disco: "sdb" }, 1),
    s("yggdrasil_disco_rotacional", { disco: "sda" }, 1), s("yggdrasil_disco_rotacional", { disco: "sdb" }, 0),
    s("yggdrasil_disco_errores_kernel_15m", { disco: "sda" }, 0), s("yggdrasil_disco_errores_kernel_15m", { disco: "sdb" }, 5),
    s("yggdrasil_fs_montado", { punto: "/srv/rapido" }, 1),
    s("yggdrasil_servicio_ok", { tipo: "unidad", nombre: "docker.service" }, 1),
    s("yggdrasil_servicio_ok", { tipo: "contenedor", nombre: "yggdrasil-prometheus" }, 1),
    s("yggdrasil_servicio_ok", { tipo: "contenedor", nombre: "yggdrasil-grafana" }, 0),
    s("yggdrasil_respaldo_ultimo_exito_timestamp_seconds", { respaldo: "bifrost" }, AHORA - 2 * 3600),
    s("yggdrasil_respaldo_ultimo_exito_timestamp_seconds", { respaldo: "yggdrasil" }, AHORA - 5 * 3600),
];
const ALERTAS = [
    { labels: { alertname: "NasSeLlena", severity: "warning" }, annotations: { resumen: "NAS <b>lleno</b>" }, startsAt: "2026-10-16T10:00:00Z" },
    { labels: { alertname: "WanCaida", severity: "critical", wan: "wan2" }, annotations: { resumen: "wan2 caída" }, startsAt: "2026-10-16T12:00:00Z" },
    { labels: { alertname: "WanNoAptaLlamadas", severity: "info", wan: "wan1" }, annotations: {}, startsAt: "2026-10-16T09:00:00Z" },
];
function fuentes({ mimir = true, gjallarhorn = true, series = SERIES, alertas = ALERTAS, silencios = [] } = {}) {
    const urls = [];
    return {
        urls,
        consultarJson: async (url) => {
            urls.push(url);
            if (url.includes("/api/v1/query")) {
                if (!mimir) throw new Error("connect ECONNREFUSED");
                return { status: "success", data: { resultType: "vector", result: series } };
            }
            if (!gjallarhorn) throw new Error("timeout");
            if (url.includes("/api/v2/silences")) {
                if (silencios instanceof Error) throw silencios;
                return silencios;
            }
            return alertas;
        },
    };
}

test("resumen: una consulta a Mimir con todas las series, y a Gjallarhorn todas las alertas y los silencios", async () => {
    const f = fuentes();
    await nodo("hlidskjalf-resumen.js", { globales: f }).ejecutar({});
    assert.equal(f.urls.length, 3);
    const q = decodeURIComponent(f.urls[0].split("query=")[1]);
    // `or` compara sin el nombre: sin la etiqueta `serie`, el `up` de un host en marcha se perdía (0.5.17)
    assert.match(q, /^\{__name__=~".*wan:up.*yggdrasil_servicio_ok.*"\} or label_replace\(up\{job="thor"\}, "serie", "up", "", ""\)$/);
    assert.ok(f.urls[0].startsWith("http://mimir:9090/"));
    // También las silenciadas e inhibidas: el reparto se hace aquí (HIG-235)
    assert.equal(f.urls[1], "http://gjallarhorn:9093/api/v2/alerts?active=true&silenced=true&inhibited=true&unprocessed=false");
    assert.equal(f.urls[2], "http://gjallarhorn:9093/api/v2/silences");
});

test("resumen: WAN, host, servicios y alertas ordenadas por gravedad", async () => {
    const { payload: r, statusCode, headers } = await nodo("hlidskjalf-resumen.js", { globales: fuentes() }).ejecutar({});
    assert.equal(statusCode, 200);
    assert.equal(headers["Cache-Control"], "no-store");
    assert.deepEqual(r.fuentes, { mimir: true, gjallarhorn: true });
    assert.deepEqual(r.wan.map((w) => w.wan), ["wan1", "wan2"]);
    const [w1, w2] = r.wan;
    assert.equal(w1.up, 1);
    assert.equal(w1.latencia_p95_ms, 12.3);
    assert.equal(w1.bajada_mbps, 912.4);
    casi(w1.medicion_hace_s, 3600, "medicion_hace_s");
    assert.equal(w1.sleipnir_midiendo, 0);
    assert.equal(w2.sleipnir_midiendo, 1);
    assert.equal(w2.up, 0);
    assert.equal(w2.en_ruta, 1);
    assert.equal(w2.subida_mbps, 102);
    assert.equal(w2.slo_subida_mbps, 400);
    assert.equal(w2.bajada_mbps, null);
    assert.deepEqual(r.hogar, { up: 1, disponibilidad_30d: 0.9997 });
    casi(r.host.thor_hace_s, 30, "thor_hace_s");
    assert.equal(r.host.discos[0].pendientes, 16);
    assert.ok(!("Raw_Read_Error_Rate" in r.host.discos[0]), "solo los atributos que enseña el tablero");
    assert.deepEqual(r.host.discos.map((d) => [d.disco, d.rotacional, d.errores_kernel]), [["sda", 1, 0], ["sdb", 0, 5]]);
    assert.deepEqual(r.host.fs.map((f) => f.punto), ["/", "/mnt/nas/respaldos", "/srv/rapido"]);
    assert.deepEqual(r.host.respaldos.map((x) => [x.nombre, x.hace_h]), [["yggdrasil", 5], ["bifrost", 2]], "el de Yggdrasil primero");
    assert.equal(r.host.respaldo.hace_h, 5, "respaldo: el de Yggdrasil, para el tablero viejo");
    assert.deepEqual(r.servicios.map((x) => x.nombre), ["yggdrasil-grafana", "yggdrasil-prometheus", "docker.service"]);
    assert.deepEqual(r.alertas.map((a) => a.nombre), ["WanCaida", "NasSeLlena", "WanNoAptaLlamadas"]);
    assert.equal(r.alertas[2].resumen, "WanNoAptaLlamadas", "sin anotación usa el nombre");
});

test("resumen: el respaldo sin etiqueta de un Thor anterior es el de Yggdrasil", async () => {
    const series = SERIES.filter((x) => x.metric.__name__ !== "yggdrasil_respaldo_ultimo_exito_timestamp_seconds")
        .concat([s("yggdrasil_respaldo_ultimo_exito_timestamp_seconds", {}, AHORA - 7 * 3600)]);
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series }) }).ejecutar({});
    assert.deepEqual(r.host.respaldos.map((x) => [x.nombre, x.hace_h]), [["yggdrasil", 7]]);
    assert.equal(r.host.respaldo.hace_h, 7);
});

test("resumen: otro host con Thor va aparte y no se mezcla con midgard (los dos tienen un sda)", async () => {
    const n = { job: "thor", host: "nidavellir" };
    const series = SERIES.concat([
        s("up", { job: "thor", instance: "thor:9471" }, 1),
        s("up", { ...n, instance: "192.168.10.2:9471" }, 1),
        s("yggdrasil_thor_timestamp_seconds", n, AHORA - 20),
        s("yggdrasil_arranque_timestamp_seconds", n, AHORA - 7 * 3600),
        s("yggdrasil_arranque_timestamp_seconds", { job: "thor" }, AHORA - 9 * 86400),
        s("yggdrasil_cpu_temperatura_celsius", n, 41.5),
        s("yggdrasil_smart_lectura_ok", { ...n, disco: "sda" }, 1), s("yggdrasil_smart_salud", { ...n, disco: "sda" }, 1),
        s("yggdrasil_smart_atributo", { ...n, disco: "sda", id: "197", nombre: "Current_Pending_Sector" }, 8),
        s("yggdrasil_disco_rotacional", { ...n, disco: "sda" }, 1),
        s("yggdrasil_fs_montado", { ...n, punto: "/srv/medios/nvme" }, 1),
        s("yggdrasil_fs_tamano_bytes", { ...n, punto: "/srv/medios/nvme" }, 1e12),
        s("yggdrasil_fs_libre_bytes", { ...n, punto: "/srv/medios/nvme" }, 7.5e11),
        s("yggdrasil_servicio_ok", { ...n, tipo: "unidad", nombre: "docker.service" }, 0),
    ]);
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series }) }).ejecutar({});
    assert.equal(r.host.discos.find((d) => d.disco === "sda").pendientes, 16, "el sda de midgard sigue siendo el suyo");
    assert.deepEqual(r.host.fs.map((f) => f.punto), ["/", "/mnt/nas/respaldos", "/srv/rapido"]);
    assert.deepEqual(r.servicios.map((x) => x.nombre), ["yggdrasil-grafana", "yggdrasil-prometheus", "docker.service"]);
    casi(r.host.arranque_hace_s, 9 * 86400, "arranque de midgard");
    assert.equal(r.hosts.length, 1, "midgard no se cuenta como otro host");
    const [h] = r.hosts;
    assert.equal(h.nombre, "nidavellir");
    assert.equal(h.up, 1);
    casi(h.thor_hace_s, 20, "thor_hace_s de nidavellir");
    casi(h.arranque_hace_s, 7 * 3600, "arranque de nidavellir");
    assert.equal(h.cpu_temperatura_c, 42);
    assert.deepEqual(h.discos.map((d) => [d.disco, d.pendientes, d.rotacional]), [["sda", 8, 1]]);
    assert.deepEqual(h.fs.map((f) => [f.punto, f.libre_bytes]), [["/srv/medios/nvme", 7.5e11]]);
    assert.deepEqual(h.servicios, [{ tipo: "unidad", nombre: "docker.service", ok: 0 }]);
});

test("resumen: un NVMe toma la temperatura y las horas de su registro de salud (HIG-266)", async () => {
    const n = { job: "thor", host: "nidavellir" };
    const series = SERIES.concat([
        s("up", { ...n, instance: "192.168.10.2:9471" }, 1),
        s("yggdrasil_thor_timestamp_seconds", n, AHORA - 20),
        s("yggdrasil_smart_lectura_ok", { ...n, disco: "sda" }, 1), s("yggdrasil_smart_salud", { ...n, disco: "sda" }, 1),
        s("yggdrasil_smart_atributo", { ...n, disco: "sda", id: "194", nombre: "Temperature_Celsius" }, 45),
        s("yggdrasil_smart_atributo", { ...n, disco: "sda", id: "9", nombre: "Power_On_Hours" }, 1423),
        s("yggdrasil_smart_lectura_ok", { ...n, disco: "nvme0n1" }, 1), s("yggdrasil_smart_salud", { ...n, disco: "nvme0n1" }, 1),
        s("yggdrasil_nvme_temperatura_celsius", { ...n, disco: "nvme0n1" }, 41),
        s("yggdrasil_nvme_horas", { ...n, disco: "nvme0n1" }, 12),
        // la de otro disco no se cuela: el filtro es por disco
        s("yggdrasil_nvme_temperatura_celsius", { ...n, disco: "nvme1n1" }, 60),
    ]);
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series }) }).ejecutar({});
    const [h] = r.hosts;
    assert.deepEqual(h.discos.map((d) => [d.disco, d.temperatura_c, d.horas, d.pendientes]),
        [["nvme0n1", 41, 12, null], ["sda", 45, 1423, null]]);
    assert.equal(r.host.discos.find((d) => d.disco === "sda").temperatura_c, null, "midgard no recibe la del NVMe de nidavellir");
});

test("resumen: un host colgado sigue en la lista por su up, sin datos viejos", async () => {
    const series = SERIES.concat([s("up", { job: "thor", host: "nidavellir", instance: "192.168.10.2:9471" }, 0)]);
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series }) }).ejecutar({});
    assert.deepEqual(r.hosts, [{ nombre: "nidavellir", up: 0, thor_hace_s: null, arranque_hace_s: null,
        cpu_temperatura_c: null, discos: [], fs: [], servicios: [],
        respaldos: [], cpu_pct: null, memoria_pct: null, actualizacion: SIN_ACTUALIZACION }]);
});

// --- Lo que añade Vör (HIG-295, contratos, sección 2) ----------------------------------------------
const SIN_ACTUALIZACION = { ultimo_exito: null, hace_s: null, resultado: null };
const SIN_PIA = { tunel_up: null, desvio_activo: null, equipos: null };
const RESPALDO = "yggdrasil_respaldo_ultimo_exito_timestamp_seconds";
const resumenDe = async (series, mas = {}) => (await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series, ...mas }) }).ejecutar({})).payload;
// Las series de Thor de un host. Las de midgard no llevan la etiqueta `host`.
const deHost = (host, { cpu, total, disponible, actualizado, resultado }) => {
    const e = host ? { job: "thor", host } : { job: "thor" };
    return [
        s("up", { ...e, instance: `${host || "thor"}:9471` }, 1), s("yggdrasil_thor_timestamp_seconds", e, AHORA - 20),
        s("host:cpu_pct:5m", host ? { host } : {}, cpu),
        s("yggdrasil_memoria_total_bytes", e, total), s("yggdrasil_memoria_disponible_bytes", e, disponible),
        s("yggdrasil_actualizacion_ultimo_exito_timestamp_seconds", e, AHORA - actualizado), s("yggdrasil_actualizacion_resultado", e, resultado),
    ];
};
const TRES = [
    ...deHost("", { cpu: 27.4449, total: 8e9, disponible: 5e9, actualizado: 3 * 86400, resultado: 1 }),
    ...deHost("nidavellir", { cpu: 12.36, total: 32e9, disponible: 24e9, actualizado: 16 * 86400, resultado: 0 }),
    ...deHost("vanaheim", { cpu: 3, total: 1e9, disponible: 3.336e8, actualizado: 600, resultado: 1 }),
];
const nuevosDe = (h) => [h.cpu_pct, h.memoria_pct, h.actualizacion.resultado];

test("resumen: CPU, memoria y actualización de cada host, con la etiqueta `host` y sin ella (HIG-295)", async () => {
    // El orden en el que responde Mimir no decide de quién es cada dato
    for (const series of [TRES, [...TRES].reverse()]) {
        const r = await resumenDe(series);
        assert.deepEqual(r.hosts.map((h) => h.nombre), ["nidavellir", "vanaheim"]);
        const [n, v] = r.hosts;
        assert.deepEqual([r.host, n, v].map(nuevosDe), [[27.4, 37.5, 1], [12.4, 25, 0], [3, 66.6, 1]], "con un decimal");
        for (const [h, hace] of [[r.host, 3 * 86400], [n, 16 * 86400], [v, 600]]) {
            assert.deepEqual(Object.keys(h.actualizacion).sort(), ["hace_s", "resultado", "ultimo_exito"]);
            assert.equal(h.actualizacion.ultimo_exito, AHORA - hace);
            casi(h.actualizacion.hace_s, hace, "actualizacion.hace_s");
        }
        assert.deepEqual(validar(esquemaResumenV2(), r), [], "cumple el esquema v2");
    }
});

test("resumen: los datos de un host no rellenan los que le faltan a otro (HIG-295)", async () => {
    const deMidgard = TRES.filter((x) => !x.metric.host);
    const soloUp = (h) => s("up", { job: "thor", host: h, instance: `${h}:9471` }, 1);
    let r = await resumenDe([...deMidgard, soloUp("nidavellir")]);
    assert.deepEqual([r.hosts[0].cpu_pct, r.hosts[0].memoria_pct, r.hosts[0].actualizacion], [null, null, SIN_ACTUALIZACION]);
    assert.deepEqual(nuevosDe(r.host), [27.4, 37.5, 1]);
    r = await resumenDe(TRES.filter((x) => x.metric.host));
    assert.deepEqual([r.host.cpu_pct, r.host.memoria_pct, r.host.actualizacion], [null, null, SIN_ACTUALIZACION]);
    assert.deepEqual(r.hosts.map(nuevosDe), [[12.4, 25, 0], [3, 66.6, 1]]);
});

test("resumen: los respaldos de cada host van en el suyo; los de midgard, solo en `host` (HIG-295)", async () => {
    const r = await resumenDe([...SERIES, ...TRES,
        s(RESPALDO, { job: "thor", host: "nidavellir", respaldo: "zeta" }, AHORA - 27 * 3600),
        // Se llama como el de midgard y es más reciente: ni lo sustituye ni pasa delante por su nombre
        s(RESPALDO, { job: "thor", host: "nidavellir", respaldo: "yggdrasil" }, AHORA - 3600),
        s(RESPALDO, { job: "thor", host: "nidavellir", respaldo: "alfa" }, AHORA - 9 * 3600)]);
    const lista = (x) => x.respaldos.map((y) => [y.nombre, y.hace_h]);
    assert.deepEqual(lista(r.host), [["yggdrasil", 5], ["bifrost", 2]], "los de midgard, como antes");
    assert.equal(r.host.respaldo.hace_h, 5);
    const [n, v] = r.hosts;
    assert.deepEqual(lista(n).sort(), [["alfa", 9], ["yggdrasil", 1], ["zeta", 27]]);
    assert.equal(n.respaldos.find((x) => x.nombre === "zeta").ultimo_exito, AHORA - 27 * 3600);
    assert.deepEqual(v.respaldos, [], "uno sin respaldos lleva la lista vacía");
    assert.deepEqual(validar(esquemaResumenV2(), r), []);
});

test("resumen: un respaldo que nunca salió bien está en su host con las fechas a null; los de midgard, como antes (HIG-295)", async () => {
    const e = (host, respaldo) => ({ job: "thor", ...(host && { host }), respaldo });
    const resultado = (host, respaldo, v) => s("yggdrasil_respaldo_resultado", e(host, respaldo), v);
    const series = [...SERIES, ...TRES,
        s(RESPALDO, e("nidavellir", "alfa"), AHORA - 9 * 3600), resultado("nidavellir", "alfa", 1),
        // Falló el último intento, pero otro salió bien antes: solo una vez, y con su fecha
        s(RESPALDO, e("nidavellir", "beta"), AHORA - 30 * 3600), resultado("nidavellir", "beta", 0),
        resultado("nidavellir", "zeta", 0),
        // En vanaheim nunca salió bien uno que se llama como el de midgard, y otro que se llama como uno de nidavellir
        resultado("vanaheim", "yggdrasil", 0), resultado("vanaheim", "alfa", 0),
        resultado("", "yggdrasil", 1), resultado("", "nuevo", 0)];
    for (const orden of [series, [...series].reverse()]) {
        const r = await resumenDe(orden);
        const lista = (x) => x.respaldos.map((y) => [y.nombre, y.ultimo_exito, y.hace_h]).sort((a, b) => a[0].localeCompare(b[0]));
        const [n, v] = r.hosts;
        assert.deepEqual(lista(n), [["alfa", AHORA - 9 * 3600, 9], ["beta", AHORA - 30 * 3600, 30], ["zeta", null, null]]);
        assert.deepEqual(lista(v), [["alfa", null, null], ["yggdrasil", null, null]]);
        assert.deepEqual(lista(r.host).map(([x, , h]) => [x, h]), [["bifrost", 2], ["yggdrasil", 5]], "los de `host` los pinta la tablet");
        assert.equal(r.host.respaldo.hace_h, 5);
        assert.deepEqual(validar(esquemaResumenV2(), r), []);
    }
});

test("resumen: sin total de memoria, con el total a 0 o sin la disponible, memoria_pct es null (HIG-295)", async () => {
    const memoria = async (total, disponible) => {
        const una = (nombre, v) => (v === undefined ? [] : [s(nombre, {}, v), s(nombre, { host: "nidavellir" }, v)]);
        const r = await resumenDe([s("up", { job: "thor", host: "nidavellir" }, 1), ...una("yggdrasil_memoria_total_bytes", total),
            ...una("yggdrasil_memoria_disponible_bytes", disponible)]);
        assert.equal(r.host.memoria_pct, r.hosts[0].memoria_pct);
        assert.deepEqual(validar(esquemaResumenV2(), r), []);
        return r.host.memoria_pct;
    };
    for (const [total, disponible] of [[0, 0], [0, 5], [undefined, 5], [8e9, undefined], ["NaN", 5], [8e9, "NaN"]]) {
        assert.equal(await memoria(total, disponible), null, `${total}, ${disponible}`);
    }
    assert.equal(await memoria(8e9, 0), 100, "sin nada disponible, el 100 %; no es un dato que falte");
    assert.equal(await memoria(8e9, 8e9), 0);
});

test("resumen: el túnel PIA; lo que Thor no publica es null, y un 0 es un 0 (HIG-295)", async () => {
    const pia = (tunel, desvio, equipos) => [["yggdrasil_pia_tunel_up", tunel], ["yggdrasil_pia_desvio_activo", desvio], ["yggdrasil_pia_equipos", equipos]]
        .filter(([, v]) => v !== null).map(([n, v]) => s(n, { job: "thor" }, v));
    for (const [tunel, desvio, equipos] of [[1, 1, 6], [0, 0, 6], [1, 0, 0], [null, null, null], [0, null, null], [null, 1, 2]]) {
        const r = await resumenDe([...SERIES, ...pia(tunel, desvio, equipos)]);
        assert.deepEqual(r.pia, { tunel_up: tunel, desvio_activo: desvio, equipos });
        assert.deepEqual(validar(esquemaResumenV2(), r), []);
    }
});

test("resumen: sin las series nuevas, o sin Mimir, los campos de Vör están y no inventan nada (HIG-295)", async () => {
    for (const r of [await resumenDe(SERIES), await resumenDe([], { mimir: false })]) {
        assert.deepEqual([r.host.cpu_pct, r.host.memoria_pct, r.host.actualizacion, r.pia], [null, null, SIN_ACTUALIZACION, SIN_PIA]);
        assert.deepEqual(validar(esquemaResumenV2(), r), []);
    }
    // El resultado sin ningún éxito: la primera actualización falló
    const r = await resumenDe([s("yggdrasil_actualizacion_resultado", { job: "thor" }, 0)]);
    assert.deepEqual(r.host.actualizacion, { ultimo_exito: null, hace_s: null, resultado: 0 });
});

test("resumen: las series de Vör van en la misma consulta a Mimir (HIG-295)", async () => {
    const f = fuentes();
    await nodo("hlidskjalf-resumen.js", { globales: f }).ejecutar({});
    const aMimir = f.urls.filter((u) => u.includes("mimir"));
    assert.equal(aMimir.length, 1);
    const nombres = /__name__=~"([^"]*)"/.exec(decodeURIComponent(aMimir[0]))[1];
    for (const n of ["yggdrasil_pia_tunel_up", "yggdrasil_pia_desvio_activo", "yggdrasil_pia_equipos", "host:cpu_pct:5m", "yggdrasil_memoria_total_bytes",
        "yggdrasil_memoria_disponible_bytes", "yggdrasil_actualizacion_ultimo_exito_timestamp_seconds", "yggdrasil_actualizacion_resultado", RESPALDO, "yggdrasil_respaldo_resultado"]) {
        assert.match(n, new RegExp(`^(?:${nombres})$`), n);
    }
});

test("resumen: si una fuente cae, su sección va vacía, fuentes lo dice y el aviso sale una vez", async () => {
    const n = nodo("hlidskjalf-resumen.js", { globales: fuentes({ mimir: false }) });
    const { payload: r } = await n.ejecutar({});
    assert.deepEqual(r.fuentes, { mimir: false, gjallarhorn: true });
    assert.deepEqual(r.wan, []);
    assert.deepEqual(r.servicios, []);
    assert.equal(r.alertas.length, 3);
    await n.ejecutar({});
    assert.equal(n.registro.avisos.length, 1);
    assert.match(n.registro.avisos[0], /Mimir no respondió \(connect ECONNREFUSED\)/);
});

// --- Resumen v2: correlación (HIG-235) --------------------------------------------------------
const esquemaResumenV2 = () => JSON.parse(leer("../contratos/hlidskjalf-resumen-v2.schema.json"));
const fixtureV2 = (n) => JSON.parse(leer(`./fixtures/resumen-v2-${n}.json`));
// Una alerta como la devuelve /api/v2/alerts. Los textos salen del fixture, que es el contrato.
function alertaAm(fx, nombre, etiquetas, estado = { state: "active", silencedBy: [], inhibitedBy: [] }) {
    const todas = fx.incidentes.flatMap((i) => i.alertas.concat(i.impactos))
        .concat(fx.avisos.map((a) => a.alerta), fx.hallazgos.filter((h) => h.silencio).map((h) => h.silencio.alerta));
    const a = todas.find((x) => x.nombre === nombre);
    return { labels: { alertname: nombre, severity: a.severidad, ...etiquetas }, annotations: { titulo: a.titulo, resumen: a.resumen },
        startsAt: a.desde, endsAt: "2026-12-07T00:00:00.000Z", status: estado };
}
// El sda de midgard de la maqueta: 16 pendientes y 16 incorregibles, estables (sin DiscoEmpeora)
const SERIES_V2 = SERIES.concat([s("yggdrasil_smart_atributo", { disco: "sda", id: "198", nombre: "Offline_Uncorrectable" }, 16)]);
const v2 = (r) => ({ estado_global: r.estado_global, contadores: r.contadores, incidentes: r.incidentes, avisos: r.avisos, hallazgos: r.hallazgos });

test("resumen v2: la maqueta, con WAN 02 degradada e impacto, la colección sin copias y el SMART de sda como hallazgo", async () => {
    const fx = fixtureV2("maqueta");
    const alertas = [
        alertaAm(fx, "FafnirColeccionSinCopias", { servicio: "fafnir", coleccion: "medios", copias_minimas: "2", plataforma: "yggdrasil" }),
        alertaAm(fx, "WanDegradada", { servicio: "heimdall", wan: "wan2", plataforma: "yggdrasil" }),
        alertaAm(fx, "WanNoAptaLlamadas", { servicio: "heimdall", wan: "wan2", plataforma: "yggdrasil" }),
    ];
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, alertas }) }).ejecutar({});
    assert.deepEqual(validar(esquemaResumenV2(), r), [], "cumple el esquema v2");
    assert.equal(r.version, 2);
    assert.deepEqual(v2(r), v2(fx), "lo mismo que el fixture del contrato");
    assert.deepEqual(r.alertas.map((a) => a.nombre), ["FafnirColeccionSinCopias", "WanDegradada", "WanNoAptaLlamadas"], "la lista v1 sigue igual");
});

test("resumen v2: crítico con WAN caída, un silencio que pasa a hallazgo, un recordatorio y un info sin incidente", async () => {
    const fx = fixtureV2("critica-silencio-aviso");
    const silenciada = { state: "suppressed", silencedBy: ["s-1"], inhibitedBy: [] };
    const alertas = [
        alertaAm(fx, "WanCaida", { servicio: "heimdall", wan: "wan1" }),
        alertaAm(fx, "WanDegradada", { servicio: "heimdall", wan: "wan2" }),
        alertaAm(fx, "WanNoAptaLlamadas", { servicio: "heimdall", wan: "wan2" }),
        alertaAm(fx, "RecordatorioPagoServitel", { servicio: "heimdall", tipo: "recordatorio", proveedor: "servitel" }),
        alertaAm(fx, "BragiTranscodeConWanDegradada", { servicio: "bragi", host: "nidavellir" }),
        alertaAm(fx, "FafnirColeccionSinCopias", { servicio: "fafnir", coleccion: "medios", copias_minimas: "2" }, silenciada),
    ];
    const silencios = [{ id: "s-1", comment: "Aceptado hasta comprar disco <b>sin HTML</b>", endsAt: "2026-12-26T19:25:00.000Z",
        startsAt: "2026-12-05T19:25:00.000Z", createdBy: "quien-silencia@example.org", matchers: [], status: { state: "active" } }];
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, alertas, silencios }) }).ejecutar({});
    assert.deepEqual(validar(esquemaResumenV2(), r), []);
    assert.deepEqual(v2(r), v2(fx));
    assert.ok(!JSON.stringify(r).includes("quien-silencia"), "no se expone quién silencia");
    assert.ok(!r.alertas.some((a) => a.nombre === "FafnirColeccionSinCopias"), "la silenciada no está en la lista v1");
});

test("resumen v2: sin Gjallarhorn, SIN DATOS y sin incidentes, avisos ni hallazgos (no se sabe si DiscoEmpeora está activa)", async () => {
    const fx = fixtureV2("sin-gjallarhorn");
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, gjallarhorn: false }) }).ejecutar({});
    assert.deepEqual(validar(esquemaResumenV2(), r), []);
    assert.deepEqual(v2(r), v2(fx));
    assert.deepEqual(r.frescura.slice(0, 2).map((f) => [f.fuente, f.ok]), [["mimir", true], ["gjallarhorn", false]]);
});

test("resumen v2: un host sin datos de Thor es un incidente del host y su frescura no está bien", async () => {
    const series = SERIES_V2.concat([s("up", { job: "thor", host: "nidavellir", instance: "192.0.2.2:9471" }, 0),
        s("wan_throughput_ultima_medicion_timestamp_seconds", { wan: "wan2", direccion: "down" }, AHORA - 9 * 3600)]);
    const alertas = [{ labels: { alertname: "ThorSinMetricas", severity: "warning", servicio: "thor", host: "nidavellir", job: "thor" },
        annotations: { resumen: "Thor de nidavellir no publica" }, startsAt: "2026-12-06T20:00:00.000Z", status: { state: "active", silencedBy: [], inhibitedBy: [] } }];
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series, alertas }) }).ejecutar({});
    assert.deepEqual(validar(esquemaResumenV2(), r), []);
    assert.equal(r.estado_global.estado, "DEGRADADA");
    assert.deepEqual(r.incidentes.map((i) => [i.id, i.titulo]), [["host::nidavellir", "Thor de nidavellir no publica"]], "sin `titulo`, el resumen");
    const f = Object.fromEntries(r.frescura.map((x) => [`${x.fuente}:${x.entidad}`, x]));
    assert.deepEqual(Object.keys(f), ["mimir:null", "gjallarhorn:null", "thor:midgard", "thor:nidavellir", "sleipnir:wan1", "sleipnir:wan2"]);
    assert.deepEqual([f["thor:nidavellir"].ok, f["thor:nidavellir"].hace_s], [false, null], "colgado: sin dato, no fresco");
    assert.equal(f["thor:midgard"].ok, true);
    casi(f["thor:midgard"].hace_s, 30, "thor midgard");
    assert.ok(Number.isInteger(f["thor:midgard"].hace_s));
    assert.deepEqual([f["sleipnir:wan1"].ok, f["sleipnir:wan2"].ok], [true, false], "Sleipnir con 9 h pasa del umbral de 8 h");
});

test("resumen v2: DiscoEmpeora es del host aunque lleve `nombre`, y su disco deja de ser hallazgo por contador", async () => {
    const empeora = (estado) => ({ labels: { alertname: "DiscoEmpeora", severity: "warning", servicio: "thor", disco: "sda", id: "197",
        nombre: "Current_Pending_Sector", job: "thor" }, annotations: { resumen: "sda empeora" }, startsAt: "2026-12-06T20:00:00.000Z", status: estado });
    const activa = { state: "active", silencedBy: [], inhibitedBy: [] };
    let { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, alertas: [empeora(activa)] }) }).ejecutar({});
    assert.deepEqual(r.incidentes.map((i) => i.id), ["host::midgard"], "no un servicio «Current_Pending_Sector»");
    assert.deepEqual(r.hallazgos, [], "el disco ya está en un incidente");
    // Silenciada: hallazgo por silencio, y tampoco por contador
    const silencios = [{ id: "s-2", comment: "Disco pedido", endsAt: "2026-12-20T00:00:00.000Z", createdBy: "x", status: { state: "active" } }];
    ({ payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, silencios,
        alertas: [empeora({ state: "suppressed", silencedBy: ["s-2"], inhibitedBy: [] })] }) }).ejecutar({}));
    assert.deepEqual(r.incidentes, []);
    assert.deepEqual(r.hallazgos.map((h) => [h.origen, h.entidad.id, h.silencio.comentario]), [["silencio", "midgard", "Disco pedido"]]);
    assert.equal(r.estado_global.estado, "NORMAL", "un silencio no degrada");
});

test("resumen v2: lo inhibido no cuenta; si no se leen los silencios, lo silenciado cuenta como activo y se avisa una vez", async () => {
    const alertas = [
        { labels: { alertname: "WanDegradada", severity: "warning", wan: "wan2", servicio: "heimdall" }, annotations: {}, startsAt: "2026-12-06T19:16:00.000Z",
            status: { state: "suppressed", silencedBy: [], inhibitedBy: ["x"] } },
        { labels: { alertname: "LokiCaido", severity: "warning", servicio: "loki" }, annotations: {}, startsAt: "2026-12-06T19:00:00.000Z",
            status: { state: "suppressed", silencedBy: ["s-9"], inhibitedBy: [] } },
    ];
    const n = nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, alertas, silencios: new Error("HTTP 500") }) });
    const { payload: r } = await n.ejecutar({});
    assert.deepEqual(validar(esquemaResumenV2(), r), []);
    assert.deepEqual(r.incidentes.map((i) => i.id), ["servicio::loki"], "mejor enseñar de más que esconder");
    assert.deepEqual(r.alertas.map((a) => a.nombre), ["LokiCaido"]);
    await n.ejecutar({});
    assert.equal(n.registro.avisos.filter((t) => /silencios/.test(t)).length, 1);
});

test("resumen v2: el texto del servidor se recorta a lo que admite el contrato", async () => {
    const largo = "x".repeat(400);
    const alertas = [{ labels: { alertname: "SagaCaida", severity: "warning", servicio: "saga" }, annotations: { resumen: largo, titulo: largo },
        startsAt: "2026-12-06T19:00:00.000Z" }];
    const { payload: r } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, alertas }) }).ejecutar({});
    assert.deepEqual(validar(esquemaResumenV2(), r), []);
    assert.equal(r.incidentes[0].titulo.length, 300);
    assert.equal(r.alertas[0].resumen.length, 300);
});

// --- Historia (HIG-233 y HIG-236, ADR-0015) --------------------------------------------------
const esquemaHistoria = () => JSON.parse(leer("../contratos/hlidskjalf-historia-v1.schema.json"));
const fixtureHistoria = (n) => JSON.parse(leer(`./fixtures/historia-v1-${n}.json`));
// Qué bloque pide cada consulta de rango: por el paso y un trozo de la consulta
const BLOQUE_DE = [
    [60, /latencia_p95/, "60m", "wan_latencia_p95_ms"], [60, /perdida_pct/, "60m", "wan_perdida_pct"],
    [60, /^ALERTS\{alertstate="firing"\}$/, "24h", "eventos"],
    [1800, /wan:up/, "24h", "wan_up"], [1800, /wan_throughput_mbps/, "24h", "wan_throughput_mbps"],
    [1800, /smart_atributo\{id="194"\}/, "24h", "disco_temperatura_c"], [1800, /cpu_temperatura/, "24h", "cpu_temperatura_c"],
    [1800, /fs_libre_bytes/, "24h", "fs_uso"], [1800, /servicio_ok/, "24h", "servicio_ok"],
    [1800, /perdida_pct/, "24h", "wan_perdida_pct"], [1800, /fafnir_coleccion_en_riesgo_bytes/, "24h", "fafnir_en_riesgo_bytes"],
    [1800, /smart_atributo\{id=~"5\|187\|197\|198"\}/, "24h", "smart_contadores"],
    [86400, /hogar:up/, "30d", "hogar_up"], [86400, /wan:up/, "30d", "wan_up"],
    [86400, /fafnir_coleccion_en_riesgo_bytes/, "30d", "fafnir_en_riesgo_bytes"], [86400, /servicio_ok/, "30d", "servicios_host_ok"],
    [86400, /yggdrasil_respaldo_resultado/, "30d", "respaldo_resultado"],
    [86400, /fafnir_coleccion_bajo_politica_bytes/, "30d", "fafnir_bajo_politica_bytes"],
];
const ID_CONTADOR = { reasignados: "5", no_corregidos: "187", pendientes: "197", incorregibles: "198" };
const parametros = (url) => {
    const u = new URL(url);
    const p = (k) => Number(u.searchParams.get(k));
    return { ruta: u.pathname, q: u.searchParams.get("query"), start: p("start"), end: p("end"), step: p("step"), time: p("time"),
        claves: [...u.searchParams.keys()].sort() };
};
const bloqueDe = (url) => {
    const p = parametros(url);
    if (p.ruta === "/api/v1/query" && p.q === "ALERTS_FOR_STATE") return { ...p, nivel: "24h", bloque: "activa_desde" };
    const f = p.ruta === "/api/v1/query_range" && BLOQUE_DE.find(([paso, re]) => paso === p.step && re.test(p.q));
    return f ? { ...p, nivel: f[2], bloque: f[3] } : null;
};
// Etiquetas de ALERTS que dan la entidad de un evento con las reglas de la sección 3
const etiquetasEvento = (e) => {
    const { tipo, id, host } = e.entidad;
    const base = { alertname: e.alerta, severity: e.severidad };
    if (tipo === "wan") return { ...base, wan: id, servicio: "heimdall" };
    if (tipo === "coleccion") return { ...base, coleccion: id, servicio: "fafnir" };
    if (tipo === "host") return { ...base, servicio: "thor", ...(id === "midgard" ? {} : { host: id }) };
    return { ...base, servicio: id, ...(host ? { host } : {}) };
};
const ventanaEventos = (ahora) => { const hasta = Math.floor(ahora / 60) * 60; return { desde: hasta - 86400, hasta }; };
// ALERTS y ALERTS_FOR_STATE a partir de los eventos del fixture: un punto por minuto mientras dura cada racha
function alertasDe(eventos, desde, hasta) {
    const series = new Map();
    for (const e of eventos) {
        const metric = { __name__: "ALERTS", alertstate: "firing", ...etiquetasEvento(e) };
        const clave = JSON.stringify(etiquetasEvento(e));
        if (!series.has(clave)) series.set(clave, { metric, values: [], eventos: [] });
        series.get(clave).eventos.push(e);
    }
    const activas = [];
    for (const s of series.values()) {
        for (let t = desde; t <= hasta; t += 60) {
            if (s.eventos.some((e) => e.inicio <= t && (e.fin === null || t < e.fin))) s.values.push([t, "1"]);
        }
        for (const e of s.eventos) {
            if (e.inicio < desde && (e.fin === null || e.fin > desde)) {
                activas.push({ metric: { __name__: "ALERTS_FOR_STATE", ...etiquetasEvento(e) }, value: [desde, String(e.inicio)] });
            }
        }
    }
    return { firing: [...series.values()].map(({ metric, values }) => ({ metric, values })).filter((s) => s.values.length), activas };
}
// Lo que tiene que salir de esos eventos con la rejilla de un minuto
const redondearMinuto = (t) => Math.ceil(t / 60) * 60;
const eventosEsperados = (eventos, desde, hasta) => eventos
    .filter((e) => (e.fin === null || e.fin > desde) && e.inicio <= hasta && (e.fin === null || redondearMinuto(e.inicio) < e.fin))
    .map((e) => ({ ...e, inicio: e.inicio < desde ? e.inicio : redondearMinuto(e.inicio),
        fin: e.fin === null || e.fin > hasta ? null : redondearMinuto(e.fin) }))
    .sort((x, y) => (x.inicio - y.inicio) || x.alerta.localeCompare(y.alerta));
// Mimir simulado con la historia de un fixture: cada serie vuelve como matriz de query_range, la de
// midgard sin `host` y todas con `instance` y `job` de sobra; un null del fixture es un hueco (sin punto).
function mimirHistoria(fx, { falla = () => false, retraso = 0 } = {}) {
    const m = { urls: [], enVuelo: 0, maximo: 0 };
    m.consultarJson = async (url) => {
        m.urls.push(url);
        m.maximo = Math.max(m.maximo, ++m.enVuelo);
        try {
            if (retraso) await new Promise((r) => setTimeout(r, retraso));
            const b = bloqueDe(url);
            if (!b) throw new Error(`consulta desconocida: ${url}`);
            if (falla(b)) throw new Error("connect ECONNREFUSED");
            if (b.bloque === "eventos" || b.bloque === "activa_desde") {
                const { firing, activas } = alertasDe(fx.niveles["24h"].eventos || [], b.bloque === "eventos" ? b.start : b.time,
                    b.bloque === "eventos" ? b.end : b.time + 86400);
                return b.bloque === "eventos" ? { status: "success", data: { resultType: "matrix", result: firing } }
                    : { status: "success", data: { resultType: "vector", result: activas } };
            }
            const datos = fx.niveles[b.nivel].bloques[b.bloque];
            const result = (datos ? datos.series : []).map(({ valores, ...etiquetas }) => {
                const metric = { ...etiquetas, instance: "thor:9471", job: "thor" };
                if (metric.host === "midgard") delete metric.host;
                if (metric.contador) { metric.id = ID_CONTADOR[metric.contador]; delete metric.contador; }
                return { metric, values: valores.flatMap((v, i) => (v === null ? [] : [[b.start + i * b.step, String(v)]])) };
            });
            return { status: "success", data: { resultType: "matrix", result } };
        } finally { m.enVuelo--; }
    };
    return m;
}
// Reloj controlado: el nodo usa Date.now() para alinear las ventanas y caducar la caché.
async function conReloj(f) {
    const real = Date.now;
    const reloj = { t: 0 };
    Date.now = () => reloj.t * 1000;
    try { return await f(reloj); } finally { Date.now = real; }
}
const claveSerie = (s) => JSON.stringify({ ...s, valores: undefined });
const ordenarBloques = (bloques) => Object.fromEntries(Object.entries(bloques).map(([k, v]) =>
    [k, v && { series: [...v.series].sort((x, y) => (claveSerie(x) < claveSerie(y) ? -1 : 1)) }]));
const niveles = (m, desde = 0) => m.urls.slice(desde).map((u) => bloqueDe(u).nivel).sort();
const CONSULTAS = { "60m": 2, "24h": 11, "30d": 6 };   // 24h: 9 bloques, ALERTS y ALERTS_FOR_STATE
const TODAS = 19;

test("historia: con la maqueta, 19 consultas fijas que no dependen del cliente, los bloques y los eventos del fixture", async () => {
    const fx = fixtureHistoria("maqueta");
    await conReloj(async (reloj) => {
        reloj.t = fx.generado_en;
        const m = mimirHistoria(fx);
        // Lo que mande el cliente no cambia nada: la historia no lee parámetros (ADR-0015, RS01)
        const msg = { req: { headers: {}, query: { start: "0", step: "1", query: "up" }, params: {} }, payload: { query: 'count({__name__=~".+"})' } };
        const { payload: r, headers } = await nodo("hlidskjalf-historia.js", { globales: m }).ejecutar(msg);
        assert.equal(m.urls.length, TODAS);
        const { desde, hasta } = ventanaEventos(fx.generado_en);
        for (const u of m.urls) {
            const b = bloqueDe(u);
            assert.ok(b, `consulta prevista: ${u}`);
            assert.ok(u.startsWith("http://mimir:9090/api/v1/"), u);
            assert.doesNotMatch(b.q, /count\(|^up$/);
            if (b.bloque === "activa_desde") {
                assert.deepEqual(b.claves, ["query", "time"]);
                assert.equal(b.time, desde, "el activeAt de lo que ya estaba activo al empezar la ventana");
            } else if (b.bloque === "eventos") {
                assert.deepEqual([b.start, b.end, b.step], [desde, hasta, 60], "24 h hasta el último minuto, paso de 60 s");
            } else {
                assert.deepEqual(b.claves, ["end", "query", "start", "step"]);
                assert.equal(b.end - b.start, ({ 60: 59, 1800: 47, 86400: 30 })[b.step] * b.step, "exactamente `puntos` evaluaciones");
            }
        }
        assert.equal(new Set(m.urls.map((u) => { const b = bloqueDe(u); return `${b.nivel}.${b.bloque}`; })).size, TODAS, "una consulta por bloque");
        assert.deepEqual(validar(esquemaHistoria(), r), []);
        assert.equal(headers["Cache-Control"], "no-store");
        for (const n of ["60m", "24h", "30d"]) {
            assert.equal(r.niveles[n].inicio, fx.niveles[n].inicio, `${n}: inicio alineado como en el fixture`);
            assert.equal(r.niveles[n].generado_en, fx.generado_en);
            assert.deepEqual(ordenarBloques(r.niveles[n].bloques), ordenarBloques(fx.niveles[n].bloques), n);
        }
        const esperados = eventosEsperados(fx.niveles["24h"].eventos, desde, hasta);
        assert.equal(esperados.length, fx.niveles["24h"].eventos.length, "todas las rachas del fixture caen en la ventana");
        assert.deepEqual(r.niveles["24h"].eventos, esperados);
        assert.ok(r.niveles["24h"].eventos.some((e) => e.inicio < desde), "la racha que ya venía de antes conserva su inicio");
        assert.deepEqual([r.parcial, r.niveles["60m"].parcial, r.niveles["24h"].parcial, r.niveles["30d"].parcial], [false, false, false, false]);
        assert.equal(r.niveles["30d"].ultimo_parcial, true);
        assert.equal(r.desfase_utc_s, -14400);
        assert.deepEqual(r.niveles["30d"].bloques.servicios_host_ok.series.map((s) => s.host), ["midgard", "nidavellir"],
            "la serie de midgard, sin etiqueta host, sale como midgard y la primera");
        assert.ok(Buffer.byteLength(JSON.stringify(r)) < 50 * 1024, "presupuesto de 50 KB (RNF04)");
    });
});

test("historia: 60m y 24h acaban en un múltiplo del paso; los días de 30d son días locales de midgard y el último es hoy", async () => {
    const fx = fixtureHistoria("maqueta");
    const casos = [
        // 23:30 del 6-dic en midgard (UTC−4): hoy empieza a las 04:00 UTC del 6
        { ahora: Date.UTC(2026, 11, 7, 3, 30, 17) / 1000, hoy: Date.UTC(2026, 11, 6, 4) / 1000 },
        // 00:30 del 7-dic en midgard: ya es otro día
        { ahora: Date.UTC(2026, 11, 7, 4, 30, 17) / 1000, hoy: Date.UTC(2026, 11, 7, 4) / 1000 },
    ];
    for (const { ahora, hoy } of casos) {
        await conReloj(async (reloj) => {
            reloj.t = ahora;
            const m = mimirHistoria(fx);
            const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: m }).ejecutar({});
            const pasos = Object.fromEntries(m.urls.map(bloqueDe).filter((b) => b.bloque !== "eventos" && b.bloque !== "activa_desde")
                .map((b) => [b.step, b]));
            assert.equal(pasos[60].end, Math.floor(ahora / 60) * 60);
            assert.equal(pasos[1800].end, Math.floor(ahora / 1800) * 1800);
            assert.equal(r.niveles["60m"].inicio, pasos[60].end - 59 * 60);
            assert.equal(r.niveles["24h"].inicio, pasos[1800].end - 47 * 1800);
            assert.equal(r.niveles["30d"].inicio, hoy - 30 * 86400, "30 días completos antes de hoy");
            // Cada día se evalúa a su medianoche final (`[1d]` mira atrás): el de hoy, a la de mañana
            assert.equal(pasos[86400].start, r.niveles["30d"].inicio + 86400);
            assert.equal(pasos[86400].end, hoy + 86400);
            assert.deepEqual(validar(esquemaHistoria(), r), []);
        });
    }
});

test("historia: cada nivel tiene su caché (60 s, 5 min, 1 h) y solo se consulta lo caducado", async () => {
    const fx = fixtureHistoria("maqueta");
    const veces = (mapa) => Object.entries(mapa).flatMap(([n, k]) => Array(k * CONSULTAS[n]).fill(n)).sort();
    await conReloj(async (reloj) => {
        const T0 = fx.generado_en;
        const m = mimirHistoria(fx);
        const n = nodo("hlidskjalf-historia.js", { globales: m });
        reloj.t = T0;
        await n.ejecutar({});
        assert.equal(m.urls.length, TODAS);
        reloj.t = T0 + 59;
        await n.ejecutar({});
        assert.equal(m.urls.length, TODAS, "todo vigente: ninguna consulta");
        reloj.t = T0 + 60;
        let r = (await n.ejecutar({})).payload;
        assert.deepEqual(niveles(m, TODAS), veces({ "60m": 1 }), "solo el nivel de 60 min");
        assert.deepEqual([r.niveles["60m"].generado_en, r.niveles["24h"].generado_en, r.niveles["30d"].generado_en], [T0 + 60, T0, T0],
            "generado_en de cada nivel es el de su caché");
        assert.equal(r.generado_en, T0 + 60);
        reloj.t = T0 + 300;
        const antes = m.urls.length;
        await n.ejecutar({});
        assert.deepEqual(niveles(m, antes), veces({ "60m": 1, "24h": 1 }), "60 min y 24 h");
        reloj.t = T0 + 3600;
        const antes2 = m.urls.length;
        r = (await n.ejecutar({})).payload;
        assert.deepEqual(niveles(m, antes2), veces({ "60m": 1, "24h": 1, "30d": 1 }), "a la hora, los tres niveles");
        assert.deepEqual(validar(esquemaHistoria(), r), []);
    });
});

test("historia: varias peticiones a la vez comparten un solo cálculo, con 4 consultas en vuelo como mucho", async () => {
    const fx = fixtureHistoria("maqueta");
    await conReloj(async (reloj) => {
        reloj.t = fx.generado_en;
        const m = mimirHistoria(fx, { retraso: 20 });
        const n = nodo("hlidskjalf-historia.js", { globales: m });
        const [a, b, c] = await Promise.all([n.ejecutar({}), n.ejecutar({}), n.ejecutar({})]);
        assert.equal(m.urls.length, TODAS, "una sola vez todas las consultas");
        assert.equal(m.maximo, 4);
        assert.deepEqual(a.payload, b.payload);
        assert.deepEqual(a.payload, c.payload);
    });
});

test("historia: una consulta que falla deja su bloque en null y se reintenta al minuto; sin Mimir, la última caché buena", async () => {
    const fx = fixtureHistoria("maqueta");
    await conReloj(async (reloj) => {
        const T0 = fx.generado_en;
        const caidos = new Set(["30d.fafnir_en_riesgo_bytes"]);
        const m = mimirHistoria(fx, { falla: (b) => caidos.has(`${b.nivel}.${b.bloque}`) || caidos.has("*") });
        const n = nodo("hlidskjalf-historia.js", { globales: m });
        reloj.t = T0;
        let r = (await n.ejecutar({})).payload;
        assert.deepEqual(validar(esquemaHistoria(), r), []);
        assert.equal(r.niveles["30d"].bloques.fafnir_en_riesgo_bytes, null, "sin historia, nunca una línea plana");
        assert.ok(r.niveles["24h"].bloques.fafnir_en_riesgo_bytes.series.length, "la tendencia de 24 h es otra consulta");
        assert.ok(r.niveles["30d"].bloques.wan_up.series.length, "el resto del nivel sí llega");
        assert.equal(r.niveles["30d"].parcial, true);
        assert.equal(n.registro.avisos.length, 1);
        assert.match(n.registro.avisos[0], /30d fafnir_en_riesgo_bytes: connect ECONNREFUSED/);
        // Un nivel parcial no espera su hora de TTL
        caidos.clear();
        reloj.t = T0 + 60;
        r = (await n.ejecutar({})).payload;
        assert.deepEqual(niveles(m, TODAS), ["30d", "30d", "30d", "30d", "30d", "30d", "60m", "60m"], "60 min y el nivel de 30 d, otra vez");
        assert.ok(r.niveles["30d"].bloques.fafnir_en_riesgo_bytes.series.length);
        assert.equal(r.niveles["30d"].parcial, false);
        assert.equal(n.registro.avisos.length, 2);
        assert.match(n.registro.avisos[1], /vuelve a estar completa/);
        // Mimir no responde: el nivel sale de la última caché buena, con su generado_en antiguo
        caidos.add("*");
        reloj.t = T0 + 120;
        r = (await n.ejecutar({})).payload;
        assert.equal(r.niveles["60m"].generado_en, T0 + 60);
        assert.ok(r.niveles["60m"].bloques.wan_latencia_p95_ms.series.length);
        assert.equal(r.niveles["60m"].parcial, false);
        const antes = m.urls.length;
        reloj.t = T0 + 121;
        await n.ejecutar({});
        assert.deepEqual(niveles(m, antes), ["60m", "60m"], "y lo reintenta en la petición siguiente");
        assert.equal(n.registro.avisos.length, 3, "un aviso por cambio, no por petición");
    });
    await conReloj(async (reloj) => {
        // Sin caché previa y sin Mimir: todos los bloques y los eventos en null, sin inventar nada
        reloj.t = fx.generado_en;
        const m = mimirHistoria(fx, { falla: () => true });
        const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: m }).ejecutar({});
        assert.deepEqual(validar(esquemaHistoria(), r), []);
        assert.equal(r.parcial, true);
        assert.equal(r.niveles["24h"].eventos, null);
        for (const nv of Object.values(r.niveles)) {
            assert.equal(nv.parcial, true);
            assert.ok(Object.values(nv.bloques).every((b) => b === null));
        }
    });
});

test("historia: la tira de respaldos es 1, 0 o null por día local, y empieza vacía el día del despliegue (HIG-234)", async () => {
    let consulta = null;
    const consultarJson = async (url) => {
        const p = parametros(url);
        if (p.step !== 86400 || !/yggdrasil_respaldo_resultado/.test(p.q)) return { status: "success", data: { resultType: "matrix", result: [] } };
        consulta = p;
        const dia = (i) => p.start + i * 86400;   // el punto i se evalúa al final de su día
        return { status: "success", data: { resultType: "matrix", result: [
            // midgard: sin datos hasta el día 26 (despliegue), un fallo el 27 y hoy sin intento todavía
            { metric: { respaldo: "yggdrasil" }, values: [[dia(26), "1"], [dia(27), "0"], [dia(28), "1"], [dia(29), "1"]] },
            { metric: { respaldo: "bifrost", host: "nidavellir" }, values: [[dia(29), "1"], [dia(30), "1"]] },
            { metric: { respaldo: "Mal o" }, values: [[dia(29), "1"]] },
        ] } };
    };
    await conReloj(async (reloj) => {
        reloj.t = 1796585100;
        const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: { consultarJson } }).ejecutar({});
        assert.deepEqual(validar(esquemaHistoria(), r), []);
        // El resultado del último intento que EMPEZÓ ese día: sin intento, el día no tiene punto
        assert.match(consulta.q, /last_over_time\(yggdrasil_respaldo_resultado\[1d\]\) and on \(host, respaldo\) \(last_over_time\(yggdrasil_respaldo_ultimo_intento_timestamp_seconds\[1d\]\) > time\(\) - 86400\)/);
        const series = r.niveles["30d"].bloques.respaldo_resultado.series;
        assert.deepEqual(series.map((s) => [s.host, s.respaldo]), [["midgard", "yggdrasil"], ["nidavellir", "bifrost"]],
            "midgard sin etiqueta host, primero; un nombre inválido, fuera");
        assert.deepEqual(series[0].valores, [...Array(26).fill(null), 1, 0, 1, 1, null], "gris (null) hasta llenarse, nunca verde");
        assert.equal(series[1].valores[30], 1, "el día de hoy, si ya hubo intento");
    });
});

test("historia: huecos y valores no finitos son null, fuera de la rejilla se ignora y una etiqueta inválida descarta la serie", async () => {
    await conReloj(async (reloj) => {
        reloj.t = 1796585100;
        const consultarJson = async (url) => {
            const p = parametros(url);
            if (p.step === 86400 && /hogar:up/.test(p.q)) return { status: "success", data: { resultType: "vector", result: [] } };
            if (/smart_atributo\{id=~/.test(p.q)) {
                return { status: "success", data: { resultType: "matrix", result: [
                    { metric: { disco: "sda", id: "197" }, values: [[p.start, "16"]] },
                    { metric: { disco: "sda", id: "9" }, values: [[p.start, "40000"]] },
                ] } };
            }
            if (p.step !== 60 || !/latencia/.test(p.q)) return { status: "success", data: { resultType: "matrix", result: [] } };
            const t = (i) => p.start + i * 60;
            return { status: "success", data: { resultType: "matrix", result: [
                { metric: { wan: "wan1" }, values: [[t(-1), "9"], [t(0), "NaN"], [t(1), "12.345"], [t(2) + 3, "13"], [t(59), "+Inf"], [t(60), "9"]] },
                { metric: { wan: "lan" }, values: [[t(0), "1"]] },
                { metric: {}, values: [[t(0), "1"]] },
            ] } };
        };
        const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: { consultarJson } }).ejecutar({});
        assert.deepEqual(validar(esquemaHistoria(), r), []);
        const series = r.niveles["60m"].bloques.wan_latencia_p95_ms.series;
        assert.deepEqual(series.map((s) => s.wan), ["wan1"], "sin `wan` o con una que no es wanN, fuera");
        const v = series[0].valores;
        assert.equal(v.length, 60);
        assert.deepEqual(v.slice(0, 4), [null, 12.3, 13, null], "NaN es null; una marca desplazada cae en su punto");
        assert.equal(v[59], null, "+Inf es null");
        assert.equal(v.filter((x) => x !== null).length, 2, "lo de fuera de la ventana no entra");
        assert.deepEqual(r.niveles["24h"].bloques.servicio_ok, { series: [] }, "sin series no es un fallo");
        assert.deepEqual(r.niveles["24h"].bloques.smart_contadores.series.map((s) => [s.host, s.disco, s.contador, s.valores[0]]),
            [["midgard", "sda", "pendientes", 16]], "el contador sale del id; un atributo que no es contador, fuera");
        assert.deepEqual(r.niveles["24h"].eventos, [], "sin alertas no es un fallo");
        assert.equal(r.niveles["30d"].bloques.hogar_up, null, "una respuesta que no es matriz es un fallo");
    });
});

// Mimir que solo da ALERTS (y ALERTS_FOR_STATE); el resto de consultas, sin series.
function mimirAlertas(firing, activas, { fallaActivas = false, fallaFiring = false } = {}) {
    return {
        consultarJson: async (url) => {
            const b = bloqueDe(url);
            if (b && b.bloque === "activa_desde") {
                if (fallaActivas) throw new Error("timeout");
                return { status: "success", data: { resultType: "vector", result: activas } };
            }
            if (b && b.bloque === "eventos") {
                if (fallaFiring) throw new Error("timeout");
                return { status: "success", data: { resultType: "matrix", result: firing(b.start, b.end) } };
            }
            return { status: "success", data: { resultType: "matrix", result: [] } };
        },
    };
}
const minutos = (desde, hasta) => { const v = []; for (let t = desde; t <= hasta; t += 60) v.push([t, "1"]); return v; };

test("historia: eventos; una alerta que entra, sale y vuelve son dos rachas, y la que sigue activa no tiene fin (HIG-236)", async () => {
    const AHORA = 1796585130;
    const { desde, hasta } = ventanaEventos(AHORA);
    const wan2 = { alertname: "WanDegradada", alertstate: "firing", severity: "warning", servicio: "heimdall", wan: "wan2" };
    const hive = { alertname: "HiveSLOPresupuestoAgotado", alertstate: "firing", severity: "warning", servicio: "hive", componente: "hive-api" };
    const baldr = { alertname: "BaldrConPendientes", alertstate: "firing", severity: "rara", servicio: "baldr", host: "nidavellir" };
    const firing = (start, end) => [
        { metric: { __name__: "ALERTS", ...wan2 }, values: [...minutos(start + 600, start + 1200), ...minutos(start + 3000, end)] },
        { metric: { __name__: "ALERTS", ...hive }, values: minutos(start, end) },
        { metric: { __name__: "ALERTS", ...baldr }, values: minutos(start, start + 1800) },
    ];
    const { alertstate, ...hiveSinEstado } = hive;
    const activas = [{ metric: { __name__: "ALERTS_FOR_STATE", ...hiveSinEstado }, value: [desde, String(desde - 2 * 86400 + 0.75)] }];
    await conReloj(async (reloj) => {
        reloj.t = AHORA;
        const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: mimirAlertas(firing, activas) }).ejecutar({});
        assert.deepEqual(validar(esquemaHistoria(), r), []);
        assert.deepEqual(r.niveles["24h"].eventos, [
            { alerta: "HiveSLOPresupuestoAgotado", severidad: "warning", entidad: { tipo: "servicio", id: "hive", host: null },
                inicio: desde - 2 * 86400, fin: null },
            { alerta: "BaldrConPendientes", severidad: "warning", entidad: { tipo: "host", id: "nidavellir", host: null },
                inicio: desde, fin: desde + 1860 },
            { alerta: "WanDegradada", severidad: "warning", entidad: { tipo: "wan", id: "wan2", host: null }, inicio: desde + 600, fin: desde + 1260 },
            { alerta: "WanDegradada", severidad: "warning", entidad: { tipo: "wan", id: "wan2", host: null }, inicio: desde + 3000, fin: null },
        ], "orden por inicio; ALERTS_FOR_STATE da el inicio de la que ya venía de antes; sin él, el borde; severidad rara → warning");
        assert.equal(r.niveles["24h"].parcial, false);
    });
    await conReloj(async (reloj) => {
        // Sin ALERTS_FOR_STATE los eventos siguen: solo pierden el inicio anterior a la ventana
        reloj.t = AHORA;
        const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: mimirAlertas(firing, activas, { fallaActivas: true }) }).ejecutar({});
        assert.equal(r.niveles["24h"].eventos[0].inicio, desde);
        assert.equal(r.niveles["24h"].parcial, false);
    });
    await conReloj(async (reloj) => {
        // Sin ALERTS, eventos null y el nivel parcial; los bloques no dependen de eso
        reloj.t = AHORA;
        const n = nodo("hlidskjalf-historia.js", { globales: mimirAlertas(firing, activas, { fallaFiring: true }) });
        const { payload: r } = await n.ejecutar({});
        assert.deepEqual(validar(esquemaHistoria(), r), []);
        assert.equal(r.niveles["24h"].eventos, null);
        assert.equal(r.niveles["24h"].parcial, true);
        assert.deepEqual(r.niveles["24h"].bloques.wan_up, { series: [] });
        assert.match(n.registro.avisos[0], /24h eventos: timeout/);
    });
});

test("historia: con más de 500 rachas quedan las 500 más recientes (maxItems del esquema)", async () => {
    const AHORA = 1796585130;
    const firing = (start) => [{ metric: { alertname: "WanDegradada", severity: "warning", wan: "wan2" },
        values: Array.from({ length: 700 }, (_, i) => [start + i * 120, "1"]) }];
    await conReloj(async (reloj) => {
        reloj.t = AHORA;
        const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: mimirAlertas(firing, []) }).ejecutar({});
        const ev = r.niveles["24h"].eventos;
        assert.equal(ev.length, 500);
        assert.equal(ev[499].inicio, ventanaEventos(AHORA).desde + 699 * 120, "la última racha");
        assert.ok(ev.every((e, i) => i === 0 || e.inicio > ev[i - 1].inicio));
        assert.deepEqual(validar(esquemaHistoria(), r), []);
    });
});

test("historia: la entidad de cada evento es la misma que da el resumen v2 a esa alerta (la tablet las empareja)", async () => {
    const largo = "s".repeat(150);
    const etiquetas = [
        { alertname: "WanCaida", severity: "critical", servicio: "heimdall", wan: "wan1" },
        { alertname: "FafnirColeccionSinCopias", severity: "warning", servicio: "fafnir", coleccion: "personal", instance: "thor:9471" },
        { alertname: "DiscoEmpeora", severity: "warning", servicio: "thor", disco: "sdb", host: "nidavellir", nombre: "Current_Pending_Sector" },
        { alertname: "ServicioCaido", severity: "critical", servicio: "thor", tipo: "contenedor", nombre: "yggdrasil-grafana" },
        { alertname: "ThorSinMetricas", severity: "warning", servicio: "thor" },
        { alertname: "BaldrConPendientes", severity: "warning", servicio: "baldr", host: "nidavellir" },
        { alertname: "HiveSLOQuemaRapida", severity: "critical", servicio: largo, host: "nidavellir" },
        { alertname: "SinServicio", severity: "warning" },
    ];
    const alertas = etiquetas.map((labels) => ({ labels, annotations: {}, startsAt: "2026-12-06T10:00:00Z", status: { state: "active", silencedBy: [], inhibitedBy: [] } }));
    const { payload: resumen } = await nodo("hlidskjalf-resumen.js", { globales: fuentes({ series: SERIES_V2, alertas }) }).ejecutar({});
    const delResumen = Object.fromEntries(resumen.incidentes.flatMap((i) => i.alertas.map((a) => [a.nombre, i.entidad])));
    assert.equal(Object.keys(delResumen).length, etiquetas.length, "todas son incidentes en el resumen");
    const firing = (start, end) => etiquetas.map((l) => ({ metric: { __name__: "ALERTS", alertstate: "firing", ...l }, values: minutos(end - 600, end) }));
    await conReloj(async (reloj) => {
        reloj.t = 1796585130;
        const { payload: r } = await nodo("hlidskjalf-historia.js", { globales: mimirAlertas(firing, []) }).ejecutar({});
        const deHistoria = Object.fromEntries(r.niveles["24h"].eventos.map((e) => [e.alerta, e.entidad]));
        assert.deepEqual(deHistoria, delResumen);
        assert.equal(deHistoria.HiveSLOQuemaRapida.id.length, 100, "el mismo recorte del id");
        assert.deepEqual(validar(esquemaHistoria(), r), []);
    });
});

// --- Página --------------------------------------------------------------------------------
const base = {
    generado: AHORA, fuentes: { mimir: true, gjallarhorn: true }, hogar: { up: 1 },
    wan: [], alertas: [], host: {}, servicios: [{ tipo: "contenedor", nombre: "yggdrasil-prometheus", ok: 1 }],
};

test("tablero: estado general, del peor caso al mejor", () => {
    const e = (cambios) => tablero.estadoGeneral({ ...base, ...cambios });
    assert.deepEqual(e({}), { nivel: "ok", texto: "Todo en orden" });
    assert.equal(e({ hogar: { up: 0 } }).texto, "Midgard sin internet");
    assert.equal(e({ fuentes: { mimir: false, gjallarhorn: true } }).texto, "Sin datos de Mimir");
    assert.deepEqual(e({ fuentes: { mimir: false, gjallarhorn: true }, alertas: [{ severidad: "critical" }] }),
        { nivel: "critico", texto: "1 alerta crítica" }, "una crítica de Gjallarhorn se sabe aunque Mimir no responda");
    assert.deepEqual(e({ alertas: [{ severidad: "critical" }, { severidad: "warning" }] }), { nivel: "critico", texto: "1 alerta crítica" });
    assert.deepEqual(e({ servicios: [{ ok: 0 }, { ok: 0 }] }), { nivel: "critico", texto: "2 servicios caídos" });
    assert.deepEqual(e({ alertas: [{ severidad: "warning" }] }), { nivel: "aviso", texto: "1 alerta activa" });
    assert.equal(e({ alertas: [{ severidad: "info" }] }).nivel, "ok", "info no cambia el semáforo");
    assert.equal(e({ fuentes: { mimir: true, gjallarhorn: false } }).texto, "Sin datos de Gjallarhorn");
});

test("tablero: la cabecera de transición da los cuatro estados de la V2 con el resumen v1", () => {
    const c = (cambios) => tablero.estadoCabecera({ ...base, ...cambios });
    assert.deepEqual(c({}), { estado: "NORMAL", nivel: "ok", texto: "OPERACIÓN NORMAL", linea: "Todo en orden" });
    assert.deepEqual(c({ alertas: [{ severidad: "warning" }, { severidad: "info" }] }),
        { estado: "DEGRADADA", nivel: "aviso", texto: "OPERACIÓN DEGRADADA", linea: "1 alerta activa · 1 aviso" });
    assert.equal(c({ alertas: [{ severidad: "info" }, { severidad: "info" }] }).linea, "Todo en orden · 2 avisos", "los avisos no cambian el estado");
    assert.deepEqual(c({ alertas: [{ severidad: "critical" }] }),
        { estado: "CRITICA", nivel: "critico", texto: "OPERACIÓN CRÍTICA", linea: "1 alerta crítica" });
    assert.equal(c({ hogar: { up: 0 } }).estado, "CRITICA");
    // Sin Gjallarhorn no se sabe si hay incidentes: SIN DATOS, nunca NORMAL (contratos, sección 4)
    assert.deepEqual(c({ fuentes: { mimir: true, gjallarhorn: false } }),
        { estado: "SIN_DATOS", nivel: "nodato", texto: "SIN DATOS", linea: "Gjallarhorn no responde: no se sabe qué alertas hay" });
    assert.equal(c({ fuentes: { mimir: false, gjallarhorn: false } }).linea, "Sin datos de Mimir ni de Gjallarhorn");
    // pero lo que se sabe malo por Mimir pesa más que lo que no se sabe
    assert.equal(c({ fuentes: { mimir: true, gjallarhorn: false }, servicios: [{ ok: 0 }] }).estado, "CRITICA");
    assert.equal(c({ fuentes: { mimir: false, gjallarhorn: true } }).estado, "DEGRADADA", "sin Mimir, en ámbar y no en verde");

    // La tablet pone SIN DATOS por su cuenta
    assert.deepEqual(tablero.estadoSinDatos(75, null),
        { estado: "SIN_DATOS", nivel: "nodato", texto: "SIN DATOS", linea: "Sin un resumen nuevo desde hace 1 min" });
    assert.equal(tablero.estadoSinDatos(null, null).linea, "Esperando el primer resumen de midgard");
    assert.equal(tablero.estadoSinDatos(90, "Token rechazado por Nornas").linea, "Token rechazado por Nornas");

    assert.equal(tablero.fechaCorta(new Date(2026, 11, 6, 15, 25)), "DOM · 06 DIC 2026");
    assert.equal(tablero.fechaCorta(new Date(2027, 0, 13)), "MIÉ · 13 ENE 2027");
});

test("tablero: con el resumen v2, la cabecera es estado_global y cuenta incidentes, avisos y hallazgos (HIG-229)", () => {
    const fixture = (n) => JSON.parse(leer(`fixtures/resumen-v2-${n}.json`));
    assert.deepEqual(tablero.estadoCabecera(fixture("maqueta")),
        { estado: "DEGRADADA", nivel: "aviso", texto: "OPERACIÓN DEGRADADA", linea: "2 incidentes · 1 hallazgo operacional" }, "la línea de la maqueta");
    assert.deepEqual(tablero.estadoCabecera(fixture("critica-silencio-aviso")),
        { estado: "CRITICA", nivel: "critico", texto: "OPERACIÓN CRÍTICA", linea: "2 incidentes · 2 avisos · 2 hallazgos operacionales" });
    assert.deepEqual(tablero.estadoCabecera(fixture("sin-gjallarhorn")),
        { estado: "SIN_DATOS", nivel: "nodato", texto: "SIN DATOS", linea: "Gjallarhorn no responde: no se sabe si hay incidentes" });

    // El estado lo decide el servidor: aunque el v1 que trae dentro diga otra cosa, manda estado_global
    const m = fixture("maqueta");
    const normal = { ...m, estado_global: { estado: "NORMAL", motivo: null }, contadores: { incidentes: 0, avisos: 0, hallazgos: 0 } };
    assert.deepEqual(tablero.estadoCabecera(normal), { estado: "NORMAL", nivel: "ok", texto: "OPERACIÓN NORMAL", linea: "Sin incidentes" });
    assert.equal(tablero.estadoCabecera({ ...normal, contadores: { incidentes: 0, avisos: 1, hallazgos: 3 } }).linea,
        "Sin incidentes · 1 aviso · 3 hallazgos operacionales", "avisos y hallazgos no cambian el estado");
    assert.equal(tablero.lineaContadores({ incidentes: 1, avisos: 0, hallazgos: 0 }), "1 incidente");
    assert.equal(tablero.lineaContadores({ incidentes: 10, avisos: 2, hallazgos: 1 }), "10 incidentes · 2 avisos · 1 hallazgo operacional");
    // Un estado desconocido no se pinta como si fuera bueno: vuelve a la cabecera de transición con el v1
    assert.equal(tablero.estadoCabecera({ ...m, estado_global: { estado: "VERDE" } }).estado, "DEGRADADA");
    // El motivo es texto del servidor: va por textContent, y aun así no puede ser otra cosa que una cadena
    assert.equal(typeof tablero.estadoCabecera({ ...m, estado_global: { estado: "SIN_DATOS", motivo: 7 } }).linea, "string");
});

test("tablero: la frescura del resumen dice con color y con palabra si es fresca, envejece, es vieja o no hay conexión", () => {
    const f = tablero.frescuraResumen;
    assert.deepEqual(f(14, null), { estado: "FRESCA", nivel: "ok", texto: "Actualizado hace 14 s" });
    assert.equal(f(30, null).estado, "FRESCA", "un refresco perdido no alarma");
    assert.deepEqual(f(42, null), { estado: "ENVEJECIENDO", nivel: "aviso", texto: "Retrasado · hace 42 s" });
    assert.equal(f(60, null).estado, "ENVEJECIENDO");
    assert.deepEqual(f(75, null), { estado: "VIEJA", nivel: "nodato", texto: "Datos viejos · hace 1 min" }, "el mismo minuto que SIN DATOS");
    // Sin conexión desde el primer fallo, aunque el último resumen aún sea reciente. En gris: el rojo es solo para
    // los incidentes críticos (decisión de Jeremi del 2026-12-07)
    assert.deepEqual(f(20, "Sin conexión con midgard"), { estado: "SIN_CONEXION", nivel: "nodato", texto: "Sin conexión · hace 20 s" });
    assert.deepEqual(f(null, "Sin conexión con midgard"), { estado: "SIN_CONEXION", nivel: "nodato", texto: "Sin conexión" });
    assert.deepEqual(f(20, "HTTP 503"), { estado: "SIN_CONEXION", nivel: "nodato", texto: "Error de Nornas · hace 20 s" });
    for (const t of [null, 5, 31, 61, 3600]) for (const e of [null, "Sin conexión con midgard", "HTTP 503"]) {
        assert.notEqual(f(t, e).nivel, "critico", `la frescura nunca es roja (${t}, ${e})`);
    }
    assert.deepEqual(f(null, null), { estado: "SIN_DATOS", nivel: "nodato", texto: "Sin datos todavía" });
});

test("tablero: las tres zonas de la cabecera tienen ancho fijo y las cifras no bailan", () => {
    const css = leer("../hlidskjalf/tablero.css");
    const regla = (sel) => new RegExp(sel.replace(/[.#]/g, "\\$&") + " \\{([^}]*)\\}").exec(css)?.[1] ?? "";
    assert.match(regla(".pastilla"), /left: 700px; top: 16px; width: 575px; height: 54px/, "zona central fija");
    assert.match(regla(".contexto"), /left: 1300px; right: 26px/, "zona derecha fija");
    assert.match(regla(".meta"), /flex: none; width: 220px;[^]*tabular-nums/, "la antigüedad no empuja el resto");
    assert.match(regla("#reloj"), /flex: none; width: 132px;[^]*tabular-nums/);
    assert.match(regla("#contadores"), /tabular-nums/, "de 9 a 10 incidentes no se mueve nada");
    // Con overflow: hidden, una línea justa recorta la tilde de las mayúsculas de Inter («OPERACIÓN CRÍTICA»)
    const [, cuerpo, linea] = /font-size: (\d+)px; line-height: (\d+)px/.exec(regla("#estado"));
    assert.ok(linea / cuerpo >= 1.3, `#estado: line-height ${linea}px para ${cuerpo}px`);
    assert.match(regla(".cabecera"), /border-bottom: 3px solid var\(--c/, "separador con el color del estado");
    const html = leer("../hlidskjalf/index.html");
    assert.match(html, /<span id="frescura" class="frescura nodato">/, "la frescura empieza sin datos, nunca en verde");
});

// Historia mínima para las tiras de 30 d: cada bloque, una lista de series de 31 valores
const historia30d = (bloques) => ({ niveles: { "30d": { paso: 86400, puntos: 31, bloques } } });
const dias = (...tramos) => tramos.flatMap(([n, v]) => Array(n).fill(v));
const segs = (html) => [...html.matchAll(/<rect class="([a-z]+)"/g)].map((m) => m[1]);
const resumenKpi = {
    ...base, hogar: { up: 1, disponibilidad_30d: 0.9988 },
    wan: [{ wan: "wan1", up: 1, en_ruta: 1, perdida_pct: 0, latencia_p95_ms: 20 }, { wan: "wan2", up: 1, en_ruta: 1, perdida_pct: 5, latencia_p95_ms: 69 }],
    host: { respaldos: [{ nombre: "yggdrasil", hace_h: 5 }, { nombre: "bifrost", hace_h: 30 }] },
    servicios: [{ tipo: "contenedor", nombre: "a", ok: 1 }, { tipo: "unidad", nombre: "b.service", ok: 1 }],
    hosts: [{ nombre: "nidavellir", up: 1, thor_hace_s: 10, servicios: [{ tipo: "unidad", nombre: "docker.service", ok: 0 }] },
        { nombre: "otro", up: 0, servicios: [{ tipo: "unidad", nombre: "x.service", ok: 0 }] }],
};

test("tablero: los KPI salen del resumen y, sin datos, en esqueleto y nunca en verde", () => {
    const r = resumenKpi;
    const [internet, conectividad, proteccion, servicios] = tablero.vistaKpis(r, null);
    assert.equal(internet.nivel, "ok");
    assert.match(internet.html, /<h3>Internet · 30 días<\/h3><span class="valor">99,88 %<\/span><span class="sub">Disponible</);
    assert.equal(conectividad.nivel, "aviso");
    assert.match(conectividad.html, /valor">2 \/ 2<\/span><span class="sub">1 enlace degradado</);
    assert.equal(proteccion.nivel, "aviso");
    assert.match(proteccion.html, /valor">—<\/span><span class="sub">1 respaldo atrasado</, "sin historia no hay cifra de FAFNIR, pero el respaldo atrasado se ve");
    assert.equal(servicios.nivel, "critico");
    assert.match(servicios.html, /valor">2 \/ 3<\/span><span class="sub">1 caído</, "los de un host que no responde no cuentan");
    for (const k of tablero.vistaKpis(r, null)) {
        assert.match(k.html, /<div class="tira-kpi"><svg class="tira" width="410" height="8" viewBox="0 0 410 8"/);
        assert.deepEqual(segs(k.html), Array(31).fill("nodato"), "sin historia, 31 huecos grises");
    }

    const caida = tablero.vistaKpis({ ...r, hogar: { up: 0, disponibilidad_30d: 0.99 }, wan: [{ wan: "wan1", up: 0 }, { wan: "wan2", up: 1, en_ruta: 1 }] }, null);
    assert.equal(caida[0].nivel, "critico");
    assert.match(caida[0].html, /Midgard sin internet ahora/);
    assert.match(caida[1].html, /valor">1 \/ 2<\/span><span class="sub">1 enlace caído</);

    // Sin Mimir y sin historia, ningún KPI enseña una cifra: esqueleto con «—» y la tira gris
    const llena = historia30d({ hogar_up: { series: [{ valores: Array(31).fill(1) }] } });
    for (const k of tablero.vistaKpis({ ...r, fuentes: { mimir: false, gjallarhorn: true } }, null)) {
        assert.equal(k.nivel, "nodato");
        assert.ok(k.vacio);
        assert.match(k.html, /<span class="valor">—<\/span><span class="sub">Sin datos</);
    }
    assert.deepEqual(segs(tablero.vistaKpis({ ...r, hogar: {} }, llena)[0].html), Array(31).fill("nodato"),
        "sin el dato actual, la tira también en gris aunque haya historia");
    assert.equal(tablero.vistaKpis({ ...r, hogar: {} }, null)[0].nivel, "nodato", "sin el dato del hogar, gris");
    assert.equal(tablero.vistaKpis({ ...r, wan: [] }, null)[1].nivel, "nodato");
});

test("tablero: tiras de 30 d de internet, conectividad y servicios, con la disponibilidad de cada día (HIG-238)", () => {
    // Internet: 99,9 % es verde; 96,4 % (el corte de 52 min del 27-nov) es ámbar; 90 % es rojo; un día sin dato es hueco
    const hogar = [null, 1, 0.999, 0.9989, 0.9642, 0.95, 0.9499, 0.9, ...Array(23).fill(1)];
    assert.deepEqual(tablero.tiraInternet(historia30d({ hogar_up: { series: [{ valores: hogar }] } })),
        ["nodato", "ok", "ok", "aviso", "aviso", "aviso", "critico", "critico", ...Array(23).fill("ok")]);
    // Conectividad: ámbar si una WAN falla y la otra aguanta; rojo si ninguna llega al 95 %. Su verde es 99,5 %
    // (HIG-250): un microcorte de 4 min (99,71 %) es verde, y el umbral exacto también
    const wan1 = [1, 0.3138, 0.5, 1, null, null, 1, 1, ...Array(23).fill(1)];
    const wan2 = [1, 0.9642, 0.9, 0.9971, 1, null, 0.995, 0.9949, ...Array(23).fill(1)];
    assert.deepEqual(tablero.tiraConectividad(historia30d({ wan_up: { series: [{ wan: "wan1", valores: wan1 }, { wan: "wan2", valores: wan2 }] } })).slice(0, 8),
        ["ok", "aviso", "critico", "ok", "ok", "nodato", "ok", "aviso"], "con un solo dato del día, decide esa WAN");
    // Servicios: el peor host del día
    const midgard = [1, 1, 0.9702, ...Array(28).fill(1)], nidavellir = [0.9993, 0.9972, 1, ...Array(28).fill(0.9993)];
    assert.deepEqual(tablero.tiraServicios(historia30d({ servicios_host_ok: { series: [{ host: "midgard", valores: midgard },
        { host: "nidavellir", valores: nidavellir }] } })).slice(0, 4), ["ok", "aviso", "aviso", "ok"]);
    // Un bloque caído (null) o una historia sin el nivel: todo hueco
    for (const h of [historia30d({ hogar_up: null }), { niveles: {} }, null, undefined]) {
        assert.deepEqual(tablero.tiraInternet(h), Array(31).fill("nodato"));
    }
});

test("tablero: protección de datos; la cifra es lo que está bajo política en FAFNIR y la tira suma los respaldos (HIG-238)", () => {
    const sinRespaldos = { ...resumenKpi, host: { respaldos: [{ nombre: "yggdrasil", hace_h: 5 }] } };
    const fafnir = (bajo, riesgo = 0) => historia30d({
        fafnir_bajo_politica_bytes: { series: [{ coleccion: "personal", valores: dias([30, 201087685650], [1, bajo]) },
            { coleccion: "series", valores: dias([31, 0]) }] },
        fafnir_en_riesgo_bytes: { series: [{ coleccion: "personal", valores: dias([30, 0], [1, riesgo]) }] },
    });
    const kpi = (r, h) => tablero.vistaKpis(r, h)[2];
    // La maqueta: 201,1 GB con menos copias de las que pide «personal»
    let k = kpi(sinRespaldos, fafnir(201087685650));
    assert.equal(k.nivel, "aviso");
    assert.match(k.html, /valor">201,1 GB<\/span><span class="sub">Redundancia insuficiente</);
    assert.deepEqual(segs(k.html), Array(31).fill("aviso"), "un mes entero bajo política: ámbar todo el mes");
    // Lo que solo está en discos que fallan va antes
    k = kpi(sinRespaldos, fafnir(201087685650, 15e9));
    assert.match(k.html, /valor">201,1 GB<\/span><span class="sub">15,0 GB en discos que fallan</);
    // Corregido hoy: la cifra es la de hoy, no el máximo del mes
    k = kpi(sinRespaldos, fafnir(0));
    assert.equal(k.nivel, "ok");
    assert.match(k.html, /valor">0,0 GB<\/span><span class="sub">Redundancia completa</);
    assert.equal(segs(k.html)[30], "ok");
    // Un respaldo atrasado manda sobre el texto y sube el nivel con el de su antigüedad
    k = kpi(resumenKpi, fafnir(0));
    assert.equal(k.nivel, "aviso");
    assert.match(k.html, /sub">1 respaldo atrasado</);
    // Sin FAFNIR en la historia, con respaldos al día: no se inventa una cifra, y gris, nunca verde (HIG-252)
    k = kpi(sinRespaldos, null);
    assert.equal(k.nivel, "nodato");
    assert.equal(k.vacio, false, "no es un esqueleto: no se atenúa y su texto cumple AA (HIG-246)");
    assert.match(k.html, /valor">—<\/span><span class="sub">Sin datos de FAFNIR</);
    // Con la historia parcial (FAFNIR de 30 d en null), igual
    k = kpi(sinRespaldos, historia30d({ fafnir_bajo_politica_bytes: null, fafnir_en_riesgo_bytes: null }));
    assert.equal(k.nivel, "nodato");
    // Un respaldo atrasado sigue mandando sobre el gris
    assert.equal(kpi(resumenKpi, null).nivel, "aviso");
    assert.equal(tablero.fafnirHoy(fafnir(5), "fafnir_bajo_politica_bytes"), 5, "último punto de cada colección: 5 + 0");
    assert.equal(tablero.fafnirHoy(historia30d({ fafnir_bajo_politica_bytes: { series: [{ coleccion: "x", valores: dias([29, 7], [2, null]) }] } }),
        "fafnir_bajo_politica_bytes"), 7, "si hoy aún no hay punto, el último que haya");

    // La tira: ámbar con bytes bajo política, rojo el día que falló un respaldo, y un día sin nada es hueco
    const h = historia30d({
        fafnir_bajo_politica_bytes: { series: [{ coleccion: "personal", valores: [null, null, 0, 0, 5, 0, ...Array(25).fill(0)] }] },
        fafnir_en_riesgo_bytes: { series: [{ coleccion: "personal", valores: [null, null, 0, 3, 0, 0, ...Array(25).fill(0)] }] },
        respaldo_resultado: { series: [{ host: "midgard", respaldo: "yggdrasil", valores: [null, 1, 1, 1, 1, 0, ...Array(25).fill(1)] },
            { host: "nidavellir", respaldo: "bifrost", valores: [null, null, null, null, 0, null, ...Array(25).fill(null)] }] },
    });
    assert.deepEqual(tablero.tiraProteccion(h).slice(0, 6), ["nodato", "ok", "ok", "aviso", "critico", "critico"]);
});

test("tablero: cada tarjeta de KPI en todos sus estados; las tiras tienen los cuatro (HIG-238)", () => {
    const r = resumenKpi, nivel = (resumen, i, h = null) => tablero.vistaKpis(resumen, h)[i].nivel;
    const sinMimir = { ...r, fuentes: { mimir: false, gjallarhorn: true } };
    const sanas = [{ wan: "wan1", up: 1, en_ruta: 1, perdida_pct: 0, latencia_p95_ms: 20 }, { wan: "wan2", up: 1, en_ruta: 1, perdida_pct: 0, latencia_p95_ms: 30 }];
    const fafnir = (bajo) => historia30d({ fafnir_bajo_politica_bytes: { series: [{ coleccion: "personal", valores: Array(31).fill(bajo) }] } });
    const alDia = { ...r, host: { respaldos: [{ nombre: "yggdrasil", hace_h: 5 }] } };
    const estados = {
        // Internet no tiene ámbar: la maqueta pinta 99,88 % en verde; lo que falla está en su tira
        internet: [nivel(r, 0), nivel({ ...r, hogar: { up: 0, disponibilidad_30d: 0.99 } }, 0), nivel(sinMimir, 0)],
        conectividad: [nivel({ ...r, wan: sanas }, 1), nivel(r, 1), nivel({ ...r, wan: [{ wan: "wan1", up: 0 }, sanas[1]] }, 1), nivel(sinMimir, 1)],
        // Protección no tiene rojo: los avisos de FAFNIR y de los respaldos son warning; el rojo está en su tira
        proteccion: [nivel(alDia, 2, fafnir(0)), nivel(alDia, 2, fafnir(201087685650)), nivel(sinMimir, 2)],
        // Servicios no tiene ámbar: uno caído es rojo
        servicios: [nivel({ ...r, hosts: [] }, 3), nivel(r, 3), nivel(sinMimir, 3)],
    };
    assert.deepEqual(estados, {
        internet: ["ok", "critico", "nodato"], conectividad: ["ok", "aviso", "critico", "nodato"],
        proteccion: ["ok", "aviso", "nodato"], servicios: ["ok", "critico", "nodato"],
    });
    const malDia = historia30d({ servicios_host_ok: { series: [{ host: "midgard", valores: [1, 0.99, 0.5, null, ...Array(27).fill(1)] }] } });
    assert.deepEqual(tablero.tiraServicios(malDia).slice(0, 4), ["ok", "aviso", "critico", "nodato"]);
});

test("tablero: con la historia de la maqueta, las cuatro tiras de la fila de KPI", () => {
    const h = fixtureHistoria("maqueta");
    const kpis = tablero.vistaKpis(resumenKpi, h);
    for (const k of kpis) assert.equal(segs(k.html).length, 31);
    assert.deepEqual(segs(kpis[0].html).slice(0, 2), ["nodato", "ok"], "el primer día de la ventana de la maqueta no tiene dato");
    assert.equal(segs(kpis[0].html)[17], "aviso", "el día con el hogar al 97,2 %");
    assert.equal(segs(kpis[1].html)[17], "aviso", "wan1 al 62 % con wan2 al 99,6 %: se perdió la redundancia");
    assert.match(kpis[2].html, /valor">417,0 GB</, "fotos (201,1 GB) y medios (215,9 GB) hoy");
    assert.match(kpis[2].html, /sub">1 respaldo atrasado</);
});

// Tarjetas de host (HIG-241): un disco o un volumen de la historia de 24 h de la maqueta
const H24 = fixtureHistoria("maqueta");
const serie24 = (bloque, host, clave, valor) => H24.niveles["24h"].bloques[bloque].series
    .find((x) => x.host === host && (!clave || x[clave] === valor)).valores;
const verde = (html) => /class="[^"]*\bok\b/.test(html);
// Las medidas de los gráficos las decide el tablero (HIG-288): aquí se buscan por lo que dibujan. `linea` devuelve la
// sparkline de `valores` tal como está en el html, con sus medidas, o null si no está.
const graficos = (html, clase) => [...html.matchAll(new RegExp(`<svg class="${clase}[^"]*" width="([0-9.]+)" height="([0-9.]+)"`, "g"))]
    .map((m) => ({ ancho: Number(m[1]), alto: Number(m[2]) }));
const linea = (html, valores, opciones) => graficos(html, "spark").map((m) => tablero.sparkline(valores, { ...m, ...opciones }))
    .find((x) => /<polyline|<circle/.test(x) && html.includes(x)) || null;

test("tablero: sin datos, las tarjetas de host salen en esqueleto, con «—» y nunca en verde (HIG-241)", () => {
    const sinMimir = { ...base, fuentes: { mimir: false, gjallarhorn: true } };
    for (const v of [tablero.vistaMidgard(sinMimir, H24), tablero.vistaOtroHost(sinMimir, H24), tablero.vistaMidgard({ ...base, host: {} }, H24),
        tablero.vistaOtroHost({ ...base, hosts: [] }, H24)]) {
        assert.equal(v.nivel, "nodato");
        assert.ok(v.vacio);
        assert.match(v.cabecera, /estado nodato">● SIN DATOS</);
        const html = v.cuerpo(0);
        assert.ok(!verde(html), "nada en verde");
        assert.ok(!/<polyline/.test(html), "sin el dato actual, tampoco la historia");
        assert.match(html, /svg class="spark vacio"/);
        assert.ok(!/\d+ %|°C/.test(html), "ninguna cifra");
    }
    // El esqueleto enseña lo que se espera ver (inventario de Mimir del 2026-12-07)
    const m = tablero.vistaMidgard(sinMimir, H24);
    assert.match(m.cabecera, /<h3>MIDGARD<\/h3>/);
    const mh = m.cuerpo(0);
    assert.deepEqual([...mh.matchAll(/col disco nodato"><small>([^<]+)</g)].map((x) => x[1]), ["HDD sda", "SSD sdb"]);
    assert.deepEqual([...mh.matchAll(/vol nodato"><span>([^<]+)<\/span><svg class="uso nodato"[^]*?<b>—<\/b>/g)].map((x) => x[1]), ["Raíz", "NAS", "SSD"]);
    assert.equal((mh.match(/class="valor">—</g) || []).length, 2, "la temperatura de cada disco, «—»");
    const o = tablero.vistaOtroHost({ ...base, hosts: [] }, H24);
    assert.match(o.cabecera, /<h3>NIDAVELLIR<\/h3>/, "el hueco de nidavellir, aunque el resumen no lo traiga");
    const oh = o.cuerpo(0);
    assert.deepEqual([...oh.matchAll(/<small>([^<]+)<\/small><span class="valor">—</g)].map((x) => x[1]), ["Uptime", "CPU", "Servicios"]);
    assert.deepEqual([...oh.matchAll(/vol nodato"><span>([^<]+)</g)].map((x) => x[1]), ["Raíz", "Medios"]);
    assert.ok(!/pie-discos/.test(oh), "sin discos que nombrar");
});

test("tablero: MIDGARD, la temperatura de cada disco y el uso de cada volumen, con su historia de 24 h (HIG-241)", () => {
    const host = { thor_hace_s: 30,
        discos: [{ disco: "sda", lectura_ok: 1, salud: 1, rotacional: 1, pendientes: 16, incorregibles: 16, temperatura_c: 33.2 },
            { disco: "sdb", lectura_ok: 1, salud: 1, rotacional: 0, temperatura_c: 42 }],
        fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 84 }, { punto: "/mnt/nas", montado: 1, tamano_bytes: 100, libre_bytes: 2 },
            { punto: "/srv/ssd", montado: 0 }] };
    const v = tablero.vistaMidgard({ ...base, host }, H24);
    assert.equal(v.nivel, "critico");
    assert.equal(v.vacio, false);
    assert.match(v.cabecera, /<h3>MIDGARD<\/h3><span class="estado critico">● CRÍTICO</);
    const html = v.cuerpo(0);
    // Cada disco, su temperatura y su línea de 24 h, con 10 °C de eje mínimo
    const tSda = linea(html, serie24("disco_temperatura_c", "midgard", "disco", "sda"), { rango: 10, nivel: "aviso" });
    assert.ok(tSda, "la línea de 24 h de sda");
    assert.ok(html.includes(`<div class="col disco aviso"><small>HDD sda</small><div class="lectura"><span class="valor">33 °C</span>${tSda}</div></div>`));
    assert.match(html, /<div class="col disco ok"><small>SSD sdb<\/small><div class="lectura"><span class="valor">42 °C<\/span><svg class="spark ok"/);
    assert.match(html, /<p class="smart-discos"><span class="aviso">HDD sda: 16 pendientes · 16 incorregibles<\/span><\/p>/, "SMART, en su línea");
    // Cada volumen: su barra, «% usado» y su línea de 24 h con 10 puntos de eje mínimo
    const uRaiz = linea(html, serie24("fs_uso", "midgard", "punto", "/"), { rango: 0.1, nivel: "ok" });
    assert.ok(uRaiz, "la línea de 24 h de la raíz");
    const [barra, ...otras] = graficos(html, "uso");
    assert.ok(otras.length === 2 && otras.every((x) => x.ancho === barra.ancho), "las tres barras, del mismo ancho");
    assert.ok(html.includes(`<div class="vol ok"><span>Raíz</span>${tablero.barraUso(0.16, "ok", { ancho: barra.ancho })}<b>16 %<small> usado</small></b>${uRaiz}</div>`));
    assert.ok(html.includes(`<div class="vol critico"><span>NAS</span>${tablero.barraUso(0.98, "critico", { ancho: barra.ancho })}<b>98 %<small> usado</small></b><svg class="spark critico"`));
    assert.match(html, /<div class="vol critico"><span>SSD<\/span><svg class="uso nodato"[^]*?<b>—<\/b><span class="nm">no montado<\/span><\/div>/);
    assert.ok(!/libre/.test(html), "el uso es «% usado», como la barra");

    // Sin historia: las mismas cifras, y las líneas de «sin historia»
    const sinH = tablero.vistaMidgard({ ...base, host }, null).cuerpo(0);
    assert.match(sinH, /valor">33 °C</);
    assert.ok(!/<polyline/.test(sinH));
    // Un disco que la historia no trae, sin línea; los demás, con la suya
    const otro = tablero.vistaMidgard({ ...base, host: { ...host, discos: [{ ...host.discos[1], disco: "sdz" }] } }, H24).cuerpo(0);
    assert.match(otro, /SSD sdz<\/small><div class="lectura"><span class="valor">42 °C<\/span><svg class="spark vacio"/);
    // Un disco sin lectura de Thor (sin `lectura_ok`): «—» y en gris
    assert.match(tablero.vistaMidgard({ ...base, host: { ...host, discos: [{ disco: "sda", rotacional: 1 }] } }, H24).cuerpo(0),
        /col disco nodato"><small>HDD sda<\/small><div class="lectura"><span class="valor">—</);
});

test("tablero: el SSD con errores del enlace se ve en su color y en la línea de SMART; los respaldos no son de MIDGARD", () => {
    const html = tablero.vistaMidgard({ ...base, host: {
        thor_hace_s: 30,
        discos: [{ disco: "sda", lectura_ok: 1, salud: 1, rotacional: 1 }, { disco: "sdb", lectura_ok: 1, salud: 1, rotacional: 0, errores_kernel: 5 }],
        fs: [{ punto: "/srv/rapido", montado: 0 }],
    } }, null).cuerpo(0);
    assert.match(html, /col disco ok"><small>HDD sda</);
    assert.match(html, /col disco critico"><small>SSD sdb</);
    assert.match(html, /<p class="smart-discos"><span class="critico">SSD sdb: 5 errores del enlace<\/span><\/p>/, "solo el disco que no está sano");
    assert.match(html, /vol critico"><span>SSD<\/span>[^]*no montado/);
    assert.ok(!/Respaldo/.test(html), "los respaldos están en PROTECCIÓN DE DATOS");
});

test("tablero: lo que dice SMART de un disco solo nombra los contadores que no están a cero", () => {
    assert.equal(tablero.estadoSmart({ lectura_ok: 1, salud: 1, pendientes: null, incorregibles: 0, reasignados: 0, temperatura_c: 43 }), "", "sano: nada");
    assert.equal(tablero.estadoSmart({ lectura_ok: 1, salud: 1, pendientes: 16, incorregibles: 16, reasignados: 0, temperatura_c: 35 }),
        "16 pendientes · 16 incorregibles");
    assert.equal(tablero.estadoSmart({ lectura_ok: 1, salud: 0, errores_kernel: 42, reasignados: 3 }), "42 errores del enlace · SMART FALLA · 3 reasignados");
    assert.equal(tablero.estadoSmart({ lectura_ok: 1, salud: 1, errores_kernel: 1, pendientes: 1 }), "1 error del enlace · 1 pendiente");
    assert.equal(tablero.estadoSmart({ lectura_ok: 0, salud: 0 }), "sin lectura SMART");
});

test("tablero: PROTECCIÓN DE DATOS, FAFNIR con su línea de 30 d y el respaldo de Yggdrasil con su historial (HIG-242)", () => {
    const h = fixtureHistoria("maqueta");
    const r = { ...base, host: { respaldos: [{ nombre: "yggdrasil", hace_h: 5 }, { nombre: "bifrost", hace_h: 30 }, { nombre: "<x>", hace_h: null },
        { nombre: "morocota", hace_h: 12 }] } };
    const v = tablero.vistaProteccion(r, h);
    assert.equal(v.nivel, "aviso");
    assert.equal(v.vacio, false);
    assert.match(v.cabecera, /<h3>PROTECCIÓN DE DATOS<\/h3><span class="estado aviso">● ATENCIÓN</);
    const html = v.cuerpo(0);
    // FAFNIR: hoy, fotos (201,1 GB) y medios (215,9 GB) bajo política; medios, además, solo en discos que fallan
    const porDia = h.niveles["30d"].bloques.fafnir_bajo_politica_bytes.series.map((s) => s.valores)
        .reduce((suma, v) => suma.map((x, i) => (v[i] === null ? x : (x ?? 0) + v[i])), Array(31).fill(null));
    const deFafnir = linea(html, porDia, { cero: true, nivel: "aviso" });
    assert.ok(deFafnir, "la línea de 30 d de FAFNIR");
    assert.ok(html.startsWith(`<div class="fafnir aviso"><small>FAFNIR · 215,9 GB en discos que fallan</small><div class="lectura">` +
        `<span class="valor">417,0 GB</span><div class="grafico"><div class="hist">${deFafnir}</div><div class="eje"><span>30 días</span><span>Hoy</span></div>`));
    // Yggdrasil: su antigüedad y el resultado del último intento de cada día
    assert.deepEqual(tablero.tiraRespaldo(h, "yggdrasil"), [...Array(24).fill("nodato"), "ok", "critico", "ok", "ok", "ok", "ok", "nodato"]);
    const tira = tablero.tira(tablero.tiraRespaldo(h, "yggdrasil"), graficos(html, "tira")[0]);
    assert.ok(html.includes(`<div class="respaldo ok"><small>Último respaldo · Yggdrasil</small><div class="lectura"><span class="valor">5 h</span>` +
        `<div class="grafico"><div class="hist">${tira}</div><div class="eje"><span>Historial de ejecuciones · 30 días</span><span>Hoy</span></div>`));
    // Los demás, en una línea con su antigüedad y su color; el nombre se escapa
    assert.ok(html.endsWith("<p class=\"otros-respaldos\"><span class=\"aviso\">Bifröst <b>30 h</b></span><span class=\"aviso\">&lt;x&gt; <b>—</b></span>" +
        "<span class=\"ok\">Morocota <b>12 h</b></span></p>"));
    assert.ok(!/fila|Historial de ejecuciones<\/span><span>30 días/.test(html), "ni filas ni el hueco de antes");

    // Un resumen anterior, solo con `respaldo`: el de Yggdrasil, sin línea de otros
    const viejo = tablero.vistaProteccion({ ...base, host: { respaldo: { hace_h: 5 } } }, h).cuerpo(0);
    assert.match(viejo, /respaldo ok"><small>Último respaldo · Yggdrasil<\/small><div class="lectura"><span class="valor">5 h</);
    assert.ok(!/otros-respaldos/.test(viejo));
    // Sin el de Yggdrasil en el resumen: «—» en ámbar, como «sin constancia» en la V1
    for (const respaldos of [[{ nombre: "bifrost", hace_h: 3 }], [{ nombre: "yggdrasil", hace_h: null }]]) {
        assert.match(tablero.vistaProteccion({ ...base, host: { respaldos } }, h).cuerpo(0),
            /respaldo aviso"><small>Último respaldo · Yggdrasil<\/small><div class="lectura"><span class="valor">—</, "y nunca «0 s»");
    }
});

test("tablero: PROTECCIÓN DE DATOS en todos sus estados, y sin datos en esqueleto y nunca en verde (HIG-242)", () => {
    const bloques = (bajo, riesgo, resultado) => historia30d({
        fafnir_bajo_politica_bytes: { series: [{ coleccion: "personal", valores: Array(31).fill(bajo) }, { coleccion: "series", valores: Array(31).fill(0) }] },
        fafnir_en_riesgo_bytes: { series: [{ coleccion: "personal", valores: Array(31).fill(riesgo) }] },
        respaldo_resultado: { series: [{ host: "midgard", respaldo: "yggdrasil", valores: resultado }] },
    });
    const alDia = { ...base, host: { respaldos: [{ nombre: "yggdrasil", hace_h: 11 }, { nombre: "bifrost", hace_h: 12 }] } };
    const sana = tablero.vistaProteccion(alDia, bloques(0, 0, Array(31).fill(1)));
    assert.equal(sana.nivel, "ok");
    assert.match(sana.cuerpo(0), /^<div class="fafnir ok"><small>FAFNIR · Redundancia completa<\/small><div class="lectura"><span class="valor">0,0 GB</);
    assert.match(sana.cuerpo(0), /<svg class="spark ok"/);
    const insuficiente = tablero.vistaProteccion(alDia, bloques(201087685650, 0, Array(31).fill(1)));
    assert.equal(insuficiente.nivel, "aviso", "como sus alertas, que son warning; nunca rojo");
    assert.match(insuficiente.cuerpo(0), /^<div class="fafnir aviso"><small>FAFNIR · Redundancia insuficiente<\/small><div class="lectura"><span class="valor">201,1 GB</);
    const viejo = tablero.vistaProteccion({ ...alDia, host: { respaldos: [{ nombre: "yggdrasil", hace_h: 26 }] } }, bloques(0, 0, [...Array(29).fill(1), null, null]));
    assert.equal(viejo.nivel, "aviso", "26 h: el umbral de la V1");
    assert.match(viejo.cuerpo(0), /respaldo aviso"><small>Último respaldo · Yggdrasil<\/small><div class="lectura"><span class="valor">26 h</);
    assert.deepEqual(segs(viejo.cuerpo(0)).slice(29), ["nodato", "nodato"], "las noches sin intento, en gris");
    const fallido = tablero.vistaProteccion(alDia, bloques(0, 0, [...Array(30).fill(1), 0]));
    assert.deepEqual(segs(fallido.cuerpo(0)).slice(29), ["ok", "critico"], "el intento de hoy falló");
    // El historial es solo el de Yggdrasil: un fallo de otro respaldo no lo pinta
    const otro = historia30d({ respaldo_resultado: { series: [{ host: "nidavellir", respaldo: "bifrost", valores: Array(31).fill(0) }] } });
    assert.deepEqual(tablero.tiraRespaldo(otro, "yggdrasil"), Array(31).fill("nodato"));
    for (const h of [null, undefined, { niveles: {} }, historia30d({ respaldo_resultado: null })]) {
        assert.deepEqual(tablero.tiraRespaldo(h, "yggdrasil"), Array(31).fill("nodato"));
    }
    // Sin FAFNIR en la historia: «—», la línea de «sin historia», y gris aunque los respaldos estén al día (HIG-252)
    const sinFafnir = tablero.vistaProteccion(alDia, null);
    assert.equal(sinFafnir.nivel, "nodato");
    assert.equal(sinFafnir.vacio, false, "los respaldos sí tienen datos");
    assert.match(sinFafnir.cabecera, /estado nodato">● SIN DATOS</);
    assert.doesNotMatch(sinFafnir.cabecera, /SALUDABLE/);
    const parcial = tablero.vistaProteccion(alDia, historia30d({ fafnir_bajo_politica_bytes: null, fafnir_en_riesgo_bytes: null,
        respaldo_resultado: { series: [{ host: "midgard", respaldo: "yggdrasil", valores: Array(31).fill(1) }] } }));
    assert.equal(parcial.nivel, "nodato", "historia parcial: FAFNIR en null");
    // Si los respaldos piden ámbar o rojo, manda lo peor
    assert.equal(tablero.vistaProteccion({ ...alDia, host: { respaldos: [{ nombre: "yggdrasil", hace_h: 26 }] } }, null).nivel, "aviso");
    assert.match(sinFafnir.cuerpo(0), /^<div class="fafnir nodato"><small>FAFNIR<\/small><div class="lectura"><span class="valor">—<\/span><div class="grafico"><div class="hist"><svg class="spark vacio"/);

    // Sin Mimir ni historia: esqueleto con los respaldos que se esperan (inventario del 2026-12-07)
    const sinMimir = { ...alDia, fuentes: { mimir: false, gjallarhorn: true } };
    const esq = tablero.vistaProteccion(sinMimir, null);
    assert.equal(esq.nivel, "nodato");
    assert.ok(esq.vacio);
    assert.match(esq.cabecera, /estado nodato">● SIN DATOS</);
    const eh = esq.cuerpo(0);
    assert.ok(!verde(eh), "nada en verde");
    assert.ok(!/\d+ h|GB/.test(eh), "ninguna cifra");
    assert.deepEqual(segs(eh), Array(31).fill("nodato"));
    assert.deepEqual([...eh.matchAll(/<span class="nodato">([^<]+) <b>—<\/b>/g)].map((x) => x[1]), ["Bifröst", "Hermod", "Andvari", "Morocota"]);
    // Sin Mimir pero con historia: FAFNIR se ve; los respaldos, en esqueleto, sin su historial
    const media = tablero.vistaProteccion(sinMimir, bloques(201087685650, 0, Array(31).fill(1)));
    assert.equal(media.nivel, "aviso");
    assert.equal(media.vacio, false);
    assert.match(media.cuerpo(0), /valor">201,1 GB</);
    assert.match(media.cuerpo(0), /respaldo nodato"><small>Último respaldo · Yggdrasil<\/small><div class="lectura"><span class="valor">—</);
    assert.deepEqual(segs(media.cuerpo(0)), Array(31).fill("nodato"), "sin el dato actual, tampoco el historial");
});

test("tablero: otro host, del que no responde al que está bien", () => {
    const bien = { nombre: "nidavellir", up: 1, thor_hace_s: 20, arranque_hace_s: 7 * 3600 };
    assert.deepEqual(tablero.estadoHost(bien), { nivel: "ok", texto: "encendido 7 h" });
    assert.deepEqual(tablero.estadoHost({ ...bien, arranque_hace_s: 240 }), { nivel: "aviso", texto: "arrancó hace 4 min" });
    assert.deepEqual(tablero.estadoHost({ ...bien, thor_hace_s: 720 }), { nivel: "aviso", texto: "datos de hace 12 min" });
    assert.deepEqual(tablero.estadoHost({ ...bien, thor_hace_s: null }), { nivel: "critico", texto: "SIN DATOS" });
    assert.deepEqual(tablero.estadoHost({ ...bien, up: 0 }), { nivel: "critico", texto: "NO RESPONDE" });
    assert.deepEqual(tablero.estadoHost({ ...bien, arranque_hace_s: null }), { nivel: "ok", texto: "en línea" });

    const e = (hosts) => tablero.estadoGeneral({ ...base, hosts });
    assert.deepEqual(e([bien]), { nivel: "ok", texto: "Todo en orden" });
    assert.deepEqual(e([{ ...bien, up: 0 }]), { nivel: "critico", texto: "Nidavellir no responde" });
    assert.deepEqual(e([{ ...bien, servicios: [{ tipo: "unidad", nombre: "docker.service", ok: 0 }] }]),
        { nivel: "critico", texto: "1 servicio caído" }, "sus servicios cuentan como los de midgard");
});

test("tablero: NIDAVELLIR, encendido, CPU y servicios, la CPU de 24 h, sus volúmenes y sus discos (HIG-241)", () => {
    const h = {
        nombre: "nidavellir", up: 1, thor_hace_s: 20, arranque_hace_s: 7 * 3600, cpu_temperatura_c: 41,
        discos: [{ disco: "sdb", lectura_ok: 1, salud: 1, rotacional: 0, temperatura_c: 46 },
            { disco: "sdc", lectura_ok: 1, salud: 1, rotacional: 1, pendientes: 1, temperatura_c: 41 }],
        fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 62 }, { punto: "/srv/medios/nvme", montado: 1, tamano_bytes: 1e12, libre_bytes: 2.5e11 },
            { punto: "/mnt/nas/media", montado: 0 }],
        servicios: [{ tipo: "unidad", nombre: "docker.service", ok: 1 }, { tipo: "unidad", nombre: "cd-receiver.service", ok: 0 }],
    };
    const v = tablero.vistaOtroHost({ ...base, hosts: [{ nombre: "zeta", up: 0 }, h] }, H24);
    assert.match(v.cabecera, /<h3>NIDAVELLIR<\/h3><span class="estado critico">● CRÍTICO</, "nidavellir es el titular aunque no venga primero");
    assert.equal(v.nivel, "critico");
    const html = v.cuerpo(0);
    assert.match(html, /^<div class="cifras"><div class="col c1 "><small>Uptime<\/small><span class="valor">7 h<\/span><\/div>/);
    assert.match(html, /<div class="col c2 "><small>CPU<\/small><span class="valor">41 °C<\/span><\/div>/);
    assert.match(html, /<div class="col c3 critico"><small>Servicios<\/small><span class="valor">1 \/ 2<\/span><\/div><\/div>/);
    const cpu = linea(html, serie24("cpu_temperatura_c", "nidavellir"), { rango: 10, nivel: "ok" });
    assert.ok(cpu, "la CPU de 24 h de nidavellir");
    assert.ok(html.includes(`<div class="cpu-24h"><div class="hist">${cpu}</div>`), "la CPU de nidavellir, no la de midgard");
    assert.match(html, /<span>Temperatura CPU · 24 h<\/span><span>Ahora<\/span>/);
    assert.match(html, /<div class="vol ok"><span>Raíz<\/span>[^]*?<b>38 %<small> usado<\/small><\/b><svg class="spark ok"[^>]*><polyline/);
    assert.match(html, /<div class="vol ok"><span>Medios<\/span>[^]*?<b>75 %<small> usado<\/small><\/b><svg class="spark vacio"/, "la maqueta no trae /srv/medios/nvme");
    assert.match(html, /<div class="vol critico"><span>NAS<\/span>[^]*?no montado/);
    assert.ok(html.endsWith("<p class=\"pie-discos\"><span class=\"ok\">SSD sdb 46 °C</span><span class=\"aviso\">HDD sdc 41 °C · 1 pendiente</span>" +
        "<span class=\"critico\">Zeta: NO RESPONDE</span></p>"), "los discos y, si hay más hosts, su estado");

    // Recién arrancado, en ámbar; con la CPU caliente, la cifra y su línea en ámbar
    const sano = { ...h, discos: [h.discos[0]], fs: [h.fs[0]], servicios: [h.servicios[0]] };
    assert.equal(tablero.vistaOtroHost({ ...base, hosts: [sano] }, H24).nivel, "ok");
    assert.match(tablero.vistaOtroHost({ ...base, hosts: [sano] }, H24).cabecera, /estado ok">● SALUDABLE</);
    assert.match(tablero.vistaOtroHost({ ...base, hosts: [{ ...sano, arranque_hace_s: 240 }] }, H24).cuerpo(0), /col c1 aviso"><small>Uptime<\/small><span class="valor">4 min</);
    const calor = tablero.vistaOtroHost({ ...base, hosts: [{ ...sano, cpu_temperatura_c: 85 }] }, H24);
    assert.equal(calor.nivel, "aviso");
    assert.match(calor.cuerpo(0), /col c2 aviso"><small>CPU<\/small><span class="valor">85 °C</);
    assert.match(calor.cuerpo(0), /cpu-24h"><div class="hist"><svg class="spark aviso"/);
    assert.match(tablero.vistaOtroHost({ ...base, hosts: [{ ...sano, nombre: "<b>x" }] }, H24).cabecera, /<h3>&lt;B&gt;X<\/h3>/, "el nombre se escapa");
});

test("tablero: un host que no responde enseña la forma de su tarjeta, sin datos viejos (HIG-241)", () => {
    const h = { nombre: "nidavellir", up: 1, thor_hace_s: 20, arranque_hace_s: 7 * 3600, cpu_temperatura_c: 41,
        discos: [{ disco: "sdb", lectura_ok: 1, salud: 1, rotacional: 0, temperatura_c: 46 }],
        fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 62 }], servicios: [{ tipo: "unidad", nombre: "docker.service", ok: 1 }] };
    for (const [mudo, etiqueta] of [[{ ...h, up: 0 }, "NO RESPONDE"], [{ ...h, thor_hace_s: null }, "SIN DATOS"]]) {
        const v = tablero.vistaOtroHost({ ...base, hosts: [mudo] }, H24);
        assert.equal(v.nivel, "critico");
        assert.match(v.cabecera, new RegExp(`<h3>NIDAVELLIR</h3><span class="estado critico">● ${etiqueta}<`));
        const html = v.cuerpo(0);
        assert.ok(!/41|7 h|46|38 %|sdb/.test(texto(html)) && !/<polyline/.test(html), `${etiqueta}: ni cifras ni historia viejas`);
        assert.ok(!verde(html));
        assert.match(html, /vol nodato"><span>Raíz<\/span>/, "sus volúmenes, con «—»");
    }
    // Sin sus volúmenes en el resumen, los que se esperan
    assert.deepEqual([...tablero.vistaOtroHost({ ...base, hosts: [{ nombre: "nidavellir", up: 0 }] }, H24).cuerpo(0)
        .matchAll(/vol nodato"><span>([^<]+)</g)].map((x) => x[1]), ["Raíz", "Medios"]);
});

test("tablero: las cuatro tarjetas de 03 tienen un sitio fijo para cada cosa, y el CSS mide lo que dibuja el tablero", () => {
    const r = { ...base, host: { thor_hace_s: 30, discos: [{ disco: "sda", lectura_ok: 1, salud: 1, rotacional: 1, temperatura_c: 33 }],
        fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 84 }], respaldos: [{ nombre: "yggdrasil", hace_h: 5 }] },
    hosts: [{ nombre: "nidavellir", up: 1, thor_hace_s: 20, cpu_temperatura_c: 41, fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 62 }] }, PI] };
    const las4 = [tablero.vistaMidgard(r, H24), tablero.vistaOtroHost(r, H24), tablero.vistaOtroHost(r, H24, "vanaheim"), tablero.vistaProteccion(r, H24)];
    for (const v of las4) {
        for (const d of [1, 2]) assert.equal(v.cuerpo(d), v.cuerpo(0), "sin escalera de densidades");
    }
    assert.equal(tablero.DENSIDADES, undefined, "la escalera de filas ya no existe");
    const css = leer("../hlidskjalf/tablero.css");
    assert.ok(!/^\.fila\b/m.test(css), "sin las reglas de las filas");
    // La fila de un volumen: cuatro columnas que caben en el cuerpo, con la barra y la línea de su ancho exacto
    const cols = /\.vol \{ display: grid; grid-template-columns: (\d+)px (\d+)px (\d+)px (\d+)px; column-gap: (\d+)px;/.exec(css);
    assert.ok(cols, "las columnas de un volumen son fijas");
    const [c1, c2, c3, c4, hueco] = cols.slice(1).map(Number);
    assert.ok(c1 + c2 + c3 + c4 + 3 * hueco <= CUERPO_03, `un volumen mide ${c1 + c2 + c3 + c4 + 3 * hueco} de ${CUERPO_03}`);
    for (const v of las4.slice(0, 3)) {
        const vol = [...v.cuerpo(0).matchAll(/<div class="vol [^]*?<\/div>/g)].map((m) => m[0]).filter((x) => x.includes("Raíz"));
        assert.equal(vol.length, 1);
        assert.deepEqual([graficos(vol[0], "uso")[0].ancho, graficos(vol[0], "spark")[0].ancho], [c2, c4], "el CSS mide lo que dibuja el tablero");
    }
    const p = tablero.vistaProteccion(r, H24).cuerpo(0);
    for (const [bloque, clase] of [["fafnir", "spark aviso"], ["respaldo", "tira"]]) {
        const ancho = new RegExp(`\\.${bloque} \\.grafico \\{ width: (\\d+)px; \\}`).exec(css);
        assert.ok(ancho, `${bloque}: el ancho de su gráfico es fijo`);
        assert.equal(graficos(p, clase)[0].ancho, Number(ancho[1]), bloque);
        assert.ok(Number(ancho[1]) < CUERPO_03, `${bloque}: deja sitio a su cifra`);
    }
    assert.match(leer("../hlidskjalf/tablero.js"), /return \[el, b\.cuerpo\(0\)\];/, "las cuatro se pintan sin subir de densidad");
    assert.deepEqual(tablero.vistaTodo(r, H24).hosts.map((v) => v.cuerpo(0)), las4.map((v) => v.cuerpo(0)), "con la historia");
});

test("tablero: la frescura de Thor va en la etiqueta de MIDGARD, no en una fila", () => {
    assert.equal(tablero.frescuraHost({ thor_hace_s: 30 }), null);
    assert.deepEqual(tablero.frescuraHost({ thor_hace_s: 720 }), { nivel: "aviso", texto: "datos de hace 12 min" });
    assert.deepEqual(tablero.frescuraHost({}), { nivel: "nodato", texto: "sin datos de Thor" });
    const v = tablero.vistaMidgard({ ...base, host: { thor_hace_s: 720, discos: [{ disco: "sda", lectura_ok: 1, salud: 1, rotacional: 1, temperatura_c: 33 }],
        fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 84 }] } }, null);
    assert.equal(v.nivel, "aviso");
    assert.match(v.cabecera, /<h3>MIDGARD<\/h3><span class="estado aviso">● DATOS DE HACE 12 MIN</);
    assert.ok(!/Thor|hace/.test(v.cuerpo(0)), "ya no es una fila");
    // Las tarjetas de host se repintan cuando llega la historia, no solo con el resumen
    assert.match(leer("../hlidskjalf/tablero.js"), /function pintarHistoria\(r, h\) \{[^}]*pintarHosts\(\[vistaMidgard\(r, h\), vistaOtroHost\(r, h(, [^()]+)?\), vistaOtroHost\(r, h, [^()]+\), vistaProteccion\(r, h\)\]/);
});

test("tablero: niveles de WAN, NAS, disco y respaldo", () => {
    assert.equal(tablero.nivelWan({ up: 1, en_ruta: 1, perdida_pct: 0, latencia_p95_ms: 12 }), "ok");
    assert.equal(tablero.nivelWan({ up: 1, en_ruta: 0 }), "aviso");
    assert.equal(tablero.nivelWan({ up: 1, en_ruta: 1, latencia_p95_ms: 250 }), "aviso");
    assert.equal(tablero.nivelWan({ up: 0, en_ruta: 1 }), "critico");
    assert.equal(tablero.nivelWan({ up: null }), "nodato");
    assert.equal(tablero.nivelFs({ montado: 1, tamano_bytes: 100, libre_bytes: 4.7 }), "aviso");
    assert.equal(tablero.nivelFs({ montado: 1, tamano_bytes: 100, libre_bytes: 2 }), "critico");
    assert.equal(tablero.nivelFs({ montado: 1, tamano_bytes: 100, libre_bytes: 50 }), "ok");
    assert.equal(tablero.nivelFs({ montado: 0 }), "critico");
    assert.equal(tablero.nivelDisco({ lectura_ok: 1, salud: 1, pendientes: 16 }), "aviso");
    assert.equal(tablero.nivelDisco({ lectura_ok: 1, salud: 0 }), "critico");
    assert.equal(tablero.nivelDisco({ lectura_ok: 1, salud: 1, errores_kernel: 3 }), "critico", "errores del enlace con SMART limpio");
    assert.equal(tablero.nivelDisco({ lectura_ok: 1, salud: 1, errores_kernel: 0 }), "ok");
    assert.equal(tablero.nivelRespaldo({ hace_h: 30 }), "aviso");
    assert.equal(tablero.nivelRespaldo({ hace_h: 5 }), "ok");
});

test("tablero: el pie de un bloque nombra lo que no cabe, con el color del peor", () => {
    assert.equal(tablero.vistaOcultas([]), null);
    assert.deepEqual(tablero.vistaOcultas([{ nombre: "En orden", nivel: "ok" }]), { nivel: "ok", texto: "Sin sitio para 1 elemento: En orden" });
    assert.deepEqual(tablero.vistaOcultas([{ nombre: "NAS", nivel: "aviso" }, { nombre: "SSD sdb", nivel: "critico" }, { nombre: "En orden", nivel: "ok" }]),
        { nivel: "critico", texto: "Sin sitio para 3 elementos: NAS · SSD sdb · En orden" });
});

test("tablero: la batería de la tablet, también cuando dice que carga y no carga", () => {
    assert.equal(tablero.vistaBateria(0.8, true, false), null, "enchufada y cargando: nada que decir");
    assert.equal(tablero.vistaBateria(null, false, false), null, "sin API de batería: nada");
    assert.deepEqual(tablero.vistaBateria(0.62, false, false), { nivel: "aviso", texto: "Tablet sin cargar · 62 %" });
    assert.deepEqual(tablero.vistaBateria(0.1, false, false), { nivel: "critico", texto: "Tablet sin cargar · 10 %" });
    // 2026-10-19: con el USB del PC el WebView decía charging=true y la batería bajaba
    assert.deepEqual(tablero.vistaBateria(0.6, true, true), { nivel: "aviso", texto: "Tablet pierde carga enchufada · 60 %" });
    assert.deepEqual(tablero.vistaBateria(0.16, true, false), { nivel: "aviso", texto: "Tablet al 16 %" });
});

test("tablero: la batería que da la app cuando el WebView no tiene getBattery (http, Chrome 103+)", () => {
    assert.deepEqual(tablero.leerBateriaAndroid('{"nivel":0.46,"cargando":true,"enchufe":"ac"}'), { nivel: 0.46, cargando: true });
    assert.deepEqual(tablero.leerBateriaAndroid('{"nivel":0.15,"cargando":false,"enchufe":"no"}'), { nivel: 0.15, cargando: false });
    assert.deepEqual(tablero.leerBateriaAndroid('{"nivel":1,"cargando":true}'), { nivel: 1, cargando: true }, "sin enchufe: vale");
    assert.equal(tablero.leerBateriaAndroid(""), null, "sin dato (la app no pudo leer la batería)");
    assert.equal(tablero.leerBateriaAndroid("no es json"), null);
    assert.equal(tablero.leerBateriaAndroid("null"), null);
    assert.equal(tablero.leerBateriaAndroid('{"nivel":46,"cargando":true}'), null, "nivel en %, no en tanto por uno: no se pinta");
    assert.equal(tablero.leerBateriaAndroid('{"nivel":-0.1,"cargando":true}'), null);
    assert.equal(tablero.leerBateriaAndroid('{"nivel":"0.5","cargando":true}'), null, "nivel como texto: no");
    assert.equal(tablero.leerBateriaAndroid('{"nivel":0.5,"cargando":"true"}'), null, "cargando como texto: no");
    assert.equal(tablero.leerBateriaAndroid('{"nivel":0.5}'), null, "sin cargando: no");
});

test("tablero: el texto del servidor se escapa (una anotación no puede inyectar HTML)", () => {
    const v1 = { generado: AHORA, fuentes: { mimir: true, gjallarhorn: true },
        alertas: [{ nombre: "<img src=x onerror=alert(1)>", severidad: "warning", resumen: "NAS <b>lleno</b>", desde: "2026-10-16T10:00:00Z" }] };
    const html = tablero.vistaIncidentes(v1, null);
    assert.ok(!html.includes("<img"));
    assert.ok(html.includes("&lt;img src=x onerror=alert(1)&gt;"));
    assert.ok(html.includes("NAS &lt;b&gt;lleno&lt;/b&gt;"));
    // El comentario de un silencio es texto libre (RS02): el fixture lleva HTML a propósito
    const silencio = fixtureV2("critica-silencio-aviso").hallazgos[0];
    const conSilencio = tablero.vistaIncidentes({ ...fixtureV2("maqueta"), hallazgos: [silencio] }, null);
    assert.ok(conSilencio.includes("<span class=\"meta-inc\">Hallazgo · Aceptado hasta comprar disco &lt;b&gt;sin HTML&lt;/b&gt;</span>"));
    assert.ok(!conSilencio.includes("<b>sin HTML</b>"));
    assert.match(conSilencio, /<span class="detalle">Silenciada hasta el 26\/12<\/span>/);
    assert.match(tablero.vistaIncidentes({ ...v1, fuentes: { mimir: true, gjallarhorn: false } }, null), /nota nodato">Gjallarhorn no responde/, "sin Gjallarhorn, gris: no se sabe");
    assert.match(tablero.vistaIncidentes({ ...v1, alertas: [] }, null), /^<p class="nota ok">Sin incidentes activos<\/p>$/);
});

test("tablero: con un resumen v1, cada alerta es un incidente; con más de tres, dos líneas y el resto en una línea", () => {
    const alerta = (n) => ({ nombre: `A${n}`, severidad: "warning", resumen: `resumen ${n}`, desde: "2026-10-19T10:00:00Z" });
    const v1 = (alertas) => tablero.vistaIncidentes({ generado: AHORA, fuentes: { mimir: true, gjallarhorn: true }, alertas }, null);
    const tres = v1([1, 2, 3].map(alerta));
    assert.equal((tres.match(/<div class="incidente aviso">/g) || []).length, 3);
    assert.match(tres, /<b>resumen 1<\/b><span class="detalle">A1 · \d+ d<\/span><span class="meta-inc">Atención · desde las \d\d\/\d\d \d\d:\d\d<\/span>/);
    assert.ok(!/class="mas/.test(tres));
    const cinco = v1([1, 2, 3, 4, 5].map(alerta));
    assert.equal((cinco.match(/<div class="incidente aviso compacta">/g) || []).length, 3, "compactas: sin la tercera línea");
    assert.ok(!cinco.includes("meta-inc"));
    assert.ok(!cinco.includes("<b>resumen 4<"));
    assert.match(cinco, /<p class="mas aviso"><b>y 2 más:<\/b> <span class="aviso">A4<\/span> · <span class="aviso">A5<\/span><\/p>$/);
    const wan = v1([{ nombre: "WanCaida", wan: "wan2", severidad: "critical", resumen: "wan2 caída" }, { nombre: "Recordatorio", severidad: "info" }]);
    assert.match(wan, /incidente critico"><b>wan2 caída<\/b><span class="detalle">WanCaida · WAN 02<\/span><span class="meta-inc">Crítica<\/span>/, "sin «desde» no inventa la hora");
    assert.match(wan, /incidente info es-aviso"><b>Recordatorio<\/b>/, "una info es un aviso: azul, sin fondo, y sin resumen, el nombre");
    // Solo avisos: no hay incidentes, y la línea lo dice antes
    assert.match(v1([{ nombre: "Recordatorio", severidad: "info" }]), /^<p class="nota ok">Sin incidentes activos<\/p><div class="incidente info es-aviso">/);
});

const incidentesDe = (html) => [...html.matchAll(/<div class="incidente ([a-z -]+)"><b>([^<]*)<\/b><span class="detalle">([^<]*)<\/span>(?:<span class="meta-inc">([^<]*)<\/span>)?/g)]
    .map((m) => ({ clase: m[1], titulo: m[2], linea: m[3], contexto: m[4] }));
const tendencias = (html) => [...html.matchAll(/<div class="tendencia"><svg class="spark ([a-z]+)"/g)].map((m) => m[1]);

test("tablero: el Centro de incidentes de la maqueta; incidentes con métrica, impacto y tendencia, y el hallazgo de sda (HIG-240)", () => {
    const html = tablero.vistaIncidentes(fixtureV2("maqueta"), fixtureHistoria("maqueta"));
    assert.deepEqual(incidentesDe(html), [
        { clase: "aviso con-tendencia", titulo: "Redundancia insuficiente", linea: "FAFNIR · medios · 215,9 GB · 26 h",
            contexto: "La colección medios (201,1 GB) tiene menos de 2 copias sanas" },
        { clase: "aviso con-tendencia", titulo: "WAN 02 degradada", linea: "Packet loss 5,0 % · 9 min", contexto: "Impacto: no apta para llamadas" },
        { clase: "aviso hallazgo con-tendencia", titulo: "HDD sda requiere revisión", linea: "16 pendientes · 16 incorregibles",
            contexto: "MIDGARD · Hallazgo SMART: estable en 24 h" },
    ]);
    assert.deepEqual(tendencias(html), ["aviso", "aviso", "aviso"], "la tendencia con el color de su severidad");
    assert.equal((html.match(/<polyline /g) || []).length, 3, "las tres con historia: en riesgo de medios, pérdida de wan2 y contadores de sda");
    assert.ok(!html.includes("class=\"mas"), "tres caben: sin línea de resto");
    assert.ok(!html.includes("nota ok"), "hay incidentes: sin la línea de «Sin incidentes»");
    // Sin historia: las mismas tarjetas, la tendencia con la línea de «sin historia» y sin los bytes de FAFNIR
    const sinHistoria = tablero.vistaIncidentes(fixtureV2("maqueta"), null);
    assert.deepEqual(tendencias(sinHistoria), ["vacio", "vacio", "vacio"]);
    assert.equal(incidentesDe(sinHistoria)[0].linea, "FAFNIR · medios · 26 h");
});

test("tablero: incidentes de cada entidad; la WAN caída, el disco, el servicio, varias alertas y los avisos en azul (HIG-240)", () => {
    const r = fixtureV2("maqueta"), h = fixtureHistoria("maqueta");
    const inc = (entidad, alertas, extra = {}) => ({ id: `${entidad.tipo}:${entidad.host || ""}:${entidad.id}`, entidad, severidad: "critical",
        desde: new Date((r.generado - 7200) * 1000).toISOString(), titulo: alertas[0].titulo, alertas, impactos: [], ...extra });
    const al = (nombre, titulo, resumen = titulo) => ({ nombre, severidad: "critical", titulo, resumen, desde: "2026-12-06T19:00:00.000Z" });
    const v = (incidentes, extra = {}) => incidentesDe(tablero.vistaIncidentes({ ...r, incidentes, hallazgos: [], avisos: [], ...extra }, h));
    // WAN caída: «Sin servicio», sin cifras
    const wan = { ...r, wan: r.wan.map((w) => (w.wan === "wan1" ? { ...w, up: 0 } : w)) };
    assert.equal(v([inc({ tipo: "wan", id: "wan1", host: null }, [al("WanCaida", "WAN 01 caída")])], { wan: wan.wan })[0].linea, "Sin servicio · 2 h");
    // Host: con una alerta de disco, los contadores de sus discos; sin ella, el host
    assert.equal(v([inc({ tipo: "host", id: "midgard", host: null }, [al("DiscoEmpeora", "sda empeora")])])[0].linea, "sda: 16 pendientes · 16 incorregibles · 2 h");
    assert.equal(v([inc({ tipo: "host", id: "nidavellir", host: null }, [al("ThorSinMetricas", "Thor de nidavellir no publica")])])[0].linea, "NIDAVELLIR · 2 h");
    // Servicio: su nombre sin prefijo y su host; la tendencia es su servicio_ok si la historia lo tiene
    const loki = tablero.vistaIncidentes({ ...r, hallazgos: [], avisos: [],
        incidentes: [inc({ tipo: "servicio", id: "yggdrasil-loki", host: "midgard" }, [al("ContenedorCaido", "Loki caído")]),
            inc({ tipo: "servicio", id: "hive", host: null }, [al("HiveSLOQuemaRapida", "Hive quema su SLO")])] }, h);
    assert.deepEqual(incidentesDe(loki).map((i) => [i.linea, i.clase]), [["loki · midgard · 2 h", "critico con-tendencia"], ["hive · 2 h", "critico"]],
        "un servicio sin serie en la historia no tiene tendencia: nada, no una línea vacía");
    // Varias alertas: el resumen de la primera y las demás nombradas
    const varias = v([inc({ tipo: "wan", id: "wan2", host: null }, [al("WanDegradada", "WAN 02 degradada", "wan2 con 5,0 % de pérdida"), al("WanThroughputBajo", "Velocidad baja")])]);
    assert.equal(varias[0].contexto, "wan2 con 5,0 % de pérdida · +1 alerta: Velocidad baja");
    // Sin un resumen distinto del título, la severidad y desde cuándo
    assert.match(v([inc({ tipo: "wan", id: "wan2", host: null }, [al("WanCaida", "WAN 02 caída")])])[0].contexto, /^Crítica · desde las \d\d:\d\d$/);
    // Avisos en azul, sin fondo, después de los hallazgos
    const conAvisos = incidentesDe(tablero.vistaIncidentes(fixtureV2("critica-silencio-aviso"), h));
    assert.deepEqual(conAvisos.map((i) => i.clase), ["critico compacta con-tendencia", "aviso compacta con-tendencia", "aviso hallazgo compacta con-tendencia"]);
    const html = tablero.vistaIncidentes(fixtureV2("critica-silencio-aviso"), h);
    assert.match(html, /<p class="mas aviso"><b>y 3 más:<\/b> <span class="aviso">HDD sda requiere revisión<\/span> · <span class="info">Pago de Servitel<\/span> · <span class="info">Transcodificación con la WAN degradada<\/span><\/p>$/,
        "el resto con el color del peor: un hallazgo ámbar por encima de dos avisos azules");
});

test("tablero: sin incidentes, una línea con las horas desde el último; ocupa un hueco y los hallazgos van debajo (HIG-240)", () => {
    const G = 1796585100;
    const normal = { ...fixtureV2("maqueta"), generado: G, incidentes: [], avisos: [], hallazgos: [], estado_global: { estado: "NORMAL", motivo: null } };
    const conEventos = (eventos) => ({ niveles: { "24h": { generado_en: G, eventos, bloques: {} } } });
    const ev = (severidad, inicio, fin) => ({ alerta: "X", severidad, entidad: { tipo: "wan", id: "wan1", host: null }, inicio, fin });
    assert.equal(tablero.vistaIncidentes(normal, conEventos([ev("warning", G - 9 * 3600, G - 3 * 3600 - 60), ev("info", G - 600, G - 60)])),
        "<p class=\"nota ok\">Sin incidentes · 3 h desde el último</p>", "un info no cuenta como incidente");
    assert.equal(tablero.vistaIncidentes(normal, conEventos([ev("info", G - 600, null)])), "<p class=\"nota ok\">Sin incidentes en las últimas 24 h</p>");
    assert.equal(tablero.vistaIncidentes(normal, conEventos(null)), "<p class=\"nota ok\">Sin incidentes activos</p>", "eventos caídos: no se sabe cuándo fue el último");
    assert.match(tablero.vistaIncidentes(normal, fixtureHistoria("maqueta")), /Sin incidentes · 1 h desde el último/);
    // La línea ocupa un hueco: con tres hallazgos caben dos, compactos, y el tercero se nombra
    const hallazgo = fixtureV2("maqueta").hallazgos[0];
    const tres = tablero.vistaIncidentes({ ...normal, hallazgos: [hallazgo, hallazgo, { ...hallazgo, titulo: "SSD sdb requiere revisión" }] }, null);
    assert.match(tres, /^<p class="nota ok">Sin incidentes activos<\/p>/);
    assert.equal(incidentesDe(tres).length, 2);
    assert.match(tres, /<p class="mas aviso"><b>y 1 más:<\/b> <span class="aviso">SSD sdb requiere revisión<\/span><\/p>$/);
});

test("tablero: seis incidentes; tres en dos líneas y los otros tres nombrados con el color del peor (HIG-240)", () => {
    const r = fixtureV2("maqueta");
    const inc = (n, severidad) => ({ id: `servicio::s${n}`, entidad: { tipo: "servicio", id: `s${n}`, host: null }, severidad, desde: "2026-12-06T19:00:00.000Z",
        titulo: `Servicio ${n} caído`, alertas: [{ nombre: "X", severidad, titulo: `Servicio ${n} caído`, resumen: `s${n} no responde`, desde: "2026-12-06T19:00:00.000Z" }], impactos: [] });
    const seis = [inc(1, "critical"), inc(2, "warning"), inc(3, "warning"), inc(4, "warning"), inc(5, "critical"), inc(6, "warning")];
    const html = tablero.vistaIncidentes({ ...r, incidentes: seis, hallazgos: [], avisos: [] }, null);
    assert.equal(incidentesDe(html).length, 3);
    assert.ok(incidentesDe(html).every((i) => /compacta/.test(i.clase) && i.contexto === undefined));
    assert.match(html, /<p class="mas critico"><b>y 3 más:<\/b> <span class="aviso">Servicio 4 caído<\/span> · <span class="critico">Servicio 5 caído<\/span> · <span class="aviso">Servicio 6 caído<\/span><\/p>$/);
});

test("tablero: la línea de eventos de 24 h; un punto donde empezó cada racha, las críticas encima (HIG-240)", () => {
    const G = 1796584980;
    const h = (eventos) => ({ niveles: { "24h": { generado_en: G + 30, eventos, bloques: {} } } });
    const ev = (severidad, inicio) => ({ alerta: "X", severidad, entidad: { tipo: "wan", id: "wan1", host: null }, inicio, fin: null });
    const html = tablero.vistaEventos(h([ev("critical", G - 3600), ev("info", G - 7200), ev("warning", G - 90000), ev("warning", G - 86400)]));
    assert.match(html, /^<svg class="eventos-24h" width="730" height="12" viewBox="0 0 730 12" aria-hidden="true"><rect class="pista" y="4" width="730" height="4" rx="2"\/>/);
    assert.deepEqual([...html.matchAll(/<circle class="([a-z]+)" cx="([\d.]+)"/g)].map((m) => [m[1], Number(m[2])]),
        [["info", 665], ["aviso", 5], ["critico", 695]], "la de antes de la ventana no tiene punto; la del borde, en el borde");
    assert.doesNotMatch(html, /style=/);
    assert.match(tablero.vistaEventos(h(null)), /class="spark vacio" width="730"/, "eventos caídos: «sin historia»");
    assert.match(tablero.vistaEventos(null), /class="spark vacio"/);
    assert.match(tablero.vistaEventos(h([])), /<rect class="pista"[^>]*\/><\/svg>$/, "sin rachas: la pista sola");
    // Con la historia de la maqueta: todas las rachas que empezaron en la ventana
    const fx = fixtureHistoria("maqueta"), n = fx.niveles["24h"], fin = Math.floor(n.generado_en / 60) * 60;
    const dentro = n.eventos.filter((e) => e.inicio >= fin - 86400).length;
    assert.equal((tablero.vistaEventos(fx).match(/<circle /g) || []).length, dentro);
});

// Los contenedores de midgard (inventario de Mimir del 2026-12-07), con las unidades que se pidan
const CONTENEDORES = ["alertmanager", "blackbox-exporter", "grafana", "host-metrics", "loki", "loki-puerta", "mosquitto", "node-red",
    "prometheus", "saga-puerta", "tempo", "throughput-probe"].map((n) => ({ tipo: "contenedor", nombre: `yggdrasil-${n}`, ok: 1 }));
const fichas = (html) => [...html.matchAll(/<div class="servicio ([a-z ]+)"[^>]*><p><b>([^<]+)<\/b><small[^>]*>([^<]*)<\/small>/g)]
    .map((m) => `${m[1]}:${m[2]}:${m[3]}`);

test("tablero: la matriz de servicios, una ficha por contenedor con su tira de 24 h; las unidades solo si fallan (HIG-243)", () => {
    const h = fixtureHistoria("maqueta");
    const lista = [...CONTENEDORES, { tipo: "unidad", nombre: "dnsmasq.service", ok: 1 }, { tipo: "unidad", nombre: "yggdrasil-respaldo.timer", ok: 1 }];
    const html = tablero.vistaServicios(lista, h);
    assert.deepEqual(fichas(html).slice(0, 6), ["ok:Gjallarhorn:alertmanager", "ok:Huginn y Muninn:blackbox-exporter", "ok:Odín:grafana",
        "ok:Thor:host-metrics", "ok intermitente:Loki:loki · intermitente", "ok:loki-puerta:loki-puerta"], "los nombres técnicos del Compose, sin renombrar");
    assert.equal(fichas(html).length, 12, "las unidades en orden no llevan ficha");
    assert.ok(!/dnsmasq|respaldo/.test(html));
    // La tira: un segmento por hora, rojo si alguna de sus dos medias horas estuvo caída
    const loki = h.niveles["24h"].bloques.servicio_ok.series.find((s) => s.host === "midgard" && s.nombre === "yggdrasil-loki").valores;
    const horas = Array.from({ length: 24 }, (_, i) => Math.min(loki[2 * i], loki[2 * i + 1]) >= 1 ? "ok" : "critico");
    assert.deepEqual(tablero.tiraServicio(h, { tipo: "contenedor", nombre: "yggdrasil-loki" }), horas);
    assert.ok(horas.includes("critico"), "la maqueta tiene a Loki caído en algún momento");
    assert.ok(html.includes(`<div class="servicio ok intermitente" title="yggdrasil-loki"><p><b>Loki</b><small>loki · intermitente</small></p>` +
        `${tablero.tira(horas, { ancho: 270, alto: 9 })}</div>`));
    // Solo la serie de midgard: la de un contenedor con el mismo nombre en otro host no cuenta
    const otroHost = { niveles: { "24h": { bloques: { servicio_ok: { series: [{ host: "nidavellir", tipo: "contenedor", nombre: "yggdrasil-loki", valores: Array(48).fill(0) }] } } } } };
    assert.deepEqual(tablero.tiraServicio(otroHost, { tipo: "contenedor", nombre: "yggdrasil-loki" }), Array(24).fill("nodato"));
    assert.deepEqual(tablero.tiraServicio(null, { tipo: "contenedor", nombre: "yggdrasil-loki" }), Array(24).fill("nodato"), "sin historia, gris");
    // Una sola media hora caída basta para que su hora sea roja; una hora sin dato es gris
    const media = { niveles: { "24h": { bloques: { servicio_ok: { series: [{ host: "midgard", tipo: "contenedor", nombre: "yggdrasil-loki",
        valores: [1, 0, null, null, 0, 1, ...Array(42).fill(1)] }] } } } } };
    assert.deepEqual(tablero.tiraServicio(media, { tipo: "contenedor", nombre: "yggdrasil-loki" }).slice(0, 4), ["critico", "nodato", "critico", "ok"]);
    // Sin el dato actual de un servicio, su ficha en gris y sin su historia
    assert.match(tablero.vistaServicios([{ tipo: "contenedor", nombre: "yggdrasil-loki", ok: null }], h),
        new RegExp(`^<div class="servicio nodato"[^]*${tablero.tira(Array(24).fill("nodato"), { ancho: 270, alto: 9 })}</div>$`));

    // Uno caído y una unidad caída: en su sitio, en rojo y con texto
    const caidos = lista.map((s) => (s.nombre === "yggdrasil-grafana" ? { ...s, ok: 0 } : s)).concat([{ tipo: "unidad", nombre: "wan-watchdog.timer", ok: 0 }]);
    const ch = fichas(tablero.vistaServicios(caidos.filter((s) => s.nombre !== "yggdrasil-tempo"), null));
    assert.equal(ch[2], "critico:Odín:grafana · caído", "en su sitio de siempre");
    assert.equal(ch.at(-1), "critico:wan-watchdog:temporizador · caído", "la unidad, al final y con ficha");
    assert.match(tablero.vistaServicios([{ tipo: "contenedor", nombre: "<x>", ok: 1 }], null), /title="&lt;x&gt;"><p><b>&lt;x&gt;<\/b><small>&lt;x&gt;<\/small>/, "se escapa");
});

test("tablero: si no caben 12 fichas, los que fallan primero y una ficha junta el resto; sin datos, esqueleto (HIG-243)", () => {
    const una = (n, ok = 0) => ({ tipo: "unidad", nombre: `${n}.service`, ok });
    // 12 contenedores y una unidad caída: la unidad primero, 10 contenedores y «2 más en orden» con sus nombres
    const html = tablero.vistaServicios([...CONTENEDORES, una("dnsmasq")], null);
    const f = fichas(html);
    assert.equal(f.length, 11);
    assert.equal(f[0], "critico:dnsmasq:unidad · caído");
    assert.equal(f[10], "ok:saga-puerta:saga-puerta", "los sanos, en su orden de siempre");
    assert.ok(html.endsWith("<div class=\"servicio resumen ok\"><p><b>2 más en orden</b></p><small class=\"lista\">Saga · Sleipnir</small></div>"));
    assert.equal((html.match(/class="servicio /g) || []).length, 12, "nunca más de 12 fichas");
    // Si los caídos tampoco caben, la última ficha lo dice en rojo
    const muchos = tablero.vistaServicios([...CONTENEDORES.map((s) => ({ ...s, ok: 0 })), una("a"), una("b")], null);
    assert.match(muchos, /<div class="servicio resumen critico"><p><b>3 más · 3 caídos<\/b><\/p>/);
    assert.equal((muchos.match(/class="servicio /g) || []).length, 12);

    // La cabecera, como en la maqueta
    const unidades = Array.from({ length: 10 }, (_, i) => una(`u${i}`, 1));
    assert.deepEqual(tablero.resumenServicios([...CONTENEDORES, ...unidades]), { nivel: "ok", texto: "12/12 operativos · 10 unidades del host en orden" });
    assert.deepEqual(tablero.resumenServicios([{ ...CONTENEDORES[0], ok: 0 }, ...CONTENEDORES.slice(1), una("x"), ...unidades.slice(1)]),
        { nivel: "critico", texto: "11/12 operativos · 1 unidad del host caída" });
    assert.equal(tablero.resumenServicios([una("x"), una("y")]).texto, "2 unidades del host caídas");
    assert.equal(tablero.resumenServicios([una("x", 1)]).texto, "1 unidad del host en orden");
    assert.deepEqual(tablero.resumenServicios([]), { nivel: "nodato", texto: "Sin datos" });

    // Sin Mimir: los 12 que se esperan, en gris, con la tira gris y nunca en verde
    const r = { ...base, fuentes: { mimir: false, gjallarhorn: true }, servicios: CONTENEDORES };
    const b = tablero.vistaBloqueServicios(r, fixtureHistoria("maqueta"));
    assert.deepEqual(b.resumen, { nivel: "nodato", texto: "Sin datos" });
    const eh = b.cuerpo(0);
    assert.deepEqual(fichas(eh).map((x) => x.split(":")[1]), ["Gjallarhorn", "Huginn y Muninn", "Odín", "Thor", "Loki", "loki-puerta", "Ratatosk",
        "Nornas", "Mimir", "saga-puerta", "Saga", "Sleipnir"]);
    assert.ok(fichas(eh).every((x) => x.startsWith("nodato:")));
    assert.ok(!verde(eh), "nada en verde, aunque la historia tenga datos");
    // Con Mimir, el bloque usa la historia, y vistaTodo y el repintado con la historia también
    assert.equal(tablero.vistaTodo({ ...base, servicios: CONTENEDORES }, fixtureHistoria("maqueta")).servicios.cuerpo(0),
        tablero.vistaServicios(CONTENEDORES, fixtureHistoria("maqueta")));
    assert.match(leer("../hlidskjalf/tablero.js"), /function pintarHistoria\(r, h\) \{[^}]*\.concat\(\[pintarServicios\(vistaBloqueServicios\(r, h\)\)\]\)\);/);
    assert.match(leer("../hlidskjalf/tablero.js"), /return \[\$\("servicios"\), s\.cuerpo\(0\)\];/, "una sola densidad: la matriz es fija");
    // La retícula de la matriz: 6 columnas de 51 px de alto y la tira de 270 px cabe en la ficha
    const css = leer("../hlidskjalf/tablero.css");
    assert.match(css, /\.fichas \{[^}]*grid-template-columns: repeat\(6, minmax\(0, 1fr\)\); grid-auto-rows: 51px; gap: 6px 12px;/);
});

test("tablero: formato en español y nombres nórdicos de los servicios", () => {
    assert.equal(tablero.numero(912.4), "912");
    assert.equal(tablero.numero(12345.6, 1), "12.345,6");
    assert.equal(tablero.porcentaje(0.9997, 2), "99,97 %");
    assert.equal(tablero.bytes(1.857e11), "185,7 GB");
    assert.equal(tablero.bytes(3.93e12), "3,93 TB");
    assert.equal(tablero.duracion(45), "45 s");
    assert.equal(tablero.duracion(3 * 3600), "3 h");
    assert.equal(tablero.duracion(3 * 86400), "3 d");
    const f = fichas(tablero.vistaServicios([{ tipo: "contenedor", nombre: "yggdrasil-prometheus", ok: 1 },
        { tipo: "contenedor", nombre: "bifrost-nats", ok: 1 }, { tipo: "unidad", nombre: "wan-watchdog.timer", ok: 0 }], null));
    assert.deepEqual(f, ["ok:Mimir:prometheus", "ok:Bifröst:bifrost-nats", "critico:wan-watchdog:temporizador · caído"]);
});

test("tablero: la tarjeta de una WAN caída dice desde cuándo, no 0 ms ni velocidades vacías", () => {
    const desde = new Date((AHORA - 6 * 3600 - 60) * 1000).toISOString();
    const alertas = [{ nombre: "WanCaida", wan: "wan2", severidad: "critical", desde }, { nombre: "WanCaida", wan: "wan1", desde: "2026-01-01T00:00:00Z" }];
    const html = tablero.vistaWan({ wan: "wan2", up: 0, en_ruta: 1, latencia_p95_ms: 0, subida_mbps: null }, alertas, AHORA);
    assert.match(html, /^<h3>WAN 02<\/h3><span class="estado">● CAÍDA<\/span>/);
    assert.match(html, /chip critico">en la ruta/);
    assert.match(html, /Latencia p95<\/small><span class="valor">—<\/span>/, "latencia «—», no el 0 que da Mimir");
    assert.match(html, /<div class="caida"><small>Sin servicio<\/small><b>Caída hace 6 h<\/b><span>desde las \d\d:\d\d<\/span><\/div>/);
    assert.ok(!/Download|Upload/.test(html), "sin velocidades");
    assert.match(tablero.vistaWan({ wan: "wan2", up: 0 }, [], AHORA), /<b>Sin servicio<\/b><span>Gjallarhorn no da la hora de inicio/, "sin su WanCaida no inventa la hora");
    // en línea, las velocidades con su SLO como siempre
    const bien = tablero.vistaWan({ wan: "wan2", up: 1, en_ruta: 1, subida_mbps: 102, slo_subida_mbps: 400, bajada_mbps: 963.4, slo_bajada_mbps: 800, medicion_hace_s: 5400 }, [], AHORA);
    assert.match(bien, /Upload<\/small><span class="valor vel aviso">102<small>Mbps<\/small><\/span>/);
    assert.match(bien, /Download<\/small><span class="valor vel ok">963<small>Mbps<\/small><\/span>/);
    assert.match(bien, /<div class="pie"><span>Referencia: ↓ 800 · ↑ 400 Mbps<\/span><span>Medido hace 1 h<\/span><\/div>$/);
    assert.match(tablero.vistaWan({ wan: "wan1", up: 1, en_ruta: 1, bajada_mbps: 900 }, [], AHORA), /valor vel ok">900/, "sin SLO la cifra no se juzga, pero se ve");
});

test("tablero: las WAN tienen dos huecos fijos; sin datos, esqueleto con su nombre y sus huecos de historia", () => {
    const vacias = tablero.vistaWans({ ...base, fuentes: { mimir: false, gjallarhorn: true }, wan: [] });
    assert.deepEqual(vacias.map((w) => [w.nivel, w.vacio]), [["nodato", true], ["nodato", true]]);
    assert.match(vacias[0].html, /<h3>WAN 01<\/h3><span class="estado">● SIN DATOS<\/span>/);
    assert.match(vacias[1].html, /<h3>WAN 02<\/h3>/);
    assert.ok(!/\d<small>/.test(vacias[0].html), "ninguna cifra, solo «—»");
    assert.deepEqual([...vacias[0].html.matchAll(/<svg class="spark ([a-z]+)"/g)].map((m) => m[1]), ["vacio", "vacio", "vacio", "vacio"],
        "las cuatro líneas de «sin historia»");
    assert.deepEqual(segs(vacias[0].html), Array(24).fill("nodato"), "y la tira de 24 h en gris");
    const w = { wan: "wan1", up: 1, en_ruta: 1, perdida_pct: 0, latencia_p95_ms: 20 };
    assert.deepEqual(tablero.vistaWans({ ...base, wan: [w, { ...w, wan: "wan2", perdida_pct: 5 }] }).map((x) => x.nivel), ["ok", "aviso"]);
});

// Historia mínima de las WAN (HIG-239): niveles de 60 min y 24 h con las series de una WAN
const historiaWan = ({ latencia = [], perdida = [], up = [], down = [], subida = [] }) => ({ niveles: {
    "60m": { paso: 60, puntos: 60, bloques: { wan_latencia_p95_ms: { series: [{ wan: "wan1", valores: latencia }] },
        wan_perdida_pct: { series: [{ wan: "wan1", valores: perdida }] } } },
    "24h": { paso: 1800, puntos: 48, bloques: { wan_up: { series: [{ wan: "wan1", valores: up }] },
        wan_throughput_mbps: { series: [{ wan: "wan1", direccion: "down", valores: down }, { wan: "wan1", direccion: "up", valores: subida }] } } },
} });
const sparks = (html) => [...html.matchAll(/<svg class="spark ([a-z]+)"/g)].map((m) => m[1]);

test("tablero: cada WAN pinta su historia: latencia y pérdida de 60 min, uptime de 24 h y mediciones de 24 h (HIG-239)", () => {
    const h = fixtureHistoria("maqueta");
    const w1 = { wan: "wan1", up: 1, en_ruta: 1, latencia_p95_ms: 60.4, perdida_pct: 0, disponibilidad_30d: 0.976, bajada_mbps: 928.7,
        subida_mbps: 960.2, slo_bajada_mbps: 900, slo_subida_mbps: 900, medicion_hace_s: 3600 };
    const html = tablero.vistaWan(w1, [], AHORA, h);
    assert.deepEqual(sparks(html), ["ok", "ok", "info", "info"], "latencia y pérdida con el color de su cifra; las velocidades, neutras");
    assert.equal((html.match(/<polyline /g) || []).length, 4, "las cuatro series con línea, sin cortes");
    assert.equal((html.match(/<circle /g) || []).length, 16, "un punto por cada una de las 8 mediciones de bajada y de subida");
    assert.equal(segs(html).length, 24, "la tira de 24 h: un segmento por hora");
    assert.equal(segs(html)[10], "critico", "la media hora de wan1 al 94,4 % (1,7 min caída) pinta su hora en rojo");
    assert.match(html, /<div class="hist banda"><svg class="tira" width="190" height="20"/);
    assert.match(html, /<div class="pie"><span>Referencia: 900 Mbps<\/span><span>Medido hace 1 h<\/span><\/div>$/, "una sola cifra si las dos direcciones piden lo mismo");
    // wan2 de la maqueta: 5 % de pérdida en los últimos 9 min, en ámbar como su cifra
    const w2 = { ...w1, wan: "wan2", perdida_pct: 5.5, latencia_p95_ms: 64.1 };
    assert.deepEqual(sparks(tablero.vistaWan(w2, [], AHORA, h)).slice(0, 2), ["ok", "aviso"]);
    // Sleipnir midiendo: la pérdida no se juzga, ni en la cifra ni en su línea
    assert.deepEqual(sparks(tablero.vistaWan({ ...w2, sleipnir_midiendo: 1 }, [], AHORA, h)).slice(0, 2), ["ok", "ok"]);
});

test("tablero: la tira de 24 h de una WAN toma la peor media hora de cada hora, y la latencia a 0 es un hueco (HIG-239)", () => {
    // Por hora: [1, 1] verde; [1, 0,995] verde (el umbral de WAN_OK); [0,9949, 1] ámbar; [0,95, —] ámbar; [0,9499, 1] rojo; [—, —] hueco
    const up = [1, 1, 1, 0.995, 0.9949, 1, 0.95, null, 0.9499, 1, null, null, ...Array(36).fill(1)];
    assert.deepEqual(tablero.tiraWan24h(historiaWan({ up }), "wan1").slice(0, 7), ["ok", "ok", "aviso", "aviso", "critico", "nodato", "ok"]);
    assert.deepEqual(tablero.tiraWan24h(historiaWan({ up }), "wan2"), Array(24).fill("nodato"), "otra WAN, sin serie: todo hueco");
    assert.deepEqual(tablero.tiraWan24h(null, "wan1"), Array(24).fill("nodato"));
    // Con la WAN caída Mimir da 0 ms: hueco, no una latencia perfecta
    assert.deepEqual(tablero.latenciaWan(historiaWan({ latencia: [52.4, 0, null, 0.4, 61] }), "wan1"), [52.4, null, null, 0.4, 61]);
});

test("tablero: con la WAN caída, su historia en rojo y sin velocidades; sin historia o sin dato actual, los gráficos vacíos (HIG-239)", () => {
    const h = historiaWan({ latencia: [...Array(50).fill(58), ...Array(10).fill(0)], perdida: [...Array(50).fill(0), ...Array(10).fill(100)],
        up: [...Array(46).fill(1), 0.5, 0], down: dias([42, null], [1, 930], [5, null]), subida: dias([42, null], [1, 950], [5, null]) });
    const caida = tablero.vistaWan({ wan: "wan1", up: 0, en_ruta: 1, latencia_p95_ms: 0 }, [], AHORA, h);
    assert.deepEqual(sparks(caida), ["critico", "critico"], "latencia y pérdida en rojo; las velocidades no se pintan");
    assert.deepEqual(segs(caida).slice(-1), ["critico"], "la última hora, caída");
    assert.match(caida, /Latencia p95<\/small><span class="valor">—<\/span>/, "la cifra sigue siendo «—»");
    // Una sola medición de Sleipnir en 24 h: un punto, no una línea
    const sana = tablero.vistaWan({ wan: "wan1", up: 1, en_ruta: 1 }, [], AHORA, h);
    assert.equal((sana.match(/<circle /g) || []).length, 2, "una medición de bajada y una de subida: dos puntos sueltos");
    assert.equal(sparks(sana).length, 4);
    // Sin historia: las cuatro líneas de «sin historia» y la tira en gris
    const sinHistoria = tablero.vistaWan({ wan: "wan1", up: 1, en_ruta: 1, latencia_p95_ms: 20 }, [], AHORA, null);
    assert.deepEqual(sparks(sinHistoria), ["vacio", "vacio", "vacio", "vacio"]);
    assert.deepEqual(segs(sinHistoria), Array(24).fill("nodato"));
    // Sin el dato actual (Mimir no responde), la historia tampoco se pinta: esqueleto entero
    const [esqueleto] = tablero.vistaWans({ ...base, fuentes: { mimir: false, gjallarhorn: true }, wan: [] }, fixtureHistoria("maqueta"));
    assert.deepEqual(sparks(esqueleto.html), ["vacio", "vacio", "vacio", "vacio"]);
    assert.deepEqual(segs(esqueleto.html), Array(24).fill("nodato"));
});

test("tablero: la pérdida que provoca Sleipnir al medir no pone la WAN en ámbar", () => {
    const base = { wan: "wan2", up: 1, en_ruta: 1, perdida_pct: 5, latencia_p95_ms: 260 };
    // midiendo ahora, y dentro de la ventana de 5 min (+30 s) tras terminar
    assert.equal(tablero.nivelWan({ ...base, sleipnir_midiendo: 1, medicion_hace_s: 3 * 3600 }), "ok");
    assert.equal(tablero.nivelWan({ ...base, sleipnir_midiendo: 0, medicion_hace_s: 120 }), "ok");
    assert.equal(tablero.nivelWan({ ...base, sleipnir_midiendo: 0, medicion_hace_s: 329 }), "ok");
    // pasada la ventana, la pérdida ya es del enlace
    assert.equal(tablero.nivelWan({ ...base, sleipnir_midiendo: 0, medicion_hace_s: 330 }), "aviso");
    assert.equal(tablero.nivelWan({ ...base, medicion_hace_s: null }), "aviso", "sin datos de Sleipnir no se disculpa nada");
    // una caída o una WAN fuera de la ruta se ven igual aunque Sleipnir esté midiendo
    assert.equal(tablero.nivelWan({ ...base, up: 0, sleipnir_midiendo: 1 }), "critico");
    assert.equal(tablero.nivelWan({ ...base, en_ruta: 0, sleipnir_midiendo: 1 }), "aviso");

    const midiendo = tablero.vistaWan({ ...base, sleipnir_midiendo: 1 });
    assert.match(midiendo, /chip medicion">Sleipnir midiendo<\/span><span class="chip ok">en la ruta/);
    assert.match(midiendo, /Packet loss<\/small><span class="valor ok">5,0<small>%/, "la pérdida de la medición no se pinta en ámbar");
    assert.match(tablero.vistaWan({ ...base, sleipnir_midiendo: 0, medicion_hace_s: 90 }), /chip medicion">tras medir la velocidad/);
    const despues = tablero.vistaWan({ ...base, sleipnir_midiendo: 0, medicion_hace_s: 3600 });
    assert.ok(!/chip medicion/.test(despues));
    assert.match(despues, /Packet loss<\/small><span class="valor aviso">5,0/);
    assert.match(despues, /Latencia p95<\/small><span class="valor aviso">260/);
});

// La retícula de docs/02-design/hlidskjalf-v2-sistema-visual.md (sección 5), en px de maqueta
const RETICULA = {
    "kpi-internet": [24, 108, 450, 132], "kpi-conectividad": [498, 108, 450, 132], "kpi-proteccion": [972, 108, 450, 132],
    "kpi-servicios": [1446, 108, 450, 132], "wan-1": [24, 296, 1086, 188], "wan-2": [24, 500, 1086, 188],
    "host-1": [24, 744, 450, 250], "host-2": [498, 744, 450, 250], "host-3": [972, 744, 450, 250], "proteccion": [1446, 744, 450, 250], "servicios": [24, 1014, 1872, 162],
};

test("página: cada bloque tiene en el CSS la posición y el tamaño fijos de la retícula", () => {
    const css = leer("../hlidskjalf/tablero.css").replace(/\/\*[\s\S]*?\*\//g, "");
    const html = leer("../hlidskjalf/index.html");
    // selector de una clase → sus declaraciones; las de varias reglas se suman, como en el navegador
    const reglas = {};
    for (const [, sels, cuerpo] of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
        for (const sel of sels.split(",").map((s) => s.trim())) {
            for (const decl of cuerpo.split(";")) {
                const [k, v] = decl.split(":").map((x) => x && x.trim());
                if (k && v) (reglas[sel] ||= {})[k] = v;
            }
        }
    }
    const caja = (clases) => {
        const d = {};
        for (const c of clases) Object.assign(d, reglas[`.${c}`] || {});
        return ["left", "top", "width", "height"].map((k) => d[k] && Number(d[k].replace("px", "")));
    };
    for (const [id, esperado] of Object.entries(RETICULA)) {
        const m = new RegExp(`id="${id}" class="([^"]+)"`).exec(html);
        assert.ok(m, `${id} en index.html`);
        assert.deepEqual(caja(m[1].split(" ")), esperado, id);
    }
    assert.deepEqual(caja(["incidentes"]), [1134, 296, 762, 392], "Centro de incidentes");
    assert.deepEqual(caja(["cabecera"]), [0, 0, 1920, 88], "cabecera");
    assert.match(reglas.html.zoom, /^calc\(100vw \/ 1920px\)$/, "1 px de maqueta = 1 px físico en la tablet");
    assert.equal(reglas[".bloque"].overflow, "hidden", "lo que no cabe no empuja a los vecinos");
    assert.equal(reglas[".bloque"].position, "absolute");
});

test("página: tablero.js solo pinta en elementos que existen en index.html", () => {
    const js = leer("../hlidskjalf/tablero.js"), html = leer("../hlidskjalf/index.html");
    const ids = new Set([...js.matchAll(/\$\("([a-z0-9-]+)"\)/g)].map((m) => m[1]));
    ["kpi-internet", "kpi-conectividad", "kpi-proteccion", "kpi-servicios", "wan-1", "wan-2", "host-1", "host-2", "host-3"].forEach((id) => ids.add(id));
    for (const id of ids) assert.match(html, new RegExp(`id="${id}"`), id);
    for (const sel of ["titulo-bloque", "cuerpo", "ocultas"]) assert.match(html, new RegExp(`class="[^"]*${sel}`), sel);
});

// --- Flujo generado ------------------------------------------------------------------------
test("flujo: la página lleva CSS y JS en línea y la CSP admite exactamente esos dos bloques", () => {
    const flujo = JSON.parse(leer("../flows/heimdall-alertas.json"));
    const pagina = flujo.find((n) => n.id === "t.pagina");
    const respuesta = flujo.find((n) => n.id === "t.pagina.res");
    const bloque = (etiqueta) => new RegExp(`<${etiqueta}>([\\s\\S]*?)</${etiqueta}>`).exec(pagina.template)[1];
    const hash = (t) => `'sha256-${createHash("sha256").update(t, "utf8").digest("base64")}'`;
    const csp = respuesta.headers["Content-Security-Policy"];
    assert.equal(bloque("script"), leer("../hlidskjalf/tablero.js"));
    assert.ok(csp.includes(`script-src ${hash(bloque("script"))};`));
    assert.ok(csp.includes(`style-src ${hash(bloque("style"))};`));
    assert.ok(csp.startsWith("default-src 'none'"));
    assert.ok(!/unsafe-inline/.test(csp));
    assert.ok(!/ style=/.test(pagina.template), "sin estilos en línea: la CSP los bloquearía");
    assert.ok(flujo.some((n) => n.type === "tab" && n.id === "hlidskjalf.tab"));
});

test("flujo: título YGGDRASIL | HLIDSKJALF, metadatos y favicon del isotipo en data: (HIG-231)", () => {
    const flujo = JSON.parse(leer("../flows/heimdall-alertas.json"));
    const html = flujo.find((n) => n.id === "t.pagina").template;
    const csp = flujo.find((n) => n.id === "t.pagina.res").headers["Content-Security-Policy"];
    assert.match(html, /<title>YGGDRASIL \| HLIDSKJALF<\/title>/);
    assert.match(html, /<meta name="application-name" content="YGGDRASIL \| HLIDSKJALF">/);
    assert.match(html, /<meta name="theme-color" content="#141C26">/, "el token tarjeta");
    const m = /<link rel="icon" type="image\/svg\+xml" href="data:image\/svg\+xml,([^"]+)">/.exec(html);
    assert.ok(m, "favicon en línea, sin pedir nada a otro origen");
    const svg = decodeURIComponent(m[1]);
    // El de docs/00-project/identidad/yggdrasil-favicon.svg: el corte pequeño sobre la tarjeta
    assert.match(svg, /^<svg xmlns='http:\/\/www\.w3\.org\/2000\/svg' viewBox='0 0 68 68'/);
    assert.match(svg, /<rect width='68' height='68' rx='14' fill='#141C26'\/>/);
    assert.match(svg, /stroke='#B4C7D9' stroke-width='6'/);
    assert.match(svg, /d='M34 9V51M34 28L18 12M34 28L50 12M34 38L9 24M34 38L59 24M34 51L16 62M34 51L52 62'/);
    assert.ok(!/<script|on\w+=/i.test(svg), "el favicon no lleva código");
    assert.match(csp, /img-src 'self' data:/, "la CSP ya admite imágenes de data:");
});

test("flujo: Inter va embebida en el CSS y la CSP solo admite fuentes de data:", () => {
    const flujo = JSON.parse(leer("../flows/heimdall-alertas.json"));
    const pagina = flujo.find((n) => n.id === "t.pagina");
    const csp = flujo.find((n) => n.id === "t.pagina.res").headers["Content-Security-Policy"];
    const woff2 = readFileSync(new URL("../hlidskjalf/inter-latin.woff2", import.meta.url));
    assert.equal(woff2.subarray(0, 4).toString("latin1"), "wOF2");
    assert.ok(woff2.length <= 48 * 1024, `presupuesto de 48 KB: ${woff2.length} bytes`);
    const m = /src: url\(data:font\/woff2;base64,([A-Za-z0-9+/=]+)\) format\("woff2"\)/.exec(pagina.template);
    assert.ok(m, "el @font-face con el woff2 en base64");
    assert.ok(Buffer.from(m[1], "base64").equals(woff2), "el base64 es exactamente inter-latin.woff2");
    assert.ok(!pagina.template.includes("/* inter-latin.woff2 */"), "sin la marca");
    assert.match(csp, /; font-src data:;/);
    assert.ok(!/https?:|unsafe-/.test(csp), "ningún origen externo ni unsafe-*");
    assert.match(leer("../hlidskjalf/LICENCIA-INTER.txt"), /SIL Open Font License, Version 1\.1/);
    assert.match(leer("../hlidskjalf/tablero.css"), /font: 16px\/1\.25 Inter, /, "Inter primero, con la fuente del sistema detrás");
});

test("flujo: el resumen y la historia son solo GET y pasan por la autorización de la tablet antes de su nodo (HIG-233)", () => {
    const flujo = JSON.parse(leer("../flows/heimdall-alertas.json"));
    const por = (id) => flujo.find((n) => n.id === id);
    for (const [ruta, fuente] of [["/hlidskjalf/resumen", "hlidskjalf-resumen.js"], ["/hlidskjalf/historia", "hlidskjalf-historia.js"]]) {
        const entradas = flujo.filter((n) => n.type === "http in" && n.url === ruta);
        assert.equal(entradas.length, 1, ruta);
        assert.equal(entradas[0].method, "get", ruta);
        const auth = entradas[0].wires[0].map(por);
        assert.equal(auth.length, 1);
        assert.equal(auth[0].func, leer("../src/hlidskjalf-autorizar.js"), `${ruta}: lo primero es la autorización`);
        const [paso, error] = auth[0].wires.map((w) => w.map(por));
        assert.equal(paso.length, 1);
        assert.equal(paso[0].func, leer(`../src/${fuente}`));
        assert.deepEqual(error.map((n) => n.type), ["http response"], "401/503 sin pasar por el nodo");
        assert.deepEqual(paso[0].wires[0].map((id) => por(id).type), ["http response"]);
    }
});


// ---------- Contratos de la V2 (HIG-228): docs/02-design/hlidskjalf-v2-contratos.md ----------
const esquema = (n) => JSON.parse(leer(`../contratos/${n}.schema.json`));
const fixture = (n) => JSON.parse(leer(`./fixtures/${n}.json`));
const RESUMEN_V2 = ["resumen-v2-maqueta", "resumen-v2-critica-silencio-aviso", "resumen-v2-sin-gjallarhorn"];
const HISTORIA_V1 = ["historia-v1-maqueta", "historia-v1-parcial"];

test("contratos: los fixtures del resumen v2 y de la historia cumplen su esquema", () => {
    for (const n of RESUMEN_V2) assert.deepEqual(validar(esquema("hlidskjalf-resumen-v2"), fixture(n)), [], n);
    for (const n of HISTORIA_V1) assert.deepEqual(validar(esquema("hlidskjalf-historia-v1"), fixture(n)), [], n);
});

test("contratos: el esquema rechaza lo que no admite (el validador no es de adorno)", () => {
    const e = esquema("hlidskjalf-resumen-v2");
    const mal = (cambio) => { const r = fixture("resumen-v2-maqueta"); cambio(r); return validar(e, r); };
    assert.ok(mal((r) => { r.estado_global.estado = "VERDE"; }).length);
    assert.ok(mal((r) => { r.extra = 1; }).length, "propiedad no declarada");
    assert.ok(mal((r) => { delete r.frescura; }).length);
    assert.ok(mal((r) => { r.incidentes[0].severidad = "info"; }).length, "un incidente nunca es info");
    assert.ok(mal((r) => { r.incidentes[0].alertas = []; }).length);
    assert.ok(mal((r) => { r.hallazgos[0].contador.atributos = { pendientes: 0 }; }).length, "un contador a cero no es hallazgo");
    assert.ok(mal((r) => { delete r.pia; }).length);
    assert.ok(mal((r) => { delete r.hosts[0].respaldos; }).length);
    assert.ok(mal((r) => { r.host.actualizacion = null; }).length, "sin datos, sus tres campos van a null");
    assert.ok(mal((r) => { r.host.cpu_pct = "27"; }).length);
    const s = fixture("resumen-v2-critica-silencio-aviso");
    s.avisos[0].motivo = "warning";
    assert.ok(validar(e, s).length, "el motivo de un aviso es info o recordatorio");
    const h = esquema("hlidskjalf-historia-v1");
    const malH = (cambio) => { const r = fixture("historia-v1-maqueta"); cambio(r); return validar(h, r); };
    assert.ok(malH((r) => { r.niveles["60m"].bloques.wan_perdida_pct.series[0].valores[3] = "0"; }).length, "un hueco es null, no texto");
    assert.ok(malH((r) => { r.niveles["24h"].paso = 900; }).length, "el paso lo fija el servidor");
    assert.ok(malH((r) => { r.niveles["30d"].bloques.otra = null; }).length);
});

test("contratos: la página de transición pinta también el resumen v2", () => {
    for (const n of RESUMEN_V2) {
        const r = fixture(n);
        const v = tablero.vistaTodo(r);
        assert.ok(v && v.estado && typeof v.estado.texto === "string", n);
    }
    assert.equal(tablero.estadoGeneral(fixture("resumen-v2-sin-gjallarhorn")).texto, "Sin datos de Gjallarhorn");
});

// Un resumen v2 coherente: estado, contadores, orden e impactos. La usan los fixtures y los escenarios (HIG-244)
function coherenteResumen(r, n) {
    const GRAV = { critical: 0, warning: 1 };
    assert.deepEqual(r.contadores, { incidentes: r.incidentes.length, avisos: r.avisos.length, hallazgos: r.hallazgos.length }, n);
    const esperado = !r.fuentes.gjallarhorn ? "SIN_DATOS"
        : r.incidentes.some((i) => i.severidad === "critical") ? "CRITICA" : r.incidentes.length ? "DEGRADADA" : "NORMAL";
    assert.equal(r.estado_global.estado, esperado, n);
    for (let k = 1; k < r.incidentes.length; k++) {
        const a = r.incidentes[k - 1], b = r.incidentes[k];
        assert.ok(GRAV[a.severidad] < GRAV[b.severidad] || (a.severidad === b.severidad && a.desde <= b.desde), `${n}: orden`);
    }
    for (const i of r.incidentes) {
        assert.equal(i.id, `${i.entidad.tipo}:${i.entidad.host || ""}:${i.entidad.id}`);
        assert.equal(i.severidad, i.alertas.some((a) => a.severidad === "critical") ? "critical" : "warning");
        assert.ok(i.alertas.every((a) => a.severidad !== "info") && i.impactos.every((a) => a.severidad === "info"));
        assert.equal(i.desde, i.alertas.map((a) => a.desde).sort()[0]);
    }
    const conIncidente = new Set(r.incidentes.map((i) => i.id));
    for (const a of r.avisos) {
        if (a.motivo === "info") {
            assert.equal(a.alerta.severidad, "info");
            assert.ok(!conIncidente.has(`${a.entidad.tipo}:${a.entidad.host || ""}:${a.entidad.id}`), "un info de una entidad con incidente es impacto");
        }
    }
    // Un recordatorio es siempre aviso, aunque sea warning: nunca abre un incidente ni degrada la cabecera.
    const recordatorios = new Set(r.avisos.filter((a) => a.motivo === "recordatorio").map((a) => a.alerta.nombre));
    for (const i of r.incidentes) for (const a of i.alertas.concat(i.impactos)) assert.ok(!recordatorios.has(a.nombre), `${n}: ${a.nombre}`);
    for (const h of r.hallazgos) assert.ok((h.origen === "silencio") === (h.silencio !== null) && (h.origen === "contador") === (h.contador !== null));
}

test("contratos: el resumen v2 es coherente (estado, contadores, orden, impactos)", () => {
    for (const n of RESUMEN_V2) coherenteResumen(fixture(n), n);
});

// Una historia coherente: puntos, alineación, parcial y eventos, y cabe en 50 KB. La usan los fixtures y los escenarios
function coherenteHistoria(h, n) {
    let algunNulo = false;
    for (const [k, nivel] of Object.entries(h.niveles)) {
        const alineado = k === "30d" ? (nivel.inicio + h.desfase_utc_s) % 86400 : nivel.inicio % nivel.paso;
        assert.equal(alineado, 0, `${n} ${k}: inicio alineado`);
        assert.ok(nivel.generado_en <= h.generado_en);
        let nulos = false;
        for (const [b, bloque] of Object.entries(nivel.bloques)) {
            if (bloque === null) { nulos = true; continue; }
            for (const s of bloque.series) assert.equal(s.valores.length, nivel.puntos, `${n} ${k}.${b}`);
        }
        if (k === "24h" && nivel.eventos === null) nulos = true;
        assert.equal(nivel.parcial, nulos, `${n} ${k}: parcial`);
        algunNulo ||= nulos;
    }
    assert.equal(h.parcial, algunNulo, `${n}: parcial`);
    for (const e of h.niveles["24h"].eventos || []) assert.ok(e.fin === null || e.fin >= e.inicio);
    // Una serie de ALERTS no tiene dos rachas a la vez (Nornas funde lo seguido). En los fixtures cada
    // alerta y entidad es una sola serie; en la realidad dos series (hive-api y hive-webhook) pueden
    // compartir alerta y entidad (HIG-236)
    const porAlerta = new Map();
    for (const e of [...(h.niveles["24h"].eventos || [])].sort((x, y) => x.inicio - y.inicio)) {
        const g = `${e.alerta} ${JSON.stringify(e.entidad)}`;
        const previa = porAlerta.get(g);
        assert.ok(!previa || (previa.fin !== null && e.inicio > previa.fin), `${n}: ${g} se solapa en ${e.inicio}`);
        porAlerta.set(g, e);
    }
    const kb = Buffer.byteLength(JSON.stringify(h)) / 1024;
    assert.ok(kb <= 50, `${n}: ${kb.toFixed(1)} KB`);
}

test("contratos: la historia es coherente (puntos, alineación, parcial, eventos) y cabe en 50 KB", () => {
    for (const n of HISTORIA_V1) coherenteHistoria(fixture(n), n);
});

// --- Escenarios del tablero completo (HIG-244) ---------------------------------------------------------
// Los ocho de hlidskjalf/escenarios/tablero.lista, con la regla de historia de vista-previa.py: la de su campo
// `_historia` (relativa al escenario; null, sin historia) o, sin él, la de la maqueta. Los escenarios viven fuera de
// deploy/nornas: las pruebas montan la raíz del repositorio (validar-configs.yml).
const RAIZ = new URL("../../../", import.meta.url);
const ESCENARIOS = readFileSync(new URL("hlidskjalf/escenarios/tablero.lista", RAIZ), "utf8").split("\n")
    .map((l) => l.trim()).filter((l) => l && !l.startsWith("#"));
function escenarioTablero(ruta) {
    const url = new URL(ruta, RAIZ);
    const extra = JSON.parse(readFileSync(url, "utf8"));
    const h = !("_historia" in extra) ? fixtureHistoria("maqueta")
        : extra._historia === null ? null : JSON.parse(readFileSync(new URL(extra._historia, url), "utf8"));
    const r = Object.fromEntries(Object.entries(extra).filter(([k]) => !k.startsWith("_")));
    return { nombre: ruta.split("/").pop().replace(/\.json$/, ""), r, h, extra };
}
const TABLERO = () => Object.fromEntries(ESCENARIOS.map((ruta) => { const e = escenarioTablero(ruta); return [e.nombre, e]; }));
const DE_VANAHEIM = () => ["sano", "caido", "apretado"].map((n) => [`vanaheim-${n}`, escenarioTablero(`hlidskjalf/escenarios/vanaheim-${n}.json`)]);
// El HTML de cada bloque de la retícula, tal como lo pinta la página
const bloquesDe = (v) => ({
    kpi: v.kpis.map((k) => k.html), wan: v.wan.map((w) => w.html), incidentes: [v.incidentes], eventos: [v.eventos],
    hosts: v.hosts.map((b) => b.cabecera + b.cuerpo(0)), servicios: [v.servicios.cuerpo(0)],
});
const NIVEL_CLASE = /^(ok|aviso|critico|nodato|info|intermitente|vacio)$/;
// Las cajas de un trozo de HTML: etiqueta y clases de cada elemento, sin las de nivel, hasta `hondo` niveles. Un
// gráfico (svg) y una línea de texto (p) son una caja: lo de dentro cambia con los datos sin mover nada
function cajas(html, hondo = 1) {
    const raiz = { hijos: [] }, pila = [raiz];
    for (const m of html.matchAll(/<(\/?)([a-z0-9]+)([^>]*?)(\/?)>/g)) {
        if (m[1]) { pila.pop(); continue; }
        const c = /class="([^"]*)"/.exec(m[3]);
        const nodo = { t: m[2] + (c ? c[1].split(" ").filter((x) => x && !NIVEL_CLASE.test(x)).map((x) => "." + x).join("") : ""), hijos: [] };
        pila.at(-1).hijos.push(nodo);
        if (!m[4]) pila.push(nodo);
    }
    const ver = (ns, d) => ns.map((n) => n.t + (d > 1 && n.hijos.length && !/^(svg|p)\b/.test(n.t) ? `(${ver(n.hijos, d - 1)})` : "")).join(" ");
    return ver(raiz.hijos, hondo);
}
const medidas = (html) => [...html.matchAll(/<svg class="[^"]*" width="([^"]+)" height="([^"]+)"/g)].map((m) => `${m[1]}x${m[2]}`);

test("escenarios: los ocho del tablero completo cumplen los contratos y son lo que dicen (HIG-244)", () => {
    assert.equal(ESCENARIOS.length, 8);
    const e = TABLERO();
    assert.deepEqual(Object.keys(e), ["tablero-sano", "resumen-v2-maqueta", "tablero-wan1-caida", "tablero-sin-conexion",
        "tablero-thor-viejo", "incidentes-6", "tablero-historia-parcial", "proteccion-respaldo-fallido"], "en el orden de HIG-244");
    for (const { nombre, r, h } of Object.values(e)) {
        assert.deepEqual(validar(esquemaResumenV2(), r), [], nombre);
        coherenteResumen(r, nombre);
        assert.ok(h, `${nombre}: todos tienen historia; sin ella se prueban en la siguiente`);
        assert.deepEqual(validar(esquemaHistoria(), h), [], nombre);
        coherenteHistoria(h, nombre);
    }

    // 1. Todo sano: nada que contar y nada en ámbar ni en rojo, ni en el resumen ni en la historia
    const sano = e["tablero-sano"];
    assert.deepEqual([sano.r.estado_global.estado, sano.r.contadores], ["NORMAL", { incidentes: 0, avisos: 0, hallazgos: 0 }]);
    assert.deepEqual(sano.h.niveles["24h"].eventos, []);
    for (const [b, htmls] of Object.entries(bloquesDe(tablero.vistaTodo(sano.r, sano.h)))) {
        for (const html of htmls) assert.ok(!/class="[^"]*\b(aviso|critico)\b/.test(html), `todo sano, y ${b} tiene ámbar o rojo`);
    }
    // 2. La maqueta (06-dic): wan2 degradada, FAFNIR con redundancia insuficiente y el hallazgo SMART de sda
    const m = e["resumen-v2-maqueta"].r;
    assert.deepEqual(m.incidentes.map((i) => i.id), ["coleccion::medios", "wan::wan2"]);
    assert.deepEqual(m.hallazgos.map((x) => x.contador.disco), ["sda"]);
    // 3. wan1 caída: un incidente crítico y la tarjeta dice desde cuándo
    const c = e["tablero-wan1-caida"];
    assert.deepEqual(c.r.incidentes.map((i) => [i.id, i.severidad]), [["wan::wan1", "critical"]]);
    assert.match(tablero.vistaWans(c.r, c.h)[0].html, /<div class="caida"><small>Sin servicio<\/small><b>Caída hace 2 h[^<]*<\/b><span>desde las \d\d:\d\d<\/span><\/div>/);
    assert.equal(tablero.tiraWan24h(c.h, "wan1").at(-1), "critico", "y su historia, en rojo");
    // 4. Sin conexión: la página recibe el resumen, deja de recibirlo y se mide pasado el minuto de SIN DATOS
    const sc = e["tablero-sin-conexion"].extra;
    assert.ok(sc._corte_s > 0 && sc._corte_s < 15, "el primer resumen llega; el segundo, a los 15 s, ya no");
    assert.ok(sc._medir_s - sc._corte_s > 60, "la medida llega con los datos viejos");
    assert.deepEqual(tablero.frescuraResumen(sc._medir_s, "Sin conexión con midgard"), { estado: "SIN_CONEXION", nivel: "nodato", texto: "Sin conexión · hace 1 min" });
    assert.deepEqual(sc._espera, { estado: "SIN DATOS", atenuado: true }, "y el informe de la tablet lo comprueba");
    assert.equal(tablero.estadoSinDatos(sc._medir_s, "Sin conexión con midgard").texto, sc._espera.estado);
    assert.match(leer("../hlidskjalf/tablero.css"), /body\.viejo main \{ filter: grayscale\(1\); \}/,
        "y todo en gris, sin opacidad: los últimos valores se leen con contraste AA (HIG-246)");
    // 5. Thor de midgard sin publicar: la etiqueta de MIDGARD lo dice y hay incidente del host
    const t = e["tablero-thor-viejo"];
    assert.deepEqual(t.r.incidentes.map((i) => i.id), ["host::midgard"]);
    assert.match(tablero.vistaMidgard(t.r, t.h).cabecera, /<span class="estado aviso">● DATOS DE HACE 25 MIN</);
    // 6. Seis incidentes: tres en dos líneas y una línea con el resto
    const seis = e["incidentes-6"];
    assert.equal(seis.r.incidentes.length, 6);
    assert.match(tablero.vistaIncidentes(seis.r, seis.h), /<p class="mas /);
    // 7. Historia parcial: FAFNIR de 30 d en null, y su línea en gris
    const p = e["tablero-historia-parcial"];
    assert.equal(p.h.parcial, true);
    assert.match(tablero.vistaProteccion(p.r, p.h).cuerpo(0), /^<div class="fafnir nodato">/);
    // 8. Respaldo fallido: el último intento de Yggdrasil, en rojo
    const f = e["proteccion-respaldo-fallido"];
    assert.equal(tablero.tiraRespaldo(f.h, "yggdrasil").at(-1), "critico");
});

test("tablero: los campos de Vör solo cambian la RAM y el uso de CPU de VANAHEIM (HIG-295, HIG-288)", () => {
    // VANAHEIM sin sus dos cifras; lo demás de la tarjeta, y las otras tres, igual
    const resto = (v) => {
        const b = bloquesDe(v), t = v.hosts[2], cuerpo = t.cuerpo(0);
        b.hosts[2] = [t.cabecera, medidas(cuerpo), texto(cuerpo).replace(/\b(RAM|CPU)\b([^%°\d—]{0,20})(—|\d+(,\d)? ?%)/g, "$1$2*")];
        return b;
    };
    let conPi = 0;
    for (const { nombre, r, h } of Object.values(TABLERO())) {
        const sin = structuredClone(r), otro = structuredClone(r);
        delete sin.pia;
        otro.pia = { tunel_up: 0, desvio_activo: 0, equipos: 9 };
        for (const x of [sin.host, ...sin.hosts]) for (const k of ["cpu_pct", "memoria_pct", "actualizacion"]) delete x[k];
        for (const x of sin.hosts) delete x.respaldos;
        for (const x of [otro.host, ...otro.hosts]) Object.assign(x, { cpu_pct: 100, memoria_pct: 100, actualizacion: { ultimo_exito: 1, hace_s: 9e8, resultado: 0 } });
        for (const x of otro.hosts) x.respaldos = [{ nombre: "yggdrasil", ultimo_exito: 1, hace_h: 9999 }];
        assert.notDeepEqual(sin, r, `${nombre}: el escenario lleva los campos nuevos`);
        const vista = resto(tablero.vistaTodo(r, h));
        assert.deepEqual(resto(tablero.vistaTodo(sin, h)), vista, `${nombre}: sin ellos`);
        assert.deepEqual(resto(tablero.vistaTodo(otro, h)), vista, `${nombre}: con otros valores`);
        if (r.hosts.some((x) => x.nombre === "vanaheim")) {
            conPi++;
            const v = (x) => tablero.vistaTodo(x, h).hosts[2];
            assert.deepEqual([ram(v(sin)), usoCpu(v(sin))], [["—"], ["—"]], nombre);
            assert.match(ram(v(otro)) + usoCpu(v(otro)), /^100(,0)? ?%100(,0)? ?%$/, nombre);
        }
    }
    assert.equal(conPi, 8, "los ocho escenarios llevan el Pi");
});

test("tablero: cada bloque se pinta con los ocho escenarios, con su historia, sin ella y sin Mimir, y sus cajas no se mueven (HIG-244)", () => {
    const vistas = [];
    for (const { nombre, r: resumen, h } of Object.values(TABLERO())) {
        // Sin Mimir, Nornas no tiene series: las secciones que salen de ellas van vacías
        const sinMimir = { ...resumen, fuentes: { ...resumen.fuentes, mimir: false }, hogar: { up: null, disponibilidad_30d: null },
            wan: [], servicios: [], hosts: [], host: { thor_hace_s: null, arranque_hace_s: null, cpu_temperatura_c: null, discos: [], fs: [], respaldos: [] } };
        for (const [conH, r, historia] of [["con historia", resumen, h], ["sin historia", resumen, null], ["sin Mimir", sinMimir, h]]) {
            const v = tablero.vistaTodo(r, historia);
            vistas.push({ id: `${nombre} ${conH}`, r, b: bloquesDe(v) });
            for (const [bloque, htmls] of Object.entries(bloquesDe(v))) {
                for (const html of htmls) {
                    const texto = html.replace(/<[^>]*>/g, " ");
                    assert.ok(!/undefined|NaN|\bnull\b|\[object/.test(texto), `${nombre} ${conH}, ${bloque}: ${texto.slice(0, 120)}`);
                }
            }
        }
    }
    assert.equal(vistas.length, 24);
    // Las mismas cajas, y los gráficos con las mismas medidas, en los 24 casos
    const iguales = (que, de) => {
        const primero = de(vistas[0]);
        for (const x of vistas) assert.deepEqual(de(x), primero, `${que}: ${x.id} frente a ${vistas[0].id}`);
    };
    for (let k = 0; k < 4; k++) {
        iguales(`KPI ${k + 1}`, (x) => cajas(x.b.kpi[k]));
        iguales(`KPI ${k + 1}, gráficos`, (x) => medidas(x.b.kpi[k]));
    }
    // MIDGARD, NIDAVELLIR, VANAHEIM y PROTECCIÓN DE DATOS: un sitio fijo para cada cosa, también la línea de SMART cuando está vacía
    for (const [k, nombre] of ["MIDGARD", "NIDAVELLIR", "VANAHEIM", "PROTECCIÓN DE DATOS"].entries()) {
        // NIDAVELLIR en esqueleto no nombra discos (HIG-241): le falta su última línea, el pie, y nada se mueve
        const pie = (x) => (k === 1 && !x.r.fuentes.mimir ? " p.pie-discos" : "");
        iguales(nombre, (x) => cajas(x.b.hosts[k], 3) + pie(x));
        iguales(`${nombre}, gráficos`, (x) => medidas(x.b.hosts[k]));
    }
    assert.match(cajas(vistas[0].b.hosts[0], 3), /div\.discos\(.*\) p\.smart-discos div\.volumenes/, "sin hallazgos, la línea de SMART sigue en su sitio");
    assert.match(leer("../hlidskjalf/tablero.css"), /\.smart-discos \{ margin: 0; height: 18px;/);
    // La matriz de servicios: siempre doce fichas con su tira de 270 × 9
    iguales("servicios", (x) => cajas(x.b.servicios[0]));
    assert.equal(cajas(vistas[0].b.servicios[0]), Array(12).fill("div.servicio").join(" "));
    iguales("servicios, gráficos", (x) => medidas(x.b.servicios[0]));
    // Las WAN: una caída cambia sus dos columnas de velocidad por la caída, en el mismo sitio; el resto no se mueve
    const css = leer("../hlidskjalf/tablero.css");
    assert.match(css, /\.wan \.c4 \{ left: 682px;[^}]*\}/);
    assert.match(css, /\.wan \.caida \{ left: 682px; top: 44px;/);
    assert.match(css, /\.wan \.col \{ top: 44px;/);
    for (let k = 0; k < 2; k++) {
        const normal = (x) => {
            const caida = cajas(x.b.wan[k]).includes("div.caida");
            assert.equal(caida, x.r.fuentes.mimir && x.r.wan[k].up === 0, `${x.id}: WAN ${k + 1}, la caída solo si no responde (y sin Mimir, esqueleto)`);
            return { cajas: cajas(x.b.wan[k]).replace("div.caida", "div.col.c4 div.col.c5"),
                graficos: caida ? medidas(x.b.wan[k]).concat(["154x30", "154x30"]) : medidas(x.b.wan[k]) };
        };
        iguales(`WAN ${k + 1}`, normal);
    }
    assert.ok(vistas.some((x) => x.r.wan[0]?.up === 0) && vistas.some((x) => x.r.wan[0]?.up === 1), "los escenarios tienen la WAN 1 caída y arriba");
    // El Centro de incidentes: su contenido cambia, pero nunca más de tres filas y la línea del resto
    for (const x of vistas) {
        const filas = cajas(x.b.incidentes[0]).split(" ");
        assert.ok(filas.length <= 4 && filas.every((f) => /^(div\.incidente(\.[a-z-]+)*|p\.mas|p\.nota)$/.test(f)), `${x.id}: ${filas}`);
    }
    // La línea de eventos de 24 h: 730 × 12 con historia y sin ella
    iguales("eventos", (x) => medidas(x.b.eventos[0]));
});

// --- La tarjeta VANAHEIM (HIG-288) ---------------------------------------------------------------------
// El Pi, con los datos reales del 2027-01-01
const PI = { nombre: "vanaheim", up: 1, thor_hace_s: 20, arranque_hace_s: 503211, cpu_temperatura_c: 57, discos: [],
    fs: [{ punto: "/", montado: 1, tamano_bytes: 60954116096, libre_bytes: 49909895168 }],
    servicios: ["ssh.service", "yggdrasil-actualizar.timer", "yggdrasil-thor.timer"].map((nombre) => ({ tipo: "unidad", nombre, ok: 1 })),
    respaldos: [], cpu_pct: 0.6, memoria_pct: 23.5, actualizacion: { ultimo_exito: AHORA - 187200, hace_s: 187200, resultado: 1 } };
const NIDA = { nombre: "nidavellir", up: 1, thor_hace_s: 44, arranque_hace_s: 777600, cpu_temperatura_c: 51,
    discos: [{ disco: "sda", lectura_ok: 1, salud: 1, rotacional: 0, temperatura_c: 42 }, { disco: "nvme0n1", lectura_ok: 1, salud: 1, rotacional: 0, temperatura_c: 48 }],
    fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 62 }, { punto: "/srv/medios/nvme", montado: 1, tamano_bytes: 100, libre_bytes: 25 }],
    servicios: [{ tipo: "unidad", nombre: "docker.service", ok: 1 }], respaldos: [], cpu_pct: 88, memoria_pct: 77 };
const ZETA = { nombre: "zeta", up: 1, thor_hace_s: 10, arranque_hace_s: 5 * 86400, discos: [], fs: [], servicios: [] };
const conHosts = (...hosts) => ({ ...base, hosts });
const pi = (cambio = {}, ...h) => tablero.vistaOtroHost(conHosts(NIDA, { ...PI, ...cambio }), h.length ? h[0] : H24, "vanaheim");
const nida = (hosts, h = H24) => tablero.vistaOtroHost(conHosts(...hosts), h, "nidavellir");
const texto = (html) => html.replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim();
const titulo = (v) => /<h3>([^<]*)<\/h3>/.exec(v.cabecera)[1];
const etiquetaEstado = (v) => /<span class="estado ([a-z]+)">● ([^<]*)</.exec(v.cabecera).slice(1);
// Lo que dice la tarjeta de la RAM y del uso de CPU: «—», o una cifra con su «%». La CPU en °C es otra cifra
const ram = (v) => [...texto(v.cuerpo(0)).matchAll(/\bRAM\b[^%\d—]{0,20}(—|\d+(?:,\d)? ?%)/g)].map((m) => m[1]);
const usoCpu = (v) => [...texto(v.cuerpo(0)).matchAll(/\bCPU\b[^%°\d—]{0,20}(—|\d+(?:,\d)? ?%)/g)].map((m) => m[1]);
const sinCifras = (v, msj) => {
    const html = v.cuerpo(0), t = texto(html).replace(/\b24 h\b/g, "");
    assert.doesNotMatch(t, /\d/, `${msj}: ni una cifra; ${t}`);
    assert.ok(!/<polyline|<circle|class="usado"/.test(html), `${msj}: ni líneas ni barras`);
    assert.ok(!verde(html + v.cabecera), `${msj}: nada en verde`);
    for (const e of ["Uptime", "CPU", "Servicios"]) assert.match(t, new RegExp(`\\b${e} —`), `${msj}: ${e} con «—»`);
    assert.match(t, /Raíz —/, `${msj}: su volumen, con «—»`);
    assert.deepEqual(ram(v), ["—"], `${msj}: la RAM, «—»`);
    assert.equal(usoCpu(v).filter((x) => x === "—").length, 2, `${msj}: la temperatura y el uso de CPU, los dos «—»`);
};

test("tablero: 03 son cuatro tarjetas, MIDGARD, NIDAVELLIR, VANAHEIM y PROTECCIÓN DE DATOS, venga como venga el resumen (HIG-288)", () => {
    const orden = ["MIDGARD", "NIDAVELLIR", "VANAHEIM", "PROTECCIÓN DE DATOS"];
    const casos = [[NIDA, PI], [PI, NIDA], [ZETA, PI, NIDA], [NIDA], [PI], []];
    for (const hosts of casos) {
        const r = conHosts(...hosts), de = hosts.map((h) => h.nombre).join(", ") || "ninguno";
        const v = tablero.vistaTodo(r, H24).hosts;
        assert.deepEqual(v.map(titulo), orden, de);
        const plano = (x) => [x.nivel, x.vacio, x.cabecera, x.cuerpo(0)];
        assert.deepEqual(plano(v[1]), plano(tablero.vistaOtroHost(r, H24)), `${de}: sin nombre, nidavellir`);
        assert.deepEqual(plano(v[1]), plano(tablero.vistaOtroHost(r, H24, "nidavellir")), de);
        assert.deepEqual(plano(v[2]), plano(tablero.vistaOtroHost(r, H24, "vanaheim")), de);
    }
    // El orden en `hosts` no cambia nada de lo que se ve
    for (const k of [1, 2]) {
        assert.equal(tablero.vistaTodo(conHosts(PI, NIDA), H24).hosts[k].cuerpo(0), tablero.vistaTodo(conHosts(NIDA, PI), H24).hosts[k].cuerpo(0));
    }
    // En la página, en ese orden, y pintarHosts las pinta todas
    const html = leer("../hlidskjalf/index.html");
    assert.deepEqual([...html.matchAll(/<section id="([a-z0-9-]+)" class="bloque host (h\d)/g)].map((m) => [m[1], m[2]]),
        [["host-1", "h1"], ["host-2", "h2"], ["host-3", "h3"], ["proteccion", "h4"]]);
    assert.match(leer("../hlidskjalf/tablero.js"), /function pintarHosts\(hosts\) \{\s*return \["host-1", "host-2", "host-3", "proteccion"\]\.map\(/);
    // Alineadas con las cuatro KPI
    for (const [i, id] of ["host-1", "host-2", "host-3", "proteccion"].entries()) {
        const k = ["kpi-internet", "kpi-conectividad", "kpi-proteccion", "kpi-servicios"][i];
        assert.deepEqual([RETICULA[id][0], RETICULA[id][2]], [RETICULA[k][0], RETICULA[k][2]], `${id} bajo ${k}`);
    }
});

test("tablero: VANAHEIM enseña lo mismo que NIDAVELLIR: encendido, CPU con su gráfico de 24 h, servicios y volúmenes (HIG-288)", () => {
    const v = pi();
    assert.deepEqual([v.nivel, v.vacio, titulo(v)], ["ok", false, "VANAHEIM"]);
    assert.deepEqual(etiquetaEstado(v), ["ok", "SALUDABLE"]);
    const html = v.cuerpo(0), t = texto(html);
    assert.match(t, /\bUptime 5 d\b/);
    assert.match(t, /\bCPU 57 °C/);
    assert.match(t, /\bServicios 3\b/);
    assert.match(t, /\bRaíz 18 % usado/);
    assert.match(t, /Temperatura CPU · 24 h Ahora/);
    assert.ok(!/Medios|NAS|SSD|HDD/.test(t), "solo lo suyo");
    // Su historia, no la de otro equipo
    assert.ok(linea(html, serie24("cpu_temperatura_c", "vanaheim"), { rango: 10, nivel: "ok" }), "la CPU de 24 h del Pi");
    assert.ok(linea(html, serie24("fs_uso", "vanaheim", "punto", "/"), { rango: 0.1, nivel: "ok" }), "el uso de su disco en 24 h");
    for (const otro of ["nidavellir", "midgard"]) assert.ok(!linea(html, serie24("cpu_temperatura_c", otro), { rango: 10, nivel: "ok" }), `no la de ${otro}`);
    // Y la de NIDAVELLIR sigue siendo la suya
    const n = nida([PI, NIDA]).cuerpo(0);
    assert.ok(linea(n, serie24("cpu_temperatura_c", "nidavellir"), { rango: 10, nivel: "ok" }));
    assert.match(texto(n), /SSD sda 42 °C SSD nvme0n1 48 °C$/, "con la temperatura de sus discos");
});

test("tablero: en VANAHEIM, la RAM y el uso de CPU van donde NIDAVELLIR lleva sus discos; sin dato, «—» y nunca 0 % (HIG-288)", () => {
    const real = pi();
    assert.equal(ram(real).length, 1);
    assert.match(ram(real)[0], /^(24|23,5) ?%$/, "23,5 % de RAM");
    assert.equal(usoCpu(real).length, 1);
    assert.match(usoCpu(real)[0], /^(1|0,6) ?%$/, "0,6 % de CPU");
    const t = texto(real.cuerpo(0));
    assert.ok(t.indexOf("RAM") > t.indexOf("Raíz"), "debajo de sus volúmenes, como el pie de NIDAVELLIR");
    const casos = [[{ memoria_pct: null }, /^—$/, /%$/], [{ cpu_pct: null }, /%$/, /^—$/], [{ memoria_pct: null, cpu_pct: null }, /^—$/, /^—$/],
        [{ memoria_pct: undefined, cpu_pct: undefined }, /^—$/, /^—$/], [{ memoria_pct: 0, cpu_pct: 0 }, /^0(,0)? ?%$/, /^0(,0)? ?%$/],
        [{ memoria_pct: 42, cpu_pct: 7 }, /^42(,0)? ?%$/, /^7(,0)? ?%$/], [{ memoria_pct: 100, cpu_pct: 100 }, /^100(,0)? ?%$/, /^100(,0)? ?%$/]];
    for (const [cambio, deRam, deCpu] of casos) {
        const v = pi(cambio), id = JSON.stringify(cambio);
        assert.equal(ram(v).length, 1, id);
        assert.match(ram(v)[0], deRam, id);
        assert.equal(usoCpu(v).length, 1, id);
        assert.match(usoCpu(v)[0], deCpu, id);
        assert.ok(!/undefined|NaN|null/.test(v.cuerpo(0)), id);
        assert.equal(v.cabecera, real.cabecera, `${id}: no hay umbral de RAM ni de CPU; el estado de la tarjeta no cambia`);
    }
    // Las otras tarjetas no la llevan: NIDAVELLIR tiene sus discos
    assert.ok(!/\bRAM\b|88 %|77 %/.test(texto(nida([NIDA, PI]).cuerpo(0))));
});

test("tablero: VANAHEIM sin respuesta o sin datos lo dice, con «—» en lugar de cifras viejas (HIG-288)", () => {
    for (const [cambio, etiqueta] of [[{ up: 0 }, "NO RESPONDE"], [{ thor_hace_s: null }, "SIN DATOS"],
        [{ up: 0, thor_hace_s: 9000, fs: [], servicios: [], cpu_pct: null, memoria_pct: null, arranque_hace_s: null, cpu_temperatura_c: null }, "NO RESPONDE"]]) {
        const v = pi(cambio);
        assert.deepEqual([v.nivel, v.vacio, titulo(v)], ["critico", false, "VANAHEIM"]);
        assert.deepEqual(etiquetaEstado(v), ["critico", etiqueta]);
        sinCifras(v, etiqueta);
    }
});

test("tablero: si el resumen no trae a Vanaheim, o no hay Mimir, su hueco sale en esqueleto, SIN DATOS y nunca verde (HIG-288)", () => {
    const sinMimir = { ...conHosts(NIDA, PI), fuentes: { mimir: false, gjallarhorn: true } };
    const { hosts, ...sinHosts } = conHosts();
    for (const [id, r] of [["sin el Pi", conHosts(NIDA)], ["con otro equipo", conHosts(NIDA, ZETA)], ["solo otro equipo", conHosts(ZETA)], ["sin hosts", conHosts()],
        ["resumen sin la lista", sinHosts], ["sin Mimir", sinMimir]]) {
        for (const h of [H24, null]) {
            const v = tablero.vistaOtroHost(r, h, "vanaheim");
            assert.deepEqual([v.nivel, v.vacio, titulo(v)], ["nodato", true, "VANAHEIM"], id);
            assert.deepEqual(etiquetaEstado(v), ["nodato", "SIN DATOS"], id);
            sinCifras(v, id);
            assert.ok(!/Medios|Zeta/i.test(v.cuerpo(0)), `${id}: solo lo que se espera del Pi`);
        }
    }
    // Y al revés: sin nidavellir, su hueco no lo ocupa Vanaheim
    const n = nida([PI]);
    assert.deepEqual([n.nivel, n.vacio, titulo(n)], ["nodato", true, "NIDAVELLIR"]);
    assert.ok(!/vanaheim|57|5 d/i.test(texto(n.cuerpo(0))));
});

test("tablero: VANAHEIM con datos viejos, recién arrancado, con un servicio caído, caliente o con el disco casi lleno (HIG-288)", () => {
    const casos = [
        [{ thor_hace_s: 300 }, "ok", "SALUDABLE"], [{ thor_hace_s: 301 }, "aviso", "DATOS DE HACE 5 MIN"], [{ thor_hace_s: 720 }, "aviso", "DATOS DE HACE 12 MIN"],
        [{ arranque_hace_s: 240 }, "aviso", "ARRANCÓ HACE 4 MIN", /Uptime 4 min/], [{ arranque_hace_s: 899 }, "aviso", "ARRANCÓ HACE 14 MIN"], [{ arranque_hace_s: 900 }, "ok", "SALUDABLE", /Uptime 15 min/],
        [{ arranque_hace_s: null }, "ok", "SALUDABLE", /Uptime —/],
        [{ servicios: [{ ...PI.servicios[0], ok: 0 }, ...PI.servicios.slice(1)] }, "critico", "CRÍTICO", /Servicios 2 \/ 3/],
        [{ servicios: [] }, "ok", "SALUDABLE", /Servicios —/],
        [{ cpu_temperatura_c: 80 }, "aviso", "ATENCIÓN", /CPU 80 °C/], [{ cpu_temperatura_c: 90 }, "critico", "CRÍTICO", /CPU 90 °C/],
        [{ cpu_temperatura_c: null }, "ok", "SALUDABLE", /CPU —/],
        [{ fs: [{ ...PI.fs[0], tamano_bytes: 1000, libre_bytes: 100 }] }, "ok", "SALUDABLE", /Raíz 90 % usado/],
        [{ fs: [{ ...PI.fs[0], tamano_bytes: 1000, libre_bytes: 80 }] }, "aviso", "ATENCIÓN", /Raíz 92 % usado/],
        [{ fs: [{ ...PI.fs[0], tamano_bytes: 1000, libre_bytes: 20 }] }, "critico", "CRÍTICO", /Raíz 98 % usado/],
        [{ fs: [{ punto: "/", montado: 0, tamano_bytes: null, libre_bytes: null }] }, "critico", "CRÍTICO", /Raíz — no montado/],
    ];
    for (const [cambio, nivel, etiqueta, dice] of casos) {
        const v = pi(cambio), id = JSON.stringify(cambio);
        assert.equal(v.nivel, nivel, id);
        assert.deepEqual(etiquetaEstado(v), [nivel, etiqueta], id);
        if (dice) assert.match(texto(v.cuerpo(0)), dice, id);
        // Lo mismo que diría NIDAVELLIR en su caso
        const n = nida([{ ...PI, ...cambio, nombre: "nidavellir" }]);
        assert.deepEqual([v.nivel, etiquetaEstado(v)], [n.nivel, etiquetaEstado(n)], `${id}: como NIDAVELLIR`);
    }
    // Con datos viejos se siguen leyendo las cifras, como en NIDAVELLIR: la etiqueta dice de cuándo son
    assert.match(texto(pi({ thor_hace_s: 720 }).cuerpo(0)), /CPU 57 °C/);
    // El texto del servidor se escapa también aquí
    assert.ok(!pi({ fs: [{ ...PI.fs[0], punto: "<b>x" }] }).cuerpo(0).includes("<b>x"));
});

test("tablero: VANAHEIM sin historia conserva sus cifras, con las líneas de «sin historia» (HIG-288)", () => {
    for (const h of [null, undefined, { niveles: {} }]) {
        const v = pi({}, h), html = v.cuerpo(0);
        assert.deepEqual([v.nivel, titulo(v)], ["ok", "VANAHEIM"]);
        assert.equal(texto(html), texto(pi().cuerpo(0)), "las mismas cifras");
        assert.ok(!/<polyline/.test(html));
        assert.match(html, /svg class="spark vacio"/);
        assert.deepEqual(medidas(html), medidas(pi().cuerpo(0)), "y los gráficos, en su sitio");
    }
});

test("tablero: en NIDAVELLIR ya no sale Vanaheim; un equipo sin tarjeta sí, y su estado cuenta (HIG-288)", () => {
    const sola = nida([NIDA]);
    for (const cambio of [{}, { up: 0 }, { thor_hace_s: null }, { thor_hace_s: 720 }, { arranque_hace_s: 240 }]) {
        for (const hosts of [[NIDA, { ...PI, ...cambio }], [{ ...PI, ...cambio }, NIDA]]) {
            const v = nida(hosts);
            assert.deepEqual([v.nivel, v.cabecera, v.cuerpo(0)], [sola.nivel, sola.cabecera, sola.cuerpo(0)],
                `${JSON.stringify(cambio)}: lo del Pi se ve en la suya`);
        }
    }
    // Con el resumen de Nornas, la cabecera sigue contando el Pi
    assert.deepEqual(tablero.estadoGeneral(conHosts(NIDA, { ...PI, up: 0 })), { nivel: "critico", texto: "Vanaheim no responde" });
    // «zeta», un equipo nuevo
    for (const [cambio, nivel, dice] of [[{}, "ok", "encendido 5 d"], [{ up: 0 }, "critico", "NO RESPONDE"], [{ thor_hace_s: 720 }, "aviso", "datos de hace 12 min"]]) {
        for (const hosts of [[NIDA, PI, { ...ZETA, ...cambio }], [{ ...ZETA, ...cambio }, PI, NIDA]]) {
            const v = nida(hosts), t = texto(v.cuerpo(0));
            assert.ok(t.includes(`Zeta: ${dice}`), t);
            assert.ok(!/vanaheim/i.test(t));
            assert.equal(v.nivel, nivel, `${dice}: cuenta en NIDAVELLIR`);
            const p = tablero.vistaOtroHost(conHosts(...hosts), H24, "vanaheim");
            assert.equal(p.nivel, "ok", "y no en VANAHEIM");
            assert.ok(!/zeta/i.test(p.cabecera + p.cuerpo(0)), "sale una sola vez");
        }
    }
});

test("tablero: la línea SMART de MIDGARD dice los tres contadores del caso real de sda (HIG-288)", () => {
    const sda = { disco: "sda", lectura_ok: 1, salud: 1, rotacional: 1, reasignados: 0, no_corregidos: 1375, pendientes: 16, incorregibles: 16,
        errores_cable: 229963, errores_kernel: 0, temperatura_c: 35 };
    const sdb = { disco: "sdb", lectura_ok: 1, salud: 1, rotacional: 0, temperatura_c: 42 };
    const v = tablero.vistaMidgard({ ...base, host: { thor_hace_s: 30, discos: [sda, sdb], fs: [{ punto: "/", montado: 1, tamano_bytes: 100, libre_bytes: 84 }] } }, H24);
    assert.equal(v.nivel, "aviso");
    const smart = /<p class="smart-discos">(.*?)<\/p>/.exec(v.cuerpo(0))[1];
    assert.equal(texto(smart), "HDD sda: 1375 no corregidos · 16 pendientes · 16 incorregibles");
    assert.ok(!/…|\.\.\./.test(smart));
    // Que quepa en 408 px lo mide vista-previa.py con escenarios/vanaheim-sano.json
});

// Cuerpo útil de una tarjeta de 450: 450 − 2 de borde − 2 × 20
const CUERPO_03 = 408;
test("tablero: ningún gráfico de las cuatro tarjetas de 03 es más ancho que su cuerpo, y cada fila cabe en él (HIG-288)", () => {
    const casos = Object.values(TABLERO()).concat(DE_VANAHEIM().map(([, e]) => e))
        .flatMap(({ nombre, r, h }) => [[nombre, r, h], [`${nombre} sin historia`, r, null], [`${nombre} sin Mimir`, { ...r, fuentes: { ...r.fuentes, mimir: false } }, h]]);
    for (const [nombre, r, h] of casos) {
        for (const v of tablero.vistaTodo(r, h).hosts) {
            const html = v.cuerpo(0);
            assert.ok(medidas(html).length, `${nombre}, ${titulo(v)}: tiene gráficos`);
            for (const m of medidas(html)) {
                assert.ok(Number(m.split("x")[0]) > 0 && Number(m.split("x")[0]) <= CUERPO_03, `${nombre}, ${titulo(v)}: gráfico de ${m}`);
            }
        }
    }
});

test("escenarios: el Pi sano, caído y el caso más apretado cumplen el contrato y son lo que dicen (HIG-288)", () => {
    const e = Object.fromEntries(DE_VANAHEIM());
    assert.deepEqual(Object.keys(e), ["vanaheim-sano", "vanaheim-caido", "vanaheim-apretado"]);
    for (const [nombre, { r, h, extra }] of Object.entries(e)) {
        assert.deepEqual(validar(esquemaResumenV2(), r), [], nombre);
        coherenteResumen(r, nombre);
        assert.deepEqual(validar(esquemaHistoria(), h), [], nombre);
        coherenteHistoria(h, nombre);
        assert.doesNotMatch(JSON.stringify(extra), /\b\d{1,3}(\.\d{1,3}){3}\b|\b([0-9a-f]{2}:){5}[0-9a-f]{2}\b/i, `${nombre}: sin direcciones, el repositorio es público`);
        const v = tablero.vistaTodo(r, h).hosts;
        assert.deepEqual(v.map(titulo), ["MIDGARD", "NIDAVELLIR", "VANAHEIM", "PROTECCIÓN DE DATOS"]);
        assert.match(texto(v[0].cuerpo(0)), /1375 no corregidos · 16 pendientes · 16 incorregibles/, `${nombre}: el caso real de sda`);
        for (const x of v) assert.ok(!/undefined|NaN|\bnull\b/.test(texto(x.cabecera + x.cuerpo(0))), nombre);
    }
    const de = (n) => tablero.vistaTodo(e[n].r, e[n].h).hosts;
    assert.deepEqual(etiquetaEstado(de("vanaheim-sano")[2]), ["ok", "SALUDABLE"]);
    assert.deepEqual(etiquetaEstado(de("vanaheim-sano")[1]), ["ok", "SALUDABLE"]);
    assert.deepEqual(etiquetaEstado(de("vanaheim-caido")[2]), ["critico", "NO RESPONDE"]);
    sinCifras(de("vanaheim-caido")[2], "caído");
    assert.deepEqual(etiquetaEstado(de("vanaheim-caido")[1]), ["ok", "SALUDABLE"], "y NIDAVELLIR, como si nada");
    assert.deepEqual(etiquetaEstado(de("vanaheim-apretado")[2]), ["critico", "DATOS DE HACE 12 MIN"]);
    assert.match(texto(de("vanaheim-apretado")[1].cuerpo(0)), /Zeta: NO RESPONDE/);
    // Los dos primeros tienen las mismas cajas: cuando el Pi deja de responder, nada se mueve
    assert.equal(cajas(de("vanaheim-caido")[2].cuerpo(0), 3), cajas(de("vanaheim-sano")[2].cuerpo(0), 3));
    assert.deepEqual(medidas(de("vanaheim-caido")[2].cuerpo(0)), medidas(de("vanaheim-sano")[2].cuerpo(0)));
});

test("vista previa: el medidor mira las cuatro tarjetas de 03 en la misma retícula que estas pruebas (HIG-288)", () => {
    const py = readFileSync(new URL("hlidskjalf/vista-previa.py", RAIZ), "utf8");
    for (const [id, caja] of Object.entries(RETICULA)) assert.ok(py.includes(`"#${id}": [${caja.join(", ")}]`), id);
    const lista = readFileSync(new URL("hlidskjalf/escenarios/vanaheim.lista", RAIZ), "utf8").split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("#"));
    for (const ruta of lista) assert.doesNotThrow(() => JSON.parse(readFileSync(new URL(ruta, RAIZ), "utf8")), ruta);
    assert.deepEqual(lista.slice(0, 3).map((r) => r.split("/").pop()), ["vanaheim-sano.json", "vanaheim-caido.json", "vanaheim-apretado.json"]);
});

// --- Gráficos compartidos (HIG-237) ------------------------------------------------------------------
const etiquetas = (svg, nombre) => (svg.match(new RegExp(`<${nombre}[ >]`, "g")) || []).length;
const clasesDe = (svg, nombre) => [...svg.matchAll(new RegExp(`<${nombre} class="([^"]*)"`, "g"))].map((m) => m[1]);

test("gráficos: la escala no inventa datos; todo cero queda abajo, un valor único en medio y el rango mínimo se respeta", () => {
    const { escala } = tablero;
    assert.equal(escala([]), null);
    assert.equal(escala([null, undefined, NaN, Infinity, "3"]), null, "lo que no es un número finito no cuenta");
    assert.deepEqual(escala([0, 0, 0], { cero: true }), { min: 0, max: 1 }, "todo cero con cero: dominio 0–1, línea abajo");
    assert.deepEqual(escala([5, 9], { cero: true }), { min: 0, max: 9 }, "con cero el eje empieza en 0");
    assert.deepEqual(escala([-2, 3], { cero: true }), { min: -2, max: 3 }, "un negativo baja el mínimo");
    assert.deepEqual(escala([0.1, 0.2], { cero: true, rango: 1 }), { min: 0, max: 1 }, "0,2 % de pérdida no llena el alto");
    assert.deepEqual(escala([12]), { min: 10.8, max: 13.2 }, "un valor único: amplitud del 10 % a cada lado");
    assert.deepEqual(escala([0, 0]), { min: -1, max: 1 }, "todo cero sin cero: en medio");
    assert.deepEqual(escala([20, 20.5], { rango: 10 }), { min: 15.25, max: 25.25 }, "rango mínimo centrado");
    assert.deepEqual(escala([10, 40], { rango: 10 }), { min: 10, max: 40 }, "un rango mayor que el mínimo no se toca");
});

test("gráficos: los tramos se cortan en cada hueco, un punto suelto es un punto y nada se sale del alto", () => {
    const { tramos, escala } = tablero;
    const v = [1, 2, null, 3, null, null, 4, 5];
    const t = tramos(v, 142, 32, escala(v));
    assert.deepEqual(t.map((p) => p.length), [2, 1, 2], "tres tramos: el hueco no se interpola");
    assert.equal(t[0][0][0], 1, "el primer punto tiene medio trazo de margen");
    assert.equal(t[2][1][0], 141, "el último («Ahora») también");
    assert.deepEqual(t[1][0], [61, 16], "3 es el centro de 1–5: en medio del alto, en la posición 3 de 7");
    for (const p of t.flat()) assert.ok(p[1] >= 1 && p[1] <= 31, `y = ${p[1]} dentro del alto con margen`);
    assert.equal(t[0][0][1], 31, "el mínimo, abajo");
    assert.equal(t[2][1][1], 1, "el máximo, arriba");
    assert.deepEqual(tramos([0, 0, 0], 100, 30, escala([0, 0, 0], { cero: true })).flat().map((p) => p[1]), [29, 29, 29],
        "todo cero con cero: pegado abajo");
    assert.deepEqual(tramos([7], 100, 30, escala([7])), [[[99, 15]]], "un solo punto va a «Ahora»");
    assert.deepEqual(tramos([null, null], 100, 30, escala([null, null])), [], "sin datos, sin tramos");
    assert.equal(tramos([50, 200], 100, 30, { min: 0, max: 100 })[0][1][1], 1, "fuera del dominio se recorta al borde");
});

test("gráficos: la sparkline es una línea de 2 px sin ejes; los huecos se ven y sin datos sale la línea de «sin historia»", () => {
    const { sparkline } = tablero;
    const s = sparkline([10, 12, null, 11, null, 13, 14], { ancho: 300, alto: 30 });
    assert.match(s, /^<svg class="spark info" width="300" height="30" viewBox="0 0 300 30" aria-hidden="true">/);
    assert.equal(etiquetas(s, "polyline"), 2);
    assert.equal(etiquetas(s, "circle"), 1, "el 11 suelto entre dos huecos se ve como punto");
    assert.doesNotMatch(s, /style=|<text|<line/, "sin atributos style (CSP), sin texto dentro y sin ejes");
    assert.match(sparkline([1, 2], { ancho: 300, alto: 30, nivel: "critico" }), /class="spark critico"/);
    const vacia = sparkline([null, null, null], { ancho: 300, alto: 30 });
    assert.equal(vacia, '<svg class="spark vacio" width="300" height="30" viewBox="0 0 300 30" aria-hidden="true"><line x1="0" y1="15" x2="300" y2="15"/></svg>');
    assert.equal(sparkline(undefined, { ancho: 300, alto: 30 }), vacia, "sin serie, igual que sin datos");
    const ceros = sparkline([0, 0, 0, 0], { ancho: 300, alto: 30, cero: true });
    assert.match(ceros, /class="spark info"/, "todo cero es un dato: línea, no «sin historia»");
    assert.match(ceros, /points="1,29 100.3,29 199.7,29 299,29"/);
});

test("gráficos: con `unir`, la línea cruza los huecos entre mediciones y cada una lleva su punto, en su hora (HIG-239)", () => {
    const { sparkline } = tablero;
    const v = [null, 10, null, null, 20, null];
    const unida = sparkline(v, { ancho: 100, alto: 30, cero: true, unir: true, puntos: true });
    assert.equal(etiquetas(unida, "polyline"), 1, "una sola línea a través de los huecos");
    assert.match(unida, /points="20.6,15 79.4,1"/, "cada medición en su posición de la rejilla, no repartidas");
    assert.equal(etiquetas(unida, "circle"), 2, "un punto en cada medición");
    const suelta = sparkline(v, { ancho: 100, alto: 30, cero: true });
    assert.equal(etiquetas(suelta, "polyline"), 0, "sin `unir`, un hueco corta: dos puntos sueltos");
    assert.equal(etiquetas(suelta, "circle"), 2);
    assert.equal(etiquetas(sparkline(v, { ancho: 100, alto: 30, cero: true, unir: true }), "circle"), 0, "sin `puntos`, solo la línea");
});

test("gráficos: sparkline y tira se recuerdan por lo que valen sus argumentos, no por quiénes son (HIG-245)", () => {
    const { sparkline, tira } = tablero;
    const o = { ancho: 300, alto: 30 }, v = [10, 12, 11, 13];
    const primera = sparkline(v, o);
    assert.equal(sparkline(v.slice(), { ...o }), primera, "otra copia de los mismos datos dibuja lo mismo");
    v[3] = 30;
    assert.notEqual(sparkline(v, o), primera, "la misma serie, cambiada, se vuelve a dibujar");
    assert.equal(sparkline([10, 12, 11, 13], o), primera);
    // La clave es JSON: NaN, Infinity y undefined pasan a null. Tienen que dibujarse igual que un hueco
    assert.equal(sparkline([1, NaN, 3, Infinity, undefined], o), sparkline([1, null, 3, null, null], o));
    assert.notEqual(tira(["ok", "critico"], { ancho: 100, alto: 8 }), tira(["ok", "ok"], { ancho: 100, alto: 8 }));
    // Pasado el tope de 400, el recuerdo se vacía y vuelve a empezar: sigue dibujando lo mismo
    for (let i = 0; i < 450; i++) sparkline([i, i + 1], o);
    assert.equal(sparkline([10, 12, 11, 13], o), primera);
    const fuente = leer("../hlidskjalf/tablero.js");
    assert.match(fuente, /var RECUERDO = \{\}, RECORDADOS = 0, MAX_RECORDADOS = 400;/);
    assert.match(fuente, /var sparkline = recordado\("sparkline", /);
    assert.match(fuente, /var tira = recordado\("tira", /);
});

test("tablero: el DOM se remienda nodo a nodo y no se reescribe con innerHTML; el desborde se mira una vez (HIG-245)", () => {
    const fuente = leer("../hlidskjalf/tablero.js");
    // El único innerHTML que se asigna es el de la plantilla de remendar(): el documento no se reescribe entero
    const codigo = fuente.split("\n").filter((l) => !/^\s*\/\//.test(l)).join("\n");
    assert.deepEqual([...codigo.matchAll(/(\w+)\.innerHTML = /g)].map((m) => m[1]), ["t"]);
    assert.match(fuente, /if \(pintado\[clave\] !== html\) \{ remendar\(el, html\); pintado\[clave\] = html; \}/);
    assert.match(fuente, /remendar\(el\.querySelector\("\.cuerpo"\), x\[1\]\);/);
    // ajustar(): primero escribe los cuerpos que cambian y después lee el desborde de todos (un layout forzado)
    const ajustar = fuente.slice(fuente.indexOf("function ajustar(lista) {"), fuente.indexOf("function nombrarTapadas(el) {"));
    assert.ok(ajustar.indexOf("remendar(") < ajustar.indexOf("scrollHeight"), "escribe antes de leer");
    assert.equal((ajustar.match(/scrollHeight/g) || []).length, 1);
    assert.match(fuente, /ajustar\(pintarHosts\(v\.hosts\)\.concat\(\[pintarServicios\(v\.servicios\)\]\)\);/);
    // igualar() deja los atributos iguales: el style que pone el pie al ocultar un elemento se quita al remendar
    assert.match(fuente, /if \(!y\.hasAttribute\(n\)\) x\.removeAttribute\(n\);/);
    // Un formateador de números por cantidad de decimales, no uno por llamada
    assert.match(fuente, /var f = FORMATOS\[d\] \|\| \(FORMATOS\[d\] = new Intl\.NumberFormat\(/);
    assert.equal((fuente.match(/new Intl\.NumberFormat/g) || []).length, 1);
});

test("gráficos: cada segmento es ok, aviso, critico o nodato; un hueco nunca sale verde", () => {
    const { segmentos, segBinario, segFraccion } = tablero;
    assert.deepEqual(segmentos([1, 0, null, undefined, NaN, Infinity], segBinario), ["ok", "critico", "nodato", "nodato", "nodato", "nodato"]);
    const uptime = segFraccion(0.999, 0.95);
    assert.deepEqual(segmentos([1, 0.999, 0.98, 0.95, 0.5, 0], uptime), ["ok", "ok", "aviso", "aviso", "critico", "critico"]);
    assert.deepEqual(segmentos([1, 2, 3], (v) => ["verde", "constructor", "toString"][v - 1]), ["nodato", "nodato", "nodato"],
        "un clasificador que devuelve otra cosa no inventa un estado (tampoco uno heredado de Object)");
    assert.deepEqual(segmentos(new Array(31).fill(null), segBinario), new Array(31).fill("nodato"),
        "la tira de respaldos el día del despliegue: 31 huecos");
    assert.deepEqual(segmentos(null, segBinario), []);
});

test("gráficos: la tira llena su ancho exacto con 2 px entre segmentos, para 1, 24, 31 y 48 segmentos", () => {
    const { geometriaTira, tira } = tablero;
    for (const [n, ancho] of [[1, 410], [24, 300], [31, 410], [48, 1046]]) {
        const g = geometriaTira(n, ancho);
        assert.equal(g.length, n);
        assert.equal(g[0].x, 0);
        assert.ok(Math.abs(g[n - 1].x + g[n - 1].ancho - ancho) <= 0.2, `${n} segmentos acaban en ${ancho}`);
        for (let i = 1; i < n; i++) {
            const hueco = g[i].x - (g[i - 1].x + g[i - 1].ancho);
            assert.ok(Math.abs(hueco - 2) <= 0.2, `${n}: hueco ${hueco} entre ${i - 1} y ${i}`);
        }
    }
    assert.deepEqual(geometriaTira(0, 300), []);
    const s = tira(["ok", "aviso", "critico", "nodato", "verde"], { ancho: 108, alto: 8 });
    assert.match(s, /^<svg class="tira" width="108" height="8" viewBox="0 0 108 8" aria-hidden="true">/);
    assert.deepEqual(clasesDe(s, "rect"), ["ok", "aviso", "critico", "nodato", "nodato"]);
    assert.doesNotMatch(s, /style=/);
    assert.match(tira([], { ancho: 108, alto: 8 }), /class="tira vacio"/);
});

test("gráficos: la barra de uso recorta a 0–100 %, sin dato solo enseña la pista y nunca lleva el porcentaje dentro", () => {
    const { barraUso, anchoUsado } = tablero;
    assert.equal(anchoUsado(0.5, 300), 150);
    assert.equal(anchoUsado(1.4, 300), 300);
    assert.equal(anchoUsado(-0.2, 300), 0);
    assert.equal(anchoUsado(null, 300), null);
    assert.equal(anchoUsado(0.123, 300), 36.9);
    const b = barraUso(0.96, "critico", { ancho: 300 });
    assert.match(b, /^<svg class="uso critico" width="300" height="9" viewBox="0 0 300 9" aria-hidden="true">/);
    assert.deepEqual(clasesDe(b, "rect"), ["pista", "usado"]);
    assert.match(b, /<rect class="usado" width="288" height="9" rx="4"\/>/);
    assert.doesNotMatch(b, /<text|%|style=/);
    const sin = barraUso(null, "ok", { ancho: 300 });
    assert.match(sin, /class="uso nodato"/, "sin dato no hereda el nivel: nunca verde");
    assert.deepEqual(clasesDe(sin, "rect"), ["pista"]);
    assert.deepEqual(clasesDe(barraUso(0, "ok", { ancho: 300 }), "rect"), ["pista"], "0 % es dato, pero no hay nada que rellenar");
});

test("gráficos: el CSS colorea cada clase con los tokens del sistema visual", () => {
    const css = leer("../hlidskjalf/tablero.css");
    // Los de las tiras de docs/02-design/hlidskjalf-v2-sistema-visual.md (sección 3), ya validados (sección 4)
    const TOKENS = { "--seg-ok": "#2A7A57", "--seg-atencion": "#EAB54A", "--seg-critico": "#F87171", "--seg-nodato": "#293442" };
    for (const [token, valor] of Object.entries(TOKENS)) assert.ok(css.includes(`${token}: ${valor};`), `${token} = ${valor} en tablero.css`);
    assert.match(css, /--trazo: 2px;/);
    for (const regla of ["svg.spark polyline", "svg.spark circle", "svg.spark.vacio line", "svg.tira .ok", "svg.tira .aviso",
        "svg.tira .critico", "svg.tira .nodato", "svg.uso .pista", "svg.uso .usado"]) {
        assert.ok(css.includes(regla + " {"), `regla ${regla}`);
    }
    assert.match(css, /svg\.tira \.ok \{ fill: var\(--seg-ok\); \}/);
    assert.match(css, /svg\.tira \.nodato \{ fill: var\(--seg-nodato\); \}/);
});

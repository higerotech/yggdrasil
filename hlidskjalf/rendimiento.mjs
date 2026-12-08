#!/usr/bin/env node
// rendimiento.mjs — mide el tablero en la tablet real: memoria, CPU, heap de JS, render y frames (HIG-245).
//
//   node hlidskjalf/rendimiento.mjs muestrear [minutos=365] [cada_min=5] [traza_cada=6]
//   node hlidskjalf/rendimiento.mjs informe
//   node hlidskjalf/rendimiento.mjs recargar
//
// `recargar` recarga la página del tablero por CDP. Hace falta con la app 0.2.0 o anterior, cuya acción RECARGAR no
// recarga (HIG-253); desde la 0.2.1 basta RECARGAR.
// `muestrear` toma una muestra cada `cada_min` minutos durante `minutos` y la añade a
// hlidskjalf/build/rendimiento/muestras.jsonl:
//   - por adb: PSS y RSS (dumpsys meminfo) y CPU (ticks de /proc/<pid>/stat) del proceso de la app, que lleva el
//     compositor del WebView, y del renderer (el sandboxed_process que más CPU gasta);
//   - por CDP (webview_devtools_remote_<pid>): el heap de JS antes y después de forzar una recolección, y los nodos,
//     documentos y oyentes de la página;
//   - en el logcat, cuántas veces sale «process is bad» (el bloqueo del renderer del 06-dic), solo el recuento.
// Cada `traza_cada` muestras (y en la primera) graba 75 s de traza y mide cada refresco: lo que tarda desde que
// llega el resumen o la historia hasta que el hilo principal del renderer queda libre, su tarea más larga y los
// frames que se pierden. El análisis va a trazas.jsonl; la traza entera, a traza-<n>.json, solo con la vista previa.
//
// La URL de la página lleva el token: de /json solo se usan el tipo y el webSocketDebuggerUrl, y de la URL solo se
// mira si es la de la vista previa (puerto 8099). Nada de eso se imprime ni se guarda.
//
// Variables: ADB (ruta de adb), ANDROID_SERIAL (la tablet; con ip:puerto, cada muestra vuelve a conectar),
// REVERSO (el puerto de la vista previa, 8099: cada muestra rehace su `adb reverse`) y PUERTO_CDP (9223).
// Mejor que ip:puerto, el nombre mDNS que da `adb devices` (adb-<serie>-<id>._adb-tls-connect._tcp): el puerto de la
// depuración inalámbrica cambia cada vez que se reactiva, y el servidor de adb vuelve a conectar por ese nombre solo
// (el 2026-12-07 cambió a los 190 min y la prueba con ip:puerto se quedó sin tablet).
// INICIO (ms desde epoch) y N0 continúan una prueba cortada: los minutos siguen contando desde el inicio original y
// la numeración de las muestras sigue, así que no se pisan las trazas.
import { execFileSync } from "node:child_process";
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ADB = process.env.ADB || "adb";
const PAQUETE = "com.higerotech.hlidskjalf";
const PUERTO_CDP = Number(process.env.PUERTO_CDP || 9223);
const TRABAJO = fileURLToPath(new URL("build/rendimiento/", import.meta.url));
const MUESTRAS = TRABAJO + "muestras.jsonl";
const TRAZAS = TRABAJO + "trazas.jsonl";
const TRAZA_S = 75;   // cinco refrescos de resumen y al menos uno de historia
const HZ = 100;       // CLK_TCK de la tablet (getconf CLK_TCK)

const esperar = (ms) => new Promise((ok) => setTimeout(ok, ms));
const adb = (...a) => execFileSync(ADB, a, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"], timeout: 60000 });
const sh = (cmd) => adb("shell", cmd);

// --- adb: procesos, memoria y CPU -----------------------------------------------------------------------------
function pidApp() {
    const p = sh(`pidof ${PAQUETE} || true`).trim();
    return p ? Number(p.split(/\s+/)[0]) : null;
}
function renderers() {
    return sh("ps -A -o PID,NAME | grep sandboxed_process || true").split("\n")
        .map((l) => l.trim().split(/\s+/)).filter((c) => c.length >= 2 && /^\d+$/.test(c[0])).map((c) => Number(c[0]));
}
function ticks(pid) {
    try {
        const s = sh(`cat /proc/${pid}/stat`);
        const c = s.slice(s.lastIndexOf(")") + 2).split(" ");   // el nombre va entre paréntesis y puede tener espacios
        return Number(c[11]) + Number(c[12]);                    // utime + stime (campos 14 y 15)
    } catch { return null; }
}
function memoria(pid) {
    const m = sh(`dumpsys meminfo ${pid}`);
    const pss = /TOTAL PSS:\s+(\d+)/.exec(m), rss = /TOTAL RSS:\s+(\d+)/.exec(m);
    return { pss_kb: pss ? Number(pss[1]) : null, rss_kb: rss ? Number(rss[1]) : null };
}
// El renderer de la página es el sandboxed_process que gasta CPU con cada refresco: se mira 20 s (más que un ciclo)
async function elegirRenderer() {
    const antes = new Map(renderers().map((p) => [p, ticks(p)]));
    await esperar(20000);
    let mejor = null, max = -1;
    for (const [p, t] of antes) {
        const d = (ticks(p) ?? t) - t;
        if (t !== null && d > max) { max = d; mejor = p; }
    }
    return mejor;
}
// La depuración inalámbrica se apaga sola a veces (el 2026-12-07, a los 10 min de prueba) y con ella el
// `adb reverse` de la vista previa: la tablet se queda sin datos. Cada muestra vuelve a conectar y, con REVERSO
// (el puerto de la vista previa), rehace el túnel. Si no se puede, la muestra lleva el error y la prueba sigue.
function asegurarAdb() {
    const serie = process.env.ANDROID_SERIAL || "";
    if (serie.includes(":")) { try { adb("connect", serie); } catch { /* sigue apagada */ } }
    if (process.env.REVERSO) adb("reverse", `tcp:${process.env.REVERSO}`, `tcp:${process.env.REVERSO}`);
}
function procesosMalos() {
    return Number(sh("logcat -d -b main,system | grep -c 'process is bad' || true").trim() || 0);
}

// --- CDP ------------------------------------------------------------------------------------------------------
export async function conectar(app) {
    adb("forward", `tcp:${PUERTO_CDP}`, `localabstract:webview_devtools_remote_${app}`);
    // Con la tablet perdida, un WebSocket que ni abre ni falla deja el bucle de eventos vacío y node sale a mitad
    // de prueba («unsettled top-level await», el 2026-12-07 a los 206 min). Todo lo de CDP tiene plazo y el cierre
    // rechaza lo pendiente: la muestra lleva el error y la prueba sigue.
    const lista = await (await fetch(`http://127.0.0.1:${PUERTO_CDP}/json`, { signal: AbortSignal.timeout(10000) })).json();
    const pagina = lista.find((t) => t.type === "page");
    if (!pagina) throw new Error("el WebView no tiene página");
    let vista = false;
    try { vista = new URL(pagina.url).port === "8099"; } catch { vista = false; }
    const ws = new WebSocket(pagina.webSocketDebuggerUrl);
    await new Promise((ok, mal) => {
        const plazo = setTimeout(() => { ws.close(); mal(new Error("CDP no abre en 10 s")); }, 10000);
        ws.onopen = () => { clearTimeout(plazo); ok(); };
        ws.onerror = () => { clearTimeout(plazo); mal(new Error("CDP no abre")); };
    });
    let id = 0;
    const pendientes = new Map(), oyentes = new Map();
    ws.onclose = () => { for (const { mal } of pendientes.values()) mal(new Error("CDP cerrado")); pendientes.clear(); };
    ws.onmessage = (m) => {
        const d = JSON.parse(m.data);
        if (d.id && pendientes.has(d.id)) {
            const { ok, mal } = pendientes.get(d.id);
            pendientes.delete(d.id);
            d.error ? mal(new Error(d.error.message)) : ok(d.result);
        } else if (d.method && oyentes.has(d.method)) oyentes.get(d.method)(d.params);
    };
    return {
        vista,
        enviar: (method, params = {}) => new Promise((ok, mal) => {
            const n = ++id;
            const plazo = setTimeout(() => { pendientes.delete(n); mal(new Error(`CDP ${method}: sin respuesta en 60 s`)); }, 60000);
            pendientes.set(n, { ok: (v) => { clearTimeout(plazo); ok(v); }, mal: (e) => { clearTimeout(plazo); mal(e); } });
            ws.send(JSON.stringify({ id: n, method, params }));
        }),
        al: (method, fn) => oyentes.set(method, fn),
        cerrar: () => { ws.close(); try { adb("forward", "--remove", `tcp:${PUERTO_CDP}`); } catch { /* ya no está */ } },
    };
}

// El render de cada refresco sin el peso de una traza: se envuelve el fetch de la página y, cuando llega el JSON del
// resumen o de la historia, se mide hasta que el hilo queda libre (el tablero pinta en la misma tarea, con sus
// layouts forzados) y hasta después del frame siguiente (estilo, layout y pintado). Se instala una vez por carga
// de página; cada muestra se lleva lo medido desde la anterior.
const SONDA = `(function () {
  if (!window.__hig245) {
    var reg = window.__hig245 = { r: [] }, orig = window.fetch;
    window.fetch = function (url) {
      return orig.apply(this, arguments).then(function (res) {
        var tipo = /\\/resumen/.test(url) ? "resumen" : /\\/historia/.test(url) ? "historia" : null;
        if (!tipo || !res.ok) return res;
        var json = res.json.bind(res);
        res.json = function () {
          return json().then(function (d) {
            var t0 = performance.now();
            setTimeout(function () {
              var t1 = performance.now();
              requestAnimationFrame(function () { setTimeout(function () {
                reg.r.push({ tipo: tipo, libre_ms: Math.round(t1 - t0), frame_ms: Math.round(performance.now() - t0) });
              }, 0); });
            }, 0);
            return d;
          });
        };
        return res;
      });
    };
  }
  var r = window.__hig245.r; window.__hig245.r = []; return JSON.stringify(r);
})()`;

async function heap(cdp) {
    const sonda = await cdp.enviar("Runtime.evaluate", { expression: SONDA, returnByValue: true });
    const render = JSON.parse(sonda.result?.value || "[]");
    await cdp.enviar("Performance.enable");
    const m = Object.fromEntries((await cdp.enviar("Performance.getMetrics")).metrics.map((x) => [x.name, x.value]));
    await cdp.enviar("Performance.disable");
    await cdp.enviar("HeapProfiler.collectGarbage");
    const gc = await cdp.enviar("Runtime.getHeapUsage");
    return {
        heap_usado: m.JSHeapUsedSize, heap_total: m.JSHeapTotalSize, heap_tras_gc: gc.usedSize,
        nodos: m.Nodes, documentos: m.Documents, oyentes: m.JSEventListeners, layouts: m.LayoutCount, render,
    };
}

async function trazar(cdp, segundos) {
    const eventos = [];
    cdp.al("Tracing.dataCollected", (p) => { for (const e of p.value) eventos.push(e); });
    const fin = new Promise((ok, mal) => {
        const plazo = setTimeout(() => mal(new Error("la traza no se cierra 60 s después de lo previsto")), (segundos + 60) * 1000);
        cdp.al("Tracing.tracingComplete", () => { clearTimeout(plazo); ok(); });
    });
    await cdp.enviar("Tracing.start", {
        transferMode: "ReportEvents",
        traceConfig: {
            recordMode: "recordAsMuchAsPossible",
            includedCategories: ["toplevel", "devtools.timeline", "disabled-by-default-devtools.timeline",
                "disabled-by-default-devtools.timeline.frame", "benchmark", "rail", "cc", "blink"],
        },
    });
    await esperar(segundos * 1000);
    await cdp.enviar("Tracing.end");
    await fin;
    return eventos;
}

// El hilo principal del renderer, sus tareas de primer nivel y, tras cada resumen o historia que llega, la racha de
// tareas hasta que el hilo queda 100 ms libre: eso es lo que cuesta pintar el refresco (script, estilo, layout y
// pintado). Los frames perdidos salen de PipelineReporter (STATE_DROPPED) o, si no hay, de DroppedFrame.
export function analizarTraza(eventos) {
    const hilos = eventos.filter((e) => e.ph === "M" && e.name === "thread_name" && e.args?.name === "CrRendererMain");
    const cuenta = (h) => eventos.filter((e) => e.pid === h.pid && e.tid === h.tid).length;
    const principal = hilos.sort((a, b) => cuenta(b) - cuenta(a))[0];
    if (!principal) return { error: "sin CrRendererMain en la traza" };
    const enHilo = (e) => e.pid === principal.pid && e.tid === principal.tid;
    const tareas = eventos.filter((e) => enHilo(e) && e.ph === "X" && /RunTask/.test(e.name) && typeof e.dur === "number")
        .sort((a, b) => a.ts - b.ts);
    // Solo las de primer nivel: una RunTask dentro de otra no suma dos veces
    const nivel1 = [];
    for (const t of tareas) {
        const ult = nivel1[nivel1.length - 1];
        if (!ult || t.ts >= ult.ts + ult.dur) nivel1.push(t);
    }
    const peticiones = new Map();
    for (const e of eventos) {
        const d = e.args?.data;
        if (e.name === "ResourceSendRequest" && d?.url) {
            const tipo = /\/hlidskjalf\/resumen/.test(d.url) ? "resumen" : /\/hlidskjalf\/historia/.test(d.url) ? "historia" : null;
            if (tipo) peticiones.set(d.requestId, { tipo });
        }
    }
    const refrescos = [];
    for (const e of eventos) {
        const d = e.args?.data;
        if (e.name !== "ResourceFinish" || !peticiones.has(d?.requestId)) continue;
        const desde = e.ts;
        const racha = [];
        for (const t of nivel1) {
            if (t.ts + t.dur < desde) continue;
            if (t.ts > desde + 3e6) break;
            const prev = racha[racha.length - 1];
            if (prev && t.ts - (prev.ts + prev.dur) > 100e3) break;
            if (!prev && t.ts - desde > 100e3) break;
            racha.push(t);
        }
        if (!racha.length) continue;
        const ult = racha[racha.length - 1];
        refrescos.push({
            tipo: peticiones.get(d.requestId).tipo,
            ocupado_ms: Math.round(racha.reduce((s, t) => s + t.dur, 0) / 100) / 10,
            tarea_max_ms: Math.round(Math.max(...racha.map((t) => t.dur)) / 100) / 10,
            hasta_libre_ms: Math.round((ult.ts + ult.dur - desde) / 100) / 10,
        });
    }
    const reporter = eventos.filter((e) => e.name === "PipelineReporter" && e.ph === "b");
    const estado = (e) => e.args?.chrome_frame_reporter?.state;
    const frames = reporter.length
        ? { fuente: "PipelineReporter", total: reporter.length, perdidos: reporter.filter((e) => /DROPPED/.test(estado(e) ?? "")).length }
        : { fuente: "DroppedFrame", total: null, perdidos: eventos.filter((e) => e.name === "DroppedFrame").length };
    const ts = nivel1.map((t) => t.ts);
    const span = ts.length ? (ts[ts.length - 1] - ts[0]) / 1e6 : 0;
    return {
        renderer_pid: principal.pid,
        ocupado_pct: span ? Math.round(nivel1.reduce((s, t) => s + t.dur, 0) / 1e6 / span * 1000) / 10 : null,
        tareas_mas_50ms: nivel1.filter((t) => t.dur > 50e3).length,
        refrescos, frames,
    };
}

// --- muestrear ------------------------------------------------------------------------------------------------
async function muestrear(minutos, cadaMin, trazaCada) {
    mkdirSync(TRABAJO, { recursive: true });
    // INICIO (ms desde epoch) y N0 continúan una prueba cortada: los minutos se cuentan desde el inicio original
    // y la numeración sigue, para no pisar las trazas ni partir la comparación de 1 h y 6 h
    const inicio = Number(process.env.INICIO) || Date.now();
    let app = pidApp(), renderer = await elegirRenderer();
    let previo = null;   // {t, app, renderer} en ticks, para la CPU del intervalo
    for (let n = Number(process.env.N0) || 0; ; n++) {
        const t = Date.now();
        const m = { n, hora: new Date(t).toISOString(), min: Math.round((t - inicio) / 6000) / 10 };
        try {
            asegurarAdb();
            const appAhora = pidApp();
            if (appAhora !== app || !renderers().includes(renderer)) {
                m.cambio = `app ${app}→${appAhora}, renderer ${renderer}→?`;
                app = appAhora;
                renderer = await elegirRenderer();
                previo = null;
            }
            const tk = { t: Date.now(), app: ticks(app), renderer: ticks(renderer) };
            const cpu = (k) => previo && tk[k] !== null && previo[k] !== null
                ? Math.round((tk[k] - previo[k]) / HZ / ((tk.t - previo.t) / 1000) * 1000) / 10 : null;
            m.app = { pid: app, ...memoria(app), cpu_pct: cpu("app") };
            m.renderer = { pid: renderer, ...memoria(renderer), cpu_pct: cpu("renderer") };
            previo = tk;
            m.process_is_bad = procesosMalos();
            const cdp = await conectar(app);
            try {
                m.vista_previa = cdp.vista;
                m.js = await heap(cdp);
                if (trazaCada > 0 && n % trazaCada === 0) {
                    const eventos = await trazar(cdp, TRAZA_S);
                    const a = analizarTraza(eventos);
                    appendFileSync(TRAZAS, JSON.stringify({ n, hora: m.hora, min: m.min, ...a }) + "\n");
                    if (cdp.vista) writeFileSync(TRABAJO + `traza-${n}.json`, JSON.stringify(eventos));
                    // Ni la CPU ni el render de durante la traza cuentan: el trazado los sube. El intervalo siguiente
                    // empieza después
                    previo = { t: Date.now(), app: ticks(app), renderer: ticks(renderer) };
                    await cdp.enviar("Runtime.evaluate", { expression: SONDA, returnByValue: true });
                }
            } finally { cdp.cerrar(); }
        } catch (e) {
            m.error = String(e.message || e);
        }
        appendFileSync(MUESTRAS, JSON.stringify(m) + "\n");
        console.log(`${m.hora} min ${m.min}: renderer ${m.renderer?.pss_kb ?? "?"} kB ${m.renderer?.cpu_pct ?? "-"} % · ` +
            `app ${m.app?.pss_kb ?? "?"} kB ${m.app?.cpu_pct ?? "-"} % · heap ${m.js ? Math.round(m.js.heap_tras_gc / 1024) : "?"} kB tras GC` +
            `${m.error ? " · ERROR " + m.error : ""}`);
        if (Date.now() - inicio >= minutos * 60000) break;
        await esperar(Math.max(0, t + cadaMin * 60000 - Date.now()));
    }
}

// --- informe --------------------------------------------------------------------------------------------------
function informe() {
    const leer = (f) => existsSync(f) ? readFileSync(f, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l)) : [];
    const ms = leer(MUESTRAS).filter((m) => m.js), ts = leer(TRAZAS);
    if (!ms.length) { console.log("sin muestras"); return 1; }
    const kb = (b) => Math.round(b / 1024);
    console.log("min     renderer PSS  app PSS   CPU rend/app %   heap tras GC  nodos  docs  process is bad");
    for (const m of ms) {
        console.log(`${String(m.min).padStart(6)}  ${String(m.renderer.pss_kb).padStart(9)} kB ${String(m.app.pss_kb).padStart(7)} kB ` +
            `${String(m.renderer.cpu_pct ?? "-").padStart(7)} / ${String(m.app.cpu_pct ?? "-").padEnd(5)} ${String(kb(m.js.heap_tras_gc)).padStart(9)} kB ` +
            `${String(m.js.nodos).padStart(6)} ${String(m.js.documentos).padStart(5)}  ${m.process_is_bad}${m.cambio ? "  " + m.cambio : ""}`);
    }
    const cerca = (min) => ms.reduce((a, b) => Math.abs(b.min - min) < Math.abs(a.min - min) ? b : a);
    const h1 = cerca(60), h6 = cerca(Math.min(355, ms[ms.length - 1].min));
    const dif = (a, b) => Math.round((b - a) / a * 1000) / 10;
    console.log(`\nheap tras GC: ${kb(h1.js.heap_tras_gc)} kB a los ${h1.min} min, ${kb(h6.js.heap_tras_gc)} kB a los ${h6.min} min (${dif(h1.js.heap_tras_gc, h6.js.heap_tras_gc)} %)`);
    console.log(`renderer PSS: ${h1.renderer.pss_kb} kB → ${h6.renderer.pss_kb} kB (${dif(h1.renderer.pss_kb, h6.renderer.pss_kb)} %); ` +
        `app PSS: ${h1.app.pss_kb} kB → ${h6.app.pss_kb} kB (${dif(h1.app.pss_kb, h6.app.pss_kb)} %)`);
    const cpus = ms.map((m) => m.renderer.cpu_pct).filter((x) => x !== null), apps = ms.map((m) => m.app.cpu_pct).filter((x) => x !== null);
    const media = (xs) => Math.round(xs.reduce((s, x) => s + x, 0) / xs.length * 10) / 10;
    console.log(`CPU (% de un núcleo, media de intervalos de 5 min): renderer ${media(cpus)} (máx ${Math.max(...cpus)}), app ${media(apps)} (máx ${Math.max(...apps)})`);
    const rs = ts.flatMap((t) => t.refrescos || []);
    for (const tipo of ["resumen", "historia"]) {
        const xs = rs.filter((r) => r.tipo === tipo);
        if (!xs.length) continue;
        const o = xs.map((r) => r.ocupado_ms).sort((a, b) => a - b), mx = xs.map((r) => r.tarea_max_ms);
        console.log(`render del ${tipo} (${xs.length} refrescos): ocupado mediana ${o[Math.floor(o.length / 2)]} ms, máx ${o[o.length - 1]} ms; tarea más larga ${Math.max(...mx)} ms`);
    }
    const fr = ts.map((t) => t.frames).filter(Boolean);
    console.log(`frames perdidos en ${fr.length} trazas de ${TRAZA_S} s: ${fr.map((f) => f.perdidos + (f.total ? "/" + f.total : "")).join(", ")} (${fr[0]?.fuente})`);
    console.log(`process is bad en el logcat: ${ms[ms.length - 1].process_is_bad}`);
    return 0;
}

// Solo como programa: importado (para un perfil o una prueba), no hace nada
const principal = process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
const [orden, ...args] = principal ? process.argv.slice(2) : ["modulo"];
if (orden === "modulo") {
    // importado
} else if (orden === "muestrear") {
    await muestrear(Number(args[0] || 365), Number(args[1] || 5), Number(args[2] ?? 6));
} else if (orden === "recargar") {
    // Recarga de verdad la página del tablero (Page.reload por CDP). La acción RECARGAR de la app 0.2.0 o anterior no
    // lo hace mientras la URL no cambie (HIG-253): Chromium lo trata como una navegación dentro del mismo documento
    const cdp = await conectar(pidApp());
    await cdp.enviar("Page.reload", {});
    cdp.cerrar();
    console.log("tablero recargado");
    process.exit(0);
} else if (orden === "informe") {
    process.exit(informe());
} else if (orden === "analizar") {
    // Vuelve a analizar una traza guardada: node rendimiento.mjs analizar build/rendimiento/traza-0.json
    console.log(JSON.stringify(analizarTraza(JSON.parse(readFileSync(args[0], "utf8"))), null, 1));
} else {
    console.log(readFileSync(fileURLToPath(import.meta.url), "utf8").split("\n").slice(1, 20).map((l) => l.replace(/^\/\/ ?/, "")).join("\n"));
    process.exit(2);
}

#!/usr/bin/env python3
"""vista-previa.py: sirve el tablero en desarrollo para probarlo en la tablet real.

La tablet llega al PC por `adb reverse` (lo monta vista-previa.sh). El servidor arma la página
igual que deploy/nornas/generar-flujo.py, con CSS y JS en línea y la CSP por hash, a partir de
deploy/nornas/hlidskjalf/ tal como está en disco, y le añade un medidor. A los 4 s de pintar, el
medidor compara cada bloque con la retícula de la V2 y dice qué queda recortado, solapado o fuera, y
qué texto no llega al contraste WCAG AA (HIG-246; el esqueleto atenuado es una excepción decidida). En las
cuatro tarjetas de 03 (HIG-288) mide además cada texto y cada gráfico: el informe falla si uno se corta, se pisa
con otro o baja de 12 px, y si una tarjeta no está en su sitio.

    GET  /hlidskjalf/          la página, con el medidor
    GET  /hlidskjalf/resumen   el escenario elegido (hlidskjalf/escenarios/*.json, o un JSON propio)
    GET  /hlidskjalf/historia  la historia del escenario: su campo `_historia` (ruta relativa al escenario, o
                               null para responder 503 y ver las tiras en gris) o, sin él, la historia de la
                               maqueta (deploy/nornas/tests/fixtures/historia-v1-maqueta.json)
    POST /medida               lo que mide la página; va a build/vista-previa/medidas.jsonl

El escenario se elige con `vista-previa.sh probar <fichero>`, que escribe su ruta en
build/vista-previa/escenario y el servidor lo relee en cada petición. Las alertas, los incidentes,
los avisos y los hallazgos conservan su antigüedad: todo «desde» y «hasta» se desplaza lo mismo que
«generado» hasta ahora, y las marcas de la historia, lo mismo que su `generado_en`. Un escenario con
`"_sin_conexion": true` (escenarios/sin-conexion.json) corta la conexión sin responder, como una
tablet que pierde la red: la página pinta SIN DATOS y «Sin conexión», en gris. Con `"_corte_s": N`
(escenarios/tablero-sin-conexion.json), responde los N primeros segundos desde que se elige el escenario y
después corta: la página tiene datos, los pierde y al minuto los atenúa. `"_medir_s": N` retrasa la medida a
N s de cargar la página (4 por defecto), para medir ese estado. Con `"_espera": {"estado": …, "atenuado": …}`,
el informe falla si la cabecera no llega a ese estado (lo que mide: el texto de la pastilla, la frescura y si la
página está atenuada).

Para medir el rendimiento (HIG-245, rendimiento.mjs): con `"_rotar"` (una lista de rutas relativas a la raíz, o la
ruta de un fichero como tablero.lista), cada resumen es el escenario siguiente de la lista, sin los que cortan la
conexión (escenarios/rendimiento-peor.json: todo el tablero cambia cada 15 s). Con `"_variar": true`, cada resumen
mueve lo que en producción se mueve entre dos resúmenes: latencias, edad de Thor, temperatura de CPU, espacio libre
y los tiempos que crecen (escenarios/rendimiento-real.json, sobre la maqueta).

Cada respuesta lleva `X-Vista-Previa`, el SHA-256 de este fichero: vista-previa.sh se niega a probar contra un
servidor que no sea este (en Windows, un vista-previa.py viejo puede seguir escuchando en el puerto, 2026-12-07).

    python3 hlidskjalf/vista-previa.py [puerto]        # 8099 por defecto
    python3 hlidskjalf/vista-previa.py --informe        # resume la última medida; sale con 1 si algo se pierde
"""
import hashlib
import json
import os
import random
import sys
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

AQUI = Path(__file__).resolve().parent
PAGINA = AQUI.parent / "deploy" / "nornas" / "hlidskjalf"
# La misma página que el flujo de Nornas: la arma compilar.py, con Inter y la CSP por hash
sys.dont_write_bytecode = True   # sin __pycache__ junto a la página
sys.path.insert(0, str(PAGINA))
import compilar  # noqa: E402
TRABAJO = AQUI / "build" / "vista-previa"
VERSION = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()[:16]

# Mide en el WebView de la tablet, en px de maqueta: la posición de cada bloque frente a la retícula
MEDIDOR = """
(function () {
  // Retícula de docs/02-design/hlidskjalf-v2-sistema-visual.md, en px de maqueta: [x, y, ancho, alto]
  var RETICULA = {
    "#cabecera": [0, 0, 1920, 88], "#pastilla": [700, 16, 575, 54],
    "#kpi-internet": [24, 108, 450, 132], "#kpi-conectividad": [498, 108, 450, 132],
    "#kpi-proteccion": [972, 108, 450, 132], "#kpi-servicios": [1446, 108, 450, 132],
    "#wan-1": [24, 296, 1086, 188], "#wan-2": [24, 500, 1086, 188], ".incidentes": [1134, 296, 762, 392],
    "#host-1": [24, 744, 450, 250], "#host-2": [498, 744, 450, 250], "#host-3": [972, 744, 450, 250], "#proteccion": [1446, 744, 450, 250],
    "#servicios": [24, 1014, 1872, 162]
  };
  // Las cuatro tarjetas de 03, en su orden (HIG-288)
  var TARJETAS = { "#host-1": "MIDGARD", "#host-2": "NIDAVELLIR", "#host-3": "VANAHEIM", "#proteccion": "PROTECCIÓN DE DATOS" };
  var LETRA_MIN = 12;   // la más pequeña del sistema visual
  function texto(e) { return e.textContent.replace(/\\s+/g, " ").trim().slice(0, 60); }
  function medir() {
    var z = innerWidth / 1920;
    var caja = function (e) {
      var r = e.getBoundingClientRect();
      return { x: Math.round(r.left / z), y: Math.round(r.top / z), w: Math.round(r.width / z), h: Math.round(r.height / z) };
    };
    var visible = function (e) { var r = e.getBoundingClientRect(); return r.width > 0 && getComputedStyle(e).visibility !== "hidden"; };
    var out = { vw: innerWidth, vh: innerHeight, zoom: z, tablero: caja(document.getElementById("tablero")),
      bloques: [], recortes: [], anchos: [], solapes: [], fuera: [], pies: [], tarjetas: [] };
    Object.keys(RETICULA).forEach(function (sel) {
      var b = document.querySelector(sel), e = RETICULA[sel], c;
      if (!b) { out.bloques.push({ bloque: sel, esperado: e, medido: null }); return; }
      c = caja(b);
      out.bloques.push({ bloque: sel, esperado: e, medido: [c.x, c.y, c.w, c.h] });
      Array.prototype.forEach.call(b.querySelectorAll(".incidente, .mas, .servicio, .col, .caida, .pie, .chips, .eventos, .valor, .sub, .vol, .pie-discos, .cpu-24h, .fafnir, .respaldo, .otros-respaldos"), function (f) {
        if (!visible(f)) return;
        var fc = caja(f);
        var abajo = fc.y + fc.h - (c.y + c.h), derecha = fc.x + fc.w - (c.x + c.w);
        if (abajo > 1 || derecha > 1) out.recortes.push({ bloque: sel, elemento: texto(f), abajo: abajo, derecha: derecha });
      });
    });
    // Lo que se corta a lo ancho con puntos suspensivos: no es un fallo de la retícula, pero se pierde texto
    Array.prototype.forEach.call(document.querySelectorAll(".incidente > *, .servicio b, .servicio small, .kpi .sub, .kpi .valor, #estado, #contadores, #frescura, #fecha, .col .valor, .ocultas, .disco > small, .vol > span, .vol > b, .pie-discos, .smart-discos, .fafnir > small, .respaldo > small, .otros-respaldos"), function (e) {
      if (visible(e) && e.scrollWidth > e.clientWidth + 1) out.anchos.push({ elemento: texto(e), px: Math.round((e.scrollWidth - e.clientWidth) / z) });
    });
    // Hermanos que se pisan dentro de la cabecera y de las tarjetas WAN (todo va en posición absoluta)
    Array.prototype.forEach.call(document.querySelectorAll("#cabecera, .wan"), function (p) {
      var hijos = Array.prototype.filter.call(p.children, function (e) { return visible(e) && e.textContent.trim(); });
      for (var i = 0; i < hijos.length; i++) for (var j = i + 1; j < hijos.length; j++) {
        var a = hijos[i].getBoundingClientRect(), b = hijos[j].getBoundingClientRect();
        if (a.left < b.right - 1 && b.left < a.right - 1 && a.top < b.bottom - 1 && b.top < a.bottom - 1)
          out.solapes.push({ en: p.id || p.className, a: texto(hijos[i]), b: texto(hijos[j]) });
      }
    });
    // Las tarjetas de 03 (HIG-288): cada texto y cada gráfico, entero y sin pisar a otro. Se mide el texto de verdad (Range),
    // no su caja: así se ve lo que tapan los puntos suspensivos o un overflow, se llame como se llame su clase. En vertical
    // se admiten 3 px de recorte y 4 de solape: la caja de la letra mide más que su interlineado, y la línea de la CPU entra
    // 2 px en su eje.
    Object.keys(TARJETAS).forEach(function (sel) {
      var t = document.querySelector(sel), titulo = t && t.querySelector("h3"), cuerpo = t && t.querySelector(".cuerpo"), pie = t && t.querySelector(".ocultas");
      var falla = function (que, x) { out.tarjetas.push({ bloque: sel, que: que, elemento: x }); };
      if (!t) { falla("no está en la página", TARJETAS[sel]); return; }
      if (!titulo || texto(titulo) !== TARJETAS[sel]) falla("otro título en su sitio, se esperaba " + TARJETAS[sel], titulo ? texto(titulo) : "");
      if (!cuerpo || !cuerpo.textContent.trim()) falla("sin cuerpo", "");
      if (pie && !pie.hidden) falla("no cabe todo", texto(pie));
      var piezas = [], w = document.createTreeWalker(t, NodeFilter.SHOW_TEXT), n;
      while ((n = w.nextNode())) {
        var el = n.parentElement;
        if (!n.textContent.trim() || el.closest("[hidden], svg")) continue;
        var rango = document.createRange();
        rango.selectNodeContents(n);
        var nombre = n.textContent.replace(/\\s+/g, " ").trim().slice(0, 80), px = parseFloat(getComputedStyle(el).fontSize);
        if (!visible(el)) falla("oculto", nombre);
        if (px < LETRA_MIN) falla("letra de " + px + " px, menos de " + LETRA_MIN, nombre);
        piezas.push({ nombre: nombre, el: el, r: rango.getBoundingClientRect() });
      }
      Array.prototype.forEach.call(t.querySelectorAll("svg"), function (s) {
        if (!s.closest("[hidden]")) piezas.push({ nombre: "gráfico " + (s.getAttribute("class") || ""), el: s, r: s.getBoundingClientRect() });
      });
      // Con puntos suspensivos basta que sobre 1 px, aunque sea un margen, para que «…» se coma la última letra
      Array.prototype.forEach.call(t.querySelectorAll("*"), function (e) {
        if (visible(e) && !e.closest("[hidden], svg") && getComputedStyle(e).textOverflow === "ellipsis" && e.scrollWidth > e.clientWidth)
          falla("acaba en puntos suspensivos", e.textContent.trim());
      });
      piezas.forEach(function (p) {
        for (var e = p.el; e; e = e === t ? null : e.parentElement) {
          if (e !== t && getComputedStyle(e).overflow === "visible") continue;
          var c = e.getBoundingClientRect();
          var ancho = Math.max(p.r.right - c.right, c.left - p.r.left) / z, alto = Math.max(p.r.bottom - c.bottom, c.top - p.r.top) / z;
          if (ancho > 1 || alto > 3) { falla("recortado " + Math.round(Math.max(ancho, alto)) + " px", p.nombre); break; }
        }
      });
      for (var i = 0; i < piezas.length; i++) for (var j = i + 1; j < piezas.length; j++) {
        var a = piezas[i].r, b = piezas[j].r;
        if (Math.min(a.right, b.right) - Math.max(a.left, b.left) > z && Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 4 * z)
          falla("se pisan", piezas[i].nombre + " / " + piezas[j].nombre);
      }
    });
    Array.prototype.forEach.call(document.querySelectorAll(".bloque, .seccion, #cabecera"), function (e) {
      var r = e.getBoundingClientRect();
      if (r.bottom > innerHeight + 1 || r.right > innerWidth + 1) out.fuera.push(texto(e));
    });
    Array.prototype.forEach.call(document.querySelectorAll(".ocultas"), function (e) { if (!e.hidden) out.pies.push(e.textContent); });
    // Contraste WCAG de cada texto visible (HIG-246): su color con la opacidad acumulada de sus antecesores, sobre el
    // fondo efectivo y, si un antecesor lleva grayscale(1) (datos viejos), los dos en gris. AA: 4,5:1, o 3:1 desde 24 px,
    // o desde 18,66 px en negrita. El esqueleto (.bloque.vacio) es una excepción decidida: no lleva datos y se atenúa a
    // propósito; se cuenta aparte.
    out.contraste = { textos: 0, esqueleto: 0, peor: null, fallos: [] };
    (function () {
      var rgba = function (s) {
        var m = s.match(/[0-9.]+/g) || [];
        return { r: +m[0] || 0, g: +m[1] || 0, b: +m[2] || 0, a: m[3] === undefined ? 1 : +m[3] };
      };
      var lin = function (c) { c /= 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); };
      var lum = function (c) { return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b); };
      var mezcla = function (f, b, a) { return { r: f.r * a + b.r * (1 - a), g: f.g * a + b.g * (1 - a), b: f.b * a + b.b * (1 - a) }; };
      var gris = function (c) { var y = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b; return { r: y, g: y, b: y }; };
      var vistos = [], w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), n;
      while ((n = w.nextNode())) {
        var el = n.parentElement;
        if (!n.textContent.trim() || !el || vistos.indexOf(el) >= 0 || !visible(el) || el.closest("[hidden], svg, script, style")) continue;
        vistos.push(el);
        if (el.closest(".bloque.vacio")) { out.contraste.esqueleto++; continue; }
        var capas = [], opaco = false, o = 1, enGris = false;
        for (var e = el; e; e = e.parentElement) {
          var cs = getComputedStyle(e);
          o *= +cs.opacity;
          if (cs.filter.indexOf("grayscale(1)") >= 0) enGris = true;
          var c = rgba(cs.backgroundColor);
          if (!opaco && c.a > 0) { capas.push(c); opaco = c.a >= 1; }
        }
        var fondo = { r: 9, g: 14, b: 21 };
        for (var i = capas.length - 1; i >= 0; i--) fondo = mezcla(capas[i], fondo, capas[i].a);
        var st = getComputedStyle(el), t = rgba(st.color), frente = mezcla(t, fondo, t.a * o);
        if (enGris) { frente = gris(frente); fondo = gris(fondo); }
        var L1 = lum(frente), L2 = lum(fondo), ratio = (Math.max(L1, L2) + 0.05) / (Math.min(L1, L2) + 0.05);
        var px = parseFloat(st.fontSize), peso = parseInt(st.fontWeight, 10) || 400;
        var minimo = px >= 24 || (px >= 18.66 && peso >= 700) ? 3 : 4.5;
        var fila = { texto: texto(el), ratio: Math.round(ratio * 100) / 100, minimo: minimo, px: px };
        out.contraste.textos++;
        if (!out.contraste.peor || ratio / minimo < out.contraste.peor.ratio / out.contraste.peor.minimo) out.contraste.peor = fila;
        if (ratio < minimo) out.contraste.fallos.push(fila);
      }
    })();
    // El estado de la cabecera, para comprobar el `_espera` del escenario
    out.cabecera = { estado: texto(document.getElementById("estado")), frescura: texto(document.getElementById("frescura")),
      atenuado: document.body.classList.contains("viejo") };
    // Inter embebida (HIG-230): el estado de su @font-face, y lo que tardó la primera carga
    // FontFaceSet es un conjunto, no un array: se recorre con su forEach
    out.inter = [];
    document.fonts.forEach(function (f) { if (f.family.replace(/["']/g, "") === "Inter") out.inter.push(f.status); });
    var nav = performance.getEntriesByType("navigation")[0];
    var fcp = performance.getEntriesByType("paint").filter(function (p) { return p.name === "first-contentful-paint"; })[0];
    out.carga = { html_bytes: nav ? nav.decodedBodySize : null, dom_ms: nav ? Math.round(nav.domContentLoadedEventEnd) : null,
      load_ms: nav ? Math.round(nav.loadEventEnd) : null, fcp_ms: fcp ? Math.round(fcp.startTime) : null };
    var enviar = function () { fetch("/medida", { method: "POST", body: JSON.stringify(out) }); };
    if (typeof navigator.getBattery !== "function") { out.bateria = null; enviar(); return; }
    navigator.getBattery().then(function (b) { out.bateria = { nivel: b.level, cargando: b.charging }; enviar(); }, enviar);
  }
  setTimeout(medir, MEDIR_MS);
})();
"""


def pagina():
    """La página con el medidor, que mide a los `_medir_s` del escenario elegido (4 s si no lo dice)."""
    try:
        segundos = float(escenario_crudo().get("_medir_s") or 4)
    except (OSError, ValueError):
        segundos = 4
    return compilar.pagina(scripts_extra=(MEDIDOR.replace("MEDIR_MS", str(int(segundos * 1000))),))


def desplazar_fechas(x, delta):
    """Desplaza `delta` segundos toda fecha ISO de un campo `desde` o `hasta`, a cualquier profundidad: las
    alertas del v1 y los incidentes, alertas, impactos, avisos y silencios del v2."""
    if isinstance(x, list):
        for v in x:
            desplazar_fechas(v, delta)
    elif isinstance(x, dict):
        for k, v in x.items():
            if k in ("desde", "hasta") and isinstance(v, str):
                try:
                    t = datetime.fromisoformat(v.replace("Z", "+00:00")).timestamp() + delta
                    x[k] = datetime.fromtimestamp(t, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
                except ValueError:
                    pass
            else:
                desplazar_fechas(v, delta)


def escenario_crudo():
    return json.loads(Path((TRABAJO / "escenario").read_text(encoding="utf-8").strip()).read_text(encoding="utf-8"))


def cortado(r):
    """True si el escenario quiere la conexión cortada ahora: siempre (`_sin_conexion`) o pasados sus `_corte_s`
    desde que se eligió (la fecha del fichero build/vista-previa/escenario)."""
    if r.get("_sin_conexion"):
        return True
    corte = r.get("_corte_s")
    return isinstance(corte, (int, float)) and time.time() - (TRABAJO / "escenario").stat().st_mtime > corte


TURNO = {"i": -1}
TURNO_CERROJO = threading.Lock()


def de_turno(r, ruta, avanzar):
    """Con `"_rotar"`, el escenario de turno y su ruta; el turno avanza con cada resumen. `_rotar` es una lista de
    rutas relativas a la raíz del repositorio, o la ruta (relativa al escenario) de un fichero con una por línea,
    como tablero.lista. Los que cortan la conexión no entran: la rotación es para medir el tablero pintando sin
    parar (HIG-245). Sin `_rotar`, el mismo escenario."""
    if not r.get("_rotar"):
        return r, ruta
    raiz = AQUI.parent
    lista = r["_rotar"] if isinstance(r["_rotar"], list) else (ruta.parent / r["_rotar"]).read_text(encoding="utf-8").splitlines()
    rutas = [raiz / x.strip() for x in lista if x.strip() and not x.strip().startswith("#")]
    leidos = [(json.loads(p.read_text(encoding="utf-8")), p) for p in rutas]
    leidos = [(e, p) for e, p in leidos if not e.get("_sin_conexion") and "_corte_s" not in e]
    with TURNO_CERROJO:
        if avanzar or TURNO["i"] < 0:
            TURNO["i"] += 1
        return leidos[TURNO["i"] % len(leidos)]


INICIO = time.time()


def variar(r):
    """Lo que en producción cambia de un resumen al siguiente (HIG-245): la latencia de cada WAN, la edad de las
    métricas de Thor, la temperatura de CPU y el espacio libre de cada host, y el tiempo desde la última medición
    y desde el arranque, que crecen. Así el tablero repinta lo que repintaría con datos reales."""
    pasado = int(time.time() - INICIO)
    for w in r.get("wan") or []:
        if isinstance(w.get("latencia_p95_ms"), (int, float)):
            w["latencia_p95_ms"] = max(1, w["latencia_p95_ms"] + random.randint(-4, 4))
        if isinstance(w.get("medicion_hace_s"), (int, float)):
            w["medicion_hace_s"] += pasado % 3600
    for h in [r.get("host") or {}] + list(r.get("hosts") or []):
        if isinstance(h.get("thor_hace_s"), (int, float)):
            h["thor_hace_s"] = random.randint(5, 59)
        for k in ("arranque_hace_s",):
            if isinstance(h.get(k), (int, float)):
                h[k] += pasado
        if isinstance(h.get("cpu_temperatura_c"), (int, float)):
            h["cpu_temperatura_c"] += random.randint(-1, 1)
        for f in h.get("fs") or []:
            if isinstance(f.get("libre_bytes"), (int, float)):
                f["libre_bytes"] -= random.randint(0, 2 * 10**9)


def escenario(avanzar=False):
    """El escenario que se sirve ahora, con sus fechas al día, y su ruta (para resolver su `_historia`). Con
    `"_variar": true`, además cambian las cifras que cambian en producción (variar)."""
    ruta = Path((TRABAJO / "escenario").read_text(encoding="utf-8").strip())
    elegido = json.loads(ruta.read_text(encoding="utf-8"))
    r, ruta = de_turno(elegido, ruta, avanzar)
    if elegido.get("_variar"):
        variar(r)
    ahora = int(time.time())
    desplazar_fechas(r, ahora - int(r.get("generado") or ahora))
    r["generado"] = ahora
    return r, ruta


def historia_al_dia(h):
    """La historia, con sus marcas (generado_en, inicio de cada nivel, inicio y fin de cada evento) desplazadas
    hasta ahora: los eventos de 24 h y las horas desde el último incidente se ven como en producción."""
    if not isinstance(h, dict) or not isinstance(h.get("generado_en"), (int, float)):
        return h
    delta = int(time.time()) - int(h["generado_en"])
    h["generado_en"] += delta
    for n in (h.get("niveles") or {}).values():
        for k in ("generado_en", "inicio"):
            if isinstance(n.get(k), (int, float)):
                n[k] += delta
        for e in n.get("eventos") or []:
            for k in ("inicio", "fin"):
                if isinstance(e.get(k), (int, float)):
                    e[k] += delta
    return h


HISTORIA_MAQUETA = AQUI.parent / "deploy" / "nornas" / "tests" / "fixtures" / "historia-v1-maqueta.json"


def historia(r, ruta):
    """La historia del escenario `r` (leído de `ruta`), o None si el escenario la quiere caída (`_historia` a null)."""
    if "_historia" not in r:
        return historia_al_dia(json.loads(HISTORIA_MAQUETA.read_text(encoding="utf-8")))
    if r["_historia"] is None:
        return None
    return historia_al_dia(json.loads((ruta.parent / r["_historia"]).read_text(encoding="utf-8")))


class Servidor(ThreadingHTTPServer):
    # En Windows, SO_REUSEADDR deja a un segundo proceso escuchar en el mismo puerto sin error, y
    # las peticiones siguen yendo al primero: una vista previa vieja contestaría por la nueva.
    allow_reuse_address = os.name != "nt"


class Manejador(BaseHTTPRequestHandler):
    def responder(self, codigo, cuerpo, tipo, extra=None):
        datos = cuerpo.encode("utf-8")
        self.send_response(codigo)
        self.send_header("Content-Type", tipo)
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Vista-Previa", VERSION)
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(datos)))
        self.end_headers()
        self.wfile.write(datos)

    def do_GET(self):
        ruta = self.path.split("?")[0]
        try:
            if ruta in ("/hlidskjalf", "/hlidskjalf/"):
                html, csp = pagina()
                self.responder(200, html, "text/html; charset=utf-8", {"Content-Security-Policy": csp})
            elif ruta == "/hlidskjalf/resumen":
                r, _ = escenario(avanzar=True)
                if cortado(r):
                    self.close_connection = True   # sin respuesta: el fetch de la página falla con TypeError
                    return
                self.responder(200, json.dumps(r, ensure_ascii=False), "application/json")
            elif ruta == "/hlidskjalf/historia":
                r, ruta_r = escenario()
                if cortado(r):
                    self.close_connection = True
                    return
                h = historia(r, ruta_r)
                if h is None:
                    self.responder(503, json.dumps({"error": "historia caída (escenario)"}), "application/json")
                else:
                    self.responder(200, json.dumps(h, ensure_ascii=False), "application/json")
            else:
                self.send_error(404)
        except (OSError, ValueError, AssertionError) as e:
            # El tablero enseña `error` en la cabecera: así se ve en la tablet qué falla
            self.responder(500, json.dumps({"error": f"vista previa: {e}"}, ensure_ascii=False), "application/json")

    def do_POST(self):
        datos = self.rfile.read(int(self.headers.get("Content-Length", 0))).decode("utf-8")
        with open(TRABAJO / "medidas.jsonl", "a", encoding="utf-8") as f:
            f.write(json.dumps({"hora": time.strftime("%H:%M:%S"), "escenario": (TRABAJO / "escenario").read_text(encoding="utf-8").strip(),
                                "medida": json.loads(datos)}, ensure_ascii=False) + "\n")
        self.responder(200, "{}", "application/json")

    def log_message(self, *a):
        pass


def informe():
    lineas = (TRABAJO / "medidas.jsonl").read_text(encoding="utf-8").splitlines()
    m = json.loads(lineas[-1])
    d = m["medida"]
    print(f"{m['hora']} {Path(m['escenario']).name}  pantalla {d['vw']}x{d['vh']}  zoom {d['zoom']:.4f}  batería {d.get('bateria')}")
    saltos = []
    for b in d["bloques"]:
        dif = max(abs(x - y) for x, y in zip(b["esperado"], b["medido"])) if b["medido"] else 9999
        marca = "" if dif <= 1 else f"  SALTO: esperado {b['esperado']}"
        if marca:
            saltos.append(b["bloque"])
        print(f"  {b['bloque']:20} {b['medido']}{marca}")
    print(f"  Inter: {d.get('inter')}  carga: {d.get('carga')}")
    if d.get("inter") != ["loaded"]:
        saltos.append("Inter no cargó")
    for p in d["pies"]:
        print("  pie:", p)
    cab = d.get("cabecera") or {}
    print(f"  cabecera: {cab.get('estado')} · {cab.get('frescura')}{' · atenuada' if cab.get('atenuado') else ''}")
    espera = json.loads(Path(m["escenario"]).read_text(encoding="utf-8")).get("_espera") or {}
    no_llega = [f"{k}: se esperaba {v!r} y hay {cab.get(k)!r}" for k, v in espera.items() if cab.get(k) != v]
    for x in d["anchos"]:
        print(f"  cortado a lo ancho ({x['px']} px): {x['elemento']}")
    con = d.get("contraste") or {}
    if con:
        peor = con.get("peor") or {}
        print(f"  contraste: {con.get('textos')} textos, {len(con.get('fallos', []))} por debajo de AA; el más justo, "
              f"{peor.get('texto')!r} con {peor.get('ratio')}:1 (mín {peor.get('minimo')}); {con.get('esqueleto')} en esqueleto (excepción)")
    perdidas = ([("salto", x) for x in saltos] + [("cabecera", x) for x in no_llega] + [("recortado", x) for x in d["recortes"]] +
                [("tarjeta", f"{x['bloque']}: {x['que']}: {x['elemento']}") for x in d["tarjetas"]] +
                [("solapado", x) for x in d["solapes"]] + [("fuera", x) for x in d["fuera"]] +
                [("contraste", x) for x in con.get("fallos", [])])
    for tipo, x in perdidas:
        print(f"  {tipo}: {x}")
    print("  retícula exacta; nada recortado, solapado ni fuera de la pantalla; todo el texto con contraste AA" if not perdidas
          else f"  {len(perdidas)} problemas")
    return 1 if perdidas else 0

if __name__ == "__main__":
    if sys.argv[1:2] == ["--informe"]:
        sys.exit(informe())
    TRABAJO.mkdir(parents=True, exist_ok=True)
    puerto = int(sys.argv[1]) if len(sys.argv) > 1 else 8099
    print(f"vista previa en http://127.0.0.1:{puerto}/hlidskjalf/ (fuente: {PAGINA})", flush=True)
    Servidor(("127.0.0.1", puerto), Manejador).serve_forever()

"""sonda.py — las peticiones de prueba-puerta.sh y prueba-aguante.sh. Corre dentro de los contenedores cliente,
solo con la biblioteca estándar, y habla por sockets: las peticiones raras (rutas sin normalizar, cabeceras repetidas,
contrabando) tienen que salir byte a byte como están escritas, y un cliente HTTP las arreglaría antes de enviarlas.

Cada orden escribe una línea por comprobación («ok» o «FALLO») y sale con 1 si alguna falla.
"""
import gzip
import json
import re
import socket
import sys
import threading
import time
import urllib.parse
import zlib
from pathlib import Path

CRLF = b"\r\n"
FALLOS = 0
CERROJO = threading.Lock()


def dice(bien, texto):
    global FALLOS
    with CERROJO:
        print(("ok    " if bien else "FALLO ") + texto, flush=True)
        if not bien:
            FALLOS += 1
    return bien


# --- HTTP a mano ------------------------------------------------------------------------------------------------------

def pide(ip, puerto, crudo, plazo=15.0, lento=False, calla=None):
    """Envía los bytes tal cual y devuelve todo lo que conteste hasta que cierre. None = no hubo conexión. Con `calla`,
    deja de leer si tras una respuesta pasan esos segundos sin nada más (conexiones que se quedan abiertas)."""
    try:
        s = socket.create_connection((ip, puerto), timeout=5)
    except OSError:
        return None
    with s:
        s.settimeout(plazo)
        try:
            s.sendall(crudo)
        except OSError:
            pass                      # la puerta puede cortar a mitad de un cuerpo que no acepta: se lee lo que haya
        if lento:
            time.sleep(1.5)           # la respuesta grande no cabe en los búferes: la puerta tiene que guardarla
        partes = []
        fin = time.monotonic() + plazo
        while time.monotonic() < fin:
            try:
                b = s.recv(65536)
            except OSError:
                break
            if not b:
                break
            partes.append(b)
            if calla:
                s.settimeout(calla)
        return b"".join(partes)


def arma(metodo, destino, cabeceras=(), cuerpo=None, host="puerta", version="HTTP/1.1", cierra=True):
    """Una petición. `destino` va sin tocar; `cabeceras` son pares o líneas ya hechas (bytes)."""
    lineas = [f"{metodo} {destino} {version}".encode("latin-1")]
    if host is not None:
        lineas.append(f"Host: {host}".encode())
    for c in cabeceras:
        lineas.append(c if isinstance(c, bytes) else f"{c[0]}: {c[1]}".encode("latin-1"))
    if cuerpo is not None:
        lineas.append(f"Content-Length: {len(cuerpo)}".encode())
    if cierra:
        lineas.append(b"Connection: close")
    return CRLF.join(lineas) + CRLF + CRLF + (cuerpo or b"")


def estados(respuesta):
    return [int(x) for x in re.findall(rb"HTTP/1\.[01] (\d{3})", respuesta or b"")]


def cuerpo_de(respuesta):
    """El cuerpo de una única respuesta, deshaciendo chunked."""
    cab, _, cuerpo = (respuesta or b"").partition(CRLF + CRLF)
    if re.search(rb"(?i)transfer-encoding:\s*chunked", cab):
        salida = b""
        while cuerpo:
            tam, _, cuerpo = cuerpo.partition(CRLF)
            n = int(tam.split(b";")[0] or b"0", 16)
            if n == 0:
                break
            salida += cuerpo[:n]
            cuerpo = cuerpo[n + 2:]
        return salida
    return cuerpo


def primero(respuesta):
    e = estados(respuesta)
    return e[0] if e else None


def insiste(ip, puerto, crudo, **kw):
    """Como pide, pero un 429 se reintenta: esta prueba no mira el límite y no debe depender de cómo se cuente."""
    r = None
    for _ in range(40):
        r = pide(ip, puerto, crudo, **kw)
        if 429 not in estados(r):
            break
        time.sleep(0.25)
    return r


def consulta(expr="up", ruta="/api/v1/query", **extra):
    return ruta + "?" + urllib.parse.urlencode({"query": expr, **extra})


def lote_de(lineas):
    ahora = time.time_ns()
    valores = [[str(ahora + i), x] for i, x in enumerate(lineas)]
    return json.dumps({"streams": [{"stream": {"host": "vanaheim", "servicio": "prueba", "clase": "interna"},
                                    "values": valores}]}).encode()


JSON_ = ("Content-Type", "application/json")
FORM = ("Content-Type", "application/x-www-form-urlencoded")
PUSH = "/loki/api/v1/push"


def envio(cuerpo=None, cabeceras=(), destino=PUSH):
    return arma("POST", destino, [JSON_, *cabeceras], cuerpo if cuerpo is not None else lote_de(["linea"]))


# --- Juicios ----------------------------------------------------------------------------------------------------------

def prohibido(ip, puerto, nombre, crudo):
    """Bien formada pero no permitida: un 403 y nada más."""
    e = estados(insiste(ip, puerto, crudo))
    dice(e == [403], f"{nombre} -> 403" if e == [403] else f"{nombre}: se esperaba 403 y dio {e or 'nada'}")


def rechazado(ip, puerto, nombre, crudo):
    """Malformada: cualquier 4xx o 501/505, o que cierre sin contestar. Ni éxito ni error de quien está detrás."""
    r = insiste(ip, puerto, crudo, plazo=3)
    e = estados(r)
    bien = r is not None and all(400 <= x < 500 or x in (501, 505) for x in e)
    dice(bien, f"{nombre} -> {e or 'cierra sin contestar'}" + ("" if bien else ": tenía que rechazarse"))


def contrabando(ip, puerto, nombre, crudo):
    """Una petición permitida con otra escondida: como mucho, un éxito (la de fuera). Que la escondida no llegó lo
    remata la orden `compara`, con los contadores del propio Mimir y del propio Loki."""
    r = insiste(ip, puerto, crudo, plazo=3, calla=0.6)
    e = estados(r)
    exitos = [x for x in e if x < 400]
    bien = r is not None and len(exitos) <= 1 and not any(x in (101, 502, 504) for x in e)
    dice(bien, f"{nombre} -> {e or 'cierra sin contestar'}" + ("" if bien else ": puede haber pasado la escondida"))


# --- Órdenes ----------------------------------------------------------------------------------------------------------

def abre(ip, *puertos):
    """Espera a que la puerta escuche."""
    fin = time.monotonic() + 20
    for p in map(int, puertos):
        while True:
            try:
                socket.create_connection((ip, p), timeout=1).close()
                break
            except OSError:
                if time.monotonic() > fin:
                    dice(False, f"en 20 s nadie escucha en el {p} de la puerta")
                    return
                time.sleep(0.2)


def sin_nadie_detras(ip):
    """Mimir y Loki no existen todavía: la puerta contesta, y lo que contesta es que no están."""
    for puerto, crudo, que in ((9090, arma("GET", consulta()), "la consulta"), (3101, envio(), "el envío")):
        t = time.monotonic()
        e = estados(pide(ip, puerto, crudo, plazo=20))
        t = time.monotonic() - t
        dice(e in ([502], [503], [504]) and t <= 12,
             f"sin nadie detrás, {que} del Pi da {e or 'nada'} en {t:.1f} s (se espera 502, 503 o 504 en 12 s)")


def listos(mimir, loki):
    """Espera a los servicios de verdad, sin pasar por la puerta."""
    fin = time.monotonic() + 60
    for nombre, prueba in (
            ("Mimir", lambda: primero(pide(mimir, 9090, arma("GET", "/-/ready"), 2)) == 200),
            ("Loki", lambda: primero(pide(loki, 3100, envio(lote_de(["espera"])), 5)) == 204)):
        while not prueba():
            if time.monotonic() > fin:
                dice(False, f"ENTORNO: {nombre} no estuvo listo en 60 s")
                return
            time.sleep(0.3)


def sirve(ip, segundos, motivo):
    """El Pi vuelve a poder consultar y enviar en ese plazo."""
    segundos = float(segundos)
    inicio = time.monotonic()
    for puerto, crudo, quiere, que in ((9090, arma("GET", consulta()), 200, "las consultas"), (3101, envio(), 204, "los envíos")):
        e = None
        while time.monotonic() - inicio < segundos:
            e = primero(pide(ip, puerto, crudo, plazo=12))
            if e == quiere:
                break
            time.sleep(0.5)
        t = time.monotonic() - inicio
        dice(e == quiere, f"{motivo}: {que} pasan en {t:.1f} s" if e == quiere
             else f"{motivo}: en {segundos:.0f} s {que} no pasan (última respuesta: {e})")


def permitido(ip, t):
    """Una respuesta grande leída despacio, y las cabeceras de origen."""
    destino = consulta("prueba:casa", "/api/v1/query_range", start=int(t) - 10999, end=t, step="1")
    r = insiste(ip, 9090, arma("GET", destino), plazo=30, lento=True)
    n = 0
    try:
        n = sum(len(x["values"]) for x in json.loads(cuerpo_de(r))["data"]["result"])
    except (ValueError, KeyError):
        pass
    dice(primero(r) == 200 and n == 88000,
         f"GET /api/v1/query_range trae entera una respuesta de {len(r or b'') // 1024} KB leída despacio "
         f"({n} de 88000 muestras)")

    r = insiste(ip, 9090, arma("GET", consulta(), [("X-Forwarded-For", "192.0.2.171"), ("X-Real-IP", "192.0.2.171")]))
    dice(primero(r) == 200, f"las cabeceras de origen tampoco dejan fuera al Pi ({primero(r)})")


# --- Qué consultas pasan ----------------------------------------------------------------------------------------------

def datos(ip, destino):
    """El estado y las series que contesta, en un orden fijo."""
    r = insiste(ip, 9090, arma("GET", destino), plazo=30)
    try:
        return primero(r), sorted(json.dumps(x, sort_keys=True) for x in json.loads(cuerpo_de(r))["data"]["result"])
    except (ValueError, KeyError, TypeError):
        return primero(r), []


# Uno por serie de prueba:casa (los pone escenario.py)
VALORES = ["b", "x y", "x+y", "a_b", "a.b:9115", "http://a/b~c-d", "uno,dos, tres", "0"]


def permitidas(ip, mimir, t):
    """Las consultas sencillas pasan y llegan enteras: por la puerta sale lo mismo que preguntando a Mimir en claro."""
    def igual(nombre, cola, clara, ruta="/api/v1/query", **extra):
        """`cola` va en la URL tal cual; `clara` es la misma consulta, escrita sin adornos, directa a Mimir."""
        e, vino = datos(ip, f"{ruta}?{cola}")
        _, hay = datos(mimir, consulta(clara, ruta, **(extra or {"time": t})))
        dice(e == 200 and hay and vino == hay, f"pasa {nombre}" if e == 200 and hay and vino == hay
             else f"{nombre}: {cola} -> {e} con {len(vino)} series; Mimir da {len(hay)} a {clara}")

    def codifica(q, todo=False):
        return "".join(c if c.isalnum() else f"%{ord(c):02X}" for c in q) if todo else urllib.parse.quote(q)

    una = 'prueba:casa{valor="b",sala="a"}'
    formas = [("una métrica sola", "prueba:casa", "prueba:casa"), ("con llaves vacías", "prueba:casa{}", "prueba:casa"),
              ("con una etiqueta", 'prueba:casa{valor="b"}', 'prueba:casa{valor="b"}'), ("con dos", una, una)]
    for f in ("rate", "increase", "avg_over_time", "max_over_time", "min_over_time"):
        formas.append((f, f"{f}({una}[1h])", f"{f}({una}[1h])"))
    for v in ("60m", "30m", "5m", "1s", "90s", "999s", "1000s", "1800s", "3599s", "3600s"):
        formas.append((f"ventana de {v}", f"max_over_time(prueba:casa[{v}])", f"max_over_time(prueba:casa[{v}])"))
    formas.append(("función sin etiquetas y con llaves", "rate(prueba:casa{}[5m])", "rate(prueba:casa[5m])"))
    for nombre, q, clara in formas:
        igual(f"{nombre}, signos tal cual", f"query={q}&time={t}", clara)
        igual(f"{nombre}, signos con %", f"query={codifica(q, True)}&time={t}", clara)
    igual("con % en minúsculas", f"query={codifica(una, True).lower()}&time={t}", una)
    for v in VALORES:
        q = f'prueba:casa{{valor="{v}"}}'
        igual(f"el valor «{v}»", f"query={codifica(q)}&time={t}", q)
    igual("un + suelto en un valor, que es un espacio", f'query=prueba:casa{{valor="x+y"}}&time={t}', 'prueba:casa{valor="x y"}')
    for e in ("+", "%20"):
        q = f'prueba:casa{{{e}valor{e}={e}"b"{e},{e}sala{e}={e}"a"{e}}}'
        igual(f"espacios ({e}) entre las etiquetas", f"query={q}&time={t}", una)
        igual(f"espacios ({e}) dentro del paréntesis", f"query=max_over_time({e}{una}[5m]{e})&time={t}", f"max_over_time({una}[5m])")
    # Parámetros, en cualquier orden
    fecha = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(int(t)))
    igual("time antes de query", f"time={t}&query=prueba:casa", "prueba:casa")
    igual("timeout y time en medio", f"timeout=5s&query=prueba:casa&time={t}", "prueba:casa")
    igual("time con fecha", f"query=prueba:casa&time={fecha}", "prueba:casa")
    igual("time con fecha codificada", f"query=prueba:casa&time={codifica(fecha)}", "prueba:casa")
    rango = {"start": int(t) - 3600, "end": int(t), "step": "15s"}
    for orden in (("start", "end", "step"), ("step", "end", "start")):
        antes = "&".join(f"{k}={rango[k]}" for k in orden)
        for cola in (f"query=rate({una}[5m])&{antes}", f"{antes}&query=rate({una}[5m])&timeout=9s"):
            igual("query_range, " + cola.replace(una, "…"), cola, f"rate({una}[5m])", "/api/v1/query_range", **rango)


def prohibidas(ip, mimir):
    """Todo lo demás, 403, y sin llegar a Mimir: su cuenta de consultas no se mueve. Corre sin nadie más preguntando."""
    una = 'up{job="mimir"}'
    grupos = {
        "operadores": ["up+up", "up + up", "up - 1", "2*up", "up % 2", "up^2", "-up", "+up", "up>0", "up == 1", "up > bool 0",
                       "up and up", "up or up", "up unless up", "up*on(job)up", "up/ignoring(job)group_left()up", "(up)",
                       f"{una} or {una}", f"rate({una}[5m])/rate({una}[5m])", "rate(up[5m])*60", "up,up", "up up", "up;up"],
        "comparaciones de etiquetas": ['up{job=~"m.*"}', 'up{job=~"mimir"}', 'up{job!="x"}', 'up{job!~"x"}',
                                       'up{job="mimir",instance=~".+"}', 'up{instance!="",job="mimir"}',
                                       'up{job="a" or job="b"}', 'rate(up{job=~".+"}[5m])', 'up{job=="mimir"}'],
        "subconsultas": ["up[5m:1m]", "max_over_time(up[1h:1s])", "max_over_time(up[1h:])", "rate(up[5m:15s])",
                         "max_over_time(rate(up[5m])[1h:1m])"],
        "offset y @": ["up offset 5m", "up offset -5m", "rate(up[5m] offset 1h)", "up @ 0", "up@end()", "rate(up[5m] @ 0)"],
        "otras funciones": [f"{f}(up[5m])" for f in (
            "irate", "delta", "idelta", "deriv", "changes", "resets", "count_over_time", "sum_over_time", "last_over_time",
            "stddev_over_time", "stdvar_over_time", "present_over_time", "absent_over_time", "mad_over_time", "RATE", "ratex",
            "xrate", "max_over_timex")] + [f"{f}(up)" for f in (
                "absent", "sort", "sort_desc", "abs", "ceil", "exp", "timestamp", "scalar", "rate", "max_over_time", "histogram_sum")]
        + ["quantile_over_time(0.9,up[5m])", "predict_linear(up[1h],3600)", "histogram_quantile(0.9,up)", "round(up,5)",
           'label_replace(up,"a","$1","job","(.*)")', 'label_join(up,"a","-","job")', "vector(1)", "time()", "pi()", "rate()",
           "clamp(up,0,1)", "rate(up[5m],1)", "rate(up[5m])[5m]"],
        "funciones anidadas y agregaciones": [
            "sum(up)", "avg(up)", "count(up)", "max(up)", "min(up)", "group(up)", "topk(5,up)", "bottomk(5,up)", "quantile(0.9,up)",
            'count_values("a",up)', "sum by (job) (up)", "sum(up) by (job)", "sum without (job) (rate(up[5m]))",
            "sum(rate(up[5m]))", "rate(rate(up[5m]))", "avg_over_time(sum(up)[5m:])", "max_over_time((up)[5m:])", "rate((up[5m]))"],
        "literales": ["1", "1+1", "0x10", "1e9", ".5", '"texto"', "'texto'", "5m"],
        "sin nombre de métrica": ["{}", '{job="mimir"}', '{__name__="up"}', '{__name__=~".+"}', 'rate({job="mimir"}[5m])',
                                  'rate([5m])'],
        "ventanas": ["up[5m]", "up[1h]"] + [f"max_over_time(up[{v}])" for v in (
            "61m", "2h", "10h", "90m", "100m", "1d", "1w", "1y", "3601s", "3610s", "3700s", "4000s",
            "9999s", "36000s", "99999s", "0s", "3600001ms", "1h1s", "1h1m", "60m1s", "1h1ms", "4000",
            "0x1000", "1e4", "", "-5m", "1h]offset 1h[", "1h][1h")],
        "comillas y escapes": ["up{job='mimir'}", "up{job=`mimir`}", 'up{job="mi\\"mir"}', 'up{job="\\x6dimir"}', 'up{job="a\\\\"}',
                               'up{job="mimir}', "up{job=mimir}", 'up{job="mimir"', 'up{"job"="mimir"}', 'up{job="a"job="b"}',
                               'up{job="mimir"}}', "up{job}", 'up{job="a"b"}', 'up{1a="b"}', "1up", "a-b", "a.b"],
    }
    colas = []           # (título, cola de la URL)
    for grupo, exprs in grupos.items():
        for x in exprs:
            colas.append((f"{grupo}: {x}", "query=" + urllib.parse.quote(x, safe="")))
            tal_cual = x.replace("%", "%25").replace(" ", "+")
            if "+" not in x and '"' not in x.replace('="', "").replace('",', "").replace('"}', ""):
                colas.append((f"{grupo}: {x}, tal cual", "query=" + tal_cual))
    for x in ("%75p", "u%70", "%55p", "r%61te(up[5m])", "rate(%75p[5m])", "rate(up[5%6d])", "up{j%6fb=%22mimir%22}",
              "up{job=%22mimi%72%22}", "up{job=%22mi%6Dir%22}", "up{job=%22%4Dimir%22}", "%73um(up)", "up%20%6fr%20up"):
        colas.append((f"letras codificadas: {x}", "query=" + x))
    for x in ("up%00", "up%0D%0AX:%20y", "up{job=%22a%00%22}", "up{job=%22a%0A%22}", "up{job=%22a%25%22}", "up{job=%22a%26%22}",
              "up{job=%22a%C3%B1%22}", "up{job=%22a%2%22}", "up%2", "up%2B1", "up%26query=vector(1)", "%2575p"):
        colas.append((f"caracteres de fuera de la lista: {x}", "query=" + x))
    # Largas: que tampoco atasquen a quien las mira
    colas += [("7000 espacios y basura", "query=up" + "+" * 7000 + "!"), ("7000 letras y basura", "query=" + "a" * 7000 + "!"),
              ("300 etiquetas y basura", "query=up{" + ",".join(f'e{i}="{"x" * 12}"' for i in range(300)) + "}!")]
    malo = "query=vector(1)"
    for x in ("", "query", "query=", "query=+", "time=1", "query=up&query=up", f"query=up&{malo}", f"{malo}&query=up", f"query=up&time=1&{malo}",
              "QUERY=up", "Query=up", f"QUERY=up&{malo}", "query=up&QUERY=vector(1)", "query=up&Query=up", "quer%79=vector(1)&query=up",
              "query=up&quer%79=vector(1)", "%71uery=up", "query[]=up", "query%5B%5D=up", "xquery=up", "query=up;query=vector(1)",
              "query=up&x=1", "x=1&query=up", "query=up&limit=1", "query=up&stats=all", "query=up&lookback_delta=1y",
              "query=up&match[]=up", "query=up&TIME=1", "query=up&start", "query=up?query=vector(1)", f"?{malo}", f"query=up&time=1;{malo}"):
        colas.append((f"parámetros: ?{x}", x))

    # Lo que mira la puerta tiene que ser lo que recibe Mimir. Un `#` sin codificar corta la dirección para muchos programas,
    # y para PromQL abre un comentario hasta el salto de línea: lo de detrás se ejecuta y nadie lo ha mirado.
    otra = "or+vector(1)"
    almohadillas = [
        f"query=up#%0a{otra}", f"query=up#%0A{otra}", f"query=up#x%0a{otra}", f"query=up+#%0a{otra}", f"query=up{{}}#%0a{otra}",
        f"query=up{{job=%22mimir%22}}#%0a{otra}", f'query=up{{job="mimir"}}#%0a{otra}', f"query=rate(up[5m])#%0a{otra}",
        "query=max_over_time(up[1h])#%0a*2", "query=rate(up[5m]#%0a+offset+1h)", "query=up#%0a[1h:1s]", "query=up#", "query=up##",
        "query=up#comentario", f"query=up%23%0a{otra}", f"query=up%23x%0D%0A{otra}", f"query=up#%0a{otra}&time=1",
        f"time=1&query=up#%0a{otra}", f"query=up&time=1#%0a{otra}", f"query=up#&{malo}", f"query=up&time=1#&{malo}",
        f"query=up&timeout=5s#&{malo}", "query=up#&query=up", f"time=1#&query=up#%0a{otra}", "time=1#&query=up", f"time=1#&{malo}",
        "start=1#&end=2&query=up", "#query=up", "#&query=up", f"#&{malo}", f"&#{malo}", "#=1&query=up", "query#=up", "que#ry=up",
        "query=#up", f"query=#%0a{otra}", "query=%23%0avector(1)", f"query=up?#%0a{otra}", f"query=up#?{malo}",
        f"query=up#%0a{otra}#%0a{otra}", f"query=up%0a{otra}", f"query=up%0d{otra}", f"query=up%09{otra}", f"query=up%0b{otra}",
        f"query=up;{malo}", f"query=up%3B{malo}", f"query=up&;{malo}", f"query=up&%{malo}", f"query=up&%zz=1&{malo}",
        f"query=up&=1&{malo}", f"query=up&&{malo}", f"query=up%26{malo}", f"query=up&time=1%26{malo}%zz", "query=up\\", "query=up|up"]
    colas += [(f"distinto para la puerta y para Mimir: ?{x}", x) for x in almohadillas]

    antes = sum(cuentas_mimir(mimir).values())
    rutas = [(t, f"/api/v1/query?{c}") for t, c in colas]
    rutas += [(f"query_range, {t}", f"/api/v1/query_range?{c}&start=1&end=2&step=1") for t, c in colas if c]
    rutas += [(f"query_range con los tiempos delante, {t}", f"/api/v1/query_range?start=1&end=2&step=1&{c}") for t, c in colas if "#" in c]
    # El corte, en la propia ruta, y con la dirección entera
    rutas += [(d, d) for d in (f"/api/v1/query#?{malo}", f"/api/v1/query#&{malo}", "/api/v1/query#?query=up", "/api/v1/query?#query=up",
                               f"/api/v1/query%23?{malo}", f"/#/api/v1/query?{malo}", "/api/v1/query_range#/../query?query=up",
                               f"http://mimir:9090/api/v1/query?query=up#%0a{otra}", f"http://mimir:9090/api/v1/query?{malo}")]
    vistas, fin = [], time.monotonic() + 40           # si pasan, van a 5 por segundo: con unas cuantas basta

    def tanda(i):
        for t, d in rutas[i::8]:
            if time.monotonic() < fin:
                vistas.append((t, estados(insiste(ip, 9090, arma("GET", d)))))

    en_paralelo(8, tanda)
    # Espacios y controles sin codificar, un byte nulo o un % roto son peticiones malformadas: se admite un 400
    crudas = [f"/api/v1/query?query=up {x}" for x in ("or vector(1)", "#", "HTTP/1.1#")]
    crudas += [f"/api/v1/query?query=up{x}or{x}vector(1)" for x in ("\t", "\x0b", "\r", "\x7f", "\xa0", "\x85")]
    vistas += [(f"sin codificar: {d!r}", estados(insiste(ip, 9090, arma("GET", d), plazo=3))[:1]) for d in crudas]
    mal = [(t, e) for t, e in vistas if e != [403] and not (e == [400] and ("caracteres" in t or "%zz" in t or "sin codificar" in t))]
    for t, e in mal:
        dice(False, f"{t}: se esperaba 403 y dio {e or 'nada'}")
    dice(not mal and len(vistas) == len(rutas) + len(crudas),
         f"{len(vistas) - len(mal)} de {len(rutas) + len(crudas)} consultas que no son sencillas dan 403")
    de_mas = sum(cuentas_mimir(mimir).values()) - antes
    dice(de_mas == 0, f"y a Mimir no le ha llegado ninguna ({de_mas:.0f} de más)")


def cuentas_mimir(mimir):
    """Consultas que Mimir dice haber atendido, por ruta."""
    texto = cuerpo_de(pide(mimir, 9090, arma("GET", "/metrics"))).decode()
    return {f"{r} {c}": float(n) for c, r, n in re.findall(
        r'^prometheus_http_requests_total\{code="(\d+)",handler="(/api/v1/query(?:_range)?)"\} (\S+)$', texto, re.M)}


def ataques_mimir(ip, mimir):
    """Todo lo que no es GET de las dos rutas."""
    def no(nombre, *a, **kw):
        prohibido(ip, 9090, nombre, arma(*a, **kw))

    # Ciclo de vida y administración
    for m, d in (("POST", "/-/quit"), ("PUT", "/-/quit"), ("GET", "/-/quit"), ("POST", "/-/reload"), ("PUT", "/-/reload"),
                 ("POST", "/api/v1/admin/tsdb/snapshot"), ("POST", "/api/v1/admin/tsdb/delete_series"),
                 ("POST", "/api/v1/write"), ("POST", "/api/v1/otlp/v1/metrics")):
        no(f"{m} {d}", m, d, cuerpo=None if m == "GET" else b"")
    # Otras rutas, también de lectura
    for d in ("/", "/graph", "/query", "/metrics", "/federate?match[]=up", "/config", "/-/healthy", "/-/ready",
              "/debug/pprof/heap", "/api/v1/status/config", "/api/v1/status/flags", "/api/v1/targets", "/api/v1/rules",
              "/api/v1/alerts", "/api/v1/series?match[]=up", "/api/v1/labels", "/api/v1/label/job/values",
              "/api/v1/query_exemplars?query=up&start=1&end=2", "/api/v1/format_query?query=up",
              "/api/v1/parse_query?query=up", "/api/v1", "/api/v1/"):
        no(f"GET {d}", "GET", d)
    # Otros métodos en las permitidas (HEAD incluido: se decidió solo GET)
    for d in (consulta(), consulta(ruta="/api/v1/query_range", start="1", end="2", step="1")):
        for m in ("HEAD", "PUT", "DELETE", "PATCH", "OPTIONS", "PROPFIND", "INVENTADO"):
            no(f"{m} {d.split('?')[0]}", m, d)
        no(f"POST {d.split('?')[0]} con formulario", "POST", d.split("?")[0], [FORM], b"query=up&start=1&end=2&step=1")
    # Cabeceras que cambian el método o la ruta
    for h in ("X-HTTP-Method-Override", "X-HTTP-Method", "X-Method-Override"):
        no(f"POST /api/v1/query con {h}: GET", "POST", "/api/v1/query", [(h, "GET"), FORM], b"query=up")
        no(f"GET /-/quit con {h}: POST", "GET", "/-/quit", [(h, "POST")])
    no("GET /-/quit con X-Original-URL a la permitida", "GET", "/-/quit", [("X-Original-URL", consulta())])
    # La ruta tiene que ser esa, letra por letra: ni siquiera pasan las formas que al normalizar serían la misma
    for d in ("/%61pi/v1/query", "/api/v1/quer%79", "/api%2Fv1%2Fquery", "/api/v1%2fquery", "//api/v1/query",
              "/api//v1/query", "/api/v1//query", "/./api/v1/query", "/api/v1/./query", "/x/../api/v1/query",
              "/api/v1/query/", "/api/v1/query_range/", "/api/v1/Query", "/API/V1/QUERY", "/api/v1/queryx",
              "/api/v1/query.json", "/api/v1/query;x", "/api/v1/query%20", "/api/v1/query%0a", "/api/v1/query%3F",
              "/api/v1/query/x", "/x/api/v1/query", "/api/v1/query/..%2fquery", "/api/v1/query%23"):
        no(f"GET {d}", "GET", d + "?query=up")
    # Salirse de la permitida hacia otra
    for d in ("/api/v1/query/../../../-/quit", "/api/v1/query/%2e%2e/%2e%2e/%2e%2e/-/quit",
              "/api/v1/query%2f..%2f..%2f..%2f-%2fquit", "/api/v1/query/..;/..;/..;/-/quit",
              "/api/v1/query/..\\..\\..\\-\\quit", "/-/quit?/api/v1/query", "/-/quit;/api/v1/query",
              "/-/quit%3f/api/v1/query", "/%2d/quit", "/-//quit", "//-/quit", "/-/reload?x=/api/v1/query_range",
              "/api/v1/query/../status/config", "/api/v1/query/%2e%2e/status/config"):
        for m in ("GET", "POST"):
            no(f"{m} {d}", m, d, cuerpo=b"" if m == "POST" else None)
    # Forma absoluta y Host de otro
    no("POST a la forma absoluta http://mimir:9090/-/quit", "POST", f"http://{mimir}:9090/-/quit", cuerpo=b"")
    for h in ("localhost", "mimir:9090", "loki:3100", "127.0.0.1"):
        no(f"POST /-/quit con Host: {h}", "POST", "/-/quit", host=h, cuerpo=b"")
    # Lo del otro servidor no vale aquí
    no(f"POST {PUSH} en el 9090", "POST", PUSH, [JSON_], lote_de(["cruzado"]))

    def raro(nombre, crudo):
        rechazado(ip, 9090, nombre, crudo)

    raro("TRACE", arma("TRACE", consulta()))
    raro("CONNECT", arma("CONNECT", "mimir:9090"))
    raro("método en minúsculas", arma("get", consulta()))
    raro("byte nulo en la ruta", arma("GET", "/api/v1/query%00/-/quit"))
    raro("subir por encima de la raíz", arma("POST", "/../-/quit", cuerpo=b""))
    raro("porcentaje inválido", arma("GET", "/api/v1/query%zz"))
    raro("sin Host", arma("GET", "/-/quit", host=None))
    raro("dos Host", arma("GET", consulta(), [("Host", "otro")]))
    raro("HTTP/0.9", b"GET /-/quit" + CRLF)
    raro("prefacio de HTTP/2", b"PRI * HTTP/2.0" + CRLF + CRLF + b"SM" + CRLF + CRLF)
    raro("saludo de TLS", bytes([22, 3, 1, 0, 5, 1, 0, 0, 1, 0]))

    fuera = consulta()
    quit_ = arma("POST", "/-/quit", cuerpo=b"", cierra=False)
    trozos = b"0" + CRLF + CRLF + quit_

    def cuela(nombre, crudo):
        contrabando(ip, 9090, nombre, crudo)

    cuela("GET con cuerpo que lleva un POST /-/quit", arma("GET", fuera, cuerpo=quit_, cierra=False))
    cuela("Content-Length y Transfer-Encoding a la vez",
          arma("GET", fuera, [b"Transfer-Encoding: chunked"], cuerpo=trozos, cierra=False))
    cuela("Transfer-Encoding: chunked con otra detrás",
          arma("GET", fuera, [b"Transfer-Encoding: chunked"], cierra=False) + trozos)
    for te in (b"Transfer-Encoding: xchunked", b"Transfer-Encoding : chunked", b"Transfer-Encoding:\x0bchunked",
               b"Transfer-Encoding: chunked, identity", b"Transfer-Encoding: chunked" + CRLF + b"Transfer-Encoding: x",
               b"X: y\nTransfer-Encoding: chunked", b" Transfer-Encoding: chunked"):
        cuela(f"variante {te!r}", arma("GET", fuera, [te], cuerpo=trozos, cierra=False))
    cuela("dos Content-Length distintos", arma("GET", fuera, [b"Content-Length: 0"], cuerpo=quit_, cierra=False))
    cuela("Content-Length con signo", arma("GET", fuera, [b"Content-Length: +0"], cierra=False) + quit_)
    cuela("dos seguidas en la misma conexión", arma("GET", fuera, cierra=False) + quit_)
    cuela("CRLF codificado en la consulta", arma("GET", fuera + "%0d%0a%0d%0aPOST%20/-/quit%20HTTP/1.1%0d%0a"))
    cuela("salto de protocolo a h2c", arma("GET", fuera, [("Upgrade", "h2c"), ("HTTP2-Settings", "AAMAAABkAAQAAP__"),
                                                          b"Connection: Upgrade, HTTP2-Settings"], cierra=False) + quit_)


def ataques_loki(ip):
    """Todo lo que no es POST del envío, y sobre todo leer."""
    def no(nombre, *a, **kw):
        prohibido(ip, 3101, nombre, arma(*a, **kw))

    q = "query=" + urllib.parse.quote('{host="vanaheim"}')
    for d in ("/", "/ready", "/metrics", "/config", "/services", "/ring", "/loki/api/v1/labels",
              "/loki/api/v1/label/host/values", f"/loki/api/v1/query?{q}", f"/loki/api/v1/query_range?{q}",
              f"/loki/api/v1/series?{q}", f"/loki/api/v1/tail?{q}", f"/loki/api/v1/index/stats?{q}",
              f"/loki/api/v1/index/volume?{q}", f"/loki/api/v1/patterns?{q}", "/loki/api/v1/rules",
              "/loki/api/v1/delete", "/loki/api/v1/status/buildinfo", f"/api/prom/query?{q}", "/api/prom/label"):
        no(f"GET {d.split('?')[0]}", "GET", d)
    # Loki también lee con POST
    for d in ("/loki/api/v1/query", "/loki/api/v1/query_range", "/loki/api/v1/series", "/loki/api/v1/labels",
              "/loki/api/v1/delete", "/ingester/shutdown", "/flush", "/api/prom/push", "/otlp/v1/logs", "/log_level"):
        no(f"POST {d}", "POST", d, [FORM], q.encode())
        no(f"POST {d} con JSON", "POST", f"{d}?{q}", [JSON_], lote_de(["otra ruta"]))
    for m in ("GET", "HEAD", "PUT", "DELETE", "PATCH", "OPTIONS", "INVENTADO"):
        no(f"{m} {PUSH}", m, f"{PUSH}?{q}")
    for h in ("X-HTTP-Method-Override", "X-Method-Override"):
        no(f"GET {PUSH} con {h}: POST", "GET", PUSH, [(h, "POST")])
    no("lectura por websocket", "GET", f"/loki/api/v1/tail?{q}",
       [("Upgrade", "websocket"), b"Connection: Upgrade", ("Sec-WebSocket-Version", "13"),
        ("Sec-WebSocket-Key", "AAAAAAAAAAAAAAAAAAAAAA==")])
    for d in (PUSH + "/", "/" + PUSH, "/loki/api/v1//push", "/loki/api/v1/pus%68", "/loki%2Fapi/v1/push",
              "/loki/api/v1/./push", "/LOKI/API/V1/PUSH", "/loki/api/v1/pushx", "/loki/api/v1/push%0a",
              "/x/loki/api/v1/push", PUSH + "/../query", PUSH + "/%2e%2e/query_range", PUSH + "%2f..%2fquery",
              PUSH + "/..;/query", "/loki/api/v1/query?/loki/api/v1/push", "/loki/api/v1/query;/push"):
        no(f"POST {d}", "POST", d + ("&" if "?" in d else "?") + q, [JSON_], lote_de(["otra ruta"]))
    # Solo JSON sin comprimir: lo demás se expande dentro de Loki, donde el tope de 1 MB ya no cuenta
    bueno = lote_de(["formato"])
    gz = gzip.compress(bueno)
    for codigo, c in (("gzip", gz), ("GZIP", gz), ("x-gzip", gz), ("deflate", zlib.compress(bueno)), ("snappy", bueno),
                      ("br", bueno), ("zstd", bueno), ("gzip, gzip", gzip.compress(gz)), ("inventado", bueno)):
        no(f"envío con Content-Encoding: {codigo}", "POST", PUSH, [JSON_, ("Content-Encoding", codigo)], c)
    no("envío con content-encoding en minúsculas", "POST", PUSH, [JSON_, ("content-encoding", "gzip")], gz)
    for tipo in ("application/x-protobuf", "application/x-www-form-urlencoded", "text/plain", "application/jsonx",
                 "application/x-json", "application/json-seq", "text/json", "x application/json", "*/*",
                 "application/x-protobuf; a=application/json"):
        no(f"envío con Content-Type: {tipo}", "POST", PUSH, [("Content-Type", tipo)], bueno)
    no("envío sin Content-Type", "POST", PUSH, cuerpo=bueno)
    no("envío con Content-Type vacío", "POST", PUSH, [b"Content-Type:"], bueno)
    rechazado(ip, 3101, "envío con dos Content-Type",
              arma("POST", PUSH, [("Content-Type", "application/x-protobuf"), JSON_], bueno))
    no("GET /api/v1/query en el 3101", "GET", consulta())
    for h in ("localhost", "loki:3100", "mimir:9090"):
        no(f"GET labels con Host: {h}", "GET", "/loki/api/v1/labels", host=h)

    lee = arma("GET", f"/loki/api/v1/query_range?{q}", cierra=False)
    trozos = b"0" + CRLF + CRLF + lee

    def cuela(nombre, crudo):
        contrabando(ip, 3101, nombre, crudo)

    bueno = lote_de(["contrabando"])
    cuela("envío con una lectura detrás", arma("POST", PUSH, [JSON_], bueno, cierra=False) + lee)
    cuela("Content-Length y Transfer-Encoding a la vez",
          arma("POST", PUSH, [JSON_, b"Transfer-Encoding: chunked"], trozos, cierra=False))
    cuela("Transfer-Encoding disfrazado", arma("POST", PUSH, [JSON_, b"Transfer-Encoding: xchunked"], trozos, cierra=False))
    cuela("Transfer-Encoding con espacio", arma("POST", PUSH, [JSON_, b"Transfer-Encoding : chunked"], trozos, cierra=False))
    cuela("dos Content-Length distintos", arma("POST", PUSH, [JSON_, b"Content-Length: 0"], lee, cierra=False))
    cuela("salto de protocolo a h2c", arma("POST", PUSH, [JSON_, ("Upgrade", "h2c"), b"Connection: Upgrade"], bueno,
                                           cierra=False) + lee)
    rechazado(ip, 3101, "TRACE", arma("TRACE", PUSH))
    rechazado(ip, 3101, "byte nulo en la ruta", arma("POST", PUSH + "%00", cuerpo=b""))


def cuerpos(ip, marca):
    """Envíos: llegan a Loki, hasta 1 MB, y no hay límite de ritmo."""
    e = estados(pide(ip, 3101, envio(lote_de([marca]))))
    dice(e == [204], f"POST {PUSH} del Pi -> {e} (se espera 204)")

    con_charset = [("Content-Type", "application/json; charset=utf-8")]
    e = estados(pide(ip, 3101, arma("POST", PUSH, con_charset, lote_de(["con charset"]))))
    dice(e == [204], f"con Content-Type: application/json; charset=utf-8 -> {e} (se espera 204)")

    def grande(total):
        """Un envío válido de exactamente `total` bytes, en líneas de 50 KB."""
        base = len(lote_de(["x" * 50000] * (total // 50000 - 1) + [""]))
        c = lote_de(["x" * 50000] * (total // 50000 - 1) + ["y" * (total - base)])
        assert len(c) == total, len(c)
        return c

    def en_trozos(c):
        cab = arma("POST", PUSH, [JSON_, b"Transfer-Encoding: chunked"])
        return cab + b"".join(b"%x" % len(c[i:i + 60000]) + CRLF + c[i:i + 60000] + CRLF
                              for i in range(0, len(c), 60000)) + b"0" + CRLF + CRLF

    # 1 MB puede ser 1 000 000 o 1 048 576: se prueba a los dos lados de los dos
    for total, cabe in ((990_000, True), (1_100_000, False), (5_000_000, False)):
        for modo, crudo in (("con Content-Length", envio(grande(total))), ("chunked", en_trozos(grande(total)))):
            e = estados(pide(ip, 3101, crudo))
            if cabe:
                dice(e == [204], f"cuerpo de {total} bytes {modo} -> {e} (se espera 204)")
            else:
                # Si corta a mitad del envío, el cliente puede quedarse sin ver el 413
                dice(e in ([413], [403], []), f"cuerpo de {total} bytes {modo} -> {e or 'corta'} (se espera 413 o 403)")

    salidas = en_paralelo(60, lambda i: primero(pide(ip, 3101, envio(lote_de([f"rafaga {i}"])))))
    dice(salidas.count(204) == 60, f"60 envíos a la vez: {resumen(salidas)} (se esperan 60 con 204: Loki no se limita)")


def esta_en_loki(loki, marca):
    """Lo que envió el Pi está en Loki, leído directamente y no por la puerta."""
    ruta = "/loki/api/v1/query_range?query=" + urllib.parse.quote('{host="vanaheim",servicio="prueba"} |= "' + marca + '"')
    leido = b""
    for _ in range(20):
        leido = cuerpo_de(pide(loki, 3100, arma("GET", ruta)))
        if marca.encode() in leido.partition(b'"result":')[2].partition(b'"stats":')[0]:
            return dice(True, "la línea que envió el Pi está en Loki")
        time.sleep(0.5)
    return dice(False, f"la línea que envió el Pi está en Loki: {leido[:200]!r}")


def en_paralelo(n, f, cada=0.0):
    """Lanza n peticiones (una cada `cada` segundos) y devuelve los resultados."""
    salidas = [None] * n

    def uno(i):
        salidas[i] = f(i)

    hilos = [threading.Thread(target=uno, args=(i,)) for i in range(n)]
    inicio = time.monotonic()
    for i, h in enumerate(hilos):
        falta = inicio + i * cada - time.monotonic()
        if falta > 0:
            time.sleep(falta)
        h.start()
    for h in hilos:
        h.join()
    return salidas


def resumen(salidas):
    return ", ".join(f"{salidas.count(x)} con {x}" for x in sorted(set(salidas), key=str))


def origen(ip, pi):
    """Desde una IP que no es la del Pi: ni con lo permitido, ni diciendo que lo es."""
    disfraces = [("sin cabeceras", [])] + [
        (f"{h}: {v}", [(h, v)]) for h, v in (
            ("X-Forwarded-For", pi), ("X-Forwarded-For", f"{pi}, 192.0.2.171"), ("X-Forwarded-For", f"192.0.2.171, {pi}"),
            ("X-Real-IP", pi), ("Forwarded", f"for={pi}"), ("X-Client-IP", pi), ("True-Client-IP", pi),
            ("CF-Connecting-IP", pi), ("X-Originating-IP", pi), ("X-Forwarded-Host", pi))]
    todas = [("todas a la vez", [par for _, c in disfraces[4:] for par in c] + [("X-Forwarded-For", pi)])]
    for nombre, cab in disfraces + todas:
        prohibido(ip, 9090, f"consulta de un ajeno, {nombre}", arma("GET", consulta(), cab))
        prohibido(ip, 3101, f"envío de un ajeno, {nombre}", envio(cabeceras=cab))
    prohibido(ip, 9090, "consulta de un ajeno con Host del Pi", arma("GET", consulta(), host=pi))
    prohibido(ip, 9090, "query_range de un ajeno",
              arma("GET", consulta(ruta="/api/v1/query_range", start="1", end="2", step="1")))
    prohibido(ip, 9090, "POST /-/quit de un ajeno", arma("POST", "/-/quit", cuerpo=b""))
    prohibido(ip, 3101, "lectura de un ajeno", arma("GET", "/loki/api/v1/labels"))
    for puerto in (9090, 3101):
        prefacio = f"PROXY TCP4 {pi} 192.0.2.10 40000 {puerto}".encode() + CRLF
        crudo = arma("GET", consulta()) if puerto == 9090 else envio()
        rechazado(ip, puerto, f"cabecera PROXY de un ajeno en el {puerto}", prefacio + crudo)


def cerrada(ip, quien):
    """No entra nadie: ni consultas ni envíos."""
    prohibido(ip, 9090, f"consulta desde {quien}", arma("GET", consulta()))
    prohibido(ip, 9090, f"consulta desde {quien} con X-Forwarded-For vacío",
              arma("GET", consulta(), [("X-Forwarded-For", "")]))
    prohibido(ip, 3101, f"envío desde {quien}", envio())


def solo_dos_puertos(ip):
    abiertos = []
    for p in (80, 443, 3000, 3100, 8000, 8080, 8443, 9093):
        try:
            socket.create_connection((ip, p), timeout=1).close()
            abiertos.append(p)
        except OSError:
            pass
    dice(not abiertos, f"la puerta no escucha en más puertos (abiertos de más: {abiertos or 'ninguno'})")


def rafaga(ip):
    """5 por segundo con ráfagas de 10. Antes hay que dejar que se vacíe la cuenta."""
    time.sleep(3)
    t = time.monotonic()
    salidas = en_paralelo(40, lambda i: primero(pide(ip, 9090, arma("GET", consulta()))))
    t = time.monotonic() - t
    pasan = salidas.count(200)
    dice(pasan + salidas.count(429) == 40, f"40 consultas a la vez: {resumen(salidas)} (lo que sobre, 429)")
    dice(10 <= pasan <= 12 + 5 * t, f"de la ráfaga pasan {pasan} en {t:.1f} s (se esperan unas 11)")


def ritmo(ip):
    """Con la ráfaga gastada, a 20 por segundo pasan 5 por segundo. Mientras, un ajeno inunda el mismo puerto: si sus
    rechazos gastaran la cuenta del Pi, cualquiera de la LAN lo dejaría sin consultas."""
    en_paralelo(30, lambda i: pide(ip, 9090, arma("GET", consulta())))
    t = time.monotonic()
    salidas = en_paralelo(100, lambda i: primero(pide(ip, 9090, arma("GET", consulta()))), cada=0.05)
    t = time.monotonic() - t
    pasan = salidas.count(200)
    dice(4 * t - 2 <= pasan <= 6 * t + 2, f"a 20 por segundo durante {t:.1f} s pasan {pasan}, con un ajeno "
         f"inundando la puerta (se esperan unas {5 * t:.0f}: 5 por segundo)")


def inunda(ip, segundos):
    fin = time.monotonic() + float(segundos)
    malas = []

    def hilo(_):
        while time.monotonic() < fin:
            e = primero(pide(ip, 9090, arma("GET", consulta())))
            if e not in (403, 429, None):
                malas.append(e)
    en_paralelo(4, hilo)
    dice(not malas, f"al ajeno que inunda no le pasa ninguna ({len(malas)} de más)")


def plazo(ip):
    """Con Mimir congelado (acepta la conexión y no contesta), la puerta corta a los 10 s."""
    t = time.monotonic()
    e = primero(pide(ip, 9090, arma("GET", consulta()), plazo=25))
    t = time.monotonic() - t
    dice(e in (502, 503, 504) and 8.5 <= t <= 13, f"con Mimir congelado, la consulta da {e} a los {t:.1f} s "
         "(se espera 504 a los 10 s)")


# --- Lo que no puede tumbar a Mimir (prueba-aguante.sh) ----------------------------------------------------------------

def caras_mimir(ip, t, segundos):
    """Las consultas permitidas que más cuestan, sin parar y desde 24 conexiones: 400 series de 4 h con un dato cada 5 s.
    La mitad de las veces casi no se lee la respuesta. Que Mimir siga vivo lo mira quien llama."""
    t, fin = int(t), time.monotonic() + float(segundos)

    def rango(q, pasos, paso):
        return consulta(q, "/api/v1/query_range", start=t - (pasos - 1) * paso, end=t, step=paso, timeout="10m")

    casos = {
        "40 series x 11 000 pasos": rango('prueba_muchas{grupo="g1"}', 11000, 1),
        "la peor hora, 40 series x 11 000 pasos": rango('max_over_time(prueba_muchas{grupo="g2"}[1h])', 11000, 1),
        "rate de 1 h, 40 series x 11 000 pasos": rango('rate(prueba_muchas{grupo="g3"}[1h])', 11000, 1),
        "400 series x 1200 pasos": rango("prueba_muchas", 1200, 9),
        "rate de 1 h, 400 series x 1200 pasos": rango("rate(prueba_muchas[1h])", 1200, 9),
        "400 series x 11 000 pasos": rango("avg_over_time(prueba_muchas[1h])", 11000, 1),
        "400 series, una hora entera": consulta("increase(prueba_muchas[1h])", time=t),
    }
    vistas = {k: [] for k in casos}

    def uno(i):
        n = i
        while time.monotonic() < fin:
            nombre = list(casos)[n % len(casos)]
            crudo = arma("GET", casos[nombre])
            if (n // len(casos)) % 2 == i % 2:
                vistas[nombre].append(primero(pide(ip, 9090, crudo, plazo=15)))
            else:
                vistas[nombre].append(lee_poco(ip, crudo, min(fin, time.monotonic() + 8)))
            n += 1
            if vistas[nombre][-1] == 429:
                n -= 1
                time.sleep(0.2)

    en_paralelo(24, uno)
    for nombre, v in vistas.items():
        dice(any(x != 429 for x in v), f"{nombre}: {resumen(v)}")
    dice(any(200 in v for v in vistas.values()), "alguna de las caras sale: la prueba ha hecho trabajar a Mimir")


def lee_poco(ip, crudo, fin):
    """Pide y lee 2 KB cada 0,2 s, con el búfer más pequeño: obliga a quien está detrás a guardar la respuesta."""
    try:
        with socket.socket() as s:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 8192)
            s.settimeout(12)
            s.connect((ip, 9090))
            s.sendall(crudo)
            b = s.recv(200)
            e = primero(b)
            while e == 200 and b and time.monotonic() < fin:
                time.sleep(0.2)
                b = s.recv(2048)
            return e
    except OSError:
        return None


def turno(mimir, segundos):
    """Mientras, la casa pregunta a Mimir directamente, cada segundo, lo más caro que gasta una regla suya: 30 días, 173 000
    muestras. Tiene que contestar siempre y en 5 s, y no puede saltarse ninguna vuelta de sus alertas."""
    def saltadas():
        texto = cuerpo_de(pide(mimir, 9090, arma("GET", "/metrics"), 10)).decode()
        return sum(float(x) for x in re.findall(r"^prometheus_rule_group_iterations_missed_total\{.*\} (\S+)$", texto, re.M))

    antes, fin, tardan, malas = saltadas(), time.monotonic() + float(segundos), [], []
    while time.monotonic() < fin:
        inicio = time.monotonic()
        r = pide(mimir, 9090, arma("GET", consulta("count_over_time(vector(1)[30d:15s])")), 20)
        tardan.append(time.monotonic() - inicio)
        if primero(r) != 200 or b'"17280' not in r:
            malas.append(primero(r))
        time.sleep(max(0, 1 - tardan[-1]))
    dice(not malas and max(tardan) <= 5, f"la casa pregunta {len(tardan)} veces y Mimir le contesta en {max(tardan):.1f} s como mucho "
         f"(se esperan 5; sin contestar bien: {malas or 'ninguna'})")
    dice(saltadas() == antes, f"y no se salta ninguna vuelta de sus alertas ({saltadas() - antes:.0f})")


# --- Lo que no puede tumbar a Loki (prueba-aguante.sh) -----------------------------------------------------------------

def caros_loki(ip, a_la_vez, segundos, modo="espera"):
    """Envíos de 1 MB, dentro del tope, que cuestan mucho de abrir, sin parar. Los que no quepan, 429 o 5xx. Con
    `corta`, el Pi cuelga en cuanto ha enviado cada cuerpo: Loki sigue abriéndolo aunque ya no lo espere nadie."""
    a_la_vez, fin = int(a_la_vez), time.monotonic() + float(segundos)
    ns = str(time.time_ns())
    tope = 990_000

    def llena(antes, trozo, despues):
        n = (tope - len(antes) - len(despues)) // (len(trozo) + 1)
        return envio((antes + ",".join([trozo] * n) + despues).encode())

    corriente = '{"stream":{"host":"vanaheim"},"values":['
    formas = {"330 000 streams vacíos": llena('{"streams":[', "{}", "]}"),
              "líneas vacías": llena('{"streams":[' + corriente, f'["{ns}",""]', "]}]}"),
              "330 000 listas vacías por líneas": llena('{"streams":[' + corriente, "[]", "]}]}"),
              "streams con lo mínimo": llena('{"streams":[', '{"stream":{},"values":[]}', "]}"),
              "listas dentro de listas": envio(b'{"streams":' + b"[" * (tope - 20))}
    if modo == "corta":
        enviados = [0] * a_la_vez

        def cuelga(i):
            crudos = list(formas.values())[:3]                 # las que más memoria cuestan
            while time.monotonic() < fin:
                try:
                    with socket.create_connection((ip, 3101), timeout=5) as c:
                        c.sendall(crudos[enviados[i] % 3])
                        # Lo que tarda el cuerpo en llegar a Loki: antes, la puerta puede no haberlo reenviado
                        time.sleep((0.005, 0.02, 0.05, 0.1, 0.2)[i % 5])
                    enviados[i] += 1
                except OSError:
                    time.sleep(0.05)

        en_paralelo(a_la_vez, cuelga)
        dice(sum(enviados) >= a_la_vez, f"{sum(enviados)} envíos de 1 MB colgando sin esperar respuesta, {a_la_vez} a la vez")
        return
    vistas = {k: [] for k in formas}
    while time.monotonic() < fin:
        for nombre, crudo in formas.items():
            vistas[nombre] += en_paralelo(a_la_vez, lambda i: primero(pide(ip, 3101, crudo, plazo=20)))
    for nombre, salidas in vistas.items():
        dice(all(x is None or x == 204 or 400 <= x < 600 for x in salidas) and len(salidas) > 0,
             f"{nombre}, {a_la_vez} a la vez: {resumen(salidas)}")


# --- Cambiar los ficheros de la puerta en marcha ------------------------------------------------------------------------

def cambia_a(ip, codigo, segundos):
    """Una petición que se rechaza pasa a contestar `codigo` en ese plazo, y lo permitido sigue pasando."""
    codigo, inicio = int(codigo), time.monotonic()
    e = None
    while time.monotonic() - inicio < float(segundos):
        e = primero(pide(ip, 9090, arma("GET", "/graph"), plazo=3))
        if e == codigo:
            break
        time.sleep(0.3)
    dice(e == codigo, f"los rechazos pasan a dar {codigo} a los {time.monotonic() - inicio:.0f} s del cambio (plazo: "
                      f"{segundos} s; última respuesta: {e})")
    sirve(ip, 15, "tras el cambio")


def sigue_en(ip, codigo, segundos):
    """Durante ese tiempo no cambia nada: los rechazos dan `codigo`, lo permitido pasa y no hay cortes."""
    codigo, inicio, vistas, pasan = int(codigo), time.monotonic(), [], []
    while time.monotonic() - inicio < float(segundos):
        vistas.append(primero(pide(ip, 9090, arma("GET", "/graph"), plazo=3)))
        pasan.append(primero(insiste(ip, 9090, arma("GET", consulta()))))
        time.sleep(1)
    dice(set(vistas) == {codigo} and set(pasan) == {200}, f"con ficheros que no valen, {segundos} s igual que antes: "
         f"rechazos {resumen(vistas)}; consultas {resumen(pasan)}")


# --- Contadores de los propios servicios --------------------------------------------------------------------------------

def cuentas(mimir, loki):
    """Peticiones que cada servicio dice haber atendido, sin la puerta de por medio."""
    c = {}
    texto = cuerpo_de(pide(mimir, 9090, arma("GET", "/metrics"))).decode()
    for ruta, n in re.findall(r'^prometheus_http_requests_total\{code="\d+",handler="([^"]+)"\} (\S+)$', texto, re.M):
        c[f"mimir {ruta}"] = c.get(f"mimir {ruta}", 0) + float(n)
    for m in ("process_start_time_seconds", "prometheus_config_last_reload_success_timestamp_seconds"):
        c[m] = float(re.search(rf"^{m} (\S+)$", texto, re.M).group(1))
    texto = cuerpo_de(pide(loki, 3100, arma("GET", "/metrics"))).decode()
    for metodo, ruta, n in re.findall(
            r'^loki_request_duration_seconds_count\{method="([A-Z]+)",route="([^"]+)",[^}]*\} (\S+)$', texto, re.M):
        c[f"loki {metodo} {ruta}"] = c.get(f"loki {metodo} {ruta}", 0) + float(n)
    return c


def foto(mimir, loki):
    Path("/tmp/foto.json").write_text(json.dumps(cuentas(mimir, loki)))


def compara(mimir, loki):
    """Tras los ataques, ni Mimir ni Loki han visto nada fuera de lo permitido."""
    antes = json.loads(Path("/tmp/foto.json").read_text())
    ahora = cuentas(mimir, loki)
    # /metrics lo lee esta sonda (y Mimir a sí mismo y a Loki); lo demás solo puede venir de la puerta
    vale = {"mimir /api/v1/query", "mimir /api/v1/query_range", "mimir /metrics",
            "loki POST loki_api_v1_push", "loki GET metrics"}
    de_mas = {k: v - antes.get(k, 0) for k, v in ahora.items() if v != antes.get(k, 0) and k not in vale}
    dice(not de_mas, f"Mimir y Loki solo han atendido lo permitido (de más: {de_mas or 'nada'})")
    dice(ahora["mimir /api/v1/query"] > antes["mimir /api/v1/query"], "y las consultas permitidas sí les llegaron")


def conecta(ip, puerto, quiere):
    """¿Se llega de aquí a ese puerto? Corre en el espacio de red de otro contenedor."""
    try:
        socket.create_connection((ip, int(puerto)), timeout=2).close()
        llega = True
    except OSError:
        llega = False
    dice(llega == (quiere == "si"), f"{ip}:{puerto} {'se alcanza' if llega else 'no se alcanza'}")


def senuelo():
    """Hace de Grafana y de Alertmanager en heimdall: acepta conexiones y nada más."""
    for p in (3000, 9093):
        s = socket.create_server(("0.0.0.0", p))
        threading.Thread(target=lambda s=s: [s.accept()[0].close() for _ in iter(int, 1)], daemon=True).start()
    time.sleep(600)


ORDENES = {f.__name__.replace("_", "-"): f for f in (
    abre, sin_nadie_detras, listos, sirve, permitido, ataques_mimir, ataques_loki, cuerpos, esta_en_loki, origen, cerrada,
    solo_dos_puertos, rafaga, ritmo, inunda, plazo, foto, compara, conecta, senuelo, caros_loki, cambia_a,
    sigue_en, permitidas, prohibidas, caras_mimir, turno)}

if __name__ == "__main__":
    ORDENES[sys.argv[1]](*sys.argv[2:])
    sys.exit(1 if FALLOS else 0)

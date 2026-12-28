#!/usr/bin/env python3
"""El job `vanaheim` de prometheus.yml y lo que dice su alerta, con un Prometheus de verdad (HIG-285, AC-021 y AC-022).

promtool no lee prometheus.yml en las pruebas de reglas: las etiquetas del job, el límite de series y las anotaciones se
comprueban aquí. Dos Prometheus, con la imagen del compose, en un espacio de red sin salida en el que toda dirección es
local: leen lo que sirve este programa y nada llega a la casa, aunque prometheus.yml se usa tal cual.
  - 9090: el prometheus.yml y las reglas del repo. Lee vanaheimd con 500 series y después con 501.
  - 9091: solo la regla de Vanaheim y un servicio futuro caído, para ver que la alerta lo nombra a él.

Necesita Docker y python3, sin dependencias. Tarda alrededor de un minuto.
Uso:  python3 deploy/prometheus/tests/prueba-vanaheim.py
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# Lo que Mimir lee del Pi. La tarea que cree un servicio añade aquí su puerto, a la vez que su destino en prometheus.yml:
# un destino sin servicio detrás haría sonar la alerta siempre.
SERVICIOS = {9472: "vanaheimd"}
LIMITE = 500

PYTHON = "python:3.12-alpine@sha256:b658b05ce9c4eb97ec6fc19424818a1f31993659c2b505a532f470e83807815d"
FUTURO = """
global: {scrape_interval: 1s, scrape_timeout: 1s, evaluation_interval: 1s}
rule_files: [/reglas/vanaheim-alertas.yml]
scrape_configs:
  - job_name: vanaheim
    static_configs:
      - {targets: ["192.0.2.71:9472"], labels: {host: vanaheim, servicio: vanaheimd}}
      - {targets: ["192.0.2.71:9599"], labels: {host: vanaheim, servicio: inventado}}
"""
fallos = 0


def dice(bien, texto, detalle=""):
    global fallos
    print(("ok    " if bien else "FALLO ") + texto + (f": {detalle}" if detalle != "" and not bien else ""), flush=True)
    fallos += not bien
    return bien


# --- Dentro del contenedor: hace de vanaheimd y pregunta a los dos Prometheus ------------------------------------------
series = LIMITE


def cuerpo(n):
    """n series con los nombres del contrato. Una trae sus propias etiquetas host, servicio y job, que no deben ganar."""
    lineas = ['vanaheim_sondeo_arriba{destino="midgard"} 1', "process_resident_memory_bytes 9e+06",
              'vanaheim_acciones_total{accion="x",host="nidavellir",servicio="otro",job="otro"} 3']
    lineas += [f'vanaheim_sondeo_rtt_segundos{{destino="d{i}"}} 0.001' for i in range(n - len(lineas))]
    return "\n".join(lineas) + "\n"


class Pi(BaseHTTPRequestHandler):
    def do_GET(self):
        ruta = self.path.split("?")[0]
        if ruta == "/metrics" and self.server.server_port in SERVICIOS:
            texto = cuerpo(series if self.server.server_port == 9472 else 3)
        elif ruta == "/host.prom" and self.server.server_port == 9471:
            texto = f"yggdrasil_thor_timestamp_seconds {int(time.time())}\n"
        else:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
        self.end_headers()
        self.wfile.write(texto.encode())

    def log_message(self, *_):
        pass


def api(puerto, ruta, **parametros):
    url = f"http://127.0.0.1:{puerto}/api/v1/{ruta}?{urllib.parse.urlencode(parametros)}"
    with urllib.request.urlopen(url, timeout=5) as r:
        return json.load(r)["data"]


def valor(consulta):
    r = api(9090, "query", query=consulta)["result"]
    return float(r[0]["value"][1]) if r else None


def espera(que, segundos):
    """Lo que devuelva `que` en cuanto valga algo; None si se acaba el plazo."""
    limite = time.monotonic() + segundos
    while time.monotonic() < limite:
        try:
            r = que()
            if r:
                return r
        except OSError:                         # Prometheus aún no escucha
            pass
        time.sleep(0.3)
    return None


def lectura_posterior(instante):
    """El `up` de vanaheimd en la primera lectura posterior a `instante`."""
    up = 'up{job="vanaheim",servicio="vanaheimd"}'
    r = espera(lambda: (valor(f"timestamp({up})") or 0) > instante and [valor(up)], 35)
    return r[0] if r else None


def comprueba_job(destinos):
    pi = {t["scrapeUrl"].split("/")[2].rsplit(":", 1)[0] for t in destinos
          if t["scrapePool"] == "thor" and t["labels"].get("host") == "vanaheim"}
    if not dice(len(pi) == 1, "el job thor lee al Pi", f"{len(pi)} destinos con host=vanaheim"):
        return False
    pi = pi.pop()
    job = [t for t in destinos if t["scrapePool"] == "vanaheim"]
    if not dice(job, "existe el job vanaheim"):
        return False
    esperadas = [{"job": "vanaheim", "host": "vanaheim", "servicio": s, "instance": f"{pi}:{p}"}
                 for p, s in sorted(SERVICIOS.items())]
    orden = lambda e: e.get("instance", "")
    oculta = lambda x: str(x).replace(pi, "<el Pi>")
    vistas = sorted((t["labels"] for t in job), key=orden)
    dice(vistas == sorted(esperadas, key=orden), "sus destinos son los servicios que ya existen, en el Pi, con sus etiquetas",
         f"{oculta(vistas)}, y se esperaba {oculta(esperadas)}")
    urls = sorted(t["scrapeUrl"] for t in job)
    dice(urls == sorted(f"http://{pi}:{p}/metrics" for p in SERVICIOS), "lee /metrics por HTTP", oculta(urls))
    dice({t["scrapeInterval"] for t in job} == {"15s"}, "cada 15 s", {t["scrapeInterval"] for t in job})
    otros = [f'{t["scrapePool"]} {t["scrapeUrl"]}' for t in destinos if t["scrapePool"] != "vanaheim"
             and re.search(r":947[2-6]/", t["scrapeUrl"]) and pi in t["scrapeUrl"]]
    dice(not otros, "ningún otro job lee los puertos de Vanaheim", oculta(otros))
    return True


def comprueba_series(n):
    leidas = valor('count({job="vanaheim",instance=~".+:9472",__name__=~"vanaheim_.+|process_.+"})')
    dice(leidas == n, f"con {n} series, Mimir las guarda todas", leidas)
    bien = valor('count({job="vanaheim",instance=~".+:9472",host="vanaheim",servicio="vanaheimd",__name__=~"vanaheim_.+|process_.+"})')
    dice(bien == n and valor('count({job="otro"})') is None,
         "todas llevan el host y el servicio del job, aunque la métrica traiga los suyos", bien)


def comprueba_avisos(quien, alertas, servicio, ajeno=None):
    """Lo que leen la tablet (título y resumen) y el móvil (solo el resumen)."""
    if not dice(len(alertas) == 1, f"{quien}: una alerta, y es VanaheimServicioCaido",
                [a["labels"].get("servicio") for a in alertas]):
        return
    e, an = alertas[0]["labels"], alertas[0]["annotations"]
    dice((e.get("servicio"), e.get("host"), e.get("severity")) == (servicio, "vanaheim", "warning"),
         f"{quien}: lleva servicio, host y gravedad", e)
    titulo, resumen = an.get("titulo", ""), an.get("resumen", "")
    # Palabras enteras: `vanaheim` está dentro de `vanaheimd`.
    nombra = lambda texto, palabra: re.search(rf"(?<![\w-]){re.escape(palabra)}(?![\w-])", texto) is not None
    dice(nombra(titulo, servicio), f"{quien}: el título nombra el servicio", repr(titulo))
    dice(nombra(resumen, servicio), f"{quien}: el resumen nombra el servicio", repr(resumen))
    dice(nombra(resumen, "vanaheim"), f"{quien}: el resumen nombra el host", repr(resumen))
    dice(not re.search(r"\d+\.\d+\.\d+\.\d+", titulo + " " + resumen), f"{quien}: ni el título ni el resumen llevan una IP")
    todo = " ".join(an.values())
    dice(not re.search(r"<no value>|<error|\{\{|%!", todo), f"{quien}: las plantillas se resuelven", todo)
    if ajeno:
        dice(not nombra(todo, ajeno), f"{quien}: no nombra a {ajeno}, que está bien", todo)


def dentro():
    global series
    # Toda dirección es esta máquina: los destinos de prometheus.yml contestan aquí o rechazan la conexión.
    subprocess.run(["ip", "route", "add", "local", "0.0.0.0/0", "dev", "lo"], check=True)
    for puerto in (9471, *SERVICIOS):
        threading.Thread(target=ThreadingHTTPServer(("0.0.0.0", puerto), Pi).serve_forever, daemon=True).start()
    dice(True, "el Pi de la prueba escucha")

    def alertas(puerto):
        return [a for a in api(puerto, "alerts")["alerts"] if a["labels"]["alertname"].startswith("Vanaheim")]

    destinos = espera(lambda: api(9090, "targets", state="active")["activeTargets"], 40)
    if not dice(destinos, "el Prometheus del repo arranca"):
        return
    comprueba_avisos("un servicio futuro caído", espera(lambda: alertas(9091), 15) or [], "inventado", "vanaheimd")
    if not comprueba_job(destinos):
        return

    if not dice(lectura_posterior(0) == 1, f"una lectura con {LIMITE} series vale"):
        return
    comprueba_series(LIMITE)
    dice(not alertas(9090), "sano, la alerta no está ni pendiente")

    series, cambio = LIMITE + 1, time.time()
    if dice(lectura_posterior(cambio) == 0, f"una lectura con {LIMITE + 1} series se descarta y cuenta como caída"):
        # Las de la lectura anterior siguen consultables unos minutos: lo que no puede haber es ninguna más nueva.
        ultima = valor('max(timestamp({job="vanaheim",instance=~".+:9472",__name__=~"vanaheim_.+|process_.+"}))')
        dice(ultima is None or ultima <= cambio, "y no se guarda ninguna de sus series")
        # Pendiente: aún no han pasado los 5 min, que son de vanaheim-alertas.test.yml. Sus anotaciones ya están.
        comprueba_avisos("vanaheimd caído", espera(lambda: alertas(9090), 25) or [], "vanaheimd")


# --- Fuera: levanta los tres contenedores y los quita al acabar --------------------------------------------------------
def docker(*orden, **mas):
    return subprocess.run(["docker", *map(str, orden)], text=True, encoding="utf-8", errors="replace", **mas)


def fuera():
    tests = Path(__file__).resolve().parent
    prometheus, deploy = tests.parent, tests.parent.parent
    # vanaheimd ya tiene su alerta: en las unidades de Thor avisaría dos veces.
    for f in ("cd/README.md", "cd/yggdrasil-thor.sh"):
        listas = re.findall(r"THOR_UNIDADES(?:=\"|:-)[^\"}]*", (deploy / f).read_text(encoding="utf-8"))
        dice(listas and not any("vanaheimd" in u for u in listas), f"{f}: vanaheimd no está en THOR_UNIDADES")
    dice((prometheus / "rules/vanaheim-alertas.yml").is_file(), "existe rules/vanaheim-alertas.yml")
    imagen = re.search(r"image:\s*(prom/prometheus:\S+)", (deploy / "docker-compose.yml").read_text(encoding="utf-8")).group(1)

    nombre = f"prueba-vanaheim-{os.getpid()}"
    tmp = tempfile.mkdtemp()
    try:
        os.chmod(tmp, 0o755)                    # Prometheus no es root
        (Path(tmp) / "futuro.yml").write_text(FUTURO, encoding="utf-8")
        pi = docker("run", "-d", "--name", nombre, "--network", "none", "--cap-add", "NET_ADMIN", "-e", "PYTHONUTF8=1",
                    "-v", f"{tests.as_posix()}:/p:ro", PYTHON, "python", "-u", f"/p/{Path(__file__).name}", "dentro",
                    capture_output=True)
        if not dice(pi.returncode == 0, "entorno: arranca el Pi de la prueba", pi.stderr):
            return
        limite = time.monotonic() + 20
        while "escucha" not in docker("logs", nombre, capture_output=True).stdout and time.monotonic() < limite:
            time.sleep(0.2)
        for sufijo, config, puerto in (("mimir", "/etc/prometheus/prometheus.yml", 9090), ("futuro", "/tmp-prueba/futuro.yml", 9091)):
            r = docker("run", "-d", "--name", f"{nombre}-{sufijo}", "--network", f"container:{nombre}",
                       "-v", f"{prometheus.as_posix()}:/etc/prometheus:ro", "-v", f"{(prometheus / 'rules').as_posix()}:/reglas:ro",
                       "-v", f"{Path(tmp).as_posix()}:/tmp-prueba:ro", imagen, f"--config.file={config}",
                       "--storage.tsdb.path=/prometheus", f"--web.listen-address=127.0.0.1:{puerto}", capture_output=True)
            dice(r.returncode == 0, f"entorno: arranca el Prometheus {sufijo}", r.stderr)
        try:
            docker("logs", "-f", nombre, timeout=200)
        except subprocess.TimeoutExpired:
            pass
        codigo = docker("inspect", "-f", "{{.State.Status}} {{.State.ExitCode}}", nombre, capture_output=True).stdout.strip()
        if not dice(codigo == "exited 0", "las comprobaciones con Prometheus pasan", codigo):
            for sufijo in ("mimir", "futuro"):
                log = docker("logs", "--tail", "200", f"{nombre}-{sufijo}", stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout
                graves = [x for x in log.splitlines() if "level=ERROR" in x and "Alertmanager" not in x and "alertmanager" not in x]
                print("\n".join([f"-- errores del Prometheus {sufijo}:"] + graves[-5:]))
    finally:
        docker("rm", "-f", "-v", f"{nombre}-mimir", f"{nombre}-futuro", nombre, capture_output=True)
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    dentro() if sys.argv[1:] == ["dentro"] else fuera()
    print("todo bien" if not fallos else f"{fallos} fallo(s)", flush=True)
    sys.exit(1 if fallos else 0)

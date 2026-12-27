"""escenario.py — del compose real al de prueba-puerta.sh.

Parte de lo que devuelve `docker compose config --format json` sobre deploy/docker-compose.yml, no de una copia: la
puerta, Mimir y Loki se prueban con su imagen, sus límites, sus montajes y sus redes de verdad. Solo cambia lo que
impide correrlo en otra máquina (la lista está en el README):
  - nombres de contenedores, redes y volúmenes propios, y direcciones fijas de RFC 5737 en cada red;
  - el almacén de Loki en memoria (/srv/rapido solo existe en midgard);
  - la configuración de Mimir en una copia con los destinos de la casa cambiados, para no llamar a sus equipos;
  - fuera los demás servicios. En su lugar, los clientes de la prueba y un señuelo en heimdall.
Modo `completo` (prueba-puerta.sh): la puerta está cinco veces: con emisor, con VANAHEIM_EMISOR vacía, con ella sin
definir (cada una de su propio `compose config`) y otras dos con emisor sobre una copia de sus ficheros, para cambiarlos.
Modo `aguante` (prueba-aguante.sh): una puerta, y Mimir y Loki con la memoria que les queda libre en midgard. Vacíos usan
mucha menos que allí, así que con su límite real la prueba pasaría cosas que en midgard los tumban.
En los dos, `siembra` deja en Mimir unas horas de datos antes de que arranque, para tener qué consultar.

Uso: escenario.py <dir con base-*.json, prometheus/ y puerta-*/> <dir de tests> <completo|aguante>
"""
import copy
import json
import re
import sys
from pathlib import Path

PROYECTO = "prueba-puerta-vanaheim"
PYTHON = "python:3.12-alpine@sha256:b658b05ce9c4eb97ec6fc19424818a1f31993659c2b505a532f470e83807815d"
LOKI_ENTRADA = "yggdrasil_loki_entrada"
HEIMDALL = "yggdrasil_heimdall"
# Quién es quién. El último número vale en todas las redes; 17 es el Pi (VANAHEIM_EMISOR en prueba-puerta.sh).
DIRECCIONES = {"puerta-vanaheim": 10, "puerta-vacia": 11, "puerta-sin-definir": 12,
               "puerta-cambia": 13, "puerta-rota": 14, "mimir": 20, "loki": 22,
               "testigo": 30, "senuelo": 40, "pi": 17, "ajeno": 171, "vecino": 16}
# Lo que usan en midgard (dato de T-031, 2026-12-26) y lo que usan aquí recién arrancados, en MB
USO_REAL = {"mimir": 330, "loki": 190}
USO_VACIO = 50


def recorta(servicio, nombre):
    """Le deja el mismo margen que tiene en midgard. GOMEMLIMIT baja en la misma proporción, y sin swap: midgard no
    tiene, y aquí disimularía que se queda sin memoria."""
    antes = int(servicio["mem_limit"])
    ahora = antes - (USO_REAL[nombre] - USO_VACIO) * 1024 * 1024
    servicio["mem_limit"] = servicio["memswap_limit"] = str(ahora)
    entorno = servicio.get("environment") or {}
    if "GOMEMLIMIT" in entorno:
        n, unidad = re.fullmatch(r"(\d+)([A-Za-z]*)", entorno["GOMEMLIMIT"]).groups()
        entorno["GOMEMLIMIT"] = f"{int(n) * ahora // antes}{unidad}"
    print(f"{nombre}: {antes >> 20} MB en midgard, donde ya usa {USO_REAL[nombre]}; aquí {ahora >> 20} MB"
          + (f" y GOMEMLIMIT={entorno['GOMEMLIMIT']}" if "GOMEMLIMIT" in entorno else ""))


def siembra(fichero, ahora, aguante):
    """Cuatro horas de datos en OpenMetrics, hasta `ahora`. prueba:casa tiene una serie por valor raro de etiqueta; para
    prueba-aguante.sh, además, prueba_muchas: 400 series con un dato cada 5 s, como las sondas de la casa."""
    inicio = ahora - 4 * 3600
    with open(fichero, "w", encoding="utf-8", newline="\n") as f:
        f.write("# TYPE prueba:casa gauge\n")
        for i, v in enumerate(["b", "x y", "x+y", "a_b", "a.b:9115", "http://a/b~c-d", "uno,dos, tres", "0"]):
            f.writelines(f'prueba:casa{{valor="{v}",sala="{"ab"[i % 2]}"}} {(i + 1) * (t - inicio)} {t}\n'
                         for t in range(inicio, ahora + 1, 15))
        if aguante:
            f.write("# TYPE prueba_muchas gauge\n")
            for i in range(400):
                serie = f'prueba_muchas{{grupo="g{i % 10}",instance="equipo-{i}.example:9100",job="prueba",device="eth{i % 4}"}}'
                f.writelines(f"{serie} {(t - inicio) * (i + 1) % 9973}.{i:03} {t}\n" for t in range(inicio, ahora + 1, 5))
        f.write("# EOF\n")


def carga(ruta):
    return json.loads(Path(ruta).read_text(encoding="utf-8"))


def aborta(motivo):
    print(f"FALLO {motivo}")
    sys.exit(1)


def redes_de(servicio):
    return list(servicio.get("networks") or {})


def main():
    salida, tests, aguante = Path(sys.argv[1]), sys.argv[2], sys.argv[3] == "aguante"
    con_emisor, vacia, sin_definir = (carga(salida / f"base-{e}.json") for e in ("emisor", "vacia", "sin-definir"))
    prometheus = (salida / "prometheus").as_posix()
    servicios = con_emisor["services"]
    if "puerta-vanaheim" not in servicios:
        aborta("deploy/docker-compose.yml no tiene el servicio puerta-vanaheim")
    clave = {v.get("name"): k for k, v in con_emisor["networks"].items()}
    loki_entrada, heimdall = clave[LOKI_ENTRADA], clave[HEIMDALL]
    puerta = servicios["puerta-vanaheim"]
    comun = [r for r in redes_de(puerta) if r in redes_de(servicios["mimir"])]
    if not comun:
        aborta("puerta-vanaheim no comparte ninguna red con mimir")
    if loki_entrada not in redes_de(puerta):
        aborta(f"puerta-vanaheim no está en {LOKI_ENTRADA}")
    red_mimir = comun[0]
    subred = {heimdall: "203.0.113", loki_entrada: "198.51.100", red_mimir: "192.0.2"}

    final = {"name": PROYECTO, "services": {}, "networks": {}, "volumes": {"mimir-datos": {}}}
    for tipo in ("configs", "secrets"):
        if con_emisor.get(tipo):
            final[tipo] = copy.deepcopy(con_emisor[tipo])

    def pon(nombre, servicio, redes=None, **extra):
        s = copy.deepcopy(servicio)
        s.pop("depends_on", None)
        s["container_name"] = f"prueba-puerta-{nombre}"
        s["restart"] = "no" if nombre in ("pi", "ajeno", "vecino", "testigo", "senuelo") else s.get("restart", "no")
        s.update(extra)
        s["networks"] = {r: {**((s.get("networks") or {}).get(r) or {}),
                             **({"ipv4_address": f"{subred[r]}.{DIRECCIONES[nombre]}"} if r in subred else {})}
                         for r in (redes or redes_de(s))}
        final["services"][nombre] = s

    pon("puerta-vanaheim", puerta)
    for nombre in () if aguante else ("puerta-cambia", "puerta-rota"):
        copia = copy.deepcopy(puerta)
        copia.pop("ports", None)
        for v in copia.get("volumes", []):
            origen = Path(v["source"]).resolve()
            v["source"] = (salida / nombre / origen.relative_to(Path(tests).resolve().parent)).as_posix()
        pon(nombre, copia)
    for nombre, origen in () if aguante else (("puerta-vacia", vacia), ("puerta-sin-definir", sin_definir)):
        variante = copy.deepcopy(origen["services"]["puerta-vanaheim"])
        variante.pop("ports", None)
        # Si la configuración va en un `configs:` del compose, cada variante lleva la suya
        for tipo in ("configs", "secrets"):
            for uso in variante.get(tipo) or []:
                propio = f"{uso['source']}-{nombre}"
                final[tipo][propio] = {k: v for k, v in origen[tipo][uso["source"]].items() if k != "name"}
                uso["source"] = propio
        pon(nombre, variante)
    for tipo in ("configs", "secrets"):
        for v in final.get(tipo, {}).values():
            v.pop("name", None)

    mimir = copy.deepcopy(servicios["mimir"])
    for v in mimir["volumes"]:
        if v["target"] == "/etc/prometheus":
            v["source"] = prometheus
    if aguante:
        recorta(mimir, "mimir")
    pon("mimir", mimir)
    siembra(salida / "siembra.om", int((salida / "ahora").read_text()), aguante)
    datos = next(v for v in mimir["volumes"] if v["target"] == "/prometheus")
    final["services"]["siembra"] = {
        "image": mimir["image"], "container_name": "prueba-puerta-siembra", "network_mode": "none", "entrypoint": ["promtool"],
        "command": ["tsdb", "create-blocks-from", "openmetrics", "/siembra.om", "/prometheus"],
        "volumes": [datos, {"type": "bind", "source": (salida / "siembra.om").as_posix(), "target": "/siembra.om", "read_only": True}]}
    loki = copy.deepcopy(servicios["loki"])
    loki["volumes"] = [v for v in loki["volumes"] if v["target"] != "/loki"]
    if aguante:                                # en memoria contaría en su límite: un volumen, que nace con su dueño
        recorta(loki, "loki")
        loki["volumes"].append({"type": "volume", "source": "loki-datos", "target": "/loki"})
        final["volumes"]["loki-datos"] = {}
    else:
        loki["tmpfs"] = [*loki.get("tmpfs", []), "/loki:uid=10001,gid=10001"]
    pon("loki", loki)

    cliente = {"image": PYTHON, "init": True, "command": ["sleep", "600"], "read_only": True, "tmpfs": ["/tmp"],
               "volumes": [{"type": "bind", "source": tests, "target": "/p", "read_only": True}]}
    for nombre in ("pi",) if aguante else ("pi", "ajeno", "vecino"):
        pon(nombre, cliente, [red_mimir])
    pon("testigo", cliente, [red_mimir, loki_entrada])
    if not aguante:
        pon("senuelo", cliente, [heimdall], command=["python", "/p/sonda.py", "senuelo"])

    usadas = {r for s in final["services"].values() for r in s.get("networks", ())}
    for r in usadas:
        definicion = {k: v for k, v in con_emisor["networks"][r].items() if k not in ("name", "ipam")}
        if r in subred:
            definicion["ipam"] = {"config": [{"subnet": f"{subred[r]}.0/24", "gateway": f"{subred[r]}.1"}]}
        final["networks"][r] = {**definicion, "name": f"prueba-puerta-{r}"}

    # Los destinos de la casa no se tocan desde una prueba: su primer trozo de dirección se cambia por el de RFC 5737
    fichero = Path(prometheus) / "prometheus.yml"
    texto = fichero.read_text(encoding="utf-8")
    fichero.write_text(re.sub(r"\b192\.168\.\d+\.", "192.0.2.", texto), encoding="utf-8", newline="\n")

    def escribe(nombre):
        (salida / nombre).write_text(json.dumps(final, indent=1), encoding="utf-8", newline="\n")

    escribe("escenario.json")
    # El mismo, con Mimir y Loki en otra dirección: al aplicarlo, docker los recrea
    for nombre, nuevo in (("mimir", 21), ("loki", 23)):
        for r, c in final["services"][nombre]["networks"].items():
            if r in subred:
                c["ipv4_address"] = f"{subred[r]}.{nuevo}"
    escribe("mudanza.json")


main()

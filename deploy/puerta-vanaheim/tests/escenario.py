"""escenario.py — del compose real al de prueba-puerta.sh.

Parte de lo que devuelve `docker compose config --format json` sobre deploy/docker-compose.yml, no de una copia: la
puerta, Mimir y Loki se prueban con su imagen, sus límites, sus montajes y sus redes de verdad. Solo cambia lo que
impide correrlo en otra máquina (la lista está en el README):
  - nombres de contenedores, redes y volúmenes propios, y direcciones fijas de RFC 5737 en cada red;
  - el almacén de Loki en memoria (/srv/rapido solo existe en midgard);
  - la configuración de Mimir en una copia con los destinos de la casa cambiados, para no llamar a sus equipos;
  - fuera los demás servicios. En su lugar, los clientes de la prueba y un señuelo en heimdall.
La puerta está tres veces: con emisor, con VANAHEIM_EMISOR vacía y con ella sin definir, cada una de su propio
`compose config`.

Uso: escenario.py <con emisor.json> <vacia.json> <sin definir.json> <dir de salida> <dir de tests> <dir de prometheus>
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
DIRECCIONES = {"puerta-vanaheim": 10, "puerta-vacia": 11, "puerta-sin-definir": 12, "mimir": 20, "loki": 22,
               "testigo": 30, "senuelo": 40, "pi": 17, "ajeno": 171, "vecino": 16}


def carga(ruta):
    return json.loads(Path(ruta).read_text(encoding="utf-8"))


def aborta(motivo):
    print(f"FALLO {motivo}")
    sys.exit(1)


def redes_de(servicio):
    return list(servicio.get("networks") or {})


def main():
    con_emisor, vacia, sin_definir = (carga(a) for a in sys.argv[1:4])
    salida, tests, prometheus = Path(sys.argv[4]), sys.argv[5], sys.argv[6]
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
    for nombre, origen in (("puerta-vacia", vacia), ("puerta-sin-definir", sin_definir)):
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
    pon("mimir", mimir)
    loki = copy.deepcopy(servicios["loki"])
    loki["volumes"] = [v for v in loki["volumes"] if v["target"] != "/loki"]
    loki["tmpfs"] = [*loki.get("tmpfs", []), "/loki:uid=10001,gid=10001"]
    pon("loki", loki)

    cliente = {"image": PYTHON, "init": True, "command": ["sleep", "600"], "read_only": True, "tmpfs": ["/tmp"],
               "volumes": [{"type": "bind", "source": tests, "target": "/p", "read_only": True}]}
    for nombre in ("pi", "ajeno", "vecino"):
        pon(nombre, cliente, [red_mimir])
    pon("testigo", cliente, [red_mimir, loki_entrada])
    pon("senuelo", cliente, [heimdall], command=["python", "/p/sonda.py", "senuelo"])

    usadas = {r for s in final["services"].values() for r in s["networks"]}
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

"""comprueba_compose.py — las comprobaciones de prueba-compose.sh sobre el compose ya interpretado.

Uso: comprueba_compose.py <dir con base-*.json y cd-*.json> <deploy/> <HOST_LAN_IP de la prueba>
"""
import json
import re
import sys
from pathlib import Path

TMP, DEPLOY, IP_LAN = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
ENVS = ("emisor", "vacia", "sin-definir")
PUERTA = "puerta-vanaheim"
fallos = 0


def dice(bien, texto, detalle=""):
    global fallos
    print(("ok    " if bien else "FALLO ") + texto + (f": {detalle}" if detalle and not bien else ""))
    fallos += not bien


def redes(servicio):
    return set(servicio.get("networks") or {})


# --- Privacidad: ni direcciones privadas ni MAC reales en lo que añade la tarea -----------------------------------------
PRIVADA = re.compile(r"(?<![\d.])(?:10\.\d{1,3}|192\.168|172\.(?:1[6-9]|2\d|3[01])|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7]))"
                     r"\.\d{1,3}\.\d{1,3}(?![\d.])")
MAC = re.compile(r"(?i)(?<![0-9a-f:])(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}(?![0-9a-f:])")


def direcciones(texto):
    macs = [m for m in MAC.findall(texto) if not re.match("0[01]:00:5e:00:53:", m.lower().replace("-", ":"))
            and set(m) - set("0fF:-")]                      # ni las de documentación ni las de relleno (00:… y ff:…)
    return len(PRIVADA.findall(texto)) + len(macs)          # solo cuántas: si las hay, no se repiten en el log del CI


ficheros = [f for f in (DEPLOY / "puerta-vanaheim").rglob("*") if f.is_file() and f.suffix != ".pyc"]
ficheros += [f for f in (DEPLOY / "host/vecino-pi.sh", DEPLOY / "host/install-host.sh", DEPLOY / "host/tests/prueba-vecino-pi.sh") if f.exists()]
con = [f.relative_to(DEPLOY).as_posix() for f in ficheros if direcciones(f.read_text(encoding="utf-8", errors="replace"))]
# El bloque de la puerta en el compose, con los comentarios que lleva encima y dentro
bloque = re.search(r"(?m)(?:^  #.*\n)*^  puerta-vanaheim:\n(?:(?:    .*|\s*)\n)*", (DEPLOY / "docker-compose.yml").read_text(encoding="utf-8"))
if bloque and direcciones(bloque.group(0)):
    con.append("docker-compose.yml")

ejemplo = (DEPLOY / ".env.example").read_text(encoding="utf-8")
if direcciones(ejemplo.replace("172.17" + ".0.1", "")):     # la de docker0, que ya estaba (partida, por esta misma regla)
    con.append(".env.example")
dice(not con, "ninguna dirección privada ni MAC real en lo que añade la tarea", ", ".join(con))
lineas = re.findall(r"^#? ?VANAHEIM_EMISOR=(\S*)", ejemplo, re.M)
dice(len(lineas) == 1, "deploy/.env.example documenta VANAHEIM_EMISOR", f"{len(lineas)} líneas")
dice(all(v == "" or v.startswith("192.0.2.") for v in lineas), "y su valor de ejemplo es de RFC 5737 o está vacío")

# --- El servicio existe en los dos compose -----------------------------------------------------------------------------
docs = {(c, e): json.loads((TMP / f"{c}-{e}.json").read_text(encoding="utf-8")) for c in ("base", "cd") for e in ENVS}
faltan = sorted({c for (c, _), d in docs.items() if PUERTA not in d["services"]})
dice(not faltan, f"el servicio {PUERTA} está en el compose base y en el de despliegue", "falta en " + ", ".join(faltan))
if faltan:
    print(f"\n{fallos} comprobación(es) fallan")
    sys.exit(1)
for (c, e), d in docs.items():
    if d["services"][PUERTA] != docs["base", e]["services"][PUERTA]:
        dice(False, f"docker-compose.cd.yml no cambia la puerta ({e})")

d = docs["cd", "emisor"]                                   # el de producción, que incluye al base
s = d["services"][PUERTA]
texto = json.dumps([x["services"][PUERTA] for x in docs.values()])

# --- El contenedor ------------------------------------------------------------------------------------------------------
dice(s.get("container_name") == "yggdrasil-puerta-vanaheim", "container_name yggdrasil-puerta-vanaheim", str(s.get("container_name")))
dice(re.search(r"@sha256:[0-9a-f]{64}$", s.get("image", "")) is not None and "build" not in s, "imagen fijada por digest", s.get("image", "sin image"))
dice("nginx" in s.get("image", ""), "la imagen es de nginx", s.get("image", ""))
dice(s.get("read_only") is True, "read_only")
dice([x.upper() for x in s.get("cap_drop", [])] == ["ALL"] and not s.get("cap_add"), "cap_drop: ALL, sin cap_add")
dice(int(s.get("mem_limit", 0)) == 32 * 1024 * 1024, "mem_limit 32m", str(s.get("mem_limit")))
dice(any(re.fullmatch(r"no-new-privileges([:=]true)?", o) for o in s.get("security_opt", [])), "no-new-privileges")
dice(not any("unconfined" in o for o in s.get("security_opt", [])), "sin apagar seccomp ni AppArmor")
dice(not s.get("privileged") and not any(s.get(k) for k in ("devices", "pid", "ipc", "network_mode", "userns_mode", "volumes_from")),
     "sin privilegios, dispositivos ni espacios del host")
dice(str(s.get("user", "")).split(":")[0] not in ("0", "root"), "usuario no root (el efectivo lo mira prueba-puerta.sh)")
dice(s.get("restart") in ("unless-stopped", "always"), "vuelve sola tras un reinicio de midgard", str(s.get("restart")))
dice((s.get("logging") or {}).get("options", {}).get("max-size") is not None, "log con rotación, como los demás")
montajes = [v for v in s.get("volumes", []) if v.get("type") != "tmpfs"]
dice(all(v.get("read_only") for v in montajes), "montajes solo de lectura", str([v["target"] for v in montajes if not v.get("read_only")]))
raiz = (DEPLOY / "puerta-vanaheim").resolve()
fuera = [v["source"] for v in montajes if v.get("type") != "bind" or not Path(v["source"]).resolve().is_relative_to(raiz)]
dice(not fuera, "solo monta deploy/puerta-vanaheim/", ", ".join(fuera))
dice("centinela-secreto" not in texto, "ningún secreto del .env llega a la puerta")
dice(not direcciones(texto), "ninguna dirección de la casa en el servicio, tampoco como valor por defecto")
dice(not {"mimir", "loki"} & set(s.get("depends_on") or {}),
     "no depende de mimir ni de loki para arrancar (si Loki no levanta, compose no la dejaría arrancar)")

# --- Puertos --------------------------------------------------------------------------------------------------------------
puertos = sorted((p.get("host_ip") or "todas", str(p.get("published")), p.get("protocol")) for p in s.get("ports", []))
dice(puertos == [(IP_LAN, "3101", "tcp"), (IP_LAN, "9090", "tcp")], "publica 9090 y 3101, solo en HOST_LAN_IP", str(puertos))
for n in ("mimir", "loki"):
    dice(not d["services"][n].get("ports"), f"{n} sigue sin puertos publicados")

# --- Redes ----------------------------------------------------------------------------------------------------------------
nombre = {k: v.get("name") for k, v in d["networks"].items()}
clave = {v: k for k, v in nombre.items()}
loki_entrada, heimdall = clave["yggdrasil_loki_entrada"], clave["yggdrasil_heimdall"]
quienes = {r: {n for n, x in d["services"].items() if r in redes(x)} for r in d["networks"]}
propias = redes(s) - {loki_entrada}
dice(loki_entrada in redes(s) and len(propias) == 1, "está en yggdrasil_loki_entrada y en una red más", str(sorted(redes(s))))
dice(quienes[loki_entrada] == {"loki", "loki-puerta", PUERTA}, "en yggdrasil_loki_entrada, solo Loki y sus dos puertas",
     str(sorted(quienes[loki_entrada])))
for r in propias:
    dice(quienes[r] == {"mimir", PUERTA}, f"la red {nombre[r]} es solo de Mimir y la puerta", str(sorted(quienes[r])))
    dice(not d["networks"][r].get("external"), f"la red {nombre[r]} la crea este compose")
dice(not any(s.get(k) for k in ("links", "external_links", "extra_hosts")), "sin enlaces ni extra_hosts")
dice(redes(d["services"]["mimir"]) == {heimdall} | propias, "Mimir sigue en heimdall y solo gana la red de la puerta",
     str(sorted(redes(d["services"]["mimir"]))))
dice(redes(d["services"]["loki"]) == {heimdall, loki_entrada}, "Loki no cambia de redes", str(sorted(redes(d["services"]["loki"]))))

# --- La loki-puerta de nidavellir queda igual ------------------------------------------------------------------------------
lp = d["services"]["loki-puerta"]
dice(lp.get("command") == ["TCP-LISTEN:3100,fork,reuseaddr,range=192.0.2.2/32", "TCP:loki:3100,connect-timeout=5"],
     "loki-puerta: mismo socat y mismo filtro (LOKI_EMISORES)", str(lp.get("command")))
dice([(p["host_ip"], str(p["published"]), p["target"]) for p in lp.get("ports", [])] == [(IP_LAN, "3100", 3100)],
     "loki-puerta: mismo puerto")
dice(redes(lp) == {loki_entrada}, "loki-puerta: misma red")
dice(lp.get("read_only") is True and lp.get("cap_drop") == ["ALL"] and lp.get("user") == "65534:65534", "loki-puerta: mismo encierro")

print(f"\n{fallos} comprobación(es) fallan" if fallos else "\ntodas las comprobaciones pasan")
sys.exit(1 if fallos else 0)

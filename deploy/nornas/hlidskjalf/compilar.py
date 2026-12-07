"""compilar.py: arma la página de Hlidskjalf y su CSP. La usan generar-flujo.py (el flujo de Nornas) y
hlidskjalf/vista-previa.py (la tablet en desarrollo), así que las dos sirven exactamente la misma página.

- index.html con tablero.css y tablero.js en línea, en lugar de sus marcas.
- Inter (inter-latin.woff2, HIG-230) en base64 dentro del @font-face de tablero.css, en lugar de su marca.
- CSP por hash: solo esos bloques de estilo y de script (más los que se añadan, como el medidor de la vista
  previa), fuentes solo de `data:` y ningún origen externo.
"""
import base64
import hashlib
from pathlib import Path

AQUI = Path(__file__).parent
FUENTES = ("index.html", "tablero.css", "tablero.js", "inter-latin.woff2", "compilar.py")
MARCA_FUENTE = "/* inter-latin.woff2 */"


def sha(texto):
    return "'sha256-" + base64.b64encode(hashlib.sha256(texto.encode("utf-8")).digest()).decode() + "'"


def pagina(scripts_extra=()):
    """Devuelve (html, csp). `scripts_extra`: JavaScript que se añade antes de </body> con su hash en la CSP."""
    css = (AQUI / "tablero.css").read_text(encoding="utf-8")
    js = (AQUI / "tablero.js").read_text(encoding="utf-8")
    html = (AQUI / "index.html").read_text(encoding="utf-8")
    assert css.count(MARCA_FUENTE) == 1, MARCA_FUENTE
    css = css.replace(MARCA_FUENTE, base64.b64encode((AQUI / "inter-latin.woff2").read_bytes()).decode())
    for marca, contenido in (("/* tablero.css */", css), ("/* tablero.js */", js)):
        assert html.count(marca) == 1, marca
        html = html.replace(marca, contenido)
    for extra in scripts_extra:
        html = html.replace("</body>", "<script>" + extra + "</script></body>")
    script_src = " ".join([sha(js)] + [sha(x) for x in scripts_extra])
    csp = (f"default-src 'none'; script-src {script_src}; style-src {sha(css)}; font-src data:; connect-src 'self'; "
           "img-src 'self' data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
    return html, csp

#!/usr/bin/env python3
"""subconjunto-inter.py: el woff2 de Inter que embebe Hlidskjalf (HIG-222, HIG-230).

Parte de Inter 4.1 variable (InterVariable.ttf del zip oficial) y deja:
- los caracteres del tablero: ASCII imprimible, Latin-1 (español: áéíóúüñ¿¡, y · ° × º ª) y los signos que usa
  o usará (flechas, ●, guiones, comillas, ≤ ≥ ≈ −, €, №);
- el eje wght de 400 a 700 y el eje opsz entero (14 a 32): el navegador elige el tamaño óptico de cada cuerpo;
- las funciones OpenType kern, tnum (reloj y cifras), ccmp, locl, mark, mkmk, calt y case;
- los nombres 0 a 6, que la OFL pide conservar, y sin hinting: la tablet tiene 207 ppp.

El orden importa: primero el subconjunto y después el recorte del eje wght (al revés, fontTools 4.69 falla con
KeyError '.notdef').

No se ejecuta suelto: lo lanza subconjunto-inter.sh dentro de un contenedor con fontTools fijado.
    python3 subconjunto-inter.py Inter-4.1.zip salida.woff2
"""
import io
import sys
import zipfile

from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

EXTRA = [0x2009, 0x200A, 0x202F, 0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026, 0x2032, 0x2033,
         0x2190, 0x2191, 0x2192, 0x2193, 0x2212, 0x2264, 0x2265, 0x2248, 0x25CF, 0x25CB, 0x25B2, 0x25BC, 0x20AC, 0x2116]
FUNCIONES = ["kern", "tnum", "ccmp", "locl", "mark", "mkmk", "calt", "case"]


def main(zip_path, salida):
    ttf = zipfile.ZipFile(zip_path).read("InterVariable.ttf")
    # Sin recalcular la fecha de la tabla head: así el mismo zip da el mismo woff2, byte a byte
    fuente = TTFont(io.BytesIO(ttf), recalcTimestamp=False)
    cmap = fuente.getBestCmap()
    unicodes = [u for u in list(range(0x20, 0x7F)) + list(range(0xA0, 0x100)) + EXTRA if u in cmap]

    opts = subset.Options()
    opts.flavor = "woff2"
    opts.layout_features = FUNCIONES
    opts.name_IDs = [0, 1, 2, 3, 4, 5, 6]
    opts.name_legacy = True
    opts.notdef_outline = True
    opts.hinting = False
    opts.desubroutinize = True
    s = subset.Subsetter(opts)
    s.populate(unicodes=unicodes)
    s.subset(fuente)
    fuente = instancer.instantiateVariableFont(fuente, {"wght": (400, 700)})
    fuente.recalcTimestamp = False

    fuente.flavor = "woff2"
    buf = io.BytesIO()
    fuente.save(buf)
    with open(salida, "wb") as f:
        f.write(buf.getvalue())
    ejes = [(a.axisTag, a.minValue, a.maxValue) for a in fuente["fvar"].axes]
    print(f"{salida}: {len(buf.getvalue())} bytes, {fuente['maxp'].numGlyphs} glifos, {len(unicodes)} caracteres, ejes {ejes}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])

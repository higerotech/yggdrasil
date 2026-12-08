# Identidad YGGDRASIL: isotipo y marca

* **Estado:** approved
* **Fecha:** 2026-12-06
* **Decisores:** Jeremi Alcala
* **Fase AI-DLC:** 00-project
* **Versión:** 1.0.1
* **Issue:** HIG-227 (hito 2 · Diseño de Hlidskjalf V2)
* **Requisito:** RF11 del PRD [F-002](../../01-requirements/hlidskjalf-v2.md); colores del [sistema visual](../../02-design/hlidskjalf-v2-sistema-visual.md)

El isotipo es un **árbol de líneas dentro de un anillo**: el tronco, dos pares de ramas, dos pares
de raíces y la raíz central. Es el árbol que conecta los mundos, en geometría simple y sin
ornamento. Es vectorial, monocromo y no usa ningún color de estado.

## Ficheros

| Fichero | Uso | Color |
|---|---|---|
| [`yggdrasil-isotipo.svg`](yggdrasil-isotipo.svg) | Corte completo: cabecera del tablero y documentos. **Desde 40 px** | `currentColor` |
| [`yggdrasil-isotipo-pequeno.svg`](yggdrasil-isotipo-pequeno.svg) | Corte pequeño: **de 16 a 32 px**. Trazo de 5, anillo más opaco y sin las tres raíces centrales, que a 16 px se empastan | `currentColor` |
| [`yggdrasil-horizontal.svg`](yggdrasil-horizontal.svg) | Marca horizontal: isotipo + YGGDRASIL + «EVERYTHING IS CONNECTED» | isotipo `currentColor` (por defecto `#B4C7D9`); texto `#EDF2F9` y `#94A3B8` |
| [`yggdrasil-favicon.svg`](yggdrasil-favicon.svg) | Favicon: corte pequeño al 84 % sobre la tarjeta redondeada | fijo: `#141C26` y `#B4C7D9` |
| `hlidskjalf/app/res/drawable-anydpi-v26/icono.xml` | Icono adaptativo (Android 8+): fondo `@color/icono_fondo` y capa [`icono_frente.xml`](../../../hlidskjalf/app/res/drawable/icono_frente.xml) | fijo |
| [`hlidskjalf/app/res/drawable/icono.xml`](../../../hlidskjalf/app/res/drawable/icono.xml) | Icono para Android 7.1, sin máscara adaptativa | fijo |
| [`fuentes/yggdrasil-identidad-original.svg`](fuentes/yggdrasil-identidad-original.svg) | Fuente de partida de la marca tipográfica, sin tocar | — |

La maqueta de la que sale el isotipo está en
[`docs/02-design/hlidskjalf-v2-maqueta.svg`](../../02-design/hlidskjalf-v2-maqueta.svg) (grupo
`translate(21 10)`), sin tocar.

## Geometría

Lienzo de 68 × 68 con el anillo centrado en (34, 34) y radio 31. Trazo de 2,6, extremos y uniones
redondeados, anillo al 40 % de opacidad. Es la geometría de la maqueta **sin cambios**. Lo único
que cambia en la limpieza es lo de alrededor: `viewBox` ajustado, sin `font-family` de sistema, con
`<title>` y con `currentColor`.

```text
tronco        M34 9 V51
ramas         34,28 → 18,12 · 50,12        34,38 → 9,24 · 59,24
raíces        34,51 → 16,62 · 52,62        34,48 → 9,49 · 59,49        34,51 → 34,65
```

Las dos raíces diagonales terminan a 33,3 del centro, fuera del anillo, que tiene radio 31. Es así
en la maqueta y se mantiene: el árbol rompe el anillo por abajo.

## Reglas de uso

- **Color:** en el tablero, `color: var(--isotipo)` (`#B4C7D9`) sobre `--tarjeta` o `--fondo`. Nunca
  con un color de estado: el isotipo no informa de nada.
- **Tamaño:** el corte completo, desde 40 px; el corte pequeño, de 16 a 32 px. Entre 32 y 40 px,
  el pequeño.
- **Aire:** como mínimo un cuarto del lado del isotipo alrededor (17 en el lienzo de 68). En la
  cabecera, 16 px hasta la palabra YGGDRASIL, como en la maqueta.
- **En la página:** el isotipo va **en línea** en `index.html` y el favicon como `data:`. La CSP de
  Nornas solo admite imágenes de `'self'` y `data:`. La marca, en cambio, es texto HTML con Inter,
  así que se lee y se puede seleccionar. `yggdrasil-horizontal.svg` es la referencia, con
  `textLength` para fijar los anchos sea cual sea la fuente.
- **No:** girarlo, rellenarlo, añadirle sombras o degradados, ni separar el árbol del anillo.

## Iconos de Android

- **Adaptativo (Android 8+).** Capa de 108 dp con el isotipo al 80 %: el anillo mide 52 dp de los 72
  visibles y todo cae dentro del círculo seguro de 66 dp. El trazo es de 4 (3,2 dp) y a 48 dp en el
  lanzador queda en unos 2,1 dp, 3 px a 1,5x. Funciona con la máscara redonda y con la cuadrada.
- **Android 7.1.** La tarjeta redondeada de 44 dp con el isotipo al 56 %.
- **Vectores, no PNG por densidad.** La app pide la API 25 como mínimo, y Android dibuja vectores
  desde la API 21: no hace falta guardar ficheros binarios ni regenerarlos.
- **El manifiesto no cambia** (`@drawable/icono`): Android elige la versión por la API. El icono
  llegó con el APK 0.2.0 de HIG-231, junto con la etiqueta «HLIDSKJALF».

## Comprobación

Hoja renderizada a 1:1 con Chrome sin interfaz (1 px = 1 px físico de la tablet, gracias al `zoom`
del sistema visual):

- cabecera a 68 px;
- corte completo a 40 px;
- los dos cortes a 32, 24 y 16 px;
- favicon a 32 y 16 px;
- lanzador a 72 y 96 px, con máscara redonda, cuadrada y de Android 7.1;
- marca horizontal.

A 16 px el corte completo se empasta; el pequeño se sigue leyendo. Los recursos de Android
compilan con `construir.sh` (aapt2 los resuelve: `drawable/icono` con su variante `anydpi-v26`).
En la tablet real se comprobó el 2026-12-06 con el APK 0.2.0 (HIG-231): la ficha de la app en Ajustes
enseña el icono adaptativo con la máscara redonda y la etiqueta «HLIDSKJALF».

## Aprobación

Jeremi aprobó el isotipo, sus cortes y los iconos el 2026-12-06, con la hoja renderizada delante (HIG-227).

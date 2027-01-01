# Hlidskjalf V2 — sistema visual: escala, legibilidad, tokens y retícula

* **Estado:** approved
* **Fecha:** 2027-01-01
* **Decisores:** Jeremi
* **Fase AI-DLC:** 02-design
* **Versión:** 0.1.17
* **Linear:** HIG-226 (hito «2 · Diseño», Gate 1 de la V2)
* **Requisitos:** RF01, RF12, RNF01, RNF02 y RNF05 del [PRD F-002](../01-requirements/hlidskjalf-v2.md)

Convierte la maqueta [`hlidskjalf-v2-maqueta.svg`](hlidskjalf-v2-maqueta.svg) (1920 × 1200, 2026-12-06) en reglas que `tablero.css` pueda
aplicar. Todas las medidas de este documento son **px de maqueta**.

## 1. Escala: se maqueta en px de la maqueta y se aplica `zoom` a la raíz
La tablet T11620-6 tiene 1920 × 1200 px físicos, y la página ve 1280 × 800 px CSS con `devicePixelRatio` 1,5.

**Decisión.**

```css
html { zoom: calc(100vw / 1920px); }   /* 1 px de maqueta = 1 px físico en la tablet */
```

- La página sigue con `<meta name="viewport" content="width=device-width, initial-scale=1">`.
- **No cambia `Tablero.java`**: no hacen falta `setUseWideViewPort` ni `setLoadWithOverviewMode`.

**Comprobado en la tablet real** el 2026-12-06, con un elemento fuera de pantalla medido por DevTools y borrado
después:

| Medida | Resultado |
|---|---|
| WebView | Chromium 140, `innerWidth` 1280, `innerHeight` 800, `devicePixelRatio` 1,5 |
| `CSS.supports("zoom", …)` y aritmética tipada `calc(100vw / 1920px)` | Las dos, sí |
| Caja de 1920 px con `zoom` 2/3 | 1280 px CSS: ocupa el ancho exacto |
| Línea de 1 px de maqueta | 0,667 px CSS = **1 px físico**, nítida |
| Alto útil | 800 / (2/3) = 1200 px de maqueta |

| Alternativa | Por qué no |
|---|---|
| `<meta viewport width=1920>` más `setUseWideViewPort` y `setLoadWithOverviewMode` | Ata el despliegue de la página al APK nuevo: con el APK actual, la página V2 se maquetaría a 1280 y se desbordaría. Además, la vista previa de escritorio no lo reproduce |
| Maquetar en 1280 × 800 escalando a mano a 2/3 | El mismo tamaño físico, pero con medidas fraccionarias (1 px = 0,667) y sin poder medir contra la maqueta |

Las dos alternativas dan **el mismo tamaño físico**. La escala no decide la legibilidad: la decide la maqueta.

## 2. Legibilidad: a 3 m por color, a 1 m el detalle
La pantalla tiene **207 ppp reales** (`dumpsys display`: xDpi 207,3; Android redondea la densidad a 240) y unas 11″:
1 px de maqueta mide 0,12 mm.

Distancias de lectura. «Se distingue» es el umbral de visión normal, con una letra de 5 minutos de arco; «se lee
cómodo» es tres veces mayor. Altura de mayúscula de Inter ≈ 0,73 del cuerpo.

| Elemento | Cuerpo | Altura de mayúscula | Se distingue hasta | Se lee cómodo a |
|---|---|---|---|---|
| Reloj | 48 px | ≈ 4,3 mm | ≈ 3,0 m | ≈ 1 m |
| Cifra de KPI | 42 px | ≈ 3,8 mm | ≈ 2,6 m | ≈ 0,9 m |
| Estado global | 20–22 px | ≈ 2,0 mm | ≈ 1,4 m | ≈ 0,5 m |
| Metadatos | 14–15 px | ≈ 1,3 mm | ≈ 0,9 m | ≈ 0,3 m |
| Etiquetas de sparkline | 11 px | ≈ 1,0 mm | ≈ 0,7 m | — |

**Decisión de Jeremi (2026-12-06): maqueta fiel; a 3 m, el estado se lee por color.**
- **A 3 m** se distinguen el separador de 3 px de la cabecera con el color del estado global, el tinte de cada
  incidente (crítico o atención), los colores de las tiras y el reloj.
- **A 1 m** se lee el detalle: el estado en texto, los incidentes y las cifras.
- **Texto mínimo de 12 px** en toda la página. La maqueta tiene 29 textos de 10–11 px, sobre todo etiquetas de ejes
  y de segmentos, que suben a 12 px.
- El criterio de aceptación del PRD se corrige a esto (PRD 0.2.0).

## 3. Tokens
Variables CSS para `tablero.css`, con los nombres en español como en la V1. Son los colores de la maqueta, salvo dos
de las tiras de segmentos que se ajustan tras validarlos (sección 4).

### Superficies y líneas
| Token | Valor | Uso |
|---|---|---|
| `--fondo` | `#090E15` | Fondo de la página |
| `--tarjeta` | `#141C26` | Cabecera y tarjetas |
| `--panel` | `#0D141D` | Paneles dentro de una tarjeta |
| `--borde` | `#293442` | Borde de las tarjetas (1 px), separadores, pista de las barras de uso |
| `--borde-fuerte` | `#344155` | Separador que tiene que verse más (uno en la maqueta) |

### Texto
| Token | Valor | Uso | Contraste sobre `--tarjeta` |
|---|---|---|---|
| `--texto` | `#EDF2F9` | Cifras, nombres, YGGDRASIL, reloj | 15,3:1 |
| `--texto-2` | `#94A3B8` | Identificador, títulos de KPI, fecha, «Actualizado hace…» | 6,7:1 |
| `--etiqueta` | `#A4B1C2` | Subtítulo de los KPI («Disponible», «Operativos») | 7,9:1 |
| `--tenue` | `#8293A8` | Etiquetas de ejes («60 min», «Ahora») | 5,5:1 |
| `--contador` | `#B8A98A` | Línea de contadores dentro de la pastilla de estado | 7,4:1 |

### Estados (reservados: nunca se usan para series)
| Token | Valor | Estado | Uso |
|---|---|---|---|
| `--ok` | `#4DD398` | SALUDABLE / OPERACIÓN NORMAL | Texto, punto, línea |
| `--atencion` | `#EAB54A` | ATENCIÓN / DEGRADADA / hallazgo | Texto, punto, línea, separador |
| `--critico` | `#F87171` | CRÍTICA / CAÍDA | Texto, punto, línea, separador |
| `--nodato` | `#94A3B8` | SIN DATOS (texto) | Se escribe con el color del texto secundario: `#64748B` no llega a 4,5:1 |

Atención y degradado comparten el ámbar, como en la maqueta, y se distinguen por el texto. Un cuarto color, naranja,
empeoraría la separación para daltonismo.

**Regla:** el estado nunca va solo por color. Siempre lleva texto («● DEGRADADA») o el valor con su unidad.

### Tiras de segmentos
| Token | Valor | Uso |
|---|---|---|
| `--seg-ok` | `#2A7A57` | Segmento sano (la maqueta usaba `#318A62`) |
| `--seg-atencion` | `#EAB54A` | Segmento degradado |
| `--seg-critico` | `#F87171` | Segmento caído o fallido |
| `--seg-nodato` | `#293442` | Sin datos: un **hueco** del color del borde (la maqueta usaba `#64748B`) |

### Datos, tintes e identidad
| Token | Valor | Uso |
|---|---|---|
| `--dato` | `#83B6FD` | Series neutras: throughput, sparklines sin estado, puntos de medición |
| `--tinte-critico` | `#281D24` | Fondo de un incidente crítico |
| `--tinte-atencion` | `#28241B` | Fondo de un incidente de atención |
| `--tinte-estado` | `#30271A` | Pastilla del estado global cuando está DEGRADADA (variante crítica: `--tinte-critico`) |
| `--isotipo` | `#B4C7D9` | Trazo del isotipo: monocromo y fuera de la paleta de estados |

### Forma y trazo
| Token | Valor | Uso |
|---|---|---|
| `--radio` | 8 px | Tarjetas |
| `--radio-2` | 5 px | Incidentes y pastilla de estado |
| `--radio-barra` | 4 px | Barras de uso (9 px de alto) |
| `--radio-seg` | 1–2 px | Segmentos de las tiras |
| `--trazo` | 2 px | Sparklines (la maqueta usa 1,8–2,6) |
| `--calle` | 24 px | Margen exterior y separación entre columnas |
| `--separador` | 3 px | Borde inferior de la cabecera |

### Tipografía (Inter variable, HIG-222)
| Token | Cuerpo / peso | Uso |
|---|---|---|
| `--t-marca` | 34 px / 700, espaciado 2 | YGGDRASIL |
| `--t-identificador` | 14 px / 500, espaciado 1 | HLIDSKJALF / OBSERVABILITY WALLBOARD |
| `--t-estado` | 21 px / 600 | Estado global |
| `--t-reloj` | 48 px / 600, `tabular-nums` | Hora |
| `--t-kpi` | 42 px / 700, `tabular-nums` | Cifra de cada KPI |
| `--t-valor` | 32 px / 700, `tabular-nums` | Cifras de las tarjetas WAN y de los hosts |
| `--t-titulo` | 27 px / 700 | WAN 01, MIDGARD… |
| `--t-seccion` | 17 px / 700, espaciado 1 | 01 / CONECTIVIDAD… |
| `--t-meta` | 15 px / 400–500 | Metadatos, títulos de KPI, líneas de incidente |
| `--t-minimo` | 12 px | Etiquetas de ejes y de segmentos: **ningún texto por debajo** |

Todas las cifras van con `font-variant-numeric: tabular-nums`, para que un contador que cambia no mueva nada.

Inter va embebida desde HIG-230:
- Es un subconjunto latino de 40,9 KB en woff2, con el eje wght de 400 a 700 y opsz entero.
- Va en base64 dentro de `tablero.css`, con `font-display: block`, y la CSP solo admite `font-src data:`.
- Detrás va la fuente del sistema: si algo fallara, la página se ve con Roboto en vez de quedarse sin texto.

## 4. Validación de color
Con el validador de paletas del skill dataviz (`validate_palette.js`, modo oscuro, superficie `#141C26`, todos los
pares) y el contraste WCAG calculado.

| Conjunto | Resultado |
|---|---|
| Estados de texto y marcas (`--ok`, `--atencion`, `--critico`) | Peor par con visión normal: ΔE 17,8, aprobado. Crítico y ok: ΔE 6,7 en deuteranopia. Está en la banda que exige codificación secundaria, que es la regla de «estado siempre con texto» |
| Tiras de la maqueta (`#318A62`, ámbar, rojo, `#64748B`) | **Suspende.** Rojo y verde: ΔE 3,5 en protanopia. Verde y gris: ΔE 11,8 con visión normal, así que un tramo sin datos parecía sano |
| Tiras ajustadas (`#2A7A57`, ámbar, rojo, `#293442`) | **Aprueba.** Rojo y verde: ΔE 8,5 en protanopia; peor par con visión normal: ΔE 17,8. El hueco sin datos tiene contraste 1,4:1 a propósito: se lee como vacío, no como estado |
| Texto (WCAG AA ≥ 4,5:1) | Todos los colores de texto aprueban sobre `#090E15`, `#141C26`, `#0D141D`, los dos tintes de incidente y la pastilla de estado. El peor es `--tenue` sobre la pastilla `#30271A`, con 4,7:1 (4,9:1 sobre el tinte de atención). `#64748B` no aprueba (3,6:1 sobre la tarjeta) y no se usa en texto |

Las comprobaciones de «banda de luminosidad» y «croma mínimo» del validador son para paletas de series, y no se
aplican a una paleta de estados con un gris a propósito.

**Contraste medido en la página (HIG-246, 2026-12-08).** El medidor de la vista previa calcula en la tablet el
contraste real de cada texto visible: su color con la opacidad acumulada, sobre el fondo efectivo, y en gris si está
bajo `grayscale(1)`. `probar` y `recorrer` fallan si un texto no llega a AA.

| Medida en la T11620-6 | Resultado |
|---|---|
| Los ocho escenarios de `tablero.lista` | 145 a 163 textos cada uno, todos AA. El más justo, los ejes de 12 px («60 min», «Ahora», «Hoy»): 5,46:1 |
| Datos viejos (sin un resumen en 60 s) | Antes, `opacity: 0.45` dejaba 134 textos entre 2,1 y 4,1:1. Ahora pasan a gris con `grayscale(1)`: se leen con AA, sin verde, ámbar ni rojo (decisión de Jeremi del 2026-12-08) |
| KPI de Protección sin FAFNIR (HIG-252) | Se atenuaba como un esqueleto: 3,3:1. Ahora solo `sinDatos()` es esqueleto, y el KPI gris con datos se lee entero |
| Estados y tiras, de nuevo con el validador | Estados: peor par ΔE 17,2 en deuteranopia. Tiras: rojo y verde ΔE 10,0 en protanopia, con el hueco entre segmentos y el estado con texto como codificación secundaria |

**Excepciones decididas:**
- **El esqueleto** (`.bloque.vacio`, `opacity: 0.6`) no llega a AA (≈3,3:1). No lleva datos, solo etiquetas y «—», y
  la atenuación es lo que dice «aquí no hay nada». El medidor lo cuenta aparte.
- **El hueco sin datos de las tiras** (`--seg-nodato`, 1,4:1): se lee como vacío, no como estado.
- **Dos marcas solo de color, ambas secundarias.** Los puntos de la línea de eventos de 24 h dan la gravedad, y el
  borde y el tinte de cada incidente dan crítico o atención. El texto del incidente dice qué pasa, y la cabecera, la
  gravedad global.

**Prueba a 3 m (2026-12-08).** Con un escenario que Jeremi no conocía (`incidentes-6`) en la tablet de la pared,
respondió en 5 s: «OPERACIÓN CRÍTICA», «WAN 01 caída» y «los datos son frescos». Las tres respuestas son correctas.

## 5. Retícula
Medida en la maqueta. Margen exterior y calles de 24 px; ancho útil de 1872 px.

| Bloque | x | y | Ancho × alto | Notas |
|---|---|---|---|---|
| Cabecera | 0 | 0 | 1920 × 88 | Separador de 3 px en y = 85. Pastilla de estado de 575 × 54 en x = 700. Contexto temporal de x = 1300 a 1894: frescura y fecha en 220 px y reloj en 132 px, los dos de ancho fijo y con `tabular-nums` (HIG-229) |
| KPI (4) | 24 / 498 / 972 / 1446 | 108 | 450 × 132 | La especificación decía 130; vale la maqueta |
| Título 01 / CONECTIVIDAD | 24 | ≈ 266 | — | Títulos de sección de 17 px, unos 16 px sobre su bloque |
| WAN 01 / WAN 02 | 24 | 296 / 500 | 1086 × 188 | 16 px entre las dos |
| Centro de incidentes | 1134 | 296 | 762 × 392 | Hasta 3 incidentes de 734 × 100 (x = 1148; y = 310, 421, 532), y debajo la línea de eventos |
| Título 03 | 24 | ≈ 713 | — | |
| MIDGARD / NIDAVELLIR / VANAHEIM / PROTECCIÓN DE DATOS | 24 / 498 / 972 / 1446 | 744 | 450 × 250 | Alineadas con las KPI (HIG-288; la maqueta tenía tres de 608). Barras de uso de 136 × 9 y gráficos de 24 h (HIG-241) |
| 04 / ECOSISTEMA DE SERVICIOS | 24 | 1014 | 1872 × 162 | El título y el resumen van dentro de la tarjeta; deja 24 px abajo |

```
y=0    ┌──────────────────────────── CABECERA 1920×88 (separador 3 px) ────────────────────────────┐
y=108  │ KPI 450×132 │ KPI 450×132 │ KPI 450×132 │ KPI 450×132 │
y=296  │ WAN 01  1086×188                          │ CENTRO DE INCIDENTES 762×392 │
y=500  │ WAN 02  1086×188                          │                              │
y=744  │ MIDGARD 450×250 │ NIDAVELLIR 450×250 │ VANAHEIM 450×250 │ PROTECCIÓN DE DATOS 450×250 │
y=1014 │ ECOSISTEMA DE SERVICIOS 1872×162                                         │
y=1200 └──────────────────────────────────────────────────────────────────────────┘
```

**Reglas de estabilidad (RNF01):**
- **Cada bloque tiene ancho y alto fijos.** El contenido se adapta al bloque, nunca al revés.
- **Sin datos, el bloque enseña su esqueleto atenuado.** Las etiquetas se ven y las cifras se sustituyen por «—».
  Nunca se pinta un verde.
- **Con datos viejos** (sin un resumen nuevo en 60 s), todo lo que está debajo de la cabecera pasa a gris, sin
  atenuar: los últimos valores se leen, pero ningún color dice un estado (HIG-246).
- **Si el contenido no cabe**, se aplica la escalera de compresión de la V1 dentro del bloque: juntar lo sano, pasar
  a una línea sin resumen y, al final, un pie que nombra lo tapado con el color del peor.
  - En el Centro de incidentes: tres incidentes y una línea con el resto.
  - En la matriz de servicios: los que fallan primero y una ficha que junta el resto (HIG-243).
  - Las cuatro tarjetas de 03 no la necesitan: tienen un sitio fijo para cada cosa (HIG-241, HIG-242 y HIG-288).
- **Los ocho escenarios de `hlidskjalf/escenarios/tablero.lista`** se pintan en las pruebas con su historia, sin ella
  y sin Mimir, y cada bloque tiene las mismas cajas en los 24 casos (HIG-244). Solo cambian dos cosas, en el mismo
  sitio: una WAN caída pone la caída en el lugar de sus velocidades, y NIDAVELLIR en esqueleto no tiene pie.
- **La vista previa** (`vista-previa.py` y su medidor) mide en px de maqueta. El escritorio con cualquier ventana
  reproduce la tablet gracias al `zoom`.

## Implementación
El hito 3 está en la página y en la app: la retícula (HIG-232), Inter (HIG-230), la cabecera global (HIG-229) y el
título, el favicon y el APK 0.2.0 (HIG-231). `Tablero.java` no cambió por la escala: el `zoom` de la sección 1 basta.

La retícula ya está en la página (HIG-232): `deploy/nornas/tests/hlidskjalf.test.mjs` compara el CSS con la tabla de
la sección 5, y el medidor de la vista previa lo comprueba en la tablet. El isotipo está en
[`docs/00-project/identidad/`](../00-project/identidad/README.md) y los contratos en
[`hlidskjalf-v2-contratos.md`](hlidskjalf-v2-contratos.md).

Los tres gráficos de la maqueta están en `tablero.js` desde HIG-237: `sparkline`, `tira` (con `segmentos`) y
`barraUso`. Generan SVG de ancho y alto fijos y se colorean por clase con los tokens `--seg-*`, `--dato` y `--trazo`
de la sección 3, porque la CSP no admite atributos `style`. El hueco sin dato de una tira usa `--seg-nodato`, nunca
un verde.

Tiras de 30 d de la fila de KPI (HIG-238). Hay un segmento por día local, y el último es hoy.

| Tarjeta | Verde | Ámbar | Rojo |
|---|---|---|---|
| Internet | el hogar disponible ≥ 99,9 % del día | ≥ 95 % | < 95 % |
| Conectividad | todas las WAN ≥ 99,5 % (provisional, ver abajo) | alguna por debajo, pero otra ≥ 95 % | ninguna llega al 95 % |
| Protección de datos | ni bytes bajo política ni en riesgo, y los respaldos del día bien | bytes bajo política o en riesgo | falló el último intento de un respaldo |
| Servicios | el contenedor menos disponible del peor host ≥ 99,9 % | ≥ 95 % | < 95 % |

El 99,9 % son 1,4 min caído en un día y el 95 %, 72 min. Con los 30 d reales del 2026-12-07, los días normales salen
en verde y el corte de 52 min del 27-nov, en ámbar.

En Conectividad, con el 99,9 %, los microcortes de 3 a 7 min de una WAN pintaban 7 días ámbar de 31. Con el 99,5 %
(7,2 min caída) salen 2: el día que wan1 se cayó 16 h y el día con wan2 al 97,8 %. Jeremi decidió el 2026-12-07 usar
el 99,5 % durante 30 días (`WAN_OK` en `tablero.js`). HIG-250 mide el 2027-01-06 cuántos días quedaron por debajo de
cada umbral y decide si se vuelve al 99,9 %.

Tarjetas WAN con su historia (HIG-239):

| Columna | Gráfico | Tamaño | Color |
|---|---|---|---|
| Latencia p95 | sparkline de 60 min, eje con un rango mínimo de 20 ms | 190 × 30 | el nivel de la cifra |
| Packet loss | sparkline de 60 min, eje desde 0 y hasta el 5 % como mínimo | 190 × 30 | el nivel de la cifra |
| Uptime 30 d | tira de 24 h: 24 segmentos de una hora, cada uno con la peor de sus dos medias horas | 190 × 20 | `--seg-*`, verde desde `WAN_OK` y ámbar desde el 95 % |
| Download y Upload | las mediciones de Sleipnir de 24 h, unidas y con un punto en cada una, en su hora; eje desde 0 | 154 × 30 | `--dato` |

- Con la WAN caída, la latencia y la pérdida van en rojo, y las velocidades dejan sitio a «Caída hace…», como en la V1.
- Mimir da 0 ms de latencia con la WAN caída: en los 30 d hasta el 2026-12-07, 983 de los 984 minutos a 0 fueron con
  `wan:up` a 0. Por eso un 0 se pinta como hueco.
- La tira de 24 h usa medias horas: un fallo de una sonda de 15 s en media hora ya es ámbar, y más de 1,5 min caída, rojo.
- Sin historia, o sin el dato actual de la WAN, los cuatro gráficos salen con la línea de «sin historia» y la tira en
  gris.
- El pie dice «Referencia: 900 Mbps» si las dos direcciones piden lo mismo. Si no, da las dos.

Centro de incidentes (HIG-240): tres huecos de 734 × 100 y la línea de eventos.

| Fila | Qué lleva | Estilo |
|---|---|---|
| Incidente | título (21 px); entidad, métrica y duración (17 px, color de la severidad); impacto o contexto (15 px); tendencia de 24 h de su entidad, 190 × 30, a la derecha | barra de 4 px y fondo teñido de su severidad |
| Hallazgo | título; contadores SMART o «Silenciada hasta el…»; el host o el comentario del silencio; tendencia | barra ámbar, **sin fondo teñido** y con un borde de 1 px: un escalón por debajo de un incidente |
| Aviso | título; «Recordatorio» o «Aviso» y la duración; el resumen | barra azul (`--dato`), sin fondo teñido |

- **Orden:** incidentes (del más grave al menos y, a igual severidad, el más antiguo), hallazgos y avisos.
- **Si no caben**, las tres primeras filas pasan a 72 px, sin la tercera línea, y una línea dice «y N más:». La cifra
  va en el color del peor de los que no caben, y cada nombre en el suyo.
- **Sin incidentes**, «Sin incidentes · N h desde el último» en verde. Ocupa un hueco, y los hallazgos y avisos van
  debajo. Las horas salen del fin más reciente de una racha crítica o de atención de los eventos de 24 h; sin
  eventos, «Sin incidentes activos».
- **Eventos de 24 h:** una pista de 730 × 4 con un punto de 10 px donde empezó cada racha, en el color de su
  severidad. Las críticas se pintan encima. Sin historia, la línea de «sin historia».

Tarjetas de host (HIG-241, HIG-288), con un cuerpo de 408 × 183. Las cifras salen del resumen y los gráficos, de la historia
de 24 h.

| Tarjeta | Fila | Qué lleva | Tamaño |
|---|---|---|---|
| MIDGARD | Discos | tipo y nombre («HDD sda»), temperatura y su línea de 24 h, con un eje de 10 °C como mínimo | 62 px de alto; la línea mide el ancho de su columna menos 130 px |
| MIDGARD | SMART | lo que diga SMART de cada disco que no esté sano, en su color; la línea está siempre, vacía si todos lo están | 18 px de alto, letra de 12 px: cabe un disco con sus tres contadores, con unos 35 px de holgura |
| Las tres | Volúmenes | nombre, barra de uso, «% usado» y su línea de 24 h, con un eje de 10 puntos como mínimo | columnas de 56, 136, 96 y 78 px; 28 px de alto |
| NIDAVELLIR y VANAHEIM | Cifras | Uptime, CPU y Servicios («9 / 10» en rojo si falta alguno) | 56 px |
| NIDAVELLIR y VANAHEIM | CPU 24 h | la temperatura de la CPU de 24 h a todo el ancho, con su eje | 408 × 26 |
| NIDAVELLIR | Pie | la temperatura de cada disco, lo que diga SMART y el estado de un host sin tarjeta | una línea, letra de 13 px; con un fallo, 12 px |
| VANAHEIM | RAM y uso de CPU | en el sitio de los discos, que el Pi no publica: la RAM como un volumen más, sin línea de 24 h, y el uso de CPU en el pie. Sin umbral: no cambian de color | 28 px y una línea |

- **El uso es siempre «% usado»**, como la barra (decisión de Jeremi del 2026-12-07). Los umbrales no cambian: ámbar
  con menos del 10 % libre y rojo con menos del 3 %. Sin montar, la barra queda vacía y «no montado» va en rojo en
  el sitio de la línea.
- **Sin datos**, el esqueleto enseña con «—» los discos y los volúmenes del inventario de Mimir del 2026-12-07. Un
  host que no responde enseña sus volúmenes con «—» y ningún dato viejo.
- **Las tarjetas de host no cambian de densidad**: cada cosa tiene su sitio.
- **Si falta un host**, su hueco queda en esqueleto; solo el de NIDAVELLIR lo ocupa un host sin tarjeta, si lo hay. El estado del Pi se ve solo en su tarjeta; el de un host sin tarjeta
  cuenta en NIDAVELLIR.
- **Límite conocido:** con los dos discos de midgard enfermos a la vez, la línea de SMART se corta; el
  peor va delante, así que se corta lo menos grave. El pie de NIDAVELLIR también se corta con varios fallos juntos, y ahí
  el host sin tarjeta va el último; la etiqueta de la tarjeta sí cuenta el peor.

PROTECCIÓN DE DATOS (HIG-242), con un cuerpo de 408 × 183. La cifra de FAFNIR y los historiales salen de la historia
de 30 d; las antigüedades, del resumen.

| Parte | Qué lleva | Tamaño |
|---|---|---|
| FAFNIR | etiqueta con el estado («Redundancia insuficiente», «N GB en discos que fallan» o «Redundancia completa»), los bytes bajo política de hoy (36 px) y su línea de 30 d, con el eje desde 0 | 80 px de alto; la línea, 210 × 34 |
| Último respaldo · Yggdrasil | antigüedad (32 px) e historial de ejecuciones: un segmento por día con el resultado de su último intento | 74 px de alto; la tira, 270 × 20 con 31 segmentos |
| Otros respaldos | nombre y antigüedad de cada uno, en su color si no está al día | una línea de 18 px |

- **FAFNIR va en ámbar**, como sus alertas (warning), aunque la maqueta pintara la cifra en rojo.
- **El respaldo, en ámbar desde 26 h**, el umbral de la V1. El día en que falló el último intento es rojo; un día sin
  intento, gris.
- **Sin datos**, el esqueleto enseña con «—» los respaldos del inventario de Mimir del 2026-12-07. Sin Mimir, los
  respaldos salen en esqueleto aunque haya historia: sin el dato actual, tampoco el historial.

Ecosistema de servicios (HIG-243): una matriz fija de 6 × 2 fichas de unos 295 × 51, a 39 px del borde de la
tarjeta.

| Parte | Qué lleva | Tamaño |
|---|---|---|
| Cabecera | «12/12 operativos · 10 unidades del host en orden», en el color del peor | 15 px |
| Ficha | nombre nórdico (15 px) y nombre técnico real del Compose (12 px); si falla, «· caído» y, si falló en las 24 h, «· intermitente» | 295 × 51 |
| Tira de 24 h | un segmento por hora de `yggdrasil_servicio_ok`: rojo si alguna de sus dos medias horas estuvo caída, gris sin dato | 270 × 9, 24 segmentos |

- **Solo los contenedores de midgard** llevan ficha siempre; una unidad del host, solo si falla.
- **Si no caben 12**, los que fallan van primero y la última ficha junta el resto con sus nombres, en rojo si alguno
  falla. Mientras caben, cada ficha está siempre en el mismo sitio.
- **Sin datos**, los 12 contenedores del inventario de Mimir del 2026-12-07, en gris y sin historia.

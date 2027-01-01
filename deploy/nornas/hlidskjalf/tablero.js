/* Hlidskjalf — tablero de pared de midgard, retícula V2 de 1920 × 1200 (HIG-232).
 *
 * Pide /hlidskjalf/resumen a Nornas cada 15 s y lo pinta en la retícula de la V2: cabecera, fila de
 * KPI, 01 / CONECTIVIDAD, 02 / CENTRO DE INCIDENTES, 03 / INFRAESTRUCTURA Y PROTECCIÓN DE DATOS y
 * 04 / ECOSISTEMA DE SERVICIOS. Pinta el resumen v2 (HIG-235) y, cada 60 s, la historia de /hlidskjalf/historia
 * (HIG-233, ADR-0015) en sus tiras y tendencias. Con un resumen v1, como el de los escenarios antiguos de la
 * vista previa, cae a las reglas de la V1, y sin historia deja sus huecos vacíos.
 *
 * Sin framework ni dependencias: cada bloque tiene su función de render, pura, que también se prueba
 * en Node (tests/hlidskjalf.test.mjs), y todo texto que viene del servidor pasa por esc().
 *
 * El token de lectura llega una vez en el fragmento (#t=...), que el navegador no envía al
 * servidor; se guarda en localStorage y se quita de la barra de direcciones.
 */
(function () {
    "use strict";

    var CADA_MS = 15000;
    var LIMITE_MS = 10000;
    var CADA_HISTORIA_MS = 60000;
    var VIEJA_HISTORIA_MS = 15 * 60000;
    var VIEJO_S = 60;
    var CLAVE_TOKEN = "hlidskjalf.token";

    // container_name → nombre nórdico (docs/00-project/naming.md)
    var NORDICOS = {
        "yggdrasil-blackbox-exporter": "Huginn y Muninn",
        "yggdrasil-throughput-probe": "Sleipnir",
        "yggdrasil-prometheus": "Mimir",
        "yggdrasil-alertmanager": "Gjallarhorn",
        "yggdrasil-grafana": "Odín",
        "yggdrasil-mosquitto": "Ratatosk",
        "yggdrasil-node-red": "Nornas",
        "yggdrasil-host-metrics": "Thor",
        "yggdrasil-tempo": "Saga",
        "yggdrasil-loki": "Loki",
        // En nidavellir (ADR-0013): Thor los vigila con THOR_CONTENEDORES
        "yggdrasil-gna": "Gná",
        // De /srv/infra, fuera del proyecto: Thor los vigila con THOR_CONTENEDORES
        "andvari-openbao": "Andvari",
        "bifrost-nats": "Bifröst",
        "hermod-rabbitmq": "Hermod"
    };
    // Los de la maqueta (/srv/ssd, /srv/medios) también, para que los fixtures se lean igual que midgard
    var PUNTOS = { "/": "Raíz", "/srv/rapido": "SSD", "/srv/medios/nvme": "Medios", "/srv/ssd": "SSD", "/srv/medios": "Medios" };
    var RESPALDOS = { yggdrasil: "Yggdrasil", bifrost: "Bifröst", hermod: "Hermod", andvari: "Andvari" };

    function esc(v) {
        return String(v === null || v === undefined ? "" : v).replace(/[&<>"']/g, function (c) {
            return { "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;" }[c];
        });
    }
    function hay(v) { return v !== null && v !== undefined; }
    // Un formateador por número de decimales: crear un Intl.NumberFormat en cada llamada costaba ~10 ms por
    // refresco en la T11620-6 (HIG-245)
    var FORMATOS = {};
    function numero(v, decimales) {
        if (!hay(v)) return "—";
        var d = decimales || 0;
        var f = FORMATOS[d] || (FORMATOS[d] = new Intl.NumberFormat("es-ES", { minimumFractionDigits: d, maximumFractionDigits: d, useGrouping: true }));
        return f.format(v);
    }
    function porcentaje(ratio, decimales) { return hay(ratio) ? numero(ratio * 100, decimales) + " %" : "—"; }
    function bytes(v) {
        if (!hay(v)) return "—";
        var tb = 1e12, gb = 1e9;
        return v >= tb ? numero(v / tb, 2) + " TB" : numero(v / gb, 1) + " GB";
    }
    function duracion(s) {
        if (!hay(s)) return "—";
        if (s < 60) return Math.round(s) + " s";
        if (s < 3600) return Math.floor(s / 60) + " min";
        if (s < 172800) return Math.floor(s / 3600) + " h";
        return Math.floor(s / 86400) + " d";
    }
    function sinPrefijo(nombre) { return String(nombre).replace(/^yggdrasil-/, ""); }
    function plural(n, uno, varios) { return n + " " + (n === 1 ? uno : varios); }
    function mimirOk(r) { return !!(r.fuentes && r.fuentes.mimir); }

    // --- Niveles -----------------------------------------------------------------------------
    // Sleipnir satura el enlace unos 70 s al medir la velocidad: las sondas ICMP ven pérdida y la
    // latencia sube, y no es una avería. La ventana de 5 min de wan:perdida_pct:5m la arrastra hasta
    // 5 min después de terminar; 30 s más cubren la evaluación de la regla y el sondeo de la tablet.
    var TRAS_MEDICION_S = 330;
    function enMedicion(w) {
        return w.sleipnir_midiendo === 1 || (hay(w.medicion_hace_s) && w.medicion_hace_s < TRAS_MEDICION_S);
    }
    function nivelWan(w) {
        if (!hay(w.up)) return "nodato";
        if (w.up === 0) return "critico";
        if (w.en_ruta === 0) return "aviso";                       // sana pero fuera de la ruta
        if (enMedicion(w)) return "ok";                           // la caída la sigue decidiendo wan:up
        if ((hay(w.perdida_pct) && w.perdida_pct >= 1) || (hay(w.latencia_p95_ms) && w.latencia_p95_ms >= 200)) return "aviso";
        return "ok";
    }
    // Sin SLO la cifra se pinta igual, sin juzgarla: solo es «sin datos» si no hay medición
    function nivelVelocidad(medido, slo) {
        if (!hay(medido)) return "nodato";
        return hay(slo) && medido < slo ? "aviso" : "ok";
    }
    function nivelDisco(d) {
        // Antes que SMART: un disco que se cae del bus puede tener SMART limpio (el SSD, 2026-10-19)
        if ((d.errores_kernel || 0) > 0) return "critico";
        if (d.lectura_ok === 0) return "aviso";
        if (d.salud === 0) return "critico";
        if ((d.pendientes || 0) > 0 || (d.incorregibles || 0) > 0 || (d.reasignados || 0) > 0) return "aviso";
        return "ok";
    }
    function libreRatio(f) { return hay(f.libre_bytes) && f.tamano_bytes ? f.libre_bytes / f.tamano_bytes : null; }
    function nivelFs(f) {
        if (f.montado === 0) return "critico";
        var r = libreRatio(f);
        if (!hay(r)) return "nodato";
        return r < 0.03 ? "critico" : r < 0.10 ? "aviso" : "ok";
    }
    function nivelRespaldo(r) {
        if (!r || !hay(r.hace_h)) return "aviso";
        return r.hace_h >= 26 ? "aviso" : "ok";
    }
    // Una alerta info es un aviso (taxonomía de la V2): se ve en azul y no cambia el estado
    function nivelAlerta(a) { return a.severidad === "critical" ? "critico" : a.severidad === "info" ? "info" : "aviso"; }
    function nivelCpu(t) { return !hay(t) ? "nodato" : t >= 90 ? "critico" : t >= 80 ? "aviso" : "ok"; }
    var ORDEN_NIVEL = { critico: 0, aviso: 1, nodato: 2, info: 3, ok: 4 };
    function peor(niveles) {
        return niveles.slice().sort(function (a, b) { return ORDEN_NIVEL[a] - ORDEN_NIVEL[b]; })[0] || "nodato";
    }

    // Las partes de una línea que puede no caber, [{nivel, html}]: lo peor delante, para que lo que se corte no sea lo más
    // grave; lo demás, en su orden
    function peoresDelante(partes) {
        var orden = function (x) { return Math.min(ORDEN_NIVEL[x.nivel], ORDEN_NIVEL.nodato); };
        return partes.slice().sort(function (a, b) { return orden(a) - orden(b); }).map(function (x) { return x.html; }).join("");
    }

    // Otro host con Thor (nidavellir). Sin `up` o a 0, no responde; con Thor parado o datos de más de
    // 5 min, no se sabe cómo está; si arrancó hace menos de 15 min, se reinició (HostReiniciado).
    var ARRANQUE_RECIENTE_S = 900;
    function nombreHost(h) { var n = String(h.nombre || ""); return n.charAt(0).toUpperCase() + n.slice(1); }
    function estadoHost(h) {
        if (h.up === 0) return { nivel: "critico", texto: "NO RESPONDE" };
        if (!hay(h.thor_hace_s)) return { nivel: "critico", texto: "SIN DATOS" };
        if (h.thor_hace_s > 300) return { nivel: "aviso", texto: "datos de hace " + duracion(h.thor_hace_s) };
        if (hay(h.arranque_hace_s) && h.arranque_hace_s < ARRANQUE_RECIENTE_S) return { nivel: "aviso", texto: "arrancó hace " + duracion(h.arranque_hace_s) };
        return { nivel: "ok", texto: hay(h.arranque_hace_s) ? "encendido " + duracion(h.arranque_hace_s) : "en línea" };
    }
    function hostsSinRespuesta(r) {
        return (r.hosts || []).filter(function (h) { return estadoHost(h).nivel === "critico"; });
    }

    // El peor de todo lo que se ve, con una frase que lo explique. Una alerta crítica pasa por delante
    // de «Sin datos de Mimir»: llega de Gjallarhorn y se sabe aunque Mimir no responda.
    function estadoGeneral(r) {
        var todos = r.servicios || [];
        (r.hosts || []).forEach(function (h) { todos = todos.concat(h.servicios || []); });
        var caidos = todos.filter(function (s) { return s.ok === 0; });
        var alertas = (r.alertas || []).filter(function (a) { return a.severidad !== "info"; });
        var criticas = alertas.filter(function (a) { return a.severidad === "critical"; });
        var mudos = hostsSinRespuesta(r);
        if (r.hogar && r.hogar.up === 0) return { nivel: "critico", texto: "Midgard sin internet" };
        if (criticas.length) return { nivel: "critico", texto: plural(criticas.length, "alerta crítica", "alertas críticas") };
        if (!r.fuentes || !r.fuentes.mimir) return { nivel: "aviso", texto: "Sin datos de Mimir" };
        if (mudos.length) return { nivel: "critico", texto: mudos.map(nombreHost).join(" y ") + (mudos.length === 1 ? " no responde" : " no responden") };
        if (caidos.length) return { nivel: "critico", texto: plural(caidos.length, "servicio caído", "servicios caídos") };
        if (alertas.length) return { nivel: "aviso", texto: plural(alertas.length, "alerta activa", "alertas activas") };
        if (!r.fuentes.gjallarhorn) return { nivel: "aviso", texto: "Sin datos de Gjallarhorn" };
        return { nivel: "ok", texto: "Todo en orden" };
    }

    // --- Cabecera global (HIG-229) ---------------------------------------------------------------
    // Los cuatro estados de la V2 (PRD, taxonomía). Con el resumen v2, el estado es `estado_global`,
    // que decide el servidor, y la línea cuenta incidentes, avisos y hallazgos (contratos, sección 4).
    // Con un resumen v1 (los escenarios antiguos de la vista previa), el estado sale de estadoGeneral y la
    // línea es su frase.
    var ESTADOS = {
        CRITICA: { nivel: "critico", texto: "OPERACIÓN CRÍTICA" },
        DEGRADADA: { nivel: "aviso", texto: "OPERACIÓN DEGRADADA" },
        NORMAL: { nivel: "ok", texto: "OPERACIÓN NORMAL" },
        SIN_DATOS: { nivel: "nodato", texto: "SIN DATOS" }
    };
    // «2 incidentes · 1 hallazgo operacional». Los incidentes siempre; avisos y hallazgos, solo si los hay
    function lineaContadores(c) {
        var partes = [c.incidentes ? plural(c.incidentes, "incidente", "incidentes") : "Sin incidentes"];
        if (c.avisos) partes.push(plural(c.avisos, "aviso", "avisos"));
        if (c.hallazgos) partes.push(plural(c.hallazgos, "hallazgo operacional", "hallazgos operacionales"));
        return partes.join(" · ");
    }
    function estadoCabecera(r) {
        var g = r.estado_global;
        if (g && ESTADOS[g.estado] && r.contadores) {
            var linea = g.estado === "SIN_DATOS" ? String(g.motivo || "No se sabe si hay incidentes") : lineaContadores(r.contadores);
            return { estado: g.estado, nivel: ESTADOS[g.estado].nivel, texto: ESTADOS[g.estado].texto, linea: linea };
        }
        var e = estadoGeneral(r), f = r.fuentes || {};
        var estado = e.nivel === "critico" ? "CRITICA" : !f.gjallarhorn ? "SIN_DATOS" : e.nivel === "aviso" ? "DEGRADADA" : "NORMAL";
        var linea = e.texto;
        if (estado === "SIN_DATOS") linea = f.mimir ? "Gjallarhorn no responde: no se sabe qué alertas hay" : "Sin datos de Mimir ni de Gjallarhorn";
        var avisos = (r.alertas || []).filter(function (a) { return a.severidad === "info"; }).length;
        if (avisos && estado !== "SIN_DATOS") linea += " · " + plural(avisos, "aviso", "avisos");
        return { estado: estado, nivel: ESTADOS[estado].nivel, texto: ESTADOS[estado].texto, linea: linea };
    }
    // La tablet pone SIN DATOS por su cuenta: sin un resumen nuevo en 60 s, o sin ninguno todavía
    function estadoSinDatos(t, error) {
        return { estado: "SIN_DATOS", nivel: "nodato", texto: ESTADOS.SIN_DATOS.texto,
            linea: error || (hay(t) ? "Sin un resumen nuevo desde hace " + duracion(t) : "Esperando el primer resumen de midgard") };
    }
    // Frescura del último resumen, con color y con palabra. Pide cada 15 s: hasta 30 s es fresco (un
    // refresco perdido no alarma), hasta 60 s envejece y después es viejo, el umbral de SIN DATOS de
    // la V1. Si la última petición falló, «Sin conexión» desde ese momento, aunque la cabecera espere al minuto
    // para pasar a SIN DATOS. En gris, como SIN DATOS: perder la conexión es no saber, no un incidente, y el rojo
    // queda para los incidentes críticos (decisión de Jeremi del 2026-12-07, al cerrar HIG-244).
    var FRESCO_S = 30;
    function frescuraResumen(t, error) {
        var hace = hay(t) ? " · hace " + duracion(t) : "";
        if (error) return { estado: "SIN_CONEXION", nivel: "nodato", texto: (/conexión/i.test(error) ? "Sin conexión" : "Error de Nornas") + hace };
        if (!hay(t)) return { estado: "SIN_DATOS", nivel: "nodato", texto: "Sin datos todavía" };
        if (t > VIEJO_S) return { estado: "VIEJA", nivel: "nodato", texto: "Datos viejos" + hace };
        if (t > FRESCO_S) return { estado: "ENVEJECIENDO", nivel: "aviso", texto: "Retrasado" + hace };
        return { estado: "FRESCA", nivel: "ok", texto: "Actualizado hace " + duracion(t) };
    }
    var DIAS = ["DOM", "LUN", "MAR", "MIÉ", "JUE", "VIE", "SÁB"];
    var MESES = ["ENE", "FEB", "MAR", "ABR", "MAY", "JUN", "JUL", "AGO", "SEP", "OCT", "NOV", "DIC"];
    function dos(n) { return (n < 10 ? "0" : "") + n; }
    function fechaCorta(d) { return DIAS[d.getDay()] + " · " + dos(d.getDate()) + " " + MESES[d.getMonth()] + " " + d.getFullYear(); }
    function hora(ms, ahoraMs) {
        var d = new Date(ms);
        var hm = dos(d.getHours()) + ":" + dos(d.getMinutes());
        return ahoraMs - ms < 86400000 ? hm : dos(d.getDate()) + "/" + dos(d.getMonth() + 1) + " " + hm;
    }

    // --- Gráficos compartidos (HIG-237) -----------------------------------------------------------
    // Sparkline, tira de segmentos y barra de uso: SVG generado aquí, sin dependencias. Reglas:
    // - Una sola escala por gráfico, nunca dos ejes.
    // - El color lo pone una clase con los tokens de tablero.css: la CSP no admite atributos `style`. El
    //   texto que acompaña a un gráfico usa los tokens de texto, nunca el color de la serie.
    // - Un hueco (null) se ve como hueco: los tramos no se unen por encima de él y un punto suelto es un
    //   punto. En una tira, el segmento sin dato es un hueco del color del borde, nunca verde.
    // - Ancho y alto fijos (el viewBox mide lo mismo que el elemento): no hay reflow.
    // - Se pintan con los datos de /hlidskjalf/historia, que cambian como mucho cada 60 s (la caché del
    //   nivel de 60 min); el reloj y «hace N s» no los vuelven a pintar.
    var TRAZO = 2, HUECO_SEG = 2, RADIO_PUNTO = 4, RADIO_BARRA = 4, ALTO_BARRA = 9;
    var ESTADOS_SEG = { ok: 1, aviso: 1, critico: 1, nodato: 1 };
    function estadoSeg(e) { return Object.prototype.hasOwnProperty.call(ESTADOS_SEG, e) ? e : "nodato"; }
    function finito(v) { return typeof v === "number" && isFinite(v); }
    function redondo(v) { return Math.round(v * 10) / 10; }
    function svg(clase, ancho, alto, cuerpo) {
        return "<svg class=\"" + clase + "\" width=\"" + ancho + "\" height=\"" + alto + "\" viewBox=\"0 0 " + ancho + " " +
            alto + "\" aria-hidden=\"true\">" + cuerpo + "</svg>";
    }

    // Dominio {min, max} de una serie, o null si no tiene ningún valor.
    // - opciones.cero: el eje empieza en 0 (pérdida, throughput, bytes). Todo a cero queda abajo.
    // - opciones.rango: amplitud mínima del eje, para que 0,2 ms de ruido no ocupen todo el alto.
    // - Un valor único, o todos iguales sin `cero`, quedan en medio.
    function escala(valores, opciones) {
        var o = opciones || {}, v = (valores || []).filter(finito);
        if (!v.length) return null;
        var min = Math.min.apply(null, v), max = Math.max.apply(null, v), rango = o.rango > 0 ? o.rango : 0;
        if (o.cero) {
            min = Math.min(0, min);
            max = Math.max(max, min + rango);
            if (max === min) max = min + 1;
        } else {
            if (max - min < rango) { var centro = (min + max) / 2; min = centro - rango / 2; max = centro + rango / 2; }
            if (max === min) { var d = Math.abs(max) / 10 || 1; min -= d; max += d; }
        }
        return { min: min, max: max };
    }

    // Puntos [x, y] de cada tramo continuo. Un null corta el tramo, salvo con `unir`. x reparte las
    // posiciones de la rejilla en el ancho (la última es «Ahora»), y queda medio trazo de margen en cada
    // borde para no recortarlo.
    function tramos(valores, ancho, alto, dominio, unir) {
        var n = valores.length, m = TRAZO / 2, salida = [], actual = null;
        if (!dominio) return salida;
        valores.forEach(function (v, i) {
            if (!finito(v)) { if (!unir) actual = null; return; }
            var x = n === 1 ? ancho - m : m + i * (ancho - 2 * m) / (n - 1);
            var t = Math.min(1, Math.max(0, (v - dominio.min) / (dominio.max - dominio.min)));
            if (!actual) { actual = []; salida.push(actual); }
            actual.push([redondo(x), redondo(alto - m - t * (alto - 2 * m))]);
        });
        return salida;
    }

    // Sparkline: línea de 2 px sin ejes. `opciones`: ancho y alto (obligatorios), cero y rango (ver escala)
    // y nivel, que da el color (ok, aviso, critico; por defecto la serie neutra --dato). Sin ningún dato,
    // la línea discontinua de «sin historia», nunca una línea plana que parezca un cero.
    // - opciones.unir: la línea cruza los null. Solo para series de mediciones sueltas (Sleipnir mide cada
    //   3 h), donde un null es «no se midió en esa media hora», no un hueco de datos.
    // - opciones.puntos: un punto en cada valor, para que se vea dónde hubo medición.
    // sparkline y tira son puras, y casi todo lo que dibujan sale de la historia, que cambia cada 60 s: cada
    // resumen de 15 s volvía a calcular los mismos gráficos (~8 ms por refresco en la T11620-6). Se recuerdan por
    // sus argumentos, con un tope para que la memoria no crezca (HIG-245).
    var RECUERDO = {}, RECORDADOS = 0, MAX_RECORDADOS = 400;
    function recordado(nombre, fn) {
        return function (valores, opciones) {
            var clave = nombre + JSON.stringify([valores, opciones]);
            if (Object.prototype.hasOwnProperty.call(RECUERDO, clave)) return RECUERDO[clave];
            if (++RECORDADOS > MAX_RECORDADOS) { RECUERDO = {}; RECORDADOS = 1; }
            return (RECUERDO[clave] = fn(valores, opciones));
        };
    }
    var sparkline = recordado("sparkline", function (valores, opciones) {
        var o = opciones || {}, ancho = o.ancho, alto = o.alto;
        var t = tramos(valores || [], ancho, alto, escala(valores, o), o.unir);
        if (!t.length) {
            return svg("spark vacio", ancho, alto, "<line x1=\"0\" y1=\"" + alto / 2 + "\" x2=\"" + ancho + "\" y2=\"" + alto / 2 + "\"/>");
        }
        var punto = function (q) { return "<circle cx=\"" + q[0] + "\" cy=\"" + q[1] + "\" r=\"" + RADIO_PUNTO + "\"/>"; };
        return svg("spark " + (o.nivel || "info"), ancho, alto, t.map(function (p) {
            if (p.length === 1) return punto(p[0]);
            return "<polyline points=\"" + p.map(function (q) { return q[0] + "," + q[1]; }).join(" ") + "\"/>" +
                (o.puntos ? p.map(punto).join("") : "");
        }).join(""));
    });

    // Estado de cada segmento. clasificar(v) devuelve ok, aviso o critico; un valor que no es un número,
    // o una respuesta fuera de esa lista, es nodato.
    function segmentos(valores, clasificar) {
        return (valores || []).map(function (v) {
            if (!finito(v)) return "nodato";
            return estadoSeg(clasificar(v));
        });
    }
    // Clasificadores de las tiras de la maqueta
    function segBinario(v) { return v >= 1 ? "ok" : "critico"; }                      // respaldo y servicio: 1 o 0
    function segFraccion(ok, aviso) {                                                 // uptime: fracción 0–1
        return function (v) { return v >= ok ? "ok" : v >= aviso ? "aviso" : "critico"; };
    }

    // Geometría de una tira: un segmento por posición, separados 2 px, que llenan el ancho exacto.
    function geometriaTira(n, ancho) {
        if (!n) return [];
        var w = (ancho - HUECO_SEG * (n - 1)) / n, salida = [];
        for (var i = 0; i < n; i++) salida.push({ x: redondo(i * (w + HUECO_SEG)), ancho: redondo(w) });
        return salida;
    }
    var tira = recordado("tira", function (estados, opciones) {
        var o = opciones || {}, e = estados || [];
        return svg("tira" + (e.length ? "" : " vacio"), o.ancho, o.alto, geometriaTira(e.length, o.ancho).map(function (g, i) {
            return "<rect class=\"" + estadoSeg(e[i]) + "\" x=\"" + g.x + "\" y=\"0\" width=\"" + g.ancho + "\" height=\"" + o.alto + "\" rx=\"1\"/>";
        }).join(""));
    });

    // Barra de uso de 9 px: la pista con el color del borde y lo usado con el color del nivel. El
    // porcentaje va en texto al lado, fuera de la barra. Sin dato, solo la pista.
    function anchoUsado(ratio, ancho) { return finito(ratio) ? redondo(Math.min(1, Math.max(0, ratio)) * ancho) : null; }
    function barraUso(ratio, nivel, opciones) {
        var ancho = (opciones || {}).ancho, w = anchoUsado(ratio, ancho), r = " rx=\"" + RADIO_BARRA + "\"";
        var pista = "<rect class=\"pista\" width=\"" + ancho + "\" height=\"" + ALTO_BARRA + "\"" + r + "/>";
        var usado = w ? "<rect class=\"usado\" width=\"" + w + "\" height=\"" + ALTO_BARRA + "\"" + r + "/>" : "";
        return svg("uso " + (w === null ? "nodato" : nivel), ancho, ALTO_BARRA, pista + usado);
    }

    // --- Fila de KPI ---------------------------------------------------------------------------
    // Cada tarjeta lleva su tira de 30 d (HIG-238), de /hlidskjalf/historia: un segmento por día local de
    // midgard, y el último es hoy. Sin historia, o con el bloque caído, los 31 segmentos son huecos grises:
    // nunca verdes.
    var DIAS_30D = 31, TIRA_KPI = { ancho: 410, alto: 8 };
    // Disponibilidad de un día: verde desde el 99,9 % (1,4 min caído) y ámbar desde el 95 % (72 min). Con los
    // datos de Mimir del 2026-12-07, los días normales salen en verde (los contenedores de nidavellir rondan el
    // 99,93 %) y el corte de internet de 52 min del 27-nov, en ámbar.
    var DISP_OK = 0.999, DISP_AVISO = 0.95, segDisponibilidad = segFraccion(DISP_OK, DISP_AVISO);
    // Las series de un bloque de la historia; [] si no hay historia, nivel o bloque (un bloque caído es null)
    function seriesNivel(h, nivel, bloque) {
        var n = h && h.niveles && h.niveles[nivel], b = n && n.bloques && n.bloques[bloque];
        return b && Array.isArray(b.series) ? b.series : [];
    }
    function series30d(h, bloque) { return seriesNivel(h, "30d", bloque); }
    // Estado de cada día. `grupos` es una lista de listas de series; clasificar recibe, por grupo, los valores
    // de ese día que son números, y un día sin ningún valor en ningún grupo es nodato.
    function porDia(grupos, clasificar) {
        var salida = [];
        for (var i = 0; i < DIAS_30D; i++) {
            var dia = grupos.map(function (series) {
                return series.map(function (s) { return (s.valores || [])[i]; }).filter(finito);
            });
            salida.push(dia.some(function (v) { return v.length; }) ? estadoSeg(clasificar.apply(null, dia)) : "nodato");
        }
        return salida;
    }
    function minimo(v) { return Math.min.apply(null, v); }
    function maximo(v) { return Math.max.apply(null, v); }
    function tiraInternet(h) { return porDia([series30d(h, "hogar_up")], function (v) { return segDisponibilidad(minimo(v)); }); }
    // Verde si todas las WAN estuvieron disponibles; ámbar si alguna falló pero otra aguantó (se perdió la
    // redundancia, no internet); rojo si ninguna llegó al 95 %.
    // WAN_OK es más laxo que DISP_OK: 99,5 % (7,2 min caída). Con el 99,9 %, los microcortes de 3 a 7 min de una
    // WAN pintaban 7 días ámbar de 31; con el 99,5 %, 2. Es provisional: Jeremi lo decidió el 2026-12-07 para
    // medir 30 días, y HIG-250 revisa el 2027-01-06 si se vuelve al 99,9 %.
    var WAN_OK = 0.995;
    function tiraConectividad(h) {
        return porDia([series30d(h, "wan_up")], function (v) {
            return minimo(v) >= WAN_OK ? "ok" : maximo(v) >= DISP_AVISO ? "aviso" : "critico";
        });
    }
    // Ámbar el día que alguna colección tuvo bytes bajo política o en riesgo; rojo si falló el último intento
    // de algún respaldo ese día (HIG-234).
    function tiraProteccion(h) {
        var fafnir = series30d(h, "fafnir_bajo_politica_bytes").concat(series30d(h, "fafnir_en_riesgo_bytes"));
        return porDia([fafnir, series30d(h, "respaldo_resultado")], function (bytesDia, respaldos) {
            var e = [];
            if (bytesDia.length) e.push(bytesDia.some(function (b) { return b > 0; }) ? "aviso" : "ok");
            if (respaldos.length) e.push(minimo(respaldos) < 1 ? "critico" : "ok");
            return peor(e);
        });
    }
    // El peor host de cada día: la disponibilidad de su contenedor menos disponible
    function tiraServicios(h) { return porDia([series30d(h, "servicios_host_ok")], function (v) { return segDisponibilidad(minimo(v)); }); }

    // `vacio`: solo el esqueleto de sinDatos(), que se atenúa. Un KPI gris con datos (Protección con los respaldos al
    // día y sin FAFNIR, HIG-252) no es un esqueleto: su texto se lee entero, con contraste AA (HIG-246).
    function kpi(titulo, nivel, valor, sub, estados, vacio) {
        return { nivel: nivel, vacio: !!vacio,
            html: "<h3>" + titulo + "</h3><span class=\"valor\">" + valor + "</span><span class=\"sub\">" + sub + "</span>" +
                "<div class=\"tira-kpi\">" + tira(estados || porDia([], null), TIRA_KPI) + "</div>" };
    }
    // Sin el dato actual: «—» y la tira en gris, aunque haya historia
    function sinDatos(titulo) { return kpi(titulo, "nodato", "—", "Sin datos", null, true); }
    function kpiInternet(r, h) {
        var t = "Internet · 30 días", hg = r.hogar || {};
        if (!mimirOk(r) || !hay(hg.up)) return sinDatos(t);
        return hg.up === 0 ? kpi(t, "critico", porcentaje(hg.disponibilidad_30d, 2), "Midgard sin internet ahora", tiraInternet(h))
            : kpi(t, "ok", porcentaje(hg.disponibilidad_30d, 2), "Disponible", tiraInternet(h));
    }
    function kpiConectividad(r, h) {
        var t = "Conectividad", ws = r.wan || [];
        if (!mimirOk(r) || !ws.length) return sinDatos(t);
        var niveles = ws.map(nivelWan);
        var cuenta = function (n) { return niveles.filter(function (x) { return x === n; }).length; };
        var arriba = ws.filter(function (w) { return w.up === 1; }).length;
        var sub = cuenta("critico") ? plural(cuenta("critico"), "enlace caído", "enlaces caídos")
            : cuenta("aviso") ? plural(cuenta("aviso"), "enlace degradado", "enlaces degradados")
                : cuenta("nodato") ? plural(cuenta("nodato"), "enlace sin datos", "enlaces sin datos") : "Enlaces en línea";
        return kpi(t, peor(niveles), arriba + " / " + ws.length, sub, tiraConectividad(h));
    }
    function listaRespaldos(h) {
        // Un resumen anterior a los respaldos por nombre solo trae el de Yggdrasil
        return h.respaldos && h.respaldos.length ? h.respaldos : [{ nombre: "yggdrasil", hace_h: (h.respaldo || {}).hace_h }];
    }
    // FAFNIR hoy: la suma, por colección, de su último punto de 30 d (publica una vez al día). null sin datos.
    function fafnirHoy(h, bloque) {
        var total = null;
        series30d(h, bloque).forEach(function (s) {
            var v = (s.valores || []).filter(finito);
            if (v.length) total = (total || 0) + v[v.length - 1];
        });
        return total;
    }
    // La cifra son los bytes con menos copias sanas de las que pide su colección (los 201,1 GB de la maqueta).
    // El texto da lo más urgente: respaldos atrasados, después lo que solo está en discos que fallan.
    function kpiProteccion(r, h) {
        var t = "Protección de datos", bajo = fafnirHoy(h, "fafnir_bajo_politica_bytes"), riesgo = fafnirHoy(h, "fafnir_en_riesgo_bytes");
        var respaldos = mimirOk(r) ? listaRespaldos(r.host || {}).map(nivelRespaldo) : [];
        var conFafnir = bajo !== null || riesgo !== null;
        if (!conFafnir && !respaldos.length) return sinDatos(t);
        var atrasados = respaldos.filter(function (n) { return n !== "ok"; }).length;
        var sub = atrasados ? plural(atrasados, "respaldo atrasado", "respaldos atrasados")
            : riesgo > 0 ? bytes(riesgo) + " en discos que fallan"
                : bajo > 0 ? "Redundancia insuficiente"
                    : conFafnir ? "Redundancia completa" : "Sin datos de FAFNIR";
        // Sin FAFNIR, gris aunque los respaldos estén al día: un hueco nunca sale verde (HIG-252). peor() pone
        // nodato por encima de ok y por debajo de aviso y critico, así que un respaldo atrasado sigue mandando.
        var nivel = peor(respaldos.concat([!conFafnir ? "nodato" : riesgo > 0 || bajo > 0 ? "aviso" : "ok"]));
        return kpi(t, nivel, bytes(bajo), sub, tiraProteccion(h));
    }
    function todosLosServicios(r) {
        var todos = r.servicios || [];
        // De un host que no responde no se cuenta nada: sus servicios serían datos viejos
        (r.hosts || []).forEach(function (h) { if (estadoHost(h).nivel !== "critico") todos = todos.concat(h.servicios || []); });
        return todos;
    }
    function kpiServicios(r, h) {
        var t = "Servicios", todos = todosLosServicios(r);
        if (!mimirOk(r) || !todos.length) return sinDatos(t);
        var caidos = todos.filter(function (s) { return s.ok !== 1; }).length;
        return kpi(t, caidos ? "critico" : "ok", (todos.length - caidos) + " / " + todos.length,
            caidos ? plural(caidos, "caído", "caídos") : "Operativos", tiraServicios(h));
    }
    // `h`: la historia (/hlidskjalf/historia), o null si aún no ha llegado o es vieja
    function vistaKpis(r, h) { return [kpiInternet(r, h), kpiConectividad(r, h), kpiProteccion(r, h), kpiServicios(r, h)]; }

    // --- 01 / Conectividad ---------------------------------------------------------------------
    var ETIQUETA_WAN = { ok: "SALUDABLE", aviso: "DEGRADADA", critico: "CAÍDA", nodato: "SIN DATOS" };
    function nombreWan(w) {
        var m = /^wan(\d+)$/i.exec(String(w));
        return m ? "WAN " + dos(Number(m[1])) : esc(String(w).toUpperCase());
    }
    function cifra(v, decimales, unidad, clase) {
        return "<span class=\"valor" + (clase ? " " + clase : "") + "\">" + (hay(v) ? numero(v, decimales) + "<small>" + unidad + "</small>" : "—") + "</span>";
    }
    function columna(clase, etiqueta, valor, hueco) {
        return "<div class=\"col " + clase + "\"><small>" + etiqueta + "</small>" + valor + hueco + "</div>";
    }
    // Con la WAN caída, latencia y velocidades no dicen nada (Mimir da 0 ms y la última medición
    // falló): el lado de las velocidades cuenta desde cuándo está caída, con la hora de su WanCaida.
    function bloqueCaida(w, alertas, ahora) {
        var a = (alertas || []).filter(function (x) { return x.nombre === "WanCaida" && x.wan === w.wan; })[0];
        var desde = a ? Date.parse(a.desde) : NaN;
        if (isNaN(desde)) return "<div class=\"caida\"><small>Sin servicio</small><b>Sin servicio</b><span>Gjallarhorn no da la hora de inicio</span></div>";
        return "<div class=\"caida\"><small>Sin servicio</small><b>Caída hace " + duracion(ahora - desde / 1000) + "</b>" +
            "<span>desde las " + hora(desde, ahora * 1000) + "</span></div>";
    }
    // Historia de cada WAN (HIG-239), de /hlidskjalf/historia:
    // - Latencia y pérdida: los 60 puntos de 60 min, con el color del nivel de la cifra.
    // - Uptime: la tira de 24 h, un segmento por hora con la peor de sus dos medias horas. 48 segmentos
    //   de 2 px no se leerían a 3 m. Verde sin ningún fallo; ámbar hasta 1,5 min caída en la media hora.
    // - Download y Upload: las mediciones de Sleipnir en 24 h, unidas y con un punto en cada una. Van con
    //   el color neutro --dato, porque la cifra de al lado ya se juzga contra la referencia.
    var SPARK_WAN = { ancho: 190, alto: 30 }, SPARK_VEL = { ancho: 154, alto: 30 }, TIRA_WAN = { ancho: 190, alto: 20 };
    var HORAS_24H = 24;
    function serieWan(h, nivel, bloque, wan, direccion) {
        var s = seriesNivel(h, nivel, bloque).filter(function (x) { return x.wan === wan && (!direccion || x.direccion === direccion); })[0];
        return s && Array.isArray(s.valores) ? s.valores : [];
    }
    // Con la WAN caída, wan:latencia_p95:5m vale 0 (en Mimir, del 2026-11-07 al 2026-12-07, 983 de los 984
    // minutos a 0 fueron con wan:up a 0): un 0 es «sin medida», un hueco, no una latencia perfecta.
    function latenciaWan(h, wan) {
        return serieWan(h, "60m", "wan_latencia_p95_ms", wan).map(function (v) { return finito(v) && v > 0 ? v : null; });
    }
    // Las 48 medias horas de la historia de 24 h, en 24 horas: la peor de cada par, o null si no hay ninguna
    function porHoras(v) {
        var horas = [];
        for (var i = 0; i < HORAS_24H; i++) {
            var par = [v[2 * i], v[2 * i + 1]].filter(finito);
            horas.push(par.length ? minimo(par) : null);
        }
        return horas;
    }
    function tiraWan24h(h, wan) {
        return segmentos(porHoras(serieWan(h, "24h", "wan_up", wan)), segFraccion(WAN_OK, DISP_AVISO));
    }
    function conEje(grafico, desde, hasta, clase) {
        return "<div class=\"hist" + (clase ? " " + clase : "") + "\">" + grafico + "</div><div class=\"eje\"><span>" + desde + "</span>" +
            (hasta ? "<span>" + hasta + "</span>" : "") + "</div>";
    }
    function sparkVelocidad(h, wan, direccion) {
        var o = { ancho: SPARK_VEL.ancho, alto: SPARK_VEL.alto, cero: true, unir: true, puntos: true };
        return conEje(sparkline(serieWan(h, "24h", "wan_throughput_mbps", wan, direccion), o), "24 h · Mediciones");
    }
    // Una sola cifra si las dos direcciones piden lo mismo (900 y 306 hoy, como en la maqueta)
    function referenciaWan(w) {
        if (!hay(w.slo_bajada_mbps) && !hay(w.slo_subida_mbps)) return "Referencia: —";
        if (w.slo_bajada_mbps === w.slo_subida_mbps) return "Referencia: " + numero(w.slo_bajada_mbps) + " Mbps";
        return "Referencia: ↓ " + numero(w.slo_bajada_mbps) + " · ↑ " + numero(w.slo_subida_mbps) + " Mbps";
    }
    // `h`: la historia, o null si aún no ha llegado o es vieja: entonces los gráficos salen vacíos
    function vistaWan(w, alertas, ahora, h) {
        var n = nivelWan(w), caida = w.up === 0, medicion = enMedicion(w);
        var chips = (medicion ? "<span class=\"chip medicion\">" + (w.sleipnir_midiendo === 1 ? "Sleipnir midiendo" : "tras medir la velocidad") + "</span>" : "") +
            (!hay(w.en_ruta) ? "" : w.en_ruta === 1 ? "<span class=\"chip " + (caida ? "critico" : "ok") + "\">en la ruta</span>"
                : "<span class=\"chip " + (w.up === 1 ? "aviso" : "nodato") + "\">fuera de la ruta</span>");
        var lat = caida ? null : w.latencia_p95_ms, perdida = caida ? null : w.perdida_pct;
        var nivelLat = hay(lat) && lat >= 200 && !medicion ? "aviso" : "";
        var nivelPerdida = !hay(perdida) ? "" : perdida >= 1 && !medicion ? "aviso" : "ok";
        // La línea lleva el color de su cifra; con la WAN caída, rojo
        var colorSerie = function (nivel) { return caida ? "critico" : nivel || "ok"; };
        var velocidades = caida ? bloqueCaida(w, alertas, ahora) :
            columna("c4", "Download", cifra(w.bajada_mbps, 0, "Mbps", "vel " + nivelVelocidad(w.bajada_mbps, w.slo_bajada_mbps)), sparkVelocidad(h, w.wan, "down")) +
            columna("c5", "Upload", cifra(w.subida_mbps, 0, "Mbps", "vel " + nivelVelocidad(w.subida_mbps, w.slo_subida_mbps)), sparkVelocidad(h, w.wan, "up"));
        var sparkLat = sparkline(latenciaWan(h, w.wan), { ancho: SPARK_WAN.ancho, alto: SPARK_WAN.alto, rango: 20, nivel: colorSerie(nivelLat) });
        var sparkPerdida = sparkline(serieWan(h, "60m", "wan_perdida_pct", w.wan), { ancho: SPARK_WAN.ancho, alto: SPARK_WAN.alto, cero: true, rango: 5, nivel: colorSerie(nivelPerdida) });
        return "<h3>" + nombreWan(w.wan) + "</h3><span class=\"estado\">● " + ETIQUETA_WAN[n] + "</span>" +
            "<div class=\"chips\">" + chips + "</div>" +
            columna("c1", "Latencia p95", cifra(lat, hay(lat) && lat < 10 ? 1 : 0, "ms", nivelLat), conEje(sparkLat, "60 min", "Ahora")) +
            columna("c2", "Packet loss", cifra(perdida, 1, "%", nivelPerdida), conEje(sparkPerdida, "60 min", "Ahora")) +
            columna("c3", "Uptime 30 d", "<span class=\"valor\">" + porcentaje(w.disponibilidad_30d, 1) + "</span>",
                conEje(tira(tiraWan24h(h, w.wan), TIRA_WAN), "24 h", "Ahora", "banda")) +
            "<div class=\"divisor\"></div>" + velocidades +
            "<div class=\"pie\"><span>" + referenciaWan(w) + "</span><span>" +
            (caida || !hay(w.medicion_hace_s) ? "" : "Medido hace " + duracion(w.medicion_hace_s)) + "</span></div>";
    }
    // Dos huecos fijos: sin datos de Mimir, las dos tarjetas salen en esqueleto con su nombre
    function vistaWans(r, h) {
        var ws = (r.wan || []).length ? r.wan : [{ wan: "wan1" }, { wan: "wan2" }];
        return ws.slice(0, 2).map(function (w) {
            var n = nivelWan(w);
            // Sin el dato actual, tampoco la historia: el esqueleto entero, como en la fila de KPI
            return { nivel: n, vacio: n === "nodato", html: vistaWan(w, r.alertas, r.generado, n === "nodato" ? null : h) };
        });
    }

    // --- 02 / Centro de incidentes (HIG-240) ---------------------------------------------------
    // Tres huecos de 734 × 100. Van primero los incidentes del resumen v2, que ya llegan del más grave al
    // menos y, a igual severidad, del más antiguo; después los hallazgos y al final los avisos. Si no caben,
    // los tres primeros pasan a dos líneas y una línea nombra el resto con el color del peor: nada se pierde
    // sin avisar. Sin incidentes, una línea lo dice y ocupa un hueco.
    // Cada uno: título; entidad y métrica en el color de la severidad; contexto o impacto; y, a la derecha,
    // la tendencia de 24 h de su entidad (contratos, sección 7). Los hallazgos van sin fondo teñido, un
    // escalón por debajo de los incidentes, y los avisos en azul.
    // Con un resumen v1 (los escenarios de la vista previa), cada alerta es un incidente, o un aviso si es info.
    var MAX_INCIDENTES = 3;
    var SEVERIDAD = { critical: "Crítica", warning: "Atención", info: "Aviso" };
    var NIVEL_SEVERIDAD = { critical: "critico", warning: "aviso", info: "info" };
    var TENDENCIA_INC = { ancho: 190, alto: 30 }, EVENTOS_24H = { ancho: 730, alto: 12, radio: 5 };
    var CONTADORES_SMART = [["reasignados", "reasignado", "reasignados"], ["no_corregidos", "no corregido", "no corregidos"],
        ["pendientes", "pendiente", "pendientes"], ["incorregibles", "incorregible", "incorregibles"]];
    function nivelSeveridad(s) { return Object.prototype.hasOwnProperty.call(NIVEL_SEVERIDAD, s) ? NIVEL_SEVERIDAD[s] : "aviso"; }
    function haceDesde(desde, ahora) { var t = Date.parse(desde); return isNaN(t) ? null : duracion(Math.max(0, ahora - t / 1000)); }
    function textoContadores(c) {
        return CONTADORES_SMART.filter(function (k) { return c && c[k[0]] > 0; })
            .map(function (k) { return plural(c[k[0]], k[1], k[2]); }).join(" · ");
    }
    function minusculaInicial(t) { t = String(t); return t.charAt(0).toLowerCase() + t.slice(1); }
    function diaMes(ms) { var d = new Date(ms); return dos(d.getDate()) + "/" + dos(d.getMonth() + 1); }
    function wanDe(r, id) { return (r.wan || []).filter(function (w) { return w.wan === id; })[0] || null; }
    function discosDe(r, host) {
        if (host === "midgard") return (r.host && r.host.discos) || [];
        var o = (r.hosts || []).filter(function (x) { return x.nombre === host; })[0];
        return (o && o.discos) || [];
    }
    function ultimoValor(v) {
        for (var i = (v || []).length - 1; i >= 0; i--) if (finito(v[i])) return v[i];
        return null;
    }
    // Suma por posición de varias series; null donde ninguna tiene dato
    function sumaSeries(lista) {
        if (!lista.length) return [];
        var n = Math.max.apply(null, lista.map(function (v) { return v.length; })), salida = [];
        for (var i = 0; i < n; i++) {
            var dia = lista.map(function (v) { return v[i]; }).filter(finito);
            salida.push(dia.length ? dia.reduce(function (a, b) { return a + b; }, 0) : null);
        }
        return salida;
    }
    function valoresDe(h, nivel, bloque, encaja) {
        return seriesNivel(h, nivel, bloque).filter(encaja).map(function (s) { return s.valores || []; });
    }

    // Segunda línea: la entidad y su métrica, y lo que dura
    function lineaEntidad(e, r, h, desde, ahora, conDisco) {
        var p = [];
        if (e.tipo === "wan") {
            var w = wanDe(r, e.id);
            if (w && w.up === 0) p.push("Sin servicio");
            else if (w && hay(w.perdida_pct) && w.perdida_pct >= 1) p.push("Packet loss " + numero(w.perdida_pct, 1) + " %");
            else if (w && hay(w.latencia_p95_ms) && w.latencia_p95_ms >= 200) p.push("Latencia p95 " + numero(w.latencia_p95_ms) + " ms");
            else p.push(nombreWan(e.id));
        } else if (e.tipo === "coleccion") {
            var b = ultimoValor(valoresDe(h, "30d", "fafnir_bajo_politica_bytes", function (s) { return s.coleccion === e.id; })[0]);
            p.push("FAFNIR · " + esc(e.id));
            if (finito(b) && b > 0) p.push(bytes(b));
        } else if (e.tipo === "host") {
            var discos = conDisco ? discosDe(r, e.id).filter(function (d) { return textoContadores(d); }) : [];
            p.push(discos.length ? discos.map(function (d) { return esc(d.disco) + ": " + textoContadores(d); }).join(" · ")
                : esc(String(e.id).toUpperCase()));
        } else {
            p.push(esc(sinPrefijo(e.id)) + (e.host ? " · " + esc(e.host) : ""));
        }
        var t = haceDesde(desde, ahora);
        if (t) p.push(t);
        return p.join(" · ");
    }
    // Tendencia de 24 h de la entidad: WAN → pérdida; colección → bytes en riesgo; host con disco → la suma de
    // los contadores SMART de sus discos (o de uno); servicio → su `servicio_ok`, si la historia lo tiene. null:
    // la entidad no tiene tendencia y no se dibuja nada. Sin historia, la línea de «sin historia».
    function tendenciaEntidad(e, h, disco, conDisco) {
        if (e.tipo === "wan") return { v: valoresDe(h, "24h", "wan_perdida_pct", function (s) { return s.wan === e.id; })[0], cero: true, rango: 5 };
        if (e.tipo === "coleccion") return { v: valoresDe(h, "24h", "fafnir_en_riesgo_bytes", function (s) { return s.coleccion === e.id; })[0], cero: true };
        if (e.tipo === "host" && conDisco) {
            return { v: sumaSeries(valoresDe(h, "24h", "smart_contadores", function (s) { return s.host === e.id && (!disco || s.disco === disco); })), cero: true };
        }
        if (e.tipo === "servicio") {
            var s = valoresDe(h, "24h", "servicio_ok", function (x) { return x.nombre === e.id && x.host === (e.host || "midgard"); })[0];
            return !h ? { v: [], cero: true } : s ? { v: s, cero: true } : null;
        }
        return null;
    }

    function itemIncidente(i, r, h, ahora) {
        var alertas = i.alertas || [], primera = alertas[0] || {};
        var conDisco = alertas.some(function (a) { return /^Disco/.test(a.nombre); });
        var contexto = (i.impactos || []).length
            ? "Impacto: " + i.impactos.map(function (a) { return esc(minusculaInicial(a.titulo)); }).join(" · ")
            : primera.resumen && primera.resumen !== i.titulo ? esc(primera.resumen)
            : (SEVERIDAD[i.severidad] || "Atención") + (isNaN(Date.parse(i.desde)) ? "" : " · desde las " + hora(Date.parse(i.desde), ahora * 1000));
        if (alertas.length > 1) {
            contexto += " · +" + plural(alertas.length - 1, "alerta", "alertas") + ": " +
                alertas.slice(1).map(function (a) { return esc(a.titulo); }).join(", ");
        }
        return { clase: "", nivel: nivelSeveridad(i.severidad), titulo: esc(i.titulo), corto: esc(i.titulo),
            linea: lineaEntidad(i.entidad || {}, r, h, i.desde, ahora, conDisco), contexto: contexto,
            tendencia: tendenciaEntidad(i.entidad || {}, h, null, conDisco) };
    }
    function itemHallazgo(x, h) {
        var e = x.entidad || {};
        if (x.origen === "contador" && x.contador) {
            return { clase: "hallazgo", nivel: "aviso", titulo: esc(x.titulo), corto: esc(x.titulo),
                linea: textoContadores(x.contador.atributos),
                contexto: esc(String(e.id).toUpperCase()) + " · Hallazgo SMART: estable en 24 h",
                tendencia: tendenciaEntidad(e, h, x.contador.disco, true) };
        }
        var s = x.silencio || {}, hasta = Date.parse(s.hasta);
        return { clase: "hallazgo", nivel: "aviso", titulo: esc(x.titulo), corto: esc(x.titulo),
            linea: "Silenciada" + (isNaN(hasta) ? "" : " hasta el " + diaMes(hasta)),
            contexto: "Hallazgo · " + (s.comentario ? esc(s.comentario) : "sin comentario"),
            tendencia: tendenciaEntidad(e, h, null, false) };
    }
    function itemAviso(a, ahora) {
        var al = a.alerta || {}, t = haceDesde(al.desde, ahora);
        return { clase: "es-aviso", nivel: "info", titulo: esc(al.titulo || al.nombre), corto: esc(al.titulo || al.nombre),
            linea: (a.motivo === "recordatorio" ? "Recordatorio" : "Aviso") + (t ? " · " + t : ""),
            contexto: al.resumen && al.resumen !== al.titulo ? esc(al.resumen) : "", tendencia: null };
    }
    function itemAlertaV1(a, ahora) {
        var desde = Date.parse(a.desde), t = haceDesde(a.desde, ahora);
        return { clase: a.severidad === "info" ? "es-aviso" : "", nivel: nivelAlerta(a), titulo: esc(a.resumen || a.nombre),
            corto: esc(a.nombre) + (a.wan ? " " + esc(a.wan) : ""),
            linea: [esc(a.nombre)].concat(a.wan ? [nombreWan(a.wan)] : []).concat(t ? [t] : []).join(" · "),
            contexto: (SEVERIDAD[a.severidad] || "Atención") + (isNaN(desde) ? "" : " · desde las " + hora(desde, ahora * 1000)),
            tendencia: null };
    }
    function itemsCentro(r, h) {
        var ahora = r.generado;
        if (!Array.isArray(r.incidentes)) return (r.alertas || []).map(function (a) { return itemAlertaV1(a, ahora); });
        return r.incidentes.map(function (i) { return itemIncidente(i, r, h, ahora); })
            .concat((r.hallazgos || []).map(function (x) { return itemHallazgo(x, h); }))
            .concat((r.avisos || []).map(function (a) { return itemAviso(a, ahora); }));
    }
    function hayIncidentes(r) {
        return Array.isArray(r.incidentes) ? r.incidentes.length > 0 : (r.alertas || []).some(function (a) { return a.severidad !== "info"; });
    }
    // Las horas desde el último incidente salen de los eventos de 24 h: el fin más reciente de una racha
    // crítica o de atención. Cuenta cualquier alerta de esas severidades, también un recordatorio.
    function textoSinIncidentes(r, h) {
        var n = h && h.niveles && h.niveles["24h"], ev = n && n.eventos;
        if (!Array.isArray(ev)) return "Sin incidentes activos";
        var fines = ev.filter(function (e) { return e.severidad !== "info" && finito(e.fin); }).map(function (e) { return e.fin; });
        if (!fines.length) return "Sin incidentes en las últimas 24 h";
        return "Sin incidentes · " + duracion(Math.max(0, r.generado - Math.max.apply(null, fines))) + " desde el último";
    }
    function htmlIncidente(it, compacta) {
        var t = it.tendencia;
        return "<div class=\"incidente " + it.nivel + (it.clase ? " " + it.clase : "") + (compacta ? " compacta" : "") + (t ? " con-tendencia" : "") + "\">" +
            "<b>" + it.titulo + "</b><span class=\"detalle\">" + it.linea + "</span>" +
            (compacta || !it.contexto ? "" : "<span class=\"meta-inc\">" + it.contexto + "</span>") +
            (t ? "<div class=\"tendencia\">" + sparkline(t.v, { ancho: TENDENCIA_INC.ancho, alto: TENDENCIA_INC.alto, cero: t.cero, rango: t.rango, nivel: it.nivel }) + "</div>" : "") +
            "</div>";
    }
    // `h`: la historia, o null; sin ella no hay tendencias ni horas desde el último
    function vistaIncidentes(r, h) {
        if (!(r.fuentes && r.fuentes.gjallarhorn)) return "<p class=\"nota nodato\">Gjallarhorn no responde: no se sabe qué incidentes hay</p>";
        var items = itemsCentro(r, h);
        var cabeza = hayIncidentes(r) ? "" : "<p class=\"nota ok\">" + textoSinIncidentes(r, h) + "</p>";
        var huecos = MAX_INCIDENTES - (cabeza ? 1 : 0), compactas = items.length > huecos, resto = items.slice(huecos);
        return cabeza + items.slice(0, huecos).map(function (it) { return htmlIncidente(it, compactas); }).join("") +
            (resto.length ? "<p class=\"mas " + peor(resto.map(function (x) { return x.nivel; })) + "\"><b>y " + resto.length + " más:</b> " +
                resto.map(function (x) { return "<span class=\"" + x.nivel + "\">" + x.corto + "</span>"; }).join(" · ") + "</p>" : "");
    }

    // Línea de eventos de 24 h (RF08): un punto donde empezó cada racha de ALERTS, con el color de su severidad.
    // Las críticas se pintan las últimas, encima. Una racha que ya venía de antes no empezó en la ventana y no
    // tiene punto. Sin historia, o con los eventos caídos, la línea de «sin historia».
    var ORDEN_EVENTO = { info: 0, warning: 1, critical: 2 };
    function vistaEventos(h) {
        var n = h && h.niveles && h.niveles["24h"], ev = n && n.eventos, o = EVENTOS_24H;
        if (!Array.isArray(ev) || !finito(n.generado_en)) return sparkline(null, { ancho: o.ancho, alto: o.alto });
        var fin = Math.floor(n.generado_en / 60) * 60, inicio = fin - 86400, util = o.ancho - 2 * o.radio;
        var peso = function (e) { return Object.prototype.hasOwnProperty.call(ORDEN_EVENTO, e.severidad) ? ORDEN_EVENTO[e.severidad] : 1; };
        var puntos = ev.filter(function (e) { return finito(e.inicio) && e.inicio >= inicio && e.inicio <= fin; })
            .sort(function (a, b) { return peso(a) - peso(b) || a.inicio - b.inicio; })
            .map(function (e) {
                return "<circle class=\"" + nivelSeveridad(e.severidad) + "\" cx=\"" + redondo(o.radio + (e.inicio - inicio) / 86400 * util) +
                    "\" cy=\"" + o.alto / 2 + "\" r=\"" + o.radio + "\"/>";
            });
        return svg("eventos-24h", o.ancho, o.alto, "<rect class=\"pista\" y=\"" + (o.alto / 2 - 2) + "\" width=\"" + o.ancho + "\" height=\"4\" rx=\"2\"/>" + puntos.join(""));
    }

    // --- 03 / Infraestructura y protección de datos ----------------------------------------------
    // Lo que SMART dice de un disco cuando no está sano, sin la temperatura: solo los contadores que no
    // están a cero (regla de la V1). Vacío si el disco está bien.
    function estadoSmart(d) {
        if (d.lectura_ok === 0) return "sin lectura SMART";
        var partes = [];
        if ((d.errores_kernel || 0) > 0) partes.push(plural(d.errores_kernel, "error del enlace", "errores del enlace"));
        if (d.salud === 0) partes.push("SMART FALLA");
        var c = textoContadores(d);
        if (c) partes.push(c);
        return partes.join(" · ");
    }
    function tipoDisco(d) { return d.rotacional === 1 ? "HDD " : d.rotacional === 0 ? "SSD " : "Disco "; }
    function nombrePunto(p) { return PUNTOS[p] || (/nas/.test(p) ? "NAS" : esc(p)); }
    function usoRatio(f) { var r = libreRatio(f); return hay(r) ? 1 - r : null; }
    // La frescura de Thor va en la etiqueta de estado del bloque: afecta a todo.
    function frescuraHost(h) {
        if (!hay(h.thor_hace_s)) return { nivel: "nodato", texto: "sin datos de Thor" };
        if (h.thor_hace_s > 300) return { nivel: "aviso", texto: "datos de hace " + duracion(h.thor_hace_s) };
        return null;
    }
    function nombreServicio(s) {
        return s.tipo === "contenedor" ? (NORDICOS[s.nombre] || sinPrefijo(s.nombre)) : sinPrefijo(s.nombre).replace(/\.(service|timer)$/, "");
    }

    // Tarjetas de host (HIG-241, HIG-288), 408 × 183 de cuerpo. Las cifras son las del resumen y los gráficos, las
    // 24 h de la historia (contratos, sección 7): temperatura de cada disco y de la CPU y uso de cada volumen.
    // - El uso es siempre «% usado», como la barra (decisión de Jeremi del 2026-12-07): la V1 decía «% libre»
    //   al lado de una barra que se llenaba con lo usado. Los umbrales no cambian: ámbar con menos del 10 %
    //   libre y rojo con menos del 3 %, el de NasEspacioCritico.
    // - El eje de un volumen tiene 10 puntos de amplitud mínima y el de una temperatura, 10 °C: un disco que
    //   no se llena se ve plano, no como una ola de ruido.
    // - Sin historia, o sin el dato actual del host, los gráficos salen con la línea de «sin historia».
    var SPARK_VOL = { ancho: 78, alto: 22 }, SPARK_CPU = { ancho: 408, alto: 26 }, BARRA_VOL = { ancho: 136 };
    var CUERPO_HOST = 408, HUECO_DISCOS = 24, VALOR_DISCO = 130;
    // Lo que se espera ver cuando no hay datos (inventario de Mimir del 2026-12-07): el esqueleto enseña sus
    // etiquetas con «—», atenuado y nunca en verde (sistema visual, reglas de estabilidad).
    var ESQUELETO_HOST = {
        midgard: { discos: [{ disco: "sda", rotacional: 1 }, { disco: "sdb", rotacional: 0 }],
            fs: [{ punto: "/" }, { punto: "/mnt/nas/respaldos" }, { punto: "/srv/rapido" }] },
        nidavellir: { discos: [{ disco: "sda", rotacional: 0 }, { disco: "nvme0n1", rotacional: 0 }],
            fs: [{ punto: "/" }, { punto: "/srv/medios/nvme" }] },
        vanaheim: { discos: [], fs: [{ punto: "/" }] }
    };
    function serieHost(h, bloque, host, clave, valor) {
        var s = seriesNivel(h, "24h", bloque).filter(function (x) { return x.host === host && (!clave || x[clave] === valor); })[0];
        return s && Array.isArray(s.valores) ? s.valores : [];
    }
    function colorSerieHost(nivel) { return nivel === "nodato" ? "info" : nivel; }
    // Un disco: su nombre (en su color si no está sano), la temperatura y su línea de 24 h
    function htmlDisco(d, host, h, ancho) {
        var n = hay(d.lectura_ok) ? nivelDisco(d) : "nodato";
        var t = hay(d.lectura_ok) ? d.temperatura_c : null;
        return "<div class=\"col disco " + n + "\"><small>" + tipoDisco(d) + esc(d.disco) + "</small>" +
            "<div class=\"lectura\"><span class=\"valor\">" + (hay(t) ? numero(t) + " °C" : "—") + "</span>" +
            sparkline(serieHost(h, "disco_temperatura_c", host, "disco", d.disco), { ancho: ancho, alto: 28, rango: 10, nivel: colorSerieHost(n) }) +
            "</div></div>";
    }
    function htmlDiscos(discos, host, h) {
        var n = Math.max(1, discos.length), col = Math.floor((CUERPO_HOST - HUECO_DISCOS * (n - 1)) / n);
        var ancho = Math.max(40, col - VALOR_DISCO);
        // Lo que diga SMART, en una línea a todo el ancho debajo: junto al nombre se cortaba («16 incorregib…»). La
        // línea está siempre, vacía si todos los discos están sanos: si no, un hallazgo bajaba los volúmenes 18 px
        var smart = discos.filter(function (d) { return hay(d.lectura_ok) && estadoSmart(d); }).map(function (d) {
            return { nivel: nivelDisco(d), html: "<span class=\"" + nivelDisco(d) + "\">" + tipoDisco(d) + esc(d.disco) + ": " + esc(estadoSmart(d)) + "</span>" };
        });
        return "<div class=\"discos\">" + discos.map(function (d) { return htmlDisco(d, host, h, ancho); }).join("") + "</div>" +
            "<p class=\"smart-discos\">" + peoresDelante(smart) + "</p>";
    }
    // Un volumen: nombre, barra de uso, «% usado» y su línea de 24 h. Sin montar, la barra vacía y «no montado».
    function htmlVolumen(f, host, h) {
        var datos = hay(f.montado), n = datos ? nivelFs(f) : "nodato", uso = datos && f.montado !== 0 ? usoRatio(f) : null;
        var cifraUso = f.montado === 0 || !hay(uso) ? "—" : porcentaje(uso, 0) + "<small> usado</small>";
        var linea = f.montado === 0 ? "<span class=\"nm\">no montado</span>"
            : sparkline(serieHost(h, "fs_uso", host, "punto", f.punto), { ancho: SPARK_VOL.ancho, alto: SPARK_VOL.alto, rango: 0.1, nivel: colorSerieHost(n) });
        return "<div class=\"vol " + n + "\"><span>" + nombrePunto(f.punto) + "</span>" + barraUso(uso, n, BARRA_VOL) +
            "<b>" + cifraUso + "</b>" + linea + "</div>";
    }
    // La RAM, como un volumen más, sin línea: no está en la historia. Sin umbral: no cambia de color (HIG-288)
    function htmlMemoria(pct) {
        var uso = hay(pct) ? pct / 100 : null, n = hay(pct) ? "ok" : "nodato";
        return "<div class=\"vol " + n + "\"><span>RAM</span>" + barraUso(uso, n, BARRA_VOL) +
            "<b>" + (hay(pct) ? porcentaje(uso, 0) : "—") + "</b></div>";
    }
    function htmlVolumenes(fs, host, h, extra) {
        return "<div class=\"volumenes\">" + fs.map(function (f) { return htmlVolumen(f, host, h); }).join("") + (extra || "") + "</div>";
    }
    // MIDGARD: sus discos con temperatura y los volúmenes, como en la maqueta
    function cuerpoMidgard(host, h) {
        return htmlDiscos(host.discos || [], "midgard", h) + htmlVolumenes(host.fs || [], "midgard", h);
    }
    function vistaMidgard(r, h) {
        var host = r.host || {};
        if (!mimirOk(r) || (!(host.discos || []).length && !(host.fs || []).length)) {
            return { nivel: "nodato", vacio: true, cabecera: tituloBloque("MIDGARD", "nodato"),
                cuerpo: function () { return cuerpoMidgard(ESQUELETO_HOST.midgard, null); } };
        }
        var fresca = frescuraHost(host);
        var niveles = (host.discos || []).map(nivelDisco).concat((host.fs || []).map(nivelFs), fresca ? [fresca.nivel] : []);
        var nivel = peor(niveles);
        return { nivel: nivel, vacio: false, cabecera: tituloBloque("MIDGARD", nivel, fresca && fresca.texto.toUpperCase()),
            cuerpo: function () { return cuerpoMidgard(host, h); } };
    }

    // NIDAVELLIR: encendido, CPU y servicios; la temperatura de la CPU de 24 h a todo el ancho; los volúmenes;
    // y las temperaturas de sus discos en una línea, con lo que diga SMART si no están sanos.
    // VANAHEIM, el Pi: lo mismo, con la RAM y el uso de CPU donde NIDAVELLIR lleva sus discos, que el Pi no publica (HIG-288).
    function cifraHost(clase, etiqueta, valor, nivel) {
        return "<div class=\"col " + clase + " " + (nivel || "") + "\"><small>" + etiqueta + "</small><span class=\"valor\">" + valor + "</span></div>";
    }
    function textoServicios(lista) {
        if (!lista.length) return { nivel: "nodato", texto: "—" };
        var bien = lista.filter(function (s) { return s.ok === 1; }).length;
        return bien === lista.length ? { nivel: "", texto: String(bien) } : { nivel: "critico", texto: bien + " / " + lista.length };
    }
    function pieDiscos(discos, otros) {
        var partes = discos.map(function (d) {
            var smart = estadoSmart(d), n = nivelDisco(d);
            return "<span class=\"" + n + "\">" + tipoDisco(d) + esc(d.disco) + " " + (hay(d.temperatura_c) ? numero(d.temperatura_c) + " °C" : "—") +
                (smart ? " · " + esc(smart) : "") + "</span>";
        }).concat(otros.map(function (o) {
            var e = estadoHost(o);
            return "<span class=\"" + e.nivel + "\">" + esc(nombreHost(o)) + ": " + esc(e.texto) + "</span>";
        }));
        return partes.length ? "<p class=\"pie-discos\">" + partes.join("") + "</p>" : "";
    }
    // `mudo`: el host no responde o no hay datos de Thor; se ve la forma de la tarjeta con «—», sin datos viejos
    function cuerpoOtroHost(o, h, mudo, otros, recursos) {
        var e = estadoHost(o), cpu = mudo ? "nodato" : nivelCpu(o.cpu_temperatura_c), sv = textoServicios(mudo ? [] : o.servicios || []);
        var reciente = !mudo && hay(o.arranque_hace_s) && o.arranque_hace_s < ARRANQUE_RECIENTE_S;
        var nombre = String(o.nombre || ""), datos = mudo ? null : h;
        var tCpu = mudo ? null : o.cpu_temperatura_c;
        return "<div class=\"cifras\">" +
            cifraHost("c1", "Uptime", mudo || !hay(o.arranque_hace_s) ? "—" : duracion(o.arranque_hace_s),
                mudo || !hay(o.arranque_hace_s) ? "nodato" : reciente ? "aviso" : "") +
            cifraHost("c2", "CPU", hay(tCpu) ? numero(tCpu) + " °C" : "—", cpu === "ok" ? "" : cpu) +
            cifraHost("c3", "Servicios", sv.texto, sv.nivel) + "</div>" +
            "<div class=\"cpu-24h\">" + conEje(sparkline(serieHost(datos, "cpu_temperatura_c", nombre), { ancho: SPARK_CPU.ancho, alto: SPARK_CPU.alto, rango: 10,
                nivel: colorSerieHost(cpu) }), "Temperatura CPU · 24 h", "Ahora") + "</div>" +
            htmlVolumenes(mudo ? (o.fs || []).map(function (f) { return { punto: f.punto }; }) : o.fs || [], nombre, datos,
                recursos ? htmlMemoria(mudo ? null : o.memoria_pct) : "") +
            (recursos ? "<p class=\"pie-discos\"><span>Uso de CPU " + (mudo || !hay(o.cpu_pct) ? "—" : porcentaje(o.cpu_pct / 100, 1)) + "</span></p>"
                : pieDiscos(mudo ? [] : o.discos || [], otros));
    }
    // Un hueco para nidavellir (ADR-0012) y otro para vanaheim, el Pi (HIG-288). Un host con Thor y sin tarjeta va en la
    // última línea de NIDAVELLIR, y su estado cuenta en ella; sin nidavellir, ocupa su hueco.
    var SEGUNDO_HOST = "nidavellir", TERCER_HOST = "vanaheim";
    function vistaOtroHost(r, h, cual) {
        var deVanaheim = cual === TERCER_HOST, hueco = deVanaheim ? TERCER_HOST : SEGUNDO_HOST;
        var otros = (r.hosts || []).filter(function (o) { return (o.nombre === TERCER_HOST) === deVanaheim; });
        if (!mimirOk(r) || !otros.length) {
            var esq = ESQUELETO_HOST[hueco];
            return { nivel: "nodato", vacio: true, cabecera: tituloBloque(hueco.toUpperCase(), "nodato"),
                cuerpo: function () { return cuerpoOtroHost({ nombre: hueco, fs: esq.fs }, null, true, [], deVanaheim); } };
        }
        var i = otros.map(function (o) { return o.nombre; }).indexOf(hueco);
        var titular = otros.splice(i < 0 ? 0 : i, 1)[0], e = estadoHost(titular), mudo = e.nivel === "critico";
        var fsMudo = (titular.fs || []).length ? titular.fs : (ESQUELETO_HOST[titular.nombre] || { fs: [] }).fs;
        var niveles = [e.nivel].concat(mudo ? [] : (titular.discos || []).map(nivelDisco).concat((titular.fs || []).map(nivelFs),
            [nivelCpu(titular.cpu_temperatura_c), textoServicios(titular.servicios || []).nivel || "ok"]),
            otros.map(function (o) { return estadoHost(o).nivel; }));
        var nivel = peor(niveles.filter(function (n) { return n !== "nodato"; }).concat(["ok"]));
        return { nivel: nivel, vacio: false,
            cabecera: tituloBloque(esc(String(titular.nombre || "").toUpperCase()), nivel, e.nivel === "ok" ? null : e.texto.toUpperCase()),
            cuerpo: function () { return cuerpoOtroHost(mudo ? { nombre: titular.nombre, fs: fsMudo } : titular, h, mudo, otros, deVanaheim); } };
    }

    var ETIQUETA_BLOQUE = { ok: "SALUDABLE", aviso: "ATENCIÓN", critico: "CRÍTICO", nodato: "SIN DATOS", info: "SALUDABLE" };
    function tituloBloque(titulo, nivel, etiqueta) {
        return "<h3>" + titulo + "</h3><span class=\"estado " + nivel + "\">● " + esc(etiqueta || ETIQUETA_BLOQUE[nivel]) + "</span>";
    }

    // PROTECCIÓN DE DATOS (HIG-242), 408 × 183 de cuerpo, con lo mismo que la maqueta:
    // - FAFNIR: los bytes con menos copias sanas de las que pide su colección hoy (la cifra del KPI) y su línea
    //   de 30 d. Lo que solo está en discos que fallan va en la etiqueta: es lo más urgente. Todo es ámbar, como
    //   sus alertas, que son warning; la maqueta pintaba la cifra en rojo.
    // - El respaldo de Yggdrasil: su antigüedad, en ámbar desde 26 h (V1), y su historial de ejecuciones de 30 d,
    //   el resultado del último intento de cada día (HIG-234). Un día sin intento es gris, nunca verde.
    // - Los demás respaldos (los de nidavellir), en una línea con su antigüedad. Su historial llega con HIG-249.
    // Sin Mimir, la parte de los respaldos sale en esqueleto; FAFNIR solo depende de la historia. Sin datos de
    // FAFNIR, el bloque nunca sale verde (HIG-252, decisión de Jeremi del 2026-12-07).
    var SPARK_FAFNIR = { ancho: 210, alto: 34 }, TIRA_RESPALDO = { ancho: 270, alto: 20 };
    var RESPALDO_PRINCIPAL = "yggdrasil";
    // Los respaldos que se esperan (inventario de Mimir del 2026-12-07), para el esqueleto
    var ESQUELETO_RESPALDOS = ["bifrost", "hermod", "andvari", "morocota"];
    function nombreRespaldo(nombre) {
        var n = String(nombre || "");
        return RESPALDOS[n] || esc(n.charAt(0).toUpperCase() + n.slice(1));
    }
    function estadoFafnir(bajo, riesgo) {
        if (bajo === null && riesgo === null) return { nivel: "nodato", texto: "FAFNIR" };
        if (riesgo > 0) return { nivel: "aviso", texto: "FAFNIR · " + bytes(riesgo) + " en discos que fallan" };
        if (bajo > 0) return { nivel: "aviso", texto: "FAFNIR · Redundancia insuficiente" };
        return { nivel: "ok", texto: "FAFNIR · Redundancia completa" };
    }
    // El historial de un respaldo: un segmento por día, rojo si el último intento del día falló
    function tiraRespaldo(h, nombre) {
        var s = series30d(h, "respaldo_resultado").filter(function (x) { return x.respaldo === nombre; });
        return porDia([s], function (v) { return minimo(v) < 1 ? "critico" : "ok"; });
    }
    function htmlFafnir(h) {
        var bajo = fafnirHoy(h, "fafnir_bajo_politica_bytes"), riesgo = fafnirHoy(h, "fafnir_en_riesgo_bytes");
        var e = estadoFafnir(bajo, riesgo);
        var dias = sumaSeries(series30d(h, "fafnir_bajo_politica_bytes").map(function (s) { return s.valores || []; }));
        return { nivel: e.nivel, html: "<div class=\"fafnir " + e.nivel + "\"><small>" + e.texto + "</small><div class=\"lectura\">" +
            "<span class=\"valor\">" + bytes(bajo) + "</span><div class=\"grafico\">" +
            conEje(sparkline(e.nivel === "nodato" ? [] : dias, { ancho: SPARK_FAFNIR.ancho, alto: SPARK_FAFNIR.alto, cero: true, nivel: e.nivel }),
                "30 días", "Hoy") + "</div></div></div>" };
    }
    // `respaldos`: la lista del resumen, o null sin Mimir (esqueleto)
    function htmlRespaldos(respaldos, h) {
        var principal = (respaldos || []).filter(function (x) { return x.nombre === RESPALDO_PRINCIPAL; })[0] || null;
        var n = respaldos ? nivelRespaldo(principal) : "nodato";
        var estados = respaldos ? tiraRespaldo(h, RESPALDO_PRINCIPAL) : porDia([], null);
        var otros = respaldos ? respaldos.filter(function (x) { return x !== principal; })
            : ESQUELETO_RESPALDOS.map(function (nombre) { return { nombre: nombre }; });
        return "<div class=\"respaldo " + n + "\"><small>Último respaldo · " + nombreRespaldo(RESPALDO_PRINCIPAL) + "</small><div class=\"lectura\">" +
            "<span class=\"valor\">" + (principal && hay(principal.hace_h) ? duracion(principal.hace_h * 3600) : "—") + "</span>" +
            "<div class=\"grafico\">" + conEje(tira(estados, TIRA_RESPALDO), "Historial de ejecuciones · 30 días", "Hoy") + "</div></div></div>" +
            (otros.length ? "<p class=\"otros-respaldos\">" + otros.map(function (x) {
                var nx = respaldos ? nivelRespaldo(x) : "nodato";
                return "<span class=\"" + nx + "\">" + nombreRespaldo(x.nombre) + " <b>" +
                    (respaldos && hay(x.hace_h) ? duracion(x.hace_h * 3600) : "—") + "</b></span>";
            }).join("") + "</p>" : "");
    }
    function vistaProteccion(r, h) {
        var respaldos = mimirOk(r) ? listaRespaldos(r.host || {}) : null;
        var fafnir = htmlFafnir(h);
        // FAFNIR cuenta también sin datos (HIG-252): con los respaldos al día, el bloque queda en gris, SIN DATOS,
        // en vez de SALUDABLE. Un respaldo atrasado o fallido sigue mandando (peor()).
        var nivel = peor((respaldos || []).map(nivelRespaldo).concat([fafnir.nivel]));
        var vacio = !(respaldos && respaldos.length) && fafnir.nivel === "nodato";
        return { nivel: nivel, vacio: vacio, cabecera: tituloBloque("PROTECCIÓN DE DATOS", nivel),
            cuerpo: function () { return fafnir.html + htmlRespaldos(respaldos, h); } };
    }

    // --- 04 / Ecosistema de servicios (HIG-243) --------------------------------------------------
    // Una matriz fija de 6 × 2 fichas, como en la maqueta: los contenedores de midgard con su nombre nórdico,
    // su nombre técnico real (el del Compose, sin el prefijo) y una tira de 24 h de yggdrasil_servicio_ok,
    // con un segmento por hora: rojo si estuvo caído en alguna de sus dos medias horas.
    // - Las unidades del host solo llevan ficha si fallan (V1); las demás se cuentan en la cabecera.
    // - Si no caben, los que fallan van primero y la última ficha junta los que no caben, con sus nombres.
    // - Un servicio que está bien pero falló en las 24 h lo dice con texto («intermitente»), no solo con la tira.
    var HUECOS_SERVICIOS = 12, TIRA_SERVICIO = { ancho: 270, alto: 9 };
    // Los contenedores que se esperan (inventario de Mimir del 2026-12-07), para el esqueleto
    var ESQUELETO_SERVICIOS = ["yggdrasil-alertmanager", "yggdrasil-blackbox-exporter", "yggdrasil-grafana", "yggdrasil-host-metrics",
        "yggdrasil-loki", "yggdrasil-loki-puerta", "yggdrasil-mosquitto", "yggdrasil-node-red", "yggdrasil-prometheus",
        "yggdrasil-saga-puerta", "yggdrasil-tempo", "yggdrasil-throughput-probe"];
    // La serie de un servicio de midgard en la historia de 24 h, en horas: la peor de cada par de medias horas
    function tiraServicio(h, s) {
        var x = seriesNivel(h, "24h", "servicio_ok").filter(function (y) {
            return y.host === "midgard" && y.tipo === s.tipo && y.nombre === s.nombre;
        })[0];
        return segmentos(porHoras(x && Array.isArray(x.valores) ? x.valores : []), segBinario);
    }
    function nombreTecnico(s) {
        return s.tipo === "contenedor" ? sinPrefijo(s.nombre) : (/\.timer$/.test(s.nombre) ? "temporizador" : "unidad");
    }
    function fichaServicio(s, h) {
        var n = !hay(s.ok) ? "nodato" : s.ok === 1 ? "ok" : "critico";
        var estados = tiraServicio(n === "nodato" ? null : h, s);
        var intermitente = n === "ok" && estados.indexOf("critico") >= 0;
        var estado = n === "critico" ? " · caído" : intermitente ? " · intermitente" : "";
        return "<div class=\"servicio " + n + (intermitente ? " intermitente" : "") + "\" title=\"" + esc(s.nombre) + "\"><p><b>" +
            esc(nombreServicio(s)) + "</b><small>" + esc(nombreTecnico(s)) + estado + "</small></p>" + tira(estados, TIRA_SERVICIO) + "</div>";
    }
    function fichaResto(resto) {
        var caidos = resto.filter(function (s) { return s.ok !== 1; }).length;
        return "<div class=\"servicio resumen " + (caidos ? "critico" : "ok") + "\"><p><b>" +
            (caidos ? plural(resto.length, "más", "más") + " · " + plural(caidos, "caído", "caídos") : resto.length + " más en orden") +
            "</b></p><small class=\"lista\">" + resto.map(function (s) { return esc(nombreServicio(s)); }).join(" · ") + "</small></div>";
    }
    // `lista`: los servicios de midgard del resumen; vacía sin Mimir (esqueleto)
    function vistaServicios(lista, h) {
        if (!lista.length) {
            return ESQUELETO_SERVICIOS.map(function (nombre) { return fichaServicio({ tipo: "contenedor", nombre: nombre }, null); }).join("");
        }
        var fichas = lista.filter(function (s) { return s.tipo === "contenedor" || s.ok !== 1; });
        if (fichas.length > HUECOS_SERVICIOS) {
            var orden = fichas.filter(function (s) { return s.ok !== 1; }).concat(fichas.filter(function (s) { return s.ok === 1; }));
            return orden.slice(0, HUECOS_SERVICIOS - 1).map(function (s) { return fichaServicio(s, h); }).join("") +
                fichaResto(orden.slice(HUECOS_SERVICIOS - 1));
        }
        return fichas.map(function (s) { return fichaServicio(s, h); }).join("");
    }
    // La cabecera, como en la maqueta: «12/12 operativos · 10 unidades del host en orden»
    function resumenServicios(lista) {
        if (!lista.length) return { nivel: "nodato", texto: "Sin datos" };
        var cont = lista.filter(function (s) { return s.tipo === "contenedor"; });
        var uni = lista.filter(function (s) { return s.tipo !== "contenedor"; });
        var bien = function (l) { return l.filter(function (s) { return s.ok === 1; }).length; };
        var partes = cont.length ? [bien(cont) + "/" + cont.length + " operativos"] : [];
        if (uni.length) {
            partes.push(bien(uni) === uni.length ? plural(uni.length, "unidad del host en orden", "unidades del host en orden")
                : plural(uni.length - bien(uni), "unidad del host caída", "unidades del host caídas"));
        }
        return { nivel: bien(lista) === lista.length ? "ok" : "critico", texto: partes.join(" · ") };
    }
    function vistaBloqueServicios(r, h) {
        var lista = mimirOk(r) ? r.servicios || [] : [];
        return { resumen: resumenServicios(lista), cuerpo: function () { return vistaServicios(lista, h); } };
    }

    // Último recurso si ni la densidad más alta cabe: un pie que nombra lo que queda tapado, con el
    // color del peor. Recibe [{nombre, nivel}] de lo que no se ve.
    function vistaOcultas(filas) {
        if (!filas.length) return null;
        return { nivel: peor(filas.map(function (f) { return f.nivel; })), texto: "Sin sitio para " +
            plural(filas.length, "elemento", "elementos") + ": " + filas.map(function (f) { return f.nombre; }).join(" · ") };
    }
    // La propia tablet: si se queda sin batería, el tablero se apaga sin que nadie lo note. El
    // WebView da `charging` en cuanto hay algo enchufado, aunque no cargue: el 2026-10-19, con el
    // USB del PC, decía «cargando» mientras bajaba del 17 al 16 %. Por eso también avisa si la
    // carga baja con el cable puesto (bajando) o si queda poca aunque diga que carga.
    var BATERIA_BAJA = 0.2;
    function vistaBateria(nivel, cargando, bajando) {
        if (!hay(nivel)) return null;
        var pct = Math.round(nivel * 100) + " %";
        var n = nivel < 0.15 ? "critico" : "aviso";
        if (!cargando) return { nivel: n, texto: "Tablet sin cargar · " + pct };
        if (bajando) return { nivel: n, texto: "Tablet pierde carga enchufada · " + pct };
        if (nivel < BATERIA_BAJA) return { nivel: n, texto: "Tablet al " + pct };
        return null;
    }
    // Chrome solo da navigator.getBattery a páginas seguras (https) desde la 103, y el tablero se sirve
    // por http en la LAN: en la tablet de 2026-12-06 (Chrome 140) no existe. La app (Bateria.java) expone
    // el BatteryManager de Android como window.HlidskjalfBateria.estado(), que devuelve
    // {"nivel":0.46,"cargando":true,"enchufe":"ac"}. `cargando` tiene el sentido del WebView: hay algo
    // enchufado. Lo que no se entienda no se pinta: un dato raro no debe inventar un aviso.
    var BATERIA_CADA_MS = 60000;
    function leerBateriaAndroid(texto) {
        var b;
        try { b = JSON.parse(texto); } catch (e) { return null; }
        if (!b || typeof b.nivel !== "number" || !(b.nivel >= 0 && b.nivel <= 1) || typeof b.cargando !== "boolean") return null;
        return { nivel: b.nivel, cargando: b.cargando };
    }

    // Todo el tablero a partir de un resumen: un objeto por bloque de la retícula
    function vistaTodo(r, h) {
        return {
            estado: estadoCabecera(r),
            kpis: vistaKpis(r, h),
            wan: vistaWans(r, h),
            incidentes: vistaIncidentes(r, h),
            eventos: vistaEventos(h),
            hosts: [vistaMidgard(r, h), vistaOtroHost(r, h), vistaOtroHost(r, h, TERCER_HOST), vistaProteccion(r, h)],
            servicios: vistaBloqueServicios(r, h)
        };
    }

    // --- Navegador ---------------------------------------------------------------------------
    function iniciar() {
        var $ = function (id) { return document.getElementById(id); };
        var ultimoOk = null, error = null, ultimoEstado = null;
        var historia = null, historiaOk = null, ultimoResumen = null, pintado = {};

        function leerToken() {
            var m = /(?:^#|&)t=([^&]+)/.exec(location.hash);
            try {
                if (m) {
                    localStorage.setItem(CLAVE_TOKEN, decodeURIComponent(m[1]));
                    history.replaceState(null, "", location.pathname + location.search);
                }
                return localStorage.getItem(CLAVE_TOKEN);
            } catch (e) {
                return m ? decodeURIComponent(m[1]) : null;
            }
        }
        var token = leerToken();

        function pintarCabecera(e) {
            $("cabecera").className = "cabecera " + e.nivel;
            $("pastilla").className = "pastilla " + e.nivel;
            $("estado").textContent = e.texto;
            $("contadores").textContent = e.linea;
        }
        // Cada segundo: reloj, fecha y frescura. Sin un resumen nuevo en 60 s, SIN DATOS y todo
        // atenuado; un fallo suelto no cambia el estado mientras el último resumen sea reciente.
        function pintarEstado() {
            var ahora = new Date();
            $("reloj").textContent = dos(ahora.getHours()) + ":" + dos(ahora.getMinutes());
            $("fecha").textContent = fechaCorta(ahora);
            var t = ultimoOk ? (Date.now() - ultimoOk) / 1000 : null;
            var viejo = t !== null && t > VIEJO_S;
            var fr = frescuraResumen(t, error);
            $("frescura").className = "frescura " + fr.nivel;
            $("frescura").textContent = fr.texto;
            document.body.classList.toggle("viejo", viejo);
            if (viejo || (t === null && error)) pintarCabecera(estadoSinDatos(t, error));
            else if (ultimoEstado) pintarCabecera(ultimoEstado);
        }
        function bloque(el, base, v) {
            el.className = base + " " + v.nivel + (v.vacio ? " vacio" : "");
        }

        function historiaVigente() { return historiaOk && Date.now() - historiaOk < VIEJA_HISTORIA_MS ? historia : null; }
        // Solo se toca el DOM si cambia el HTML: el resumen llega cada 15 s y una tira que no cambió no se redibuja
        function pintarSiCambia(el, html, clave) {
            clave = clave || el.id;
            if (pintado[clave] !== html) { remendar(el, html); pintado[clave] = html; }
        }
        // Deja el contenido de `el` igual que con `el.innerHTML = html`, pero tocando solo los nodos que difieren:
        // una latencia que cambia reescribe su texto, no la tarjeta entera con sus gráficos, y lo que no se toca no
        // vuelve a pasar por estilo, forma del texto y layout. Con innerHTML, cada refresco rehacía el layout de
        // todos los bloques con una cifra nueva (HIG-245).
        function remendar(el, html) {
            var t = document.createElement("template");
            t.innerHTML = html;
            igualar(el, t.content);
        }
        function igualar(viejo, nuevo) {
            var a = viejo.childNodes, b = nuevo.childNodes;
            while (a.length > b.length) viejo.removeChild(viejo.lastChild);
            for (var i = 0; i < b.length; i++) {
                var x = a[i], y = b[i];
                if (!x) viejo.appendChild(y.cloneNode(true));
                else if (x.isEqualNode(y)) continue;
                else if (x.nodeType === 3 && y.nodeType === 3) x.nodeValue = y.nodeValue;
                else if (x.nodeType === 1 && x.nodeName === y.nodeName) { atributos(x, y); igualar(x, y); }
                else viejo.replaceChild(y.cloneNode(true), x);
            }
        }
        function atributos(x, y) {
            var i, n;
            for (i = x.attributes.length - 1; i >= 0; i--) {
                n = x.attributes[i].name;
                if (!y.hasAttribute(n)) x.removeAttribute(n);
            }
            for (i = 0; i < y.attributes.length; i++) {
                n = y.attributes[i];
                if (x.getAttribute(n.name) !== n.value) x.setAttribute(n.name, n.value);
            }
        }
        function pintarKpis(kpis) {
            ["kpi-internet", "kpi-conectividad", "kpi-proteccion", "kpi-servicios"].forEach(function (id, i) {
                bloque($(id), "bloque kpi k" + (i + 1), kpis[i]);
                pintarSiCambia($(id), kpis[i].html);
            });
        }
        function pintarWans(wans) {
            wans.forEach(function (w, i) {
                bloque($("wan-" + (i + 1)), "bloque wan w" + (i + 1), w);
                pintarSiCambia($("wan-" + (i + 1)), w.html);
            });
        }
        // Lo que depende de la historia: se repinta también cuando llega una nueva, sin esperar al resumen
        function pintarHistoria(r, h) {
            pintarKpis(vistaKpis(r, h));
            pintarWans(vistaWans(r, h));
            pintarSiCambia($("incidentes"), vistaIncidentes(r, h));
            pintarSiCambia($("eventos"), vistaEventos(h));
            ajustar(pintarHosts([vistaMidgard(r, h), vistaOtroHost(r, h), vistaOtroHost(r, h, TERCER_HOST), vistaProteccion(r, h)])
                .concat([pintarServicios(vistaBloqueServicios(r, h))]));
        }
        // Las cuatro tarjetas de 03 y los servicios dan [bloque, cuerpo] para ajustar(): una sola densidad
        function pintarHosts(hosts) {
            return ["host-1", "host-2", "host-3", "proteccion"].map(function (id, i) {
                var el = $(id), b = hosts[i];
                bloque(el, "bloque host h" + (i + 1) + (id === "proteccion" ? "" : " ajusta"), b);
                pintarSiCambia(el.querySelector(".titulo-bloque"), b.cabecera, id + ":cabecera");
                return [el, b.cuerpo(0)];
            });
        }
        function pintarServicios(s) {
            var resumen = $("servicios-resumen");
            resumen.className = s.resumen.nivel;
            resumen.textContent = s.resumen.texto;
            return [$("servicios"), s.cuerpo(0)];
        }
        function pintar(r) {
            var v = vistaTodo(r, historiaVigente());
            ultimoResumen = r;
            ultimoEstado = v.estado;
            pintarKpis(v.kpis);
            pintarWans(v.wan);
            pintarSiCambia($("incidentes"), v.incidentes);
            pintarSiCambia($("eventos"), v.eventos);
            ajustar(pintarHosts(v.hosts).concat([pintarServicios(v.servicios)]));
        }

        // Los cuerpos que pueden no caber, como [bloque, html]. Primero se escriben los que cambian y después se mira
        // de una vez cuál desborda: leer scrollHeight fuerza un layout, y con una lectura detrás de cada escritura
        // eran cuatro layouts por refresco, ~26 ms en la T11620-6 (HIG-245). Un cuerpo que no cambia (ni la clase
        // de su bloque) no se toca: su pie y lo que ocultó siguen valiendo.
        function ajustar(lista) {
            lista.filter(function (x) {
                var el = x[0], clave = el.id + ":cuerpo", valor = el.className + "|" + x[1], pie = el.querySelector(".ocultas");
                if (pintado[clave] === valor) return false;
                pintado[clave] = valor;
                if (pie) pie.hidden = true;
                remendar(el.querySelector(".cuerpo"), x[1]);
                return true;
            }).filter(function (x) {
                var caja = x[0].querySelector(".cuerpo");
                return caja.scrollHeight > caja.clientHeight + 1;
            }).forEach(function (x) { nombrarTapadas(x[0]); });
        }
        // Si el cuerpo no cabe, el pie nombra lo que queda tapado. Nada se pierde sin avisar.
        function nombrarTapadas(el) {
            var caja = el.querySelector(".cuerpo"), pie = el.querySelector(".ocultas");
            if (!pie) return;
            pie.textContent = "·";
            pie.hidden = false;
            var limite = pie.getBoundingClientRect().top + 1;
            var tapadas = Array.prototype.filter.call(caja.querySelectorAll(".servicio, .vol, .pie-discos, .otros-respaldos"), function (f) {
                return f.getBoundingClientRect().bottom > limite;
            }).map(function (f) {
                // La primera tapada empieza por encima del pie y asomaría cortada: se oculta sin mover
                // las demás, y el pie la nombra.
                f.style.visibility = "hidden";
                var nombre = f.classList.contains("servicio") ? f.querySelector("b").textContent : f.firstChild.textContent;
                var nivel = Object.keys(ORDEN_NIVEL).filter(function (c) { return f.classList.contains(c); })[0];
                return { nombre: nombre, nivel: nivel || "nodato" };
            });
            var v = vistaOcultas(tapadas);
            pie.hidden = !v;
            if (v) {
                pie.className = "ocultas " + v.nivel;
                pie.textContent = v.texto;
            }
        }

        function vigilarBateria() {
            var tope = null;   // el nivel más alto visto desde que se enchufó
            var pintarBateria = function (nivel, cargando) {
                tope = !cargando ? null : tope === null || nivel > tope ? nivel : tope;
                var bajando = tope !== null && tope - nivel >= 0.02;
                var v = vistaBateria(nivel, cargando, bajando), e = $("bateria");
                e.hidden = !v;
                if (v) {
                    e.className = "chip " + v.nivel;
                    e.textContent = v.texto;
                }
            };
            if (typeof navigator.getBattery === "function") {
                navigator.getBattery().then(function (b) {
                    var leer = function () { pintarBateria(b.level, b.charging); };
                    leer();
                    b.addEventListener("levelchange", leer);
                    b.addEventListener("chargingchange", leer);
                }).catch(function () {});
                return;
            }
            var app = window.HlidskjalfBateria;
            if (!app || typeof app.estado !== "function") return;
            var consultar = function () {
                var b = null;
                try { b = leerBateriaAndroid(app.estado()); } catch (e) { b = null; }
                if (b) pintarBateria(b.nivel, b.cargando);
            };
            consultar();
            setInterval(consultar, BATERIA_CADA_MS);
        }

        // GET con el token y un tiempo máximo. El error sale ya en palabras para la cabecera.
        function pedirJson(ruta) {
            var ctl = typeof AbortController === "function" ? new AbortController() : null;
            var limite = setTimeout(function () { if (ctl) ctl.abort(); }, LIMITE_MS);
            return fetch(ruta, { headers: { Authorization: "Bearer " + token }, cache: "no-store", signal: ctl ? ctl.signal : undefined })
                .then(function (res) {
                    if (res.status === 401) throw new Error("Token rechazado por Nornas");
                    if (!res.ok) return res.json().then(function (j) { throw new Error(j.error || "HTTP " + res.status); },
                        function () { throw new Error("Nornas respondió HTTP " + res.status); });
                    return res.json();
                })
                .then(function (j) { clearTimeout(limite); return j; }, function (e) {
                    clearTimeout(limite);
                    throw new Error(e.name === "AbortError" || e instanceof TypeError ? "Sin conexión con midgard" : e.message);
                });
        }

        function pedir() {
            if (!token) {
                error = "Falta el token: abre /hlidskjalf/#t=<HLIDSKJALF_TOKEN>";
                pintarEstado();
                return;
            }
            pedirJson("/hlidskjalf/resumen")
                .then(function (r) { error = null; ultimoOk = Date.now(); pintar(r); })
                .catch(function (e) { error = e.message; })
                .then(function () { pintarEstado(); setTimeout(pedir, CADA_MS); });
        }
        // La historia va cada 60 s, aparte del resumen, y sus gráficos solo se repintan cuando llega (HIG-238). Si
        // falla, se queda la última buena hasta que tenga 15 min; después, las tiras pasan a gris.
        function pedirHistoria() {
            if (!token) return;
            pedirJson("/hlidskjalf/historia")
                .then(function (h) { historia = h; historiaOk = Date.now(); if (ultimoResumen) pintarHistoria(ultimoResumen, h); })
                .catch(function () {})
                .then(function () { setTimeout(pedirHistoria, CADA_HISTORIA_MS); });
        }

        setInterval(pintarEstado, 1000);
        vigilarBateria();
        pedir();
        pedirHistoria();
    }

    var api = {
        esc: esc, numero: numero, porcentaje: porcentaje, bytes: bytes, duracion: duracion, fechaCorta: fechaCorta,
        enMedicion: enMedicion, nivelWan: nivelWan, nivelDisco: nivelDisco, nivelFs: nivelFs, nivelRespaldo: nivelRespaldo,
        estadoGeneral: estadoGeneral, estadoCabecera: estadoCabecera, estadoSinDatos: estadoSinDatos, lineaContadores: lineaContadores, frescuraResumen: frescuraResumen, estadoHost: estadoHost,
        vistaKpis: vistaKpis, tiraInternet: tiraInternet, tiraConectividad: tiraConectividad,
        tiraProteccion: tiraProteccion, tiraServicios: tiraServicios, fafnirHoy: fafnirHoy, vistaWan: vistaWan, vistaWans: vistaWans, tiraWan24h: tiraWan24h, latenciaWan: latenciaWan, vistaIncidentes: vistaIncidentes, vistaEventos: vistaEventos,
        vistaMidgard: vistaMidgard, vistaOtroHost: vistaOtroHost, vistaProteccion: vistaProteccion,
        tiraRespaldo: tiraRespaldo, frescuraHost: frescuraHost, vistaServicios: vistaServicios, resumenServicios: resumenServicios, tiraServicio: tiraServicio, vistaBloqueServicios: vistaBloqueServicios,
        vistaTodo: vistaTodo, estadoSmart: estadoSmart, vistaOcultas: vistaOcultas,
        vistaBateria: vistaBateria, leerBateriaAndroid: leerBateriaAndroid,
        escala: escala, tramos: tramos, sparkline: sparkline, segmentos: segmentos, segBinario: segBinario,
        segFraccion: segFraccion, geometriaTira: geometriaTira, tira: tira, anchoUsado: anchoUsado, barraUso: barraUso
    };
    if (typeof module === "object" && module.exports) {
        module.exports = api;
    } else {
        iniciar();
    }
})();

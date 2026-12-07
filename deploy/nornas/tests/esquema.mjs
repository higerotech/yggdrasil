// Validador mínimo de JSON Schema para los contratos de Hlidskjalf (deploy/nornas/contratos). Las pruebas corren
// dentro de la imagen de Node-RED, sin npm: en vez de añadir una dependencia (cadena-suministro.md) se implementa
// solo lo que usan esos esquemas. Una palabra clave que no conoce es un error, no un silencio: así un esquema no
// puede usar algo que la prueba no comprueba.
const CONOCIDAS = new Set([
    "$schema", "$id", "$defs", "title", "description", "$ref", "type", "const", "enum", "properties", "required",
    "additionalProperties", "items", "minItems", "maxItems", "minLength", "maxLength", "minimum", "exclusiveMinimum",
    "minProperties", "pattern", "anyOf", "allOf",
]);

const tipoDe = (v) => (v === null ? "null" : Array.isArray(v) ? "array" : Number.isInteger(v) ? "integer" : typeof v);
const encaja = (v, t) => tipoDe(v) === t || (t === "number" && typeof v === "number" && Number.isFinite(v));

export function validar(esquema, dato) {
    const resolver = (ref) => {
        if (!ref.startsWith("#/$defs/")) throw new Error(`$ref no soportado: ${ref}`);
        const d = esquema.$defs && esquema.$defs[ref.slice(8)];
        if (!d) throw new Error(`$ref sin definición: ${ref}`);
        return d;
    };
    // Propiedades que declara un esquema, contando las de sus allOf y $ref (para additionalProperties).
    const declaradas = (s) => {
        const p = new Set(Object.keys(s.properties || {}));
        for (const sub of s.allOf || []) for (const k of declaradas(sub.$ref ? resolver(sub.$ref) : sub)) p.add(k);
        return p;
    };
    const ver = (s, v, ruta, errores) => {
        for (const k of Object.keys(s)) if (!CONOCIDAS.has(k)) throw new Error(`palabra clave no soportada en ${ruta}: ${k}`);
        if (s.$ref) ver(resolver(s.$ref), v, ruta, errores);
        if (s.allOf) for (const sub of s.allOf) ver(sub, v, ruta, errores);
        if (s.anyOf) {
            const intentos = s.anyOf.map((sub) => { const e = []; ver(sub, v, ruta, e); return e; });
            if (!intentos.some((e) => e.length === 0)) {
                errores.push(`${ruta}: no encaja en ninguna opción de anyOf (${intentos.map((e) => e[0]).join(" / ")})`);
            }
        }
        if (s.type) {
            const tipos = [].concat(s.type);
            if (!tipos.some((t) => encaja(v, t))) { errores.push(`${ruta}: se esperaba ${tipos.join("|")}, llegó ${tipoDe(v)}`); return; }
        }
        if ("const" in s && JSON.stringify(v) !== JSON.stringify(s.const)) errores.push(`${ruta}: se esperaba ${JSON.stringify(s.const)}`);
        if (s.enum && !s.enum.some((e) => JSON.stringify(e) === JSON.stringify(v))) errores.push(`${ruta}: ${JSON.stringify(v)} no está en ${JSON.stringify(s.enum)}`);
        if (typeof v === "string") {
            if (s.minLength !== undefined && v.length < s.minLength) errores.push(`${ruta}: más corto que ${s.minLength}`);
            if (s.maxLength !== undefined && v.length > s.maxLength) errores.push(`${ruta}: más largo que ${s.maxLength}`);
            if (s.pattern && !new RegExp(s.pattern, "u").test(v)) errores.push(`${ruta}: no casa con ${s.pattern}`);
        }
        if (typeof v === "number") {
            if (s.minimum !== undefined && v < s.minimum) errores.push(`${ruta}: menor que ${s.minimum}`);
            if (s.exclusiveMinimum !== undefined && v <= s.exclusiveMinimum) errores.push(`${ruta}: no mayor que ${s.exclusiveMinimum}`);
        }
        if (Array.isArray(v)) {
            if (s.minItems !== undefined && v.length < s.minItems) errores.push(`${ruta}: menos de ${s.minItems} elementos`);
            if (s.maxItems !== undefined && v.length > s.maxItems) errores.push(`${ruta}: más de ${s.maxItems} elementos`);
            if (s.items) v.forEach((x, i) => ver(s.items, x, `${ruta}[${i}]`, errores));
        }
        if (tipoDe(v) === "object") {
            for (const r of s.required || []) if (!(r in v)) errores.push(`${ruta}: falta ${r}`);
            if (s.minProperties !== undefined && Object.keys(v).length < s.minProperties) errores.push(`${ruta}: menos de ${s.minProperties} propiedades`);
            for (const [k, sub] of Object.entries(s.properties || {})) if (k in v) ver(sub, v[k], `${ruta}.${k}`, errores);
            if (s.additionalProperties === false) {
                const p = declaradas(s);
                for (const k of Object.keys(v)) if (!p.has(k)) errores.push(`${ruta}: propiedad no declarada ${k}`);
            }
        }
    };
    const errores = [];
    ver(esquema, dato, "$", errores);
    return errores;
}

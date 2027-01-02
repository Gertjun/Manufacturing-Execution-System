/**
 * #170 (D174): van geweigerde wachtrijinvoer bewaart de server alleen de velden die de route kent. Een veld dat het
 * schema van de route niet noemt (een onbekend veld, ook in een geneste lijst of in een object), wordt niet als zaak
 * bewaard. Bekende velden blijven zoals ze binnenkwamen, ook als hun waarde niet klopt: de ploegleider moet kunnen zien
 * wat er is ingevoerd. Een route zonder schema voor de inhoud kent geen enkel veld (G-170-B1 V01): dan wordt een lege
 * inhoud bewaard. Een veld dat het schema als willekeurig noemt (Type.Unknown), blijft zoals het is.
 */
import type { RouteOptions } from "fastify";

type Schema = Record<string, unknown> | boolean | undefined;

const isObject = (v: unknown): v is Record<string, unknown> => !!v && typeof v === "object" && !Array.isArray(v);

/** Alle takken van een schema, ook in anyOf/oneOf/allOf (TypeBox Union en Intersect). */
function branches(schema: Schema): Record<string, unknown>[] {
  if (!isObject(schema)) return [];
  const nested = ["anyOf", "oneOf", "allOf"].flatMap((k) => Array.isArray(schema[k]) ? (schema[k] as Schema[]).flatMap(branches) : []);
  return [schema, ...nested];
}

/** Zegt het schema niets over de vorm (geen type, eigenschappen of takken), dan is alles toegestaan (Type.Unknown). */
const unconstrained = (schema: Schema) => schema === undefined || schema === true ||
  (isObject(schema) && !["type", "properties", "patternProperties", "additionalProperties", "items", "anyOf", "oneOf", "allOf", "const", "enum"]
    .some((k) => k in schema));

/** De inhoud met alleen de velden die het schema noemt. `undefined`: deze waarde past nergens als object of lijst. */
export function knownFields(schema: Schema, value: unknown): unknown {
  if (unconstrained(schema)) return value;
  const all = branches(schema);
  if (Array.isArray(value)) {
    // Een vaste rij (tuple): per plaats begrenzen; wat buiten de rij valt, gaat weg.
    const tuple = all.map((b) => Array.isArray(b.prefixItems) ? b.prefixItems : Array.isArray(b.items) ? b.items : undefined).find((t) => t) as Schema[] | undefined;
    if (tuple) return value.slice(0, tuple.length).map((v, i) => knownFields(tuple[i], v) ?? null);
    const items = all.map((b) => b.items).filter((i) => i !== undefined && !Array.isArray(i)) as Schema[];
    if (!items.length) return all.some((b) => b.type === "array") ? value : undefined;
    const item: Schema = items.length === 1 ? items[0] : { anyOf: items };
    return value.map((v) => knownFields(item, v) ?? null);
  }
  if (isObject(value)) {
    const objects = all.filter((b) => isObject(b.properties) || isObject(b.patternProperties) || isObject(b.additionalProperties));
    if (!objects.length) return all.some((b) => b.type === "object") ? {} : undefined;
    const kept: Record<string, unknown> = {};
    for (const [key, v] of Object.entries(value)) {
      const fits: Schema[] = [];
      for (const b of objects) {
        const props = b.properties as Record<string, Schema> | undefined;
        if (props && Object.prototype.hasOwnProperty.call(props, key)) fits.push(props[key]);
        const patterns = b.patternProperties as Record<string, Schema> | undefined;
        for (const [pattern, s] of Object.entries(patterns ?? {})) { try { if (new RegExp(pattern, "u").test(key)) fits.push(s); } catch { /* ongeldig patroon */ } }
        if (isObject(b.additionalProperties)) fits.push(b.additionalProperties);
      }
      if (!fits.length) continue;
      const pruned = knownFields(fits.length === 1 ? fits[0] : { anyOf: fits }, v);
      if (pruned !== undefined) kept[key] = pruned;
    }
    return kept;
  }
  return value;
}

/** Bewaarbare inhoud voor een zaak: altijd een object of lijst, alleen met bekende velden. */
export function storableBody(schema: Schema, body: unknown): unknown {
  if (schema === undefined) return {}; // G-170-B1 V01: geen schema, dus geen bekend veld
  const pruned = knownFields(schema, body ?? {});
  return pruned === undefined ? {} : pruned;
}

// Het schema van elke POST-route, om ook doorgestuurde invoer van een collega (#169 pakket 1) op het pad van die invoer te
// kunnen begrenzen. Op patroon: een parameter (`:id`) is één padstuk, `*` de rest.
interface KnownRoute { pattern: RegExp; params: number; schema: Schema }
const postRoutes: KnownRoute[] = [];
export function rememberRouteSchema(route: RouteOptions) {
  const methods = Array.isArray(route.method) ? route.method : [route.method];
  if (!methods.includes("POST")) return;
  const parts = route.url.split("/").map((part) => part === "*" ? ".*" : part.startsWith(":") ? "[^/]+" : part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"));
  postRoutes.push({ pattern: new RegExp("^" + parts.join("/") + "/?$"), params: route.url.split("/").filter((p) => p.startsWith(":") || p === "*").length,
    schema: (route.schema as { body?: Schema } | undefined)?.body });
}
/** Inhoud van een verzoek naar `path` (POST), begrensd tot de velden van die route. Onbekend pad: een leeg object. */
export function storableBodyFor(path: string, body: unknown): unknown {
  const url = path.split("?")[0];
  // Een vast padstuk gaat voor een parameter (zoals de router van Fastify).
  const route = postRoutes.filter((r) => r.pattern.test(url)).sort((x, y) => x.params - y.params)[0];
  return route ? storableBody(route.schema, body) : {};
}

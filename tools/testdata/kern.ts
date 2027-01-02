// Kern van de MES-testdatagenerator (#151, docs/mes/TESTDATA.md): de API in hetzelfde proces,
// persoonlijke sessies, en de nagebootste tijd (live maken, daarna terugzetten). Alleen fictieve gegevens.
import { randomUUID } from "node:crypto";
import { bouwApp, type App } from "../../api/src/app.js";
import { maakPool, controleerRuntimeRechten, type Db } from "../../api/src/db.js";

export interface Kern {
  app: App;
  eigenaar: Db; // alleen stamgegevens en de omzetting van tijden
  db: Db; // de beperkte verbinding van de applicatie (mes_app)
}

export async function startKern(eigenaarUrl: string, appUrl: string): Promise<Kern> {
  if (!appUrl || appUrl === eigenaarUrl) throw new Error("Geef de beperkte mes_app-verbinding apart op (D24)");
  const eigenaar = maakPool(eigenaarUrl);
  const db = maakPool(appUrl);
  await controleerRuntimeRechten(db);
  const app = await bouwApp({ db, jwtGeheim: "testdata-generator-geheim-0123456789abcdef" });
  return { app, eigenaar, db };
}

export async function stopKern(k: Kern) {
  await k.app.close();
  await k.db.end();
  await k.eigenaar.end();
}

// ---------- nagebootste tijd ----------
// Iedere handeling gebeurt op het echte moment; we onthouden per handeling het echte venster en het bedoelde
// moment. Aan het eind worden alle tijdstippen binnen een venster met hetzelfde verschil verschoven.
interface Venster { van: number; tot: number; doel: number }
const vensters: Venster[] = [];
let nuSim = 0; // milliseconden, nagebootste tijd van de lopende handeling

export function zetMoment(d: Date) { nuSim = d.getTime(); }
export function moment(): Date { return new Date(nuSim); }

export async function op<T>(d: Date, fn: () => Promise<T>): Promise<T> {
  zetMoment(d);
  const van = Date.now();
  try {
    return await fn();
  } finally {
    vensters.push({ van, tot: Date.now() + 1, doel: nuSim });
    // Twee handelingen mogen elkaar niet raken: anders is de omzetting niet eenduidig.
    while (Date.now() <= vensters[vensters.length - 1].tot) { /* wacht één milliseconde */ }
  }
}

// Tijdstippen die de generator zelf opgeeft (gepland begin, gereed op, ingangsmoment) liggen in een aparte
// "virtuele" reeks ver na het echte moment: nagebootste tijd + vast verschil. Zo gelden regels die zulke waarden
// met het echte nu vergelijken (een receptvrijgave geldt pas vanaf het moment van vrijgeven) en blijven beide
// reeksen gescheiden. Bij het terugzetten gaat het vaste verschil er weer af.
let verschilVirtueel = 0;
let drempelVirtueel = 0;
export function zetVirtueleReeks(beginSim: Date) {
  const nu = Date.now();
  drempelVirtueel = nu + 180 * 86400e3;
  verschilVirtueel = nu + 365 * 86400e3 - beginSim.getTime();
}
/** Een opgegeven moment (nagebootste tijd) zoals de generator het aan de API geeft. */
export const v = (d: Date) => new Date(d.getTime() + verschilVirtueel).toISOString();

export function eersteEchteMoment(): number { return vensters.length ? vensters[0].van : Date.now(); }

/** Zet alle tijdstippen die in een venster vallen om naar de nagebootste tijd (alle tabellen, regels tijdelijk uit). */
export async function zetTijdenTerug(k: Kern, extra: (c: { query: Db["query"] }) => Promise<void> = async () => {}) {
  const c = await k.eigenaar.connect();
  try {
    await c.query("BEGIN");
    await c.query("SET LOCAL session_replication_role = replica");
    // Sessies en inlogpogingen zijn vluchtig en horen niet in een vaste dataset (ook geen bewijs-hashes meeleveren).
    await c.query("DELETE FROM fabriek.execution_session");
    await c.query("DELETE FROM fabriek.inlogpoging"); // inlogpogingen van de generator zelf
    await c.query("CREATE TEMP TABLE venster (van timestamptz, tot timestamptz, verschuiving interval) ON COMMIT DROP");
    // Wat vóór de eerste handeling al in de database stond (schema, configuratie, demo-accounts; geladen in de
    // laatste 24 uur) gaat mee naar één dag vóór de eerste handeling.
    const alle = vensters.length ? [{ van: vensters[0].van - 86400e3, tot: vensters[0].van - 1, doel: vensters[0].doel - 86400e3 }, ...vensters] : [];
    for (let i = 0; i < alle.length; i += 2000) {
      const deel = alle.slice(i, i + 2000);
      await c.query(
        `INSERT INTO venster SELECT to_timestamp(v/1000.0), to_timestamp(t/1000.0), make_interval(secs => (d - v)/1000.0)
           FROM unnest($1::float8[], $2::float8[], $3::float8[]) AS x(v, t, d)`,
        [deel.map((w) => w.van), deel.map((w) => w.tot), deel.map((w) => w.doel)]);
    }
    await c.query("CREATE INDEX ON venster (van)");
    await c.query("ANALYZE venster");
    await c.query(`CREATE FUNCTION pg_temp.terug(t timestamptz) RETURNS timestamptz LANGUAGE sql STABLE AS $$
      SELECT CASE WHEN t >= to_timestamp(${drempelVirtueel / 1000}) THEN t - make_interval(secs => ${verschilVirtueel / 1000}) ELSE coalesce((SELECT t + v.verschuiving
                         FROM venster v WHERE v.van <= t ORDER BY v.van DESC LIMIT 1), t) END $$`);
    const { rows } = await c.query(`
      SELECT c.table_name AS tabel, array_agg(c.column_name::text ORDER BY c.ordinal_position) AS kolommen
        FROM information_schema.columns c JOIN information_schema.tables t USING (table_schema, table_name)
       WHERE c.table_schema = 'fabriek' AND t.table_type = 'BASE TABLE' AND c.data_type = 'timestamp with time zone'
         AND c.table_name NOT IN ('schema_versie', 'onderhoud_log')
       GROUP BY c.table_name`);
    for (const r of rows) {
      const zet = r.kolommen.map((k: string) => `"${k}" = pg_temp.terug("${k}")`).join(", ");
      const waar = r.kolommen.map((k: string) => `"${k}" >= $1`).join(" OR ");
      await c.query(`UPDATE fabriek."${r.tabel}" SET ${zet} WHERE ${waar}`, [new Date(alle[0]?.van ?? Date.now())]);
    }
    // G-H3a-B5 R02: het bevroren lotcontract legt tijdstippen van rijen vast (meetgrens, ontvangsttijd van
    // meetbronnen). De lotgenealogie vergelijkt die met de rijen; zet ze daarom met dezelfde omzetting om
    // (alleen strings in ISO-tijdnotatie, verder ongewijzigd). Uitsluitend fictieve gegevens (D97).
    await c.query(`CREATE FUNCTION pg_temp.terug_json(j jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$
      SELECT CASE jsonb_typeof(j)
        WHEN 'object' THEN (SELECT coalesce(jsonb_object_agg(e.k,pg_temp.terug_json(e.v)),'{}'::jsonb) FROM jsonb_each(j) e(k,v))
        WHEN 'array' THEN (SELECT coalesce(jsonb_agg(pg_temp.terug_json(a.v) ORDER BY a.o),'[]'::jsonb) FROM jsonb_array_elements(j) WITH ORDINALITY a(v,o))
        WHEN 'string' THEN CASE WHEN (j #>> '{}') ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$'
          THEN to_jsonb(pg_temp.terug((j #>> '{}')::timestamptz)) ELSE j END
        ELSE j END $$`);
    await c.query("UPDATE fabriek.lot_contract_snapshot SET evidence = pg_temp.terug_json(evidence)");
    // Alleen niet-ondertekende configuratiemomentopnamen: behoud alle andere JSON en bewijsinhoud.
    // Leid de toegestane sleutels af uit de werkelijke timestamptz-kolommen van de gelogde tabel.
    await c.query(`
      UPDATE fabriek.config_log l SET
        oud = CASE WHEN jsonb_typeof(l.oud)='object' THEN l.oud || coalesce((
          SELECT jsonb_object_agg(j.key,to_jsonb(pg_temp.terug((j.value #>> '{}')::timestamptz)))
          FROM jsonb_each(l.oud) j JOIN information_schema.columns x
            ON x.table_schema='fabriek' AND x.table_name=l.tabel AND x.column_name=j.key
          WHERE x.data_type='timestamp with time zone' AND jsonb_typeof(j.value)='string'
        ),'{}'::jsonb) ELSE l.oud END,
        nieuw = CASE WHEN jsonb_typeof(l.nieuw)='object' THEN l.nieuw || coalesce((
          SELECT jsonb_object_agg(j.key,to_jsonb(pg_temp.terug((j.value #>> '{}')::timestamptz)))
          FROM jsonb_each(l.nieuw) j JOIN information_schema.columns x
            ON x.table_schema='fabriek' AND x.table_name=l.tabel AND x.column_name=j.key
          WHERE x.data_type='timestamp with time zone' AND jsonb_typeof(j.value)='string'
        ),'{}'::jsonb) ELSE l.nieuw END
      WHERE l.tabel IN ('gebruiker','operator','pc','processtap','veld')
    `);
    // Een plandag is een datum en valt buiten de omzetting hierboven; hij volgt het geplande begin van de job order.
    await c.query(`UPDATE fabriek.batch b SET geplande_dag = (j.planned_start AT TIME ZONE fabriek.fabriekstijdzone())::date
      FROM fabriek.job_order j WHERE j.batch_id = b.id AND b.geplande_dag IS NOT NULL`);
    await extra(c);
    await c.query("COMMIT");
  } catch (e) {
    await c.query("ROLLBACK");
    throw e;
  } finally {
    c.release();
  }
}

/**
 * #188 (D201): een batch start niet vóór zijn plandag, en die ligt hier in de virtuele reeks ver vooruit. Uitgegeven werk krijgt daarom
 * vandaag als plandag; bij het terugzetten volgt de plandag weer het geplande begin van de job order.
 */
async function makeDue(k: Kern) {
  const c = await k.eigenaar.connect();
  try {
    await c.query("BEGIN");
    await c.query("SET LOCAL session_replication_role = replica");
    await c.query("UPDATE fabriek.batch SET geplande_dag = current_date WHERE status = 'gepland' AND geplande_dag > current_date");
    await c.query("COMMIT");
  } catch (e) { await c.query("ROLLBACK"); throw e; } finally { c.release(); }
}

// ---------- de API aanroepen ----------
export class ApiFout extends Error {
  constructor(public status: number, public body: any, wat: string) { super(`${wat}: ${status} ${JSON.stringify(body)}`); }
}

export async function api(k: Kern, methode: string, pad: string, token?: string, body?: unknown, verwacht: number[] = [200, 201], extraHeaders: Record<string, string> = {}): Promise<any> {
  const r = await k.app.inject({
    method: methode as any, url: pad, payload: body as any,
    headers: { ...extraHeaders, ...(token ? { authorization: `Bearer ${token}` } : {}) },
  });
  const inhoud = r.body ? (() => { try { return JSON.parse(r.body); } catch { return r.body; } })() : null;
  if (!verwacht.includes(r.statusCode)) throw new ApiFout(r.statusCode, inhoud, `${methode} ${pad}`);
  if (verschilVirtueel && methode === "POST" && pad === "/work-planning/releases") await makeDue(k);
  return inhoud;
}

const sessies = new Map<string, { token: string; sinds: number }>();
/** Persoonlijke sessie per account (en pc); na een uur opnieuw inloggen zodat geen sessie verloopt. */
export async function sessie(k: Kern, naam: string, pc?: string): Promise<string> {
  const sleutel = `${naam}@${pc ?? ""}`;
  const s = sessies.get(sleutel);
  if (s && Date.now() - s.sinds < 3600e3) return s.token;
  const r = await api(k, "POST", "/auth/login", undefined, { gebruikersnaam: naam, wachtwoord: "demo", pc });
  sessies.set(sleutel, { token: r.token, sinds: Date.now() });
  return r.token;
}

export const nieuwId = () => randomUUID();

// ---------- toeval met vast zaad ----------
export function maakToeval(zaad: number) {
  let s = zaad >>> 0;
  const volgende = () => { s = (s + 0x6d2b79f5) >>> 0; let t = s; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
  return {
    getal: volgende,
    tussen: (a: number, b: number) => a + volgende() * (b - a),
    geheel: (a: number, b: number) => a + Math.floor(volgende() * (b - a + 1)),
    kies: <T>(xs: T[]): T => xs[Math.floor(volgende() * xs.length)],
    normaal: (mu: number, sd: number) => { const u = 1 - volgende(), v = volgende(); return mu + sd * Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * v); },
  };
}
export type Toeval = ReturnType<typeof maakToeval>;

export const minuten = (d: Date, m: number) => new Date(d.getTime() + m * 60e3);
export const uren = (d: Date, u: number) => minuten(d, u * 60);
export const dagen = (d: Date, n: number) => minuten(d, n * 1440);

// Planning, werkvrijgave, uitvoering, lots en kwaliteit (#151, TESTDATA.md §3). Een kleine gebeurtenissenagenda
// zorgt dat alle handelingen in de volgorde van de nagebootste tijd gebeuren, zoals in de fabriek.
import { api, sessie, op, v, nieuwId, minuten, uren, dagen, moment as huidig, type Kern, type Toeval } from "./kern.js";
import { INSTELLING, type Recept } from "./recept.js";
import { OPERATORS, PLOEGLEIDERS, type Stam } from "./stam.js";

// ---------- agenda ----------
type Taak = () => Promise<void>;
export class Agenda {
  private rij: { t: number; n: number; taak: Taak }[] = [];
  private teller = 0;
  plan(t: Date, taak: Taak) { this.rij.push({ t: t.getTime(), n: this.teller++, taak }); }
  /** Voer alles uit tot het eind (exclusief), steeds de vroegste handeling eerst. */
  async draai(eind: Date) {
    for (;;) {
      let i = -1;
      for (let j = 0; j < this.rij.length; j++) {
        const a = this.rij[j];
        if (i < 0 || a.t < this.rij[i].t || (a.t === this.rij[i].t && a.n < this.rij[i].n)) i = j;
      }
      if (i < 0 || this.rij[i].t >= eind.getTime()) return;
      const [a] = this.rij.splice(i, 1);
      await op(new Date(a.t), a.taak);
    }
  }
}

// ---------- instellingen van de simulatie ----------
const PER_DAG = 6; // batches per dag
const SLOT_UREN = 2.5;
const LAB = "PC-20";

export interface Context {
  k: Kern; stam: Stam; rnd: Toeval; agenda: Agenda;
  recepten: Map<string, Recept>; // productcode -> huidig recept
  begin: Date; eind: Date; // nagebootste periode
  stop: Date; // de agenda stopt hier ("vandaag", halverwege de dag)
  lopend: Set<Job>; // batches die nu in uitvoering zijn
  natteWeek: [Date, Date]; zwarePeriode: [Date, Date];
  stats: Record<string, number>;
}

export interface Lot {
  product: string; slots: Date[]; eerste: number; // eerste = volgnummer van het eerste slot
  middelen?: string[]; personeel?: string; // vaste keuze (referentieset)
}
export interface Job { id: string; wr: string; product: string; start: Date; operator: string; batchnummer?: string; vast?: boolean }

const teller: Record<string, number> = {};
function lotnummer(d: Date) {
  const j = d.getUTCFullYear();
  teller[j] = (teller[j] ?? 0) + 1;
  return `L-${j}-${String(teller[j]).padStart(4, "0")}`;
}

/** Verdeel de periode in lots van 4 batches, steeds van één product, op vaste slots per dag. */
export function maakLotindeling(c: Context, van: Date, tot: Date): Lot[] {
  const slots: Date[] = [];
  for (let d = new Date(van); d < tot; d = dagen(d, 1))
    for (let i = 0; i < PER_DAG; i++) slots.push(minuten(uren(d, 6 + i * SLOT_UREN), Math.round(c.rnd.tussen(0, 20))));
  const producten = [...c.recepten.keys()].filter((p) => !p.startsWith("REF-"));
  const gewicht = producten.map((p) => (p === "PRD-A" ? 3 : p === "PRD-B" ? 2 : 1));
  const lots: Lot[] = [];
  for (let i = 0; i + 4 <= slots.length; i += 4) {
    let r = c.rnd.getal() * gewicht.reduce((a, b) => a + b, 0), p = 0;
    while (r > gewicht[p]) { r -= gewicht[p]; p++; }
    lots.push({ product: producten[Math.min(p, producten.length - 1)], slots: slots.slice(i, i + 4), eerste: i });
  }
  return lots;
}

const wp = (c: Context, methode: string, pad: string, token: string, body?: unknown) => api(c.k, methode, "/work-planning" + pad, token, body);

/** Weekplanning: per product een productieorder, per lot een work request met vier job orders, middel en uitvoerder. */
export async function planWeek(c: Context, lots: Lot[], referentie?: string): Promise<Job[]> {
  const planner = await sessie(c.k, "mes.planner");
  const jobs: Job[] = [];
  for (const product of new Set(lots.map((l) => l.product))) {
    const r = c.recepten.get(product)!;
    const eigen = lots.filter((l) => l.product === product);
    const laatste = eigen.at(-1)!.slots.at(-1)!;
    const order = await wp(c, "POST", "/orders", planner, { product_id: r.product, requested_quantity: String(eigen.length * 4 * 400),
      measurement_unit_id: c.stam.eenheid.get("kg"), due_at: v(dagen(laatste, 3)), priority: 5,
      external_reference: referentie ?? (product.startsWith("REF-") ? "REF-ORDER" : null), description: referentie ?? (product.startsWith("REF-") ? "Referentieorder" : `Weekorder ${product}`) });
    await wp(c, "POST", `/orders/${order.id}/release`, planner, { expected_change_no: 0 });
    for (const lot of eigen) {
      const wr = await wp(c, "POST", "/requests", planner, { production_order_id: order.id, hierarchy_id: c.stam.hal,
        norm_recipe_release_id: r.release, nominal_batch_count: 4, description: `Lot ${product}` });
      for (const [i, start] of lot.slots.entries()) {
        const n = lot.eerste + i; // opeenvolgende slots: andere menger en andere uitvoerder
        const job = await wp(c, "POST", "/jobs", planner, { work_request_id: wr.id, recipe_release_id: r.release, planned_quantity: "400",
          measurement_unit_id: c.stam.eenheid.get("kg"), planned_start: v(start), planned_end: v(uren(start, Math.max(3, r.stappen.length * 0.8))), sequence: i + 1 });
        const operator = lot.personeel ?? OPERATORS[n % OPERATORS.length];
        const middelen = lot.middelen ?? c.stam.menger.middelen;
        const a = await wp(c, "POST", `/jobs/${job.id}/equipment`, planner, { expected_change_no: job.change_no, requirement_id: r.menger,
          equipment_id: middelen[n % middelen.length] });
        await wp(c, "POST", `/jobs/${job.id}/personnel`, planner, { expected_change_no: a.change_no, requirement_id: r.personeel,
          user_id: c.stam.gebruiker.get(operator) });
        jobs.push({ id: job.id, wr: wr.id, product, start, operator });
      }
    }
  }
  return jobs;
}

/** Werkvrijgave door de ploegleider aan het begin van de dag: batchnummer en Control Recipe. */
export async function geefVrij(c: Context, jobs: Job[], ploegleider: string) {
  if (!jobs.length) return;
  const token = await sessie(c.k, ploegleider);
  const ids = jobs.map((j) => j.id);
  const r = await wp(c, "POST", "/releases", token, { request_id: nieuwId(), job_order_ids: ids, expected_released_ids: ids,
    rush: false, reason: null, valid_until: null, password: "demo" });
  for (const it of r.items) jobs.find((j) => j.id === it.job_order_id)!.batchnummer = it.batchnummer;
  const mist = jobs.filter((j) => !j.batchnummer);
  if (mist.length) throw new Error(`Werkvrijgave onvolledig: ${JSON.stringify(r)}`);
}

// ---------- meetwaarden met de ingebouwde patronen ----------
function waarde(c: Context, veld: any, stap: string, moment: Date, operator: string, product: string, nat: boolean): [number | null, number] {
  const { rnd } = c;
  const fractie = (moment.getTime() - c.begin.getTime()) / (c.eind.getTime() - c.begin.getTime());
  const laatste30 = 1 - 30 / ((c.eind.getTime() - c.begin.getTime()) / 86400e3);
  const doel = veld.recept?.doelwaarde != null ? Number(veld.recept.doelwaarde) : INSTELLING[veld.eenheid];
  switch (veld.eenheid) {
    case "°C": {
      const setting = doel ?? (stap === "PS17" ? 95 : 80);
      let g = rnd.normaal(setting, 1.6);
      if (veld.code === "S5.1" && fractie > laatste30) g += 7.5 * (fractie - laatste30) / (1 - laatste30); // sluipende stijging
      return [setting, Math.round(g * 10) / 10];
    }
    case "kg": {
      if (veld.soort !== "gewicht") break;
      if (["PS16", "PS17", "PS18"].includes(stap)) {
        // D148: lotgrenzen schalen met het aantal batches; meet rond het midden van de geldende procesgrens.
        const lo = veld.recept?.procesgrens_min != null ? Number(veld.recept.procesgrens_min) : 1520;
        const hi = veld.recept?.procesgrens_max != null ? Number(veld.recept.procesgrens_max) : 1760;
        return [null, Math.round(rnd.normaal((lo + hi) / 2 + (hi - lo) / 12, (hi - lo) / 11) * 10) / 10];
      }
      let g = stap === "PS9" && product === "PRD-C" ? rnd.normaal(430, 7) : rnd.normaal(410, 7);
      if (stap === "PS9" && operator === "mes.operator.f" && moment >= c.zwarePeriode[0] && moment < c.zwarePeriode[1]) g += rnd.normaal(28, 4);
      return [null, Math.round(g * 10) / 10];
    }
    case "bar": return [doel ?? 5, Math.round(rnd.normaal(doel ?? 5, 0.17) * 100) / 100];
    case "rpm": return [doel ?? 800, Math.round(rnd.normaal(doel ?? 800, 16))];
    case "%": return veld.code === "S18.3"
      ? [null, Math.round(Math.max(1.5, rnd.normaal(nat ? 4.7 : 3.0, nat ? 0.45 : 0.35)) * 100) / 100]
      : [null, Math.round(Math.min(3.6, Math.max(2.2, rnd.normaal(3.0, 0.25))) * 100) / 100];
    case "µm": return [null, Math.round(Math.min(290, Math.max(210, rnd.normaal(250, 15))))];
    case "g/l": return [null, Math.round(Math.min(650, Math.max(590, rnd.normaal(620, 12))))];
  }
  return [null, Math.round(rnd.tussen(1, 10) * 100) / 100];
}

const PARTIJ = (code: string, c: Context, d: Date) => `LEV-${code}-${String(d.getUTCFullYear()).slice(2)}${String(d.getUTCMonth() + 1).padStart(2, "0")}-${String(Math.floor((d.getTime() - c.begin.getTime()) / (4 * 86400e3)) + 1).padStart(2, "0")}`;
const pcVoor = (stap: string) => `PC-${String(((Number(stap.replace(/\D/g, "")) || 1) - 1) % 19 + 1).padStart(2, "0")}`;

/** Gebruikte hoeveelheid: rond de receptmaat (D149, ±1%), anders zoals vóór receptmaterialen. */
const hoeveelheid = (g: any, c: Context) => {
  const r = g.recept?.hoeveelheid;
  if (typeof r === "number") return Math.round(c.rnd.normaal(r, r * 0.01) * (r < 10 ? 100 : 10)) / (r < 10 ? 100 : 10);
  return g.eenheid === "kg" ? Math.round(c.rnd.normaal(120, 4) * 10) / 10 : null;
};

/** Loopt er nu een stilstand voor de hele stap? */
export const stepIsDown = async (c: Context, step: string): Promise<boolean> => (await c.k.eigenaar.query(
  "SELECT 1 FROM fabriek.stilstand x JOIN fabriek.processtap s ON s.id=x.processtap_id WHERE s.code=$1 AND x.equipment_id IS NULL AND x.eind_op IS NULL", [step])).rows.length > 0;

/** Eén stap: starten (instructies, grondstoffen), meten en afronden als aparte handelingen in de tijd. */
async function doeStap(c: Context, stap: string, doel: { batchnummer?: string; lotnummer?: string; registratie?: string }, operator: string,
  product: string, nat: boolean, klaar: (eind: Date, reg: any) => Promise<void>, geblokkeerd: () => boolean = () => false) {
  const keuring = /^(TK|EK)/.test(stap);
  // D204: tijdens een stilstand van de stap start er niets; de batch wacht tot de stilstand voorbij is.
  if (!doel.registratie && await stepIsDown(c, stap)) {
    c.agenda.plan(minuten(huidig(), 10), async () => { if (!geblokkeerd()) await doeStap(c, stap, doel, operator, product, nat, klaar, geblokkeerd); });
    return;
  }
  const wie = keuring ? "mes.quality" : operator;
  const token = await sessie(c.k, wie, keuring ? LAB : pcVoor(stap));
  const reg = doel.registratie
    ? await api(c.k, "GET", `/registraties/${doel.registratie}`, token)
    : await api(c.k, "POST", "/registraties", token, { stapcode: stap, ...(doel.batchnummer ? { batchnummer: doel.batchnummer } : { lotnummer: doel.lotnummer }) });
  for (const ins of reg.control_recipe?.instructies ?? [])
    if (ins.bevestigen && !ins.bevestigd_op) await api(c.k, "POST", `/registraties/${reg.id}/instructies`, token, { id: nieuwId(), code: ins.code, tekst: ins.tekst });
  // D151: middelen van een lotstap kiezen; willekeurig uit wat nu vrij en geschikt is.
  for (const k of reg.control_recipe?.middelkeuze ?? [])
    for (let n = k.gekozen.length; n < k.aantal; n++) {
      const vrij = k.kandidaten.filter((x: any) => !x.reden && !k.gekozen.includes(x.middel));
      if (!vrij.length) throw new Error(`Geen vrij middel voor ${k.eis} bij ${stap}`);
      const m = c.rnd.kies(vrij).middel;
      k.gekozen.push(m);
      await api(c.k, "POST", `/registraties/${reg.id}/middelen`, token, { id: nieuwId(), eis: k.eis, middel: m });
    }
  const gs = (reg.grondstoffen ?? []).filter((g: any) => !g.gebruik);
  const nu = huidig();
  if (gs.length) await api(c.k, "POST", `/registraties/${reg.id}/grondstoffen`, token,
    { grondstoffen: gs.map((g: any) => ({ id: nieuwId(), code: g.code, partij: PARTIJ(g.code, c, nu), hoeveelheid: hoeveelheid(g, c) })) });
  const duur = keuring ? c.rnd.geheel(2, 10) : c.rnd.geheel(20, 70);
  const eigen = (reg.velden ?? []).filter((f: any) => (keuring || f.gemeten_door !== "kwaliteit") && f.waarde == null);
  c.agenda.plan(minuten(nu, duur * 0.8), async () => {
    if (geblokkeerd()) return;
    const na = eigen.length ? await api(c.k, "POST", `/registraties/${reg.id}/waarden`, token, { waarden: eigen.map((f: any) => {
      const [setting, gemeten] = waarde(c, f, stap, huidig(), operator, product, nat);
      return { id: nieuwId(), veldcode: f.code, setting: f.soort === "procesparameter" ? setting : null, gemeten };
    }) }) : null;
    // Soms blijkt een afwijkende waarde een tikfout of verkeerd afgelezen: de ploegleider corrigeert met reden.
    for (const f of (na?.velden ?? []).filter((f: any) => ["°C", "kg"].includes(f.eenheid) && f.waarde?.markering && f.waarde.markering !== "ok")) {
      if (c.rnd.getal() >= 0.15) continue;
      c.agenda.plan(uren(huidig(), c.rnd.tussen(1, 6)), async () => {
        if (geblokkeerd()) return;
        const nieuw = f.eenheid === "°C" ? Math.round((Number(f.waarde.setting ?? 80) + c.rnd.tussen(-1.5, 1.5)) * 10) / 10 : Math.round(c.rnd.normaal(410, 5) * 10) / 10;
        const reden = c.rnd.kies(["tikfout", "verkeerd afgelezen", f.eenheid === "kg" ? "weegschaal niet op nul gezet" : "sensor afgelezen in plaats van display"]);
        await api(c.k, "POST", `/registraties/${reg.id}/waarden/${encodeURIComponent(f.code)}/correctie`, await sessie(c.k, c.rnd.kies(PLOEGLEIDERS), "PC-01"),
          { setting: f.soort === "procesparameter" ? Number(f.waarde.setting ?? 80) : undefined, gemeten: nieuw, reden, vervangt: f.waarde.id });
        c.stats.correcties = (c.stats.correcties ?? 0) + 1;
      });
    }
    c.agenda.plan(minuten(nu, duur), async () => {
      if (geblokkeerd()) return;
      const af = keuring ? await api(c.k, "GET", `/registraties/${reg.id}`, token) : await api(c.k, "POST", `/registraties/${reg.id}/afronden`, token);
      c.stats.stappen++;
      await klaar(huidig(), af);
    });
  });
}

/** Kwaliteit meet de velden van Kwaliteit en beslist. Een keuring kent alleen vrijgeven of afkeuren; buiten de grens
 * geeft Kwaliteit meestal na overleg vrij en keurt soms af (het lot wordt dan geblokkeerd). */
async function kwaliteitsbesluit(c: Context, reg: any, nat: boolean, product: string): Promise<"vrij" | "afgekeurd" | "open"> {
  if (!reg.keuring || reg.keuring.status !== "open") return "vrij";
  // Vlak voor "nu" heeft Kwaliteit nog niet gemeten: de keuring staat in "Wacht op Kwaliteit".
  if (huidig() >= uren(c.stop, -3)) return "open";
  const lab = await sessie(c.k, "mes.quality", LAB);
  const open = (reg.velden ?? []).filter((f: any) => f.gemeten_door === "kwaliteit" && f.waarde == null);
  let detail = reg;
  if (open.length) detail = await api(c.k, "POST", `/registraties/${reg.id}/waarden`, lab, { waarden: open.map((f: any) => {
    const [, gemeten] = waarde(c, f, reg.stapcode ?? "", huidig(), "", product, nat);
    return { id: nieuwId(), veldcode: f.code, setting: null, gemeten };
  }) });
  const buiten = (detail.velden ?? []).some((f: any) => f.waarde?.markering === "buiten_grens");
  const goedkeurder = await sessie(c.k, "mes.quality.approver", LAB);
  const afkeur = buiten && c.rnd.getal() < 0.25;
  await api(c.k, "POST", `/keuringen/${reg.keuring.id}/besluit`, goedkeurder, afkeur
    ? { besluit: "afgekeurd", reden: "vochtgehalte te hoog", wachtwoord: "demo" }
    : { besluit: "vrijgegeven", reden: buiten ? "na overleg vrijgegeven" : null, wachtwoord: "demo" });
  if (afkeur) c.stats.afgekeurd++;
  return afkeur ? "afgekeurd" : "vrij";
}

/** Aan het eind: twee lopende batches in beoordeling (zonder besluit), voor "Te beoordelen". */
export function eindBeoordeling(c: Context) {
  c.agenda.plan(minuten(c.stop, -20), async () => {
    let n = 0;
    for (const job of c.lopend) {
      const { rows } = await c.k.eigenaar.query("SELECT status FROM fabriek.batch WHERE batchnummer = $1", [job.batchnummer]);
      if (n >= 2 || rows[0]?.status !== "in_productie") continue;
      n++;
      job.vast = true;
      await api(c.k, "POST", `/batches/${job.batchnummer}/besluiten`, await sessie(c.k, PLOEGLEIDERS[0]),
        { besluit: "in_beoordeling", reden: c.rnd.kies(["kleur wijkt af", "afwijkende geur"]), wachtwoord: "demo" });
      c.stats.beoordeling++;
    }
  });
}

/** Een batch doorloopt de stappen van zijn Control Recipe; daarna telt hij mee voor het lot. */
export function startBatch(c: Context, job: Job, klaar: (job: Job, eind: Date, afgekeurd: boolean) => void) {
  const stappen = c.recepten.get(job.product)!.stappen.map((s) => s.code);
  // Ongeveer 3% van de batches gaat in beoordeling; ongeveer een derde daarvan wordt afgekeurd.
  const beoordeel = c.rnd.getal() < 0.03 ? c.rnd.geheel(2, stappen.length - 2) : -1;
  const volgende = async (i: number) => {
    if (job.vast) return; // in beoordeling gezet aan het eind van de periode
    if (i === 0) c.lopend.add(job);
    if (i >= stappen.length) { c.lopend.delete(job); klaar(job, huidig(), false); return; }
    const operator = c.rnd.kies(OPERATORS);
    await doeStap(c, stappen[i], { batchnummer: job.batchnummer }, operator, job.product, false, async (eind, reg) => {
      if ((await kwaliteitsbesluit(c, reg, false, job.product)) !== "vrij") return;
      // Temperatuur buiten de receptgrens: de ploegleider laat de stap soms opnieuw doen (herbewerking).
      const temp = (reg.velden ?? []).find((f: any) => f.eenheid === "°C" && f.waarde?.markering === "buiten_grens");
      if (temp && herhaald !== i && c.rnd.getal() < 0.4) {
        herhaald = i;
        c.agenda.plan(minuten(eind, c.rnd.geheel(15, 60)), async () => {
          if (job.vast) return;
          await api(c.k, "POST", "/herbewerkingen", await sessie(c.k, "mes.quality.approver"), { id: nieuwId(), nummer: job.batchnummer,
            stapcode: stappen[i], reden: "temperatuur buiten de receptgrens", wachtwoord: "demo" });
          c.stats.herbewerkingen++;
          c.agenda.plan(minuten(huidig(), c.rnd.geheel(10, 40)), () => volgende(i));
        });
        return;
      }
      if (i === beoordeel) {
        await api(c.k, "POST", `/batches/${job.batchnummer}/besluiten`, await sessie(c.k, "mes.supervisor"),
          { besluit: "in_beoordeling", reden: c.rnd.kies(["kleur wijkt af", "steekproef", "afwijkende geur", "visuele afwijking"]), wachtwoord: "demo" });
        c.stats.beoordeling++;
        c.agenda.plan(uren(eind, c.rnd.tussen(2, 20)), async () => {
          const af = c.rnd.getal() < 0.35;
          await api(c.k, "POST", `/batches/${job.batchnummer}/besluiten`, await sessie(c.k, "mes.quality.approver"), af
            ? { besluit: "afgekeurd", reden: c.rnd.kies(["buiten specificatie", "vervuiling", "kleur buiten specificatie"]), wachtwoord: "demo" }
            : { besluit: "vrijgegeven", reden: "binnen specificatie", wachtwoord: "demo" });
          if (af) { c.stats.batchAfgekeurd++; c.lopend.delete(job); klaar(job, huidig(), true); }
          else c.agenda.plan(minuten(huidig(), c.rnd.geheel(5, 40)), () => volgende(i + 1));
        });
        return;
      }
      c.agenda.plan(minuten(eind, c.rnd.geheel(5, 40)), () => volgende(i + 1));
    }, () => job.vast);
  };
  let herhaald = -1;
  c.agenda.plan(job.start, () => volgende(0));
}

/** Lot vormen uit het work request en de lotstappen doorlopen (met keuring en eventueel herbewerking). */
export function vormLot(c: Context, wr: string, product: string, moment: Date, afwijking: boolean) {
  c.agenda.plan(moment, async () => {
    // Minder dan de norm (een batch afgekeurd): de ploegleider vormt het lot met reden en wachtwoord.
    const wie = afwijking ? PLOEGLEIDERS[huidig().getUTCDate() % 2] : c.rnd.kies(OPERATORS);
    const token = await sessie(c.k, wie, "PC-16");
    const nummer = lotnummer(huidig());
    const registratie = nieuwId();
    await api(c.k, "POST", `/lots/work-requests/${wr}`, token, { id: nieuwId(), registratieId: registratie, lotnummer: nummer,
      reden: afwijking ? "Eén batch afgekeurd" : null, wachtwoord: afwijking ? "demo" : null });
    c.stats.lots++;
    // D151: een lot met lotcontract volgt zijn bevroren route (een stap kan er twee keer in staan).
    const { rows: [bevroren] } = await c.k.eigenaar.query(`SELECT x.lot_route FROM fabriek.lot_control_recipe x
      JOIN fabriek.lot l ON l.id = x.lot_id WHERE l.lotnummer = $1`, [nummer]);
    const route: string[] = bevroren?.lot_route ?? await lotroute(c, product);
    const nat = huidig() >= c.natteWeek[0] && huidig() < c.natteWeek[1];
    let herhaald = false;
    const stap = async (i: number) => {
      if (i >= route.length) return;
      const code = route[i];
      const doel = i === 0 ? { registratie } : { lotnummer: nummer };
      await doeStap(c, code, doel, c.rnd.kies(OPERATORS), product, nat && code === "PS18" && !herhaald, async (eind, reg) => {
        if ((await kwaliteitsbesluit(c, reg, nat && !herhaald, product)) !== "vrij") return;
        // Een vochtgehalteafwijking na verpakken leidt tot een echte herbewerkingsopdracht.
        if (nat && code === "PS18" && !herhaald) {
          const { rows } = await c.k.eigenaar.query(
            "SELECT 1 FROM fabriek.lotpaspoort WHERE lotnummer=$1 AND veld='S18.3' AND markering<>'ok' LIMIT 1", [nummer]);
          if (rows.length) {
            herhaald = true;
            await api(c.k, "POST", "/herbewerkingen", await sessie(c.k, "mes.quality.approver"),
              { id: nieuwId(), nummer, stapcode: code, reden: "te nat na verpakken", wachtwoord: "demo" });
            c.stats.herbewerkingen++;
            c.agenda.plan(minuten(eind, 30), () => stap(i));
            return;
          }
        }
        c.agenda.plan(minuten(eind, c.rnd.geheel(10, 60)), () => stap(i + 1));
      });
    };
    await stap(0);
  });
}

const lotroutes = new Map<string, string[]>();
async function lotroute(c: Context, product: string): Promise<string[]> {
  if (!lotroutes.has(product)) {
    const { rows } = await c.k.eigenaar.query(`SELECT s.code FROM fabriek.route((SELECT id FROM fabriek.product WHERE code = $1)) r
      JOIN fabriek.processtap s ON s.id = r.processtap_id WHERE s.niveau = 'lot' ORDER BY r.plek`, [product]);
    lotroutes.set(product, rows.map((r) => r.code));
  }
  return lotroutes.get(product)!;
}

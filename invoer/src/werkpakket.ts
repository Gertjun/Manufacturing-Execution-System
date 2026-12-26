// #122 (D129): offline werkpakket. Bij verbinding haalt de pc per vrijgegeven of gestarte batch met
// Control Recipe de receptwaarden, instructies en middelen op, met "offline geldig tot" (hoogstens
// 12 uur). Bewaard op de pc, gekoppeld aan persoon, operator en pc; gewist bij afmelden.
// De server blijft leidend: hij toetst iedere actie opnieuw bij synchronisatie.
import { GeenVerbinding, stuur } from "./api";
import { opslag } from "./opslag";
import { sessie } from "./sessie";
import type { WorkContext } from "../../gedeeld/work-context";
import type { Registratie, Stap, StartExpectation, Werkvoorraad } from "./types";

export interface PakketVeld {
  veld_code: string; parameter_code: string; target_value: number | null;
  operating_lower: number | null; operating_upper: number | null; process_lower: number | null; process_upper: number | null;
  specification_lower: number | null; specification_upper: number | null; statistical_lower: number | null; statistical_upper: number | null;
}
export interface PakketStap {
  processtap_code: string;
  control_recipe_stap_id?: string | null;
  element_code?: string;
  element_name?: string;
  fields: PakketVeld[];
  instructions: { code: string; element_code: string; phase: boolean; text: string; confirmation_required: boolean }[];
  equipment: { requirement_code: string; equipment_code: string; status: string }[];
  /** D149: materialen van deze receptfase; ontbreekt in een ouder werkpakket. */
  materials?: PackageMaterial[];
}
export interface PackageMaterial {
  code: string; material_code: string; material_name: string; material_revision: number; direction: "input" | "output";
  quantity: number | null; unit: string; raw_material_code: string | null; raw_material_name: string | null; raw_material_unit: string | null;
}
export interface PakketBatch {
  batch_id: string; batchnummer: string; batch_status: string; product: string | null; job_order_code: string; job_status: string;
  state: string; held: boolean; valid_until: string; ready_steps: string[]; control_recipe: { code: string; revision: number; revision_id?: string }; steps: PakketStap[];
  /** D149: het recept bevat materialen en bepaalt dus de grondstoffen; ontbreekt in een ouder werkpakket. */
  materials_governed?: boolean;
  /** #160/70 (D175): open herbewerking van deze batch; ontbreekt in een ouder werkpakket. */
  rework?: { id?: string; processtap_code: string; reason: string } | null;
  /** D177: per stap hoe vaak hij is gestart; ontbreekt in een ouder werkpakket. */
  attempts?: Record<string, number>;
}
/** #182 (D176): een lot dat op een lotstap wacht, met de receptgegevens van die stap. context null: alleen met verbinding. */
export interface PackageLot {
  lot_id: string; lotnummer: string; product: string | null; step_code: string; application_id: string; valid_until: string; rework: string | null; expectation?: StartExpectation | null;
  /** D201: alleen bij een lot zonder batches; een lot met batches toont zijn samenstelling. */
  work_context?: WorkContext | null;
  context: { code: string; revision: number; weighing_basis?: string[]; occurrence: { element_code: string; element_name: string; repeat_no?: number | null; repeat_count?: number | null };
    fields: PakketVeld[]; instructions: PakketStap["instructions"]; materials: PackageMaterial[]; materials_governed: boolean;
    equipment_options: { requirement_code: string; description: string; required_count: number;
      candidates: { equipment_code: string; equipment_name: string; problem: string | null }[] }[] } | null;
}
/** D201: een lot dat de ploegleider vasthoudt; apart, zodat een ouder scherm het niet als startbaar leest. */
export interface HeldLot { lot_id: string; lotnummer: string; product: string | null; step_code: string; rework: string | null; work_context?: WorkContext | null }
export interface Werkpakket { version: number; issued_at: string; offline_valid_until: string; batches: PakketBatch[]; lots?: PackageLot[]; held_lots?: HeldLot[];
  /** Alleen op de pc (D178): wanneer dit pakket is opgevraagd; ontbreekt bij een pakket dat een oudere versie bewaarde. */
  requestedAt?: number }

const SLEUTEL = "werkpakket:v1";
// De stappenconfiguratie en de MES-bevoegdheden gaan mee, zodat het invoerscherm na herladen zonder verbinding
// de stappen en (binnen de geldigheid, voor hetzelfde token) de eigen bevoegdheden kent. Alleen een hulpmiddel
// voor het scherm (P12): de server toetst iedere actie opnieuw.
export interface BewaardeRechten { global: string[]; products: { permission: string; product: string }[]; personal: boolean; linkedPerson: boolean }
interface Bewaard { identiteit: string; token?: string | null; pakket: Werkpakket; stappen?: Stap[]; rechten?: BewaardeRechten }

function identiteit(): string | null {
  const i = sessie.inhoud();
  if (!sessie.geldig() || !i?.sub || !i.operatorId || !sessie.pc) return null;
  return `${i.sub}:${i.operatorId}:${sessie.pc}`;
}

// Twee vragen tegelijk: een ouder antwoord dat later binnenkomt, overschrijft het nieuwere pakket niet (D177).
let requested = 0, storedRequest = 0;
// #184: wat de server op deze pc zelf heeft bevestigd (gestart of afgerond), tot een nieuwere lijst of een nieuwer werkpakket
// het overneemt. Zonder dit staat een net gestarte batch zonder verbinding weer bij "Klaar om te starten".
const CONFIRMED_KEY = "confirmed-work:v1", CONFIRMED_MAX = 50;
interface ConfirmedWork { at: number; reg: Registratie }
interface StoredConfirmedWork { owner: string; rows: ConfirmedWork[] }
async function confirmedWork(): Promise<ConfirmedWork[]> {
  const owner = identiteit();
  const stored = owner ? await opslag.haal<StoredConfirmedWork>("cache", CONFIRMED_KEY).catch(() => undefined) : undefined;
  return stored && stored.owner === owner && Array.isArray(stored.rows) ? stored.rows : [];
}
/** Alleen na een antwoord van de server op een start, invoer of afronding van deze persoon. Alleen voor het scherm. */
export async function rememberConfirmedWork(reg: Registratie): Promise<void> {
  const owner = identiteit(), at = Date.now();
  if (!owner || !reg.stapcode || !(reg.batchnummer ?? reg.lotnummer)) return;
  const rows = [{ at, reg: { ...reg, velden: undefined, grondstoffen: undefined, lokaal: false } }, ...(await confirmedWork()).filter((x) => x.reg.id !== reg.id)].slice(0, CONFIRMED_MAX);
  if (identiteit() === owner) await opslag.zet("cache", { owner, rows } satisfies StoredConfirmedWork, CONFIRMED_KEY).catch(() => undefined);
}
/** De bevestigingen die nieuwer zijn dan de getoonde lijst en het getoonde pakket. */
export async function confirmedSince(newestRequestedAt: number): Promise<Registratie[]> {
  return (await confirmedWork()).filter((x) => x.at > newestRequestedAt).map((x) => x.reg);
}
export function withConfirmedWork(list: Werkvoorraad, confirmed: Registratie[], step: Stap): Werkvoorraad {
  const here = confirmed.filter((r) => r.stapcode === step.code);
  if (!here.length) return list;
  const known = new Set(here.map((r) => r.id)), numbers = new Set(here.map((r) => r.batchnummer ?? r.lotnummer));
  return { ...list, open: [...list.open.filter((r) => !known.has(r.id)), ...here.filter((r) => r.status === "open")],
    wachtend: list.wachtend.filter((x) => !numbers.has(x.nummer)) };
}

/** Ophalen en bewaren (alleen met verbinding en persoonlijke sessie). Geeft null zonder verbinding. */
export async function vernieuwWerkpakket(): Promise<Werkpakket | null> {
  const wie = identiteit();
  if (!wie) return null;
  const request = ++requested, requestedAt = Date.now();
  try {
    const token = sessie.token;
    // null: geen antwoord (bewaarde waarde blijft); undefined: de server weigerde (bewaarde waarde vervalt).
    const orKeep = (e: unknown) => e instanceof GeenVerbinding ? null : undefined;
    const [pakket, stappen, rechten] = await Promise.all([stuur<Werkpakket>("GET", "/werkvoorraad/werkpakket"),
      stuur<Stap[]>("GET", "/config/stappen").catch(orKeep),
      stuur<BewaardeRechten>("GET", "/auth/permissions").catch(orKeep)]);
    if (identiteit() !== wie || token !== sessie.token) return null;
    // #168 (D175): kwam er op een van de twee vragen geen antwoord, dan blijft staan wat al bewaard was; anders kende dit scherm
    // na herladen zijn stappen of bevoegdheden niet meer. Bevoegdheden alleen van dezelfde aanmelding.
    const old = stappen !== null && rechten !== null ? undefined : await opslag.haal<Bewaard>("cache", SLEUTEL).catch(() => undefined);
    const mine = old?.identiteit === wie ? old : undefined;
    pakket.requestedAt = requestedAt;
    if (request < storedRequest) return leesWerkpakket();
    storedRequest = request;
    await opslag.zet("cache", { identiteit: wie, token, pakket, stappen: stappen === null ? mine?.stappen : stappen,
      rechten: rechten === null ? (mine?.token === token ? mine?.rechten : undefined) : rechten } satisfies Bewaard, SLEUTEL);
    return pakket;
  } catch {
    return null;
  }
}

/** Het bewaarde pakket van deze persoon op deze pc (ook als het verlopen is; de aanroeper kijkt naar de geldigheid). */
export async function leesWerkpakket(): Promise<Werkpakket | null> {
  const wie = identiteit();
  if (!wie) return null;
  const b = await opslag.haal<Bewaard>("cache", SLEUTEL).catch(() => undefined);
  return b && b.identiteit === wie ? b.pakket : null;
}

/** Bewaarde stappenconfiguratie van deze persoon op deze pc (alleen als terugval zonder verbinding). */
export async function bewaardeStappen(): Promise<Stap[] | null> {
  const wie = identiteit();
  if (!wie) return null;
  const b = await opslag.haal<Bewaard>("cache", SLEUTEL).catch(() => undefined);
  return b && b.identiteit === wie && b.stappen ? b.stappen : null;
}

/** Bewaarde bevoegdheden: alleen voor hetzelfde token en binnen de offline geldigheid. */
export async function bewaardeRechten(token: string | null): Promise<BewaardeRechten | null> {
  const wie = identiteit();
  if (!wie || !token) return null;
  const b = await opslag.haal<Bewaard>("cache", SLEUTEL).catch(() => undefined);
  if (!b || b.identiteit !== wie || b.token !== token || !b.rechten) return null;
  return Date.parse(b.pakket.offline_valid_until) > Date.now() ? b.rechten : null;
}

export async function wisWerkpakket(): Promise<void> {
  await opslag.weg("cache", SLEUTEL).catch(() => {});
  await opslag.weg("cache", CONFIRMED_KEY).catch(() => {});
  await opslag.weg("cache", PC_STEPS_KEY).catch(() => {});
}

// #160/59 (D175): welke stappen bij deze pc horen, voor het stappenoverzicht na herladen zonder verbinding.
const PC_STEPS_KEY = "pc-steps:v1";
export async function storePcSteps(codes: string[]): Promise<void> {
  const identity = identiteit();
  if (identity) await opslag.zet("cache", { identity, codes }, PC_STEPS_KEY).catch(() => {});
}
/** De bewaarde stappen van deze pc; zonder bewaarde pc-keuze alle bewaarde stappen van deze persoon. */
export async function storedPcSteps(): Promise<Stap[] | null> {
  const steps = await bewaardeStappen();
  if (!steps) return null;
  const stored = await opslag.haal<{ identity: string; codes: string[] }>("cache", PC_STEPS_KEY).catch(() => undefined);
  return stored && stored.identity === identiteit() ? steps.filter((s) => stored.codes.includes(s.code)) : steps;
}

export const geldig = (b: { valid_until: string }, nu = Date.now()) => Date.parse(b.valid_until) > nu;

export type ApplicationSelection = { control_recipe_revisie_id: string; control_recipe_stap_id: string };

export function toepassingsStart(b: PakketBatch, stapcode: string, version: number): ApplicationSelection | null {
  const matches = b.steps.filter(s => s.processtap_code === stapcode);
  if (matches.length > 1) throw new Error("Recepttoepassing is niet eenduidig; vernieuw het werkpakket.");
  const step = matches[0]?.control_recipe_stap_id;
  const revision = b.control_recipe.revision_id;
  if (version === 1 && matches.length === 1 && step === undefined && revision === undefined) return null;
  if (version !== 2) throw new Error("Dit werkpakket ondersteunt deze start niet; vernieuw het werkpakket.");
  if (!revision) throw new Error("Receptrevisie ontbreekt; vernieuw het werkpakket.");
  // 0201 omits repeated definitions and uses null for applications outside batch execution.
  if (!step) throw new Error("Geen eenduidige batchtoepassing in deze receptrevisie: het recept legt voor deze stap geen receptfase per batch vast. Starten kan niet. Vernieuw eerst het werkpakket; blijft dit staan, waarschuw dan de ploegleider (het recept moet worden aangepast door Process Engineering).");
  return { control_recipe_revisie_id: revision, control_recipe_stap_id: step };
}

/** #160/122 (D175): staat deze batch volgens het werkpakket klaar in de stap, maar kan hij nu niet starten? */
export function isBlockedInPackage(b: PakketBatch, stepCode: string, version: number, offline: boolean): boolean {
  if (b.held || (offline && !geldig(b))) return true;
  try { toepassingsStart(b, stepCode, version); return false; } catch { return true; }
}

/** G-H1-B1-02 (D177): welke poging en welke herbewerking er volgens het pakket te starten is. Onbekend in een ouder pakket. */
export function packageExpectation(b: PakketBatch, stepCode: string): StartExpectation | null {
  if (!b.attempts) return null;
  const rework = b.rework?.processtap_code === stepCode ? b.rework.id : null;
  return rework === undefined ? null : { attempt: (b.attempts[stepCode] ?? 0) + 1, rework_id: rework };
}

export const sameExpectation = (x: StartExpectation | null | undefined, y: StartExpectation | null | undefined) =>
  !x || !y || (x.attempt === y.attempt && x.rework_id === y.rework_id);

/**
 * G-H1-B2-01 (D178): zonder verbinding geldt per batch of lot de nieuwste van twee bronnen: de laatst opgehaalde lijst van deze stap of
 * het werkpakket. Opdracht en verwachting komen samen uit die ene bron. Is het pakket nieuwer, dan bepaalt het wat van zijn
 * batches en lots hier klaarstaat; is de lijst nieuwer, dan voegt het pakket er niets aan toe.
 */
export function currentWork(list: Werkvoorraad, listRequestedAt: number, p: Werkpakket | null, step: Stap): Werkvoorraad {
  if (!p || listRequestedAt >= (p.requestedAt ?? 0) && listRequestedAt > 0) return list;
  type Row = Werkvoorraad["wachtend"][number];
  const fromPackage = new Map<string, Row>(), elsewhere = new Set<string>();
  // De samenvoegstap staat per batch in de lijst, maar niet in het pakket: die lijst blijft zoals zij is.
  if (!step.is_lot_stap) {
    for (const b of p.batches) {
      if (!b.ready_steps?.includes(step.code)) { elsewhere.add(b.batchnummer); continue; }
      // #160/70 (D175): een herbewerking blijft ook zonder verbinding als herbewerking herkenbaar.
      fromPackage.set(b.batchnummer, { soort: "batch", nummer: b.batchnummer, sinds: null, product: b.product,
        ...(b.rework?.processtap_code === step.code ? { herbewerking: b.rework.reason } : {}), start_expectation: packageExpectation(b, step.code) });
    }
    // #182 (D176): ook de lots die volgens het pakket op een lotstap wachten.
    for (const l of p.lots ?? []) {
      if (l.step_code !== step.code) { elsewhere.add(l.lotnummer); continue; }
      fromPackage.set(l.lotnummer, { soort: "lot", nummer: l.lotnummer, sinds: null, product: l.product, lot_contract_required: true,
        ...(l.work_context ? { work_context: l.work_context } : {}), ...(l.rework ? { herbewerking: l.rework } : {}), start_expectation: l.expectation });
    }
  }
  for (const l of p.held_lots ?? []) elsewhere.add(l.lotnummer); // D201: toont heldLots apart
  const known = new Set(list.wachtend.map((x) => x.nummer));
  const wachtend = list.wachtend.filter((x) => !elsewhere.has(x.nummer)).map((x): Row => {
    const newer = fromPackage.get(x.nummer);
    if (!newer) return x;
    const { herbewerking: _rework, ...rest } = x;
    return { ...rest, ...newer, sinds: x.sinds };
  });
  for (const [number, row] of fromPackage) if (!known.has(number)) wachtend.push(row);
  // Staat iets volgens het nieuwere pakket klaar, dan is de registratie die de oude lijst nog als bezig noemt intussen klaar.
  return { ...list, open: list.open.filter((r) => !fromPackage.has(r.batchnummer ?? r.lotnummer ?? "")), wachtend };
}

/** D201: lots die de ploegleider vasthoudt, voor deze stap. Alleen als het pakket minstens zo nieuw is als de lijst; wat al in de lijst staat, blijft zoals het is. */
export function withHeldLots(list: Werkvoorraad, listRequestedAt: number, p: Werkpakket | null, step: Stap): Werkvoorraad {
  if (!p?.held_lots?.length || (p.requestedAt ?? 0) < listRequestedAt) return list;
  const known = new Set([...list.wachtend.map((x) => x.nummer), ...list.open.map((r) => r.batchnummer ?? r.lotnummer)]);
  const held = p.held_lots.filter((l) => l.step_code === step.code && !known.has(l.lotnummer)).map((l) => ({ soort: "lot" as const, nummer: l.lotnummer, sinds: null,
    product: l.product, held: true, ...(l.work_context ? { work_context: l.work_context } : {}), ...(l.rework ? { herbewerking: l.rework } : {}) }));
  return held.length ? { ...list, wachtend: [...list.wachtend, ...held] } : list;
}

/** #182 (D176): het lot uit het pakket voor deze stap, als de receptgegevens er zijn en nog gelden. */
export function usableLot(p: Werkpakket | null, lotNumber: string, stepCode: string): PackageLot | undefined {
  const lot = p?.lots?.find((l) => l.lotnummer === lotNumber && l.step_code === stepCode);
  return lot?.context && geldig(lot) ? lot : undefined;
}

/** Lokale registratie van een lotstap aanvullen met het lotcontract uit het werkpakket; dezelfde weergave als van de server. */
export function withLotContext(reg: Registratie, lot: PackageLot): Registratie {
  const c = lot.context!;
  const filled = metWerkpakket(reg, { batch_id: "", batchnummer: "", batch_status: "", product: lot.product, job_order_code: "", job_status: "", state: "", held: false,
    valid_until: lot.valid_until, ready_steps: [], control_recipe: { code: c.code, revision: c.revision }, materials_governed: c.materials_governed,
    steps: [{ processtap_code: reg.stapcode, control_recipe_stap_id: lot.application_id, element_code: c.occurrence.element_code, element_name: c.occurrence.element_name,
      fields: c.fields, instructions: c.instructions, equipment: [], materials: c.materials }] });
  if (lot.work_context) filled.work_context = lot.work_context;
  const recipe = filled.control_recipe!;
  if ((c.occurrence.repeat_count ?? 1) > 1) recipe.receptfase = { ...recipe.receptfase!, herhaling: { nummer: c.occurrence.repeat_no!, aantal: c.occurrence.repeat_count! } };
  if (c.equipment_options.length) recipe.middelkeuze = c.equipment_options.map((q) => ({ eis: q.requirement_code, omschrijving: q.description, aantal: q.required_count, gekozen: [],
    kandidaten: q.candidates.map((e) => ({ middel: e.equipment_code, naam: e.equipment_name, reden: e.problem })) }));
  return filled;
}

/** Lokale registratie aanvullen met de Control Recipe uit het werkpakket (receptwaarden, instructies, middelen). */
export function metWerkpakket(reg: Registratie, b: PakketBatch, selection?: ApplicationSelection): Registratie {
  const matches = b.steps.filter((x) => x.processtap_code === reg.stapcode);
  // Ook bij herbewerking mag geen willekeurige fase worden geprojecteerd.
  if (matches.length > 1) throw new Error("Recepttoepassing is niet eenduidig; vernieuw het werkpakket.");
  const s = matches[0];
  if (selection && (b.control_recipe.revision_id !== selection.control_recipe_revisie_id ||
      !s || s.control_recipe_stap_id !== selection.control_recipe_stap_id))
    throw new Error("De recepttoepassing past niet bij dit werkpakket; vernieuw het werkpakket.");
  if (!s) return reg;
  for (const v of reg.velden ?? []) {
    const f = s.fields.find((x) => x.veld_code === v.code);
    if (!f) {
      // D185: staat het veld niet in het recept, dan geldt de algemene stapgrens niet; een vastgestelde productspecificatie wel.
      const q = v.specification ?? null;
      v.grens_min = q?.grens_min ?? null; v.grens_max = q?.grens_max ?? null;
      v.tolerantie = null; v.tolerantie_soort = "absoluut";
      continue;
    }
    v.recept = { parameter: f.parameter_code, doelwaarde: f.target_value, bediening_min: f.operating_lower, bediening_max: f.operating_upper,
      procesgrens_min: f.process_lower, procesgrens_max: f.process_upper, specificatie_min: f.specification_lower, specificatie_max: f.specification_upper,
      regelgrens_min: f.statistical_lower, regelgrens_max: f.statistical_upper };
    const proces = f.process_lower !== null || f.process_upper !== null;
    v.grens_min = proces ? f.process_lower : f.specification_lower;
    v.grens_max = proces ? f.process_upper : f.specification_upper;
    v.tolerantie = null;
    v.tolerantie_soort = "absoluut";
  }
  reg.control_recipe = {
    code: b.control_recipe.code, revisie: b.control_recipe.revision, baseline: "werkpakket", actuele_revisie: b.control_recipe.revision,
    receptfase: s.control_recipe_stap_id && s.element_code && s.element_name ? { element_code: s.element_code, element_name: s.element_name } : null,
    instructies: s.instructions.map((i) => ({ code: i.code, element: i.element_code, receptfase: i.phase, tekst: i.text,
      bevestigen: i.confirmation_required, bevestigd_op: null, bevestigd_door: null })),
    middelen: s.equipment.map((e) => ({ eis: e.requirement_code, middel: e.equipment_code, status: e.status })),
    vastgehouden: b.held,
    materialen: (s.materials ?? []).map((m) => ({ code: m.code, materiaal: m.material_code, naam: m.material_name, revisie: m.material_revision,
      richting: m.direction, hoeveelheid: m.quantity, eenheid: m.unit, grondstof: m.raw_material_code })),
  };
  // D149: bevat het recept materialen, dan zijn de ingaande materialen van deze fase de grondstoffen van de stap.
  if (b.materials_governed && s.materials) {
    reg.grondstoffen = s.materials.filter((m) => m.direction === "input" && m.raw_material_code).map((m) => ({
      code: m.raw_material_code!, naam: m.raw_material_name ?? m.raw_material_code!, eenheid: m.raw_material_unit, verplicht: true,
      recept: { materiaal: m.material_code, naam: m.material_name, revisie: m.material_revision, hoeveelheid: m.quantity, eenheid: m.unit },
      gebruik: null,
    }));
  }
  return reg;
}

// Stap per batch of per lot volgens het recept (K7-A, D161/D200): product REF-NIV. PS17 is in Beheer een lotstap maar loopt hier per batch;
// PS9 is in Beheer een batchstap maar loopt hier per lot, na de vorming in PS16. Alles via de echte API. Alleen fictieve gegevens.
import { api, nieuwId, sessie, v, type Kern } from "./kern.js";
import { vrijgeven } from "./recept.js";
import type { Stam } from "./stam.js";

export interface LevelRecipe { product: string; recipe: string; version: string; release: string }
export const LEVEL_PHASES = [["PS1", "batch"], ["PS17", "batch"], ["PS16", "lot"], ["PS9", "lot"], ["PS18", "lot"]] as const;

export async function levelProduct(k: Kern, code = "REF-NIV", prefix = "N-"): Promise<string> {
  const { rows: [p] } = await k.eigenaar.query("INSERT INTO fabriek.product (code, naam) VALUES ($1, 'Referentieproduct eigen stapniveau') RETURNING id", [code]);
  await k.eigenaar.query(`INSERT INTO fabriek.product_stap (product_id, processtap_id, plek)
    SELECT $1, s.id, row_number() OVER (ORDER BY s.volgorde) FROM fabriek.processtap s WHERE s.code = ANY($2::text[])`, [p.id, LEVEL_PHASES.map(([c]) => c)]);
  await k.eigenaar.query("INSERT INTO fabriek.product_lot_numbering (product_id, prefix, digits, next_number) VALUES ($1, $2, 5, 1)", [p.id, prefix]);
  return p.id as string;
}

/** Conceptrecept: 2 batches per lot; gewichten schalen per batch lineair en per lot met het aantal batches. */
export async function levelDraft(k: Kern, stam: Stam, product: string, code = "REF-NIV-RECEPT") {
  const engineer = await sessie(k, "mes.engineer");
  const made = await api(k, "POST", "/recipes/", engineer, { product_id: product, code, name: "Recept met eigen stapniveau", description: "Fictief: stap per batch of per lot" });
  const list = await api(k, "GET", `/recipes/?product_id=${product}`, engineer);
  const version = list.find((x: any) => x.id === made.id).versions[0].id as string, base = `/recipes/versions/${version}`;
  let n = 0;
  const call = async (method: string, path: string, body: object, expect?: number[]) => {
    const r = await api(k, method, base + path, engineer, { expected_change_no: n, ...body }, expect);
    if (!expect) n = r.change_no ?? n + 1;
    return r;
  };
  const element = async (parent: string | null, kind: string, c: string, name: string, position = 1) =>
    (await call("POST", "/procedure/elements", { parent_id: parent, kind, code: c, name, position, required: true })).id as string;
  await call("POST", "/content/formulas", { reference_quantity: "400", reference_unit: "kg", reference_unit_id: stam.eenheid.get("kg") });
  const operation = await element(await element(await element(null, "procedure", "P", "Procedure"), "unit_procedure", "UP", "Batches en lot"), "operation", "OP", "Bewerken");
  const { rows } = await k.eigenaar.query("SELECT id, code, naam FROM fabriek.processtap WHERE code = ANY($1::text[])", [LEVEL_PHASES.map(([c]) => c)]);
  const binding: Record<string, string> = {}, phase: Record<string, string> = {};
  for (const [i, [c, level]] of LEVEL_PHASES.entries()) {
    const s = rows.find((x) => x.code === c)!;
    phase[c] = await element(operation, "phase", c, s.naam, i + 1);
    binding[c] = (await call("POST", "/execution-bindings/steps", { procedural_element_id: phase[c], processtap_id: s.id })).id;
    await call("PUT", `/execution-bindings/steps/${binding[c]}/level`, { execution_level: level });
  }
  await call("PUT", "/requirements/lot-formation", { step_binding_id: binding.PS16 });
  await call("POST", "/requirements/lot-rules", { nominal_batch_count: 2, deviation_approval_required: false });
  const bindings = await api(k, "GET", base + "/execution-bindings", engineer);
  for (const x of bindings.field_limits) {
    const f = bindings.fields.find((y: any) => y.id === x.veld_id), c = Object.keys(phase).find((y) => phase[y] === x.procedural_element_id)!;
    const lot = LEVEL_PHASES.find(([y]) => y === c)![1] === "lot", weight = f.soort === "gewicht" && f.eenheid === "kg", none = f.step_lower == null && f.step_upper == null;
    const parameter = (await call("PUT", "/field-limits", { procedural_element_id: x.procedural_element_id, veld_id: x.veld_id, ...(none ? { choice: "none", reason: "Fictief: alleen ter informatie gemeten" }
      : weight ? { choice: "own", lower_value: lot ? "760" : "380", upper_value: lot ? "840" : "420", scaling: lot ? "fixed" : "linear" } : { choice: "own", lower_value: f.step_lower, upper_value: f.step_upper, scaling: "fixed" }) })).id;
    if (lot && !none) await call("PUT", "/requirements/lot-scales", { parameter_id: parameter, category: "process_limit", basis: weight ? "batch_count" : "fixed" });
  }
  return { version, recipe: made.id as string, base, binding, phase, call, change: () => n, setChange: (x: number) => { n = x; } };
}

export async function levelRecipe(k: Kern, stam: Stam, product: string, from?: Date | string): Promise<LevelRecipe> {
  const d = await levelDraft(k, stam, product);
  const release = await vrijgeven(k, d.version, d.base, d.change, d.setChange, null, "Eerste vrijgave eigen stapniveau", undefined, from);
  return { product, recipe: d.recipe, version: d.version, release };
}

/** Order met één lot van twee batches, uitgegeven door de ploegleider. */
export async function planLevelLot(k: Kern, stam: Stam, r: LevelRecipe, start: Date, reference: string | null = null) {
  const planner = await sessie(k, "mes.planner"), kg = stam.eenheid.get("kg"), end = new Date(start.getTime() + 6 * 3600e3);
  const wp = (path: string, body: object, token = planner) => api(k, "POST", "/work-planning" + path, token, body);
  const order = await wp("/orders", { product_id: r.product, requested_quantity: "800", measurement_unit_id: kg, due_at: v(new Date(end.getTime() + 86400e3)), priority: 5,
    external_reference: reference, description: "Eigen stapniveau" });
  await wp(`/orders/${order.id}/release`, { expected_change_no: 0 });
  const request = (await wp("/requests", { production_order_id: order.id, hierarchy_id: stam.hal, norm_recipe_release_id: r.release, nominal_batch_count: 2, description: "Fictief" })).id as string;
  const jobs: string[] = [];
  for (const i of [1, 2]) jobs.push((await wp("/jobs", { work_request_id: request, recipe_release_id: r.release, planned_quantity: "400", measurement_unit_id: kg,
    planned_start: v(start), planned_end: v(end), sequence: i })).id);
  const issued = await wp("/releases", { request_id: nieuwId(), job_order_ids: jobs, expected_released_ids: jobs, rush: false, reason: null, valid_until: null, password: "demo" }, await sessie(k, "mes.supervisor"));
  return { order: order.id as string, request, jobs, batches: jobs.map((j) => issued.items.find((x: any) => x.job_order_id === j).batchnummer as string) };
}

const PC = (step: string) => "PC-" + step.slice(2).padStart(2, "0");
/** Waarden midden in de grens; een veld zonder grens krijgt 1. */
export async function fillLevelStep(k: Kern, reg: any, token: string) {
  if (reg.grondstoffen?.length) await api(k, "POST", `/registraties/${reg.id}/grondstoffen`, token,
    { grondstoffen: reg.grondstoffen.map((g: any) => ({ id: nieuwId(), code: g.code, partij: `P-${g.code}-01`, hoeveelheid: 1 })) });
  const own = reg.velden.filter((f: any) => f.gemeten_door !== "kwaliteit");
  await api(k, "POST", `/registraties/${reg.id}/waarden`, token, { waarden: own.map((f: any) => {
    const lo = f.recept?.procesgrens_min, hi = f.recept?.procesgrens_max, middle = lo != null && hi != null ? (Number(lo) + Number(hi)) / 2 : 1;
    return { id: nieuwId(), veldcode: f.code, setting: f.soort === "procesparameter" ? middle : null, gemeten: middle };
  }) });
}
export async function runLevelStep(k: Kern, step: string, target: { batchnummer: string } | { lotnummer: string }, by = "mes.operator") {
  const token = await sessie(k, by, PC(step));
  // Een batch start zoals het invoerscherm: met de recepttoepassing uit het werkpakket.
  const batch = "batchnummer" in target ? (await api(k, "GET", "/werkvoorraad/werkpakket", token)).batches.find((b: any) => b.batchnummer === target.batchnummer) : null;
  const application = batch?.steps.find((x: any) => x.processtap_code === step)?.control_recipe_stap_id;
  const reg = await api(k, "POST", "/registraties", token, { id: nieuwId(), stapcode: step, ...target,
    ...(application ? { control_recipe_revisie_id: batch.control_recipe.revision_id, control_recipe_stap_id: application } : {}) });
  await fillLevelStep(k, reg, token);
  return api(k, "POST", `/registraties/${reg.id}/afronden`, token);
}
/** Het lot vormen in PS16 en die stap afronden. */
export async function formLevelLot(k: Kern, request: string, by = "mes.operator"): Promise<string> {
  const token = await sessie(k, by, "PC-16"), registration = nieuwId();
  const offered = (await api(k, "GET", "/lots/work-requests", token)).find((x: any) => x.work_request_id === request);
  await api(k, "POST", `/lots/work-requests/${request}`, token, { id: nieuwId(), registratieId: registration, lotnummer: offered.lot_number, reden: null, wachtwoord: null });
  await fillLevelStep(k, await api(k, "GET", `/registraties/${registration}`, token), token);
  await api(k, "POST", `/registraties/${registration}/afronden`, token);
  return offered.lot_number as string;
}

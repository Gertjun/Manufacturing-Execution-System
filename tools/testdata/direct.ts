// Rechtstreeks lot (D161/D199): product REF-DIR met een recept dat zonder batches een lot maakt. Alles via de echte API.
// Gebruikt door de testdatagenerator en door api/test/direct-lot.test.ts. Alleen fictieve gegevens.
import { api, nieuwId, sessie, v, type Kern } from "./kern.js";
import { materialCatalog, vrijgeven } from "./recept.js";
import type { Stam } from "./stam.js";

export interface DirectRecipe { product: string; recipe: string; version: string; release: string; mixer: string; person: string; quantity: string }

/** Product met route en lotnummering (eigenaarfixture, zoals de andere producten). */
export async function directProduct(k: Kern, code = "REF-DIR", prefix = "D-", steps = ["PS1", "PS3", "PS17", "PS18"]): Promise<string> {
  const { rows: [p] } = await k.eigenaar.query("INSERT INTO fabriek.product (code, naam) VALUES ($1, 'Referentieproduct zonder batches') RETURNING id", [code]);
  // PS16 hoort bij elke productroute, ook als dit recept hem niet gebruikt.
  await k.eigenaar.query(`INSERT INTO fabriek.product_stap (product_id, processtap_id, plek)
    SELECT $1, s.id, row_number() OVER (ORDER BY s.volgorde) FROM fabriek.processtap s WHERE s.code = ANY($2::text[]) OR s.is_lot_stap`, [p.id, steps]);
  await k.eigenaar.query("INSERT INTO fabriek.product_lot_numbering (product_id, prefix, digits, next_number) VALUES ($1, $2, 5, 1)", [p.id, prefix]);
  return p.id as string;
}

/** Conceptrecept met lotfasen: vaste grenzen, gewichten die meeschalen met de lothoeveelheid en een grens op een eerdere lotweging. */
export async function directDraft(k: Kern, stam: Stam, product: string, steps = ["PS1", "PS3", "PS17", "PS18"], code = "REF-DIR-RECEPT") {
  const engineer = await sessie(k, "mes.engineer");
  const made = await api(k, "POST", "/recipes/", engineer, { product_id: product, code, name: "Recept zonder batches", description: "Fictief: rechtstreeks een lot" });
  const list = await api(k, "GET", `/recipes/?product_id=${product}`, engineer);
  const version = list.find((x: any) => x.id === made.id).versions[0].id as string, base = `/recipes/versions/${version}`;
  let n = 0;
  const call = async (method: string, path: string, body: object) => {
    const r = await api(k, method, base + path, engineer, { expected_change_no: n, ...body });
    n = r.change_no ?? n + 1;
    return r;
  };
  const post = (path: string, body: object) => call("POST", path, body), put = (path: string, body: object) => call("PUT", path, body);
  const element = async (parent: string | null, kind: string, c: string, name: string, position = 1) =>
    (await post("/procedure/elements", { parent_id: parent, kind, code: c, name, position, required: true })).id as string;
  await put("/requirements/production-mode", { direct_lot: true });
  const formula = (await post("/content/formulas", { reference_quantity: "1000", reference_unit: "kg", reference_unit_id: stam.eenheid.get("kg") })).id as string;
  const operation = await element(await element(await element(null, "procedure", "P", "Procedure"), "unit_procedure", "UP", "Lot maken"), "operation", "OP", "Bewerken");
  const { rows } = await k.eigenaar.query(`SELECT s.id, s.code, s.naam, coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'code', f.code, 'kind', f.soort, 'unit', f.eenheid,
      'min', f.grens_min, 'max', f.grens_max) ORDER BY f.volgnummer) FILTER (WHERE f.id IS NOT NULL), '[]') AS fields
    FROM fabriek.processtap s LEFT JOIN fabriek.veld f ON f.processtap_id = s.id AND f.actief WHERE s.code = ANY($1::text[]) GROUP BY s.id ORDER BY s.volgorde`, [steps]);
  const phases: string[] = [];
  let weighed: string | null = null;
  for (const [i, s] of rows.entries()) {
    const phase = await element(operation, "phase", s.code, s.naam, i + 1);
    phases.push(phase);
    await post("/execution-bindings/steps", { procedural_element_id: phase, processtap_id: s.id });
    for (const f of s.fields) {
      if (f.min === null && f.max === null) { await put("/field-limits", { procedural_element_id: phase, veld_id: f.id, choice: "none", reason: "Fictief: alleen ter informatie gemeten" }); continue; }
      const weight = f.kind === "gewicht";
      const parameter = (await put("/field-limits", { procedural_element_id: phase, veld_id: f.id, choice: "own", lower_value: weight ? "950" : f.min === null ? null : String(f.min),
        upper_value: weight ? "1050" : f.max === null ? null : String(f.max), scaling: "fixed" })).id as string;
      // De laatste weging schaalt op de weging in de eerste stap van hetzelfde lot; de andere gewichten op de geplande lothoeveelheid.
      await put("/requirements/lot-scales", { parameter_id: parameter, category: "process_limit", ...(weight && weighed && s.code === "PS18"
        ? { basis: "measured_mass", mass_parameter_id: weighed, mass_unit_id: stam.eenheid.get("kg"), reference_mass: "1000", aggregation: "lot_measurement" }
        : { basis: weight ? "lot_quantity" : "fixed" }) });
      if (weight) weighed ??= parameter;
    }
  }
  const materials = await materialCatalog(k, stam);
  for (const [material, i, quantity] of [["GS-A", 0, "600"], ["GS-B", 1, "50"]] as const) {
    const requirement = (await post("/content/material-requirements", { formula_id: formula, procedural_element_id: phases[i], material_version_id: materials.get(material), code: material,
      direction: "input", quantity, unit: "kg", scaling: "fixed", measurement_unit_id: stam.eenheid.get("kg") })).id as string;
    await put("/requirements/lot-material-scales", { material_requirement_id: requirement, basis: i ? "fixed" : "lot_quantity" });
  }
  await post("/requirements/instructions", { procedural_element_id: phases[0], code: "I-LEEG", position: 1, instruction_text: "Controleer dat de menger leeg en schoon is", confirmation_required: true });
  const mixer = (await post("/requirements/linked-equipment-requirements", { procedural_element_id: phases[0], code: "MENGER", equipment_class_id: stam.menger.klasse,
    description: "Menger voor het hele lot", required_count: 1, minimum_capacity: "900", capacity_property_definition_id: stam.menger.capaciteit })).id as string;
  const person = (await post("/requirements/personnel-requirements", { procedural_element_id: phases[0], code: "WEGER", qualification_code: "weegtraining", required_count: 1 })).id as string;
  return { version, recipe: made.id as string, base, phases, mixer, person, call, change: () => n, setChange: (x: number) => { n = x; } };
}

export async function directRecipe(k: Kern, stam: Stam, product: string, from?: Date | string): Promise<DirectRecipe> {
  const d = await directDraft(k, stam, product);
  const release = await vrijgeven(k, d.version, d.base, d.change, d.setChange, null, "Eerste vrijgave zonder batches", undefined, from);
  return { product, recipe: d.recipe, version: d.version, release, mixer: d.mixer, person: d.person, quantity: "1500" };
}

export interface DirectLot { job: string; order: string; change: number; number: string; start: Date }

/** Order en lot plannen, met middel en uitvoerder. */
export async function planDirectLot(k: Kern, stam: Stam, r: DirectRecipe, start: Date, equipment: string | null, person = "mes.operator", reference: string | null = null, quantity = r.quantity,
  planned?: { start: string; end: string }): Promise<DirectLot> {
  const planner = await sessie(k, "mes.planner"), kg = stam.eenheid.get("kg"), end = new Date(start.getTime() + 8 * 3600e3);
  const wp = (path: string, body: object) => api(k, "POST", "/work-planning" + path, planner, body);
  const order = await wp("/orders", { product_id: r.product, requested_quantity: quantity, measurement_unit_id: kg, due_at: v(new Date(end.getTime() + 86400e3)), priority: 5,
    external_reference: reference, description: "Rechtstreeks lot" });
  await wp(`/orders/${order.id}/release`, { expected_change_no: 0 });
  const lot = await wp("/direct-lots", { production_order_id: order.id, hierarchy_id: stam.hal, recipe_release_id: r.release, planned_quantity: quantity, measurement_unit_id: kg,
    planned_start: planned?.start ?? v(start), planned_end: planned?.end ?? v(end), description: "Fictief" });
  let change = 0;
  if (equipment) change = (await wp(`/jobs/${lot.id}/equipment`, { expected_change_no: change, requirement_id: r.mixer, equipment_id: equipment })).change_no;
  change = (await wp(`/jobs/${lot.id}/personnel`, { expected_change_no: change, requirement_id: r.person, user_id: stam.gebruiker.get(person) })).change_no;
  return { job: lot.id, order: order.id, change, number: lot.lot_number, start };
}

export async function issueDirectLot(k: Kern, job: string, by = "mes.supervisor", expected: string[] = [job], request = nieuwId()) {
  return api(k, "POST", "/work-planning/releases", await sessie(k, by), { request_id: request, job_order_ids: [job], expected_released_ids: expected,
    rush: false, reason: null, valid_until: null, password: "demo" });
}

/** Eén lotstap van start tot afronden, met instructies, middel, grondstoffen en metingen. */
export async function runDirectStep(k: Kern, number: string, step: string, pc: string, values: Record<string, [number | null, number]>, equipment?: string, by = "mes.operator") {
  const token = await sessie(k, by, pc);
  const reg = await api(k, "POST", "/registraties", token, { id: nieuwId(), stapcode: step, lotnummer: number });
  await fillDirectStep(k, reg, token, values, equipment);
  return api(k, "POST", `/registraties/${reg.id}/afronden`, token);
}

export async function fillDirectStep(k: Kern, reg: any, token: string, values: Record<string, [number | null, number]>, equipment?: string) {
  for (const i of reg.control_recipe?.instructies ?? [])
    if (i.bevestigen && !i.bevestigd_op) await api(k, "POST", `/registraties/${reg.id}/instructies`, token, { id: nieuwId(), code: i.code, tekst: i.tekst });
  for (const choice of reg.control_recipe?.middelkeuze ?? []) {
    const pick = equipment ?? choice.kandidaten.find((x: any) => !x.reden)?.middel;
    if (!choice.gekozen.length) await api(k, "POST", `/registraties/${reg.id}/middelen`, token, { id: nieuwId(), eis: choice.eis, middel: pick });
  }
  if (reg.grondstoffen?.length) await api(k, "POST", `/registraties/${reg.id}/grondstoffen`, token,
    { grondstoffen: reg.grondstoffen.map((g: any) => ({ id: nieuwId(), code: g.code, partij: `P-${g.code}-01`, hoeveelheid: Number(g.recept?.hoeveelheid ?? g.voorgeschreven ?? 1) })) });
  const own = reg.velden.filter((f: any) => f.gemeten_door !== "kwaliteit");
  await api(k, "POST", `/registraties/${reg.id}/waarden`, token, { waarden: own.map((f: any) => {
    const [setting, measured] = values[f.code] ?? [null, 0];
    return { id: nieuwId(), veldcode: f.code, setting, gemeten: measured };
  }) });
}

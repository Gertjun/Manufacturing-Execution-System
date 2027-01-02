// Master Recipes via de persoonlijke Process Engineering-API (#151): procedure met één receptfase per batchstap
// van de route, parameters met doel en grenzen uit de productgrenzen, gekoppeld aan de invoervelden,
// instructies, middelen- en personeelsvereisten, formule en lotnorm; MOC, beoordeling en vrijgave.
import { api, sessie, v, moment, minuten, type Kern } from "./kern.js";
import type { Stam } from "./stam.js";

export interface Recept {
  product: string; productCode: string; recept: string; versie: string; release: string;
  menger: string; // id van de middelenvereiste
  personeel: string; // id van de personeelsvereiste
  stappen: { id: string; code: string }[];
}

interface Veld { id: string; code: string; stap: string; eenheid: string; min: number; max: number; tol: number | null; procent: boolean }

/** Gebruikelijke instelling per eenheid; de procesgrens is instelling ± tolerantie van het veld, binnen de veldgrenzen. */
export const INSTELLING: Record<string, number> = { "°C": 80, bar: 5, rpm: 800 };

export async function maakRecept(k: Kern, stam: Stam, productCode: string, code = `MR-${productCode}`): Promise<Recept> {
  const product = (await k.eigenaar.query("SELECT id FROM fabriek.product WHERE code = $1", [productCode])).rows[0].id as string;
  const engineer = await sessie(k, "mes.engineer");
  const gemaakt = await api(k, "POST", "/recipes/", engineer, { product_id: product, code, name: code.startsWith("REF-") ? "Referentierecept" : `Masterrecept ${productCode}`, description: "Fictief" });
  const lijst = await api(k, "GET", `/recipes/?product_id=${product}`, engineer);
  const versie = lijst.find((x: any) => x.id === gemaakt.id).versions[0].id as string;
  const inhoud = await vulVersie(k, stam, product, versie, "Controleer dat de menger leeg en schoon is");
  const release = await vrijgeven(k, versie, `/recipes/versions/${versie}`, inhoud.nu, inhoud.zet, null, `Eerste vrijgave ${productCode}`);
  return { product, productCode, recept: gemaakt.id, versie, release, menger: inhoud.menger, personeel: inhoud.personeel, stappen: inhoud.stappen };
}

/** De inhoud van een (nieuwe, lege) receptversie opbouwen. */
async function vulVersie(k: Kern, stam: Stam, product: string, versie: string, instructie: string) {
  const q = (sql: string, args: unknown[] = []) => k.eigenaar.query(sql, args);
  const { rows: stappen } = await q(`SELECT s.id, s.code, s.naam FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id = r.processtap_id
                                      WHERE s.niveau = 'batch' ORDER BY r.plek`, [product]);
  const { rows: velden } = await q(`SELECT v.id, v.code, v.processtap_id AS stap, v.eenheid,
                                           coalesce(vp.grens_min, v.grens_min)::float8 AS min, coalesce(vp.grens_max, v.grens_max)::float8 AS max,
                                           coalesce(vp.tolerantie, v.tolerantie)::float8 AS tol, coalesce(vp.tolerantie_soort, v.tolerantie_soort) = 'procent' AS procent
                                      FROM fabriek.veld v LEFT JOIN fabriek.veld_product vp ON vp.veld_id = v.id AND vp.product_id = $1
                                     WHERE v.actief AND v.soort = 'procesparameter' AND v.processtap_id = ANY($2::uuid[])
                                     ORDER BY v.volgnummer`, [product, stappen.map((s) => s.id)]) as { rows: Veld[] };

  const engineer = await sessie(k, "mes.engineer");
  const basis = `/recipes/versions/${versie}`;
  let n = (await api(k, "GET", basis + "/requirements", engineer)).change_no ?? 0;
  const post = async (pad: string, body: object) => {
    const r = await api(k, "POST", basis + pad, engineer, { expected_change_no: n, ...body });
    n = r.change_no ?? n + 1;
    return r;
  };
  const put = async (pad: string, body: object) => {
    const r = await api(k, "PUT", basis + pad, engineer, { expected_change_no: n, ...body });
    n = r.change_no ?? n + 1;
    return r;
  };
  // Bevindingen 5 en 34 (H5): het referentierecept heeft een berekende hoeveelheid en een uitvoeringskeuze, zodat beide te proberen zijn.
  const isReference = (await q("SELECT code FROM fabriek.product WHERE id = $1", [product])).rows[0].code === "REF-PRD";
  /** Grondstof = batchgrootte x aandeel. Bij 400 kg komt er 120 kg uit, net als bij gewoon meeschalen. */
  const scalingRule = async (requirement: string) => {
    const rule = (await post("/scaling/rules", { code: "DOSERING", description: "Fictief: hoeveelheid grondstof uit batchgrootte en aandeel", rule_kind: "parameter_dependent",
      output_unit_id: stam.eenheid.get("kg"), source_reference: "Fictief: receptonderzoek", applicability: "Batches van 200 tot 1000 kg" })).id as string;
    const input = async (code: string, kind: string, value: string | null, unit: string) => (await post("/scaling/inputs", { rule_id: rule, code, source_kind: kind,
      parameter_id: null, equipment_property: null, constant_value: value, unit_id: stam.eenheid.get(unit), conversion_version_id: null })).id as string;
    const batch = await input("BATCH", "batch_quantity", null, "kg"), share = await input("AANDEEL", "constant", "30", "%");
    await put(`/scaling/rules/${rule}/expression`, { tokens: [{ op: "input", id: batch }, { op: "input", id: share }, { op: "multiply" }] });
    await post("/scaling/bindings", { rule_id: rule, parameter_limit_id: null, material_requirement_id: requirement });
  };
  /** Twee vooraf goedgekeurde temperaturen in de tweede receptfase; kiezen kan tot die stap start. */
  const executionOptions = async () => {
    const { rows: [par] } = await q(`SELECT p.id FROM fabriek.recipe_parameter p JOIN fabriek.recipe_procedural_element e ON e.id = p.procedural_element_id
                                      WHERE p.recipe_version_id = $1 AND e.code = $2 AND p.unit = '°C' ORDER BY p.code LIMIT 1`, [versie, stappen[1].code]);
    if (!par) throw new Error("Referentierecept zonder temperatuur in de tweede stap");
    for (const [code, name, t] of [["RUSTIG", "Rustig: 78 °C", 78], ["VLOT", "Vlot: 82 °C", 82]] as const)
      await post("/execution-options", { parameter_id: par.id, code, name, values: { target_value: String(t), process_lower: String(t - 3), process_upper: String(t + 3) } });
  };
  const element = async (ouder: string | null, soort: string, code: string, naam: string, plek = 1) =>
    (await post("/procedure/elements", { parent_id: ouder, kind: soort, code, name: naam, position: plek, required: true })).id as string;

  // De referentiehoeveelheid eerst: meeschalende grenzen (D185) rekenen ermee.
  const formule = (await post("/content/formulas", { reference_quantity: "400", reference_unit: "kg", reference_unit_id: stam.eenheid.get("kg") })).id as string;
  const root = await element(null, "procedure", "P", "Procedure");
  const up = await element(root, "unit_procedure", "UP", "Batch maken");
  const op = await element(up, "operation", "OP", "Bewerken");
  let eerste = "";
  let batchMassa: string | null = null;
  const lotfasen: Record<string, string> = {}; // lotstapcode -> receptfase
  let lotGewicht: string | null = null; // D151: lotgewicht bij vorming (PS16)
  const fasen: [string, string][] = []; // processtap -> receptfase
  for (const [i, s] of stappen.entries()) {
    const fase = await element(op, "phase", s.code, s.naam, i + 1);
    fasen.push([s.id, fase]);
    if (!i) eerste = fase;
    await post("/execution-bindings/steps", { procedural_element_id: fase, processtap_id: s.id });
    for (const f of velden.filter((f) => f.stap === s.id && stam.eenheid.has(f.eenheid))) {
      const par = (await post("/content/parameters", {
        procedural_element_id: fase, code: f.code.replace(/\W/g, "_"), name: f.code, data_type: "decimal", unit: f.eenheid,
        frequency: "per batch", required: true, responsible_activity: "productie", critical: false, measurement_unit_id: stam.eenheid.get(f.eenheid),
      })).id;
      const doel = INSTELLING[f.eenheid] ?? Math.round((f.min + f.max) / 2);
      const marge = f.tol == null ? null : f.procent ? doel * f.tol / 100 : f.tol;
      const lo = marge == null ? f.min : Math.max(f.min, doel - marge), hi = marge == null ? f.max : Math.min(f.max, doel + marge);
      await post("/content/parameter-limits", { parameter_id: par, data_type: "decimal", category: "target", target_value: String(doel), lower_value: null, upper_value: null, scaling: "fixed" });
      await post("/content/parameter-limits", { parameter_id: par, data_type: "decimal", category: "process_limit", target_value: null, lower_value: String(lo), upper_value: String(hi), scaling: "fixed" });
      await post("/execution-bindings/parameters", { parameter_id: par, veld_id: f.id });
    }
    // D148: het batchgewicht na de laatste batchstap is de massa waarop lotgrenzen kunnen schalen (D140).
    if (i === stappen.length - 1) {
      const { rows: [gw] } = await q(`SELECT v.id, v.code, v.eenheid, v.grens_min::float8 AS min, v.grens_max::float8 AS max FROM fabriek.veld v
                                       WHERE v.processtap_id = $1 AND v.soort = 'gewicht' AND v.actief AND v.eenheid = 'kg'`, [s.id]);
      if (gw && stam.eenheid.has("kg")) {
        batchMassa = (await post("/content/parameters", {
          procedural_element_id: fase, code: gw.code.replace(/\W/g, "_"), name: gw.code, data_type: "decimal", unit: "kg",
          frequency: "per batch", required: true, responsible_activity: "productie", critical: false, measurement_unit_id: stam.eenheid.get("kg"),
        })).id;
        await post("/content/parameter-limits", { parameter_id: batchMassa, data_type: "decimal", category: "process_limit", target_value: null, lower_value: String(gw.min), upper_value: String(gw.max), scaling: "linear" });
        await post("/execution-bindings/parameters", { parameter_id: batchMassa, veld_id: gw.id });
      }
    }
  }
  // D148: de lotstappen van de route als lotfasen; het lot wordt gevormd in de eerste (PS16). Temperatuur
  // blijft vast, het lotgewicht schaalt met het werkelijke aantal batches (D140).
  const { rows: lotstappen } = await q(`SELECT s.id, s.code, s.naam FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id = r.processtap_id
                                         WHERE s.niveau = 'lot' ORDER BY r.plek`, [product]);
  if (lotstappen.length) {
    const { rows: lotvelden } = await q(`SELECT v.id, v.code, v.soort, v.processtap_id AS stap, v.eenheid,
                                               coalesce(vp.grens_min, v.grens_min)::float8 AS min, coalesce(vp.grens_max, v.grens_max)::float8 AS max
                                          FROM fabriek.veld v LEFT JOIN fabriek.veld_product vp ON vp.veld_id = v.id AND vp.product_id = $1
                                         WHERE v.actief AND v.soort IN ('procesparameter','gewicht') AND v.processtap_id = ANY($2::uuid[])
                                           AND v.grens_min IS NOT NULL AND v.grens_max IS NOT NULL
                                         ORDER BY v.volgnummer`, [product, lotstappen.map((s) => s.id)]);
    const lotUp = await element(root, "unit_procedure", "UP-LOT", "Lot maken", 2);
    const lotOp = await element(lotUp, "operation", "OP-LOT", "Lot bewerken");
    let vorming = "";
    for (const [i, s] of lotstappen.entries()) {
      const fase = await element(lotOp, "phase", s.code, s.naam, i + 1);
      const binding = (await post("/execution-bindings/steps", { procedural_element_id: fase, processtap_id: s.id })).id as string;
      lotfasen[s.code] = fase;
      if (!i) vorming = binding;
      // D148: werkinstructie en kwalificatie in lotfasen (fictief): wegen bij vorming, etiket controleren bij verpakken.
      if (!i) await post("/requirements/personnel-requirements", { procedural_element_id: fase, code: "WEGER-LOT",
        qualification_code: "weegtraining", required_count: 1 });
      if (s.code === "PS18") await post("/requirements/instructions", { procedural_element_id: fase, code: "I-ETIKET", position: 1,
        instruction_text: "Controleer dat het etiket het juiste lotnummer draagt", confirmation_required: true });
      // D151: verpakken vraagt een verpakkingslijn; de operator kiest er een bij de start.
      if (s.code === "PS18") await post("/requirements/linked-equipment-requirements", { procedural_element_id: fase, code: "LIJN",
        equipment_class_id: stam.verpakker.klasse, description: "Verpakkingslijn", required_count: 1, minimum_capacity: null,
        capacity_property_definition_id: null });
      for (const f of lotvelden.filter((f: any) => f.stap === s.id && stam.eenheid.has(f.eenheid))) {
        const par = (await post("/content/parameters", {
          procedural_element_id: fase, code: f.code.replace(/\W/g, "_"), name: f.code, data_type: "decimal", unit: f.eenheid,
          frequency: "per lot", required: true, responsible_activity: "productie", critical: false, measurement_unit_id: stam.eenheid.get(f.eenheid),
        })).id;
        const gewicht = f.soort === "gewicht";
        if (!gewicht) {
          const doel = INSTELLING[f.eenheid] ?? Math.round((f.min + f.max) / 2);
          await post("/content/parameter-limits", { parameter_id: par, data_type: "decimal", category: "target", target_value: String(doel), lower_value: null, upper_value: null, scaling: "fixed" });
          await put("/requirements/lot-scales", { parameter_id: par, category: "target", basis: "fixed" });
        }
        await post("/content/parameter-limits", { parameter_id: par, data_type: "decimal", category: "process_limit", target_value: null, lower_value: String(f.min), upper_value: String(f.max), scaling: "fixed" });
        // Lotgewicht in PS16 en PS18 schaalt op de gemeten batchmassa (som van de deelnemende batches),
        // in PS17 op het aantal batches: beide grondslagen komen zo in de testgegevens voor.
        const massa = gewicht && batchMassa && s.code !== "PS17";
        // D151: in PS18 schaalt het lotgewicht op de weging bij de vorming (PS16), vastgezet bij de start van PS18.
        const lotweging = massa && s.code === "PS18" && lotGewicht;
        await put("/requirements/lot-scales", lotweging
          ? { parameter_id: par, category: "process_limit", basis: "measured_mass", mass_parameter_id: lotGewicht,
              mass_unit_id: stam.eenheid.get("kg"), reference_mass: "1640", aggregation: "lot_measurement" }
          : massa
          ? { parameter_id: par, category: "process_limit", basis: "measured_mass", mass_parameter_id: batchMassa,
              mass_unit_id: stam.eenheid.get("kg"), reference_mass: "1640", aggregation: "sum_participating_batches" }
          : { parameter_id: par, category: "process_limit", basis: gewicht ? "batch_count" : "fixed" });
        if (gewicht && s.code === "PS16") lotGewicht = par;
        await post("/execution-bindings/parameters", { parameter_id: par, veld_id: f.id });
      }
    }
    // D151: PRD-B controleert het lot na het verpakken nog eens in PS17 (dezelfde stap een tweede keer).
    const herhaling = lotstappen.find((s) => s.code === "PS17");
    const { rows: [pc] } = await q("SELECT code FROM fabriek.product WHERE id = $1", [product]);
    if (herhaling && pc?.code === "PRD-B") {
      const fase = await element(lotOp, "phase", "PS17-NA", `${herhaling.naam} (nacontrole)`, lotstappen.length + 1);
      await post("/execution-bindings/steps", { procedural_element_id: fase, processtap_id: herhaling.id });
    }
    await put("/requirements/lot-formation", { step_binding_id: vorming });
    // D151: verpakken (PS18) mag pas na de vorming (PS16); volgt de receptvolgorde.
    if (lotfasen.PS16 && lotfasen.PS18) await post("/procedure/dependencies", { predecessor_id: lotfasen.PS16, successor_id: lotfasen.PS18 });
  }
  // D185: elk overig meetveld krijgt een bewuste keuze. Gewichten schalen mee met de batchgrootte (referentie 400 kg) of met
  // het aantal batches van het lot; andere velden nemen de stapgrens over, of hebben met reden geen grens.
  const binding = await api(k, "GET", basis + "/execution-bindings", engineer);
  for (const x of binding.field_limits.filter((x: any) => x.state === "missing")) {
    const f = binding.fields.find((f: any) => f.id === x.veld_id);
    const lot = binding.step_bindings.find((b: any) => b.procedural_element_id === x.procedural_element_id).execution_level === "lot";
    const stapgrens = f.step_lower != null || f.step_upper != null, gewicht = f.soort === "gewicht" && f.eenheid === "kg";
    const par = (await put("/field-limits", { procedural_element_id: x.procedural_element_id, veld_id: x.veld_id, ...(!stapgrens
      ? { choice: "none", reason: "Fictief: alleen ter informatie gemeten" }
      : gewicht && !lot ? { choice: "own", lower_value: f.step_lower, upper_value: f.step_upper, scaling: "linear" } : { choice: "step" }) })).id;
    if (stapgrens && lot) await put("/requirements/lot-scales", { parameter_id: par, category: "process_limit", basis: gewicht ? "batch_count" : "fixed" });
  }
  await post("/requirements/instructions", { procedural_element_id: eerste, code: "I-LEEG", position: 1,
    instruction_text: instructie, confirmation_required: true });
  const menger = (await post("/requirements/linked-equipment-requirements", { procedural_element_id: eerste, code: "MENGER",
    equipment_class_id: stam.menger.klasse, description: "Menger voor één batch", required_count: 1, minimum_capacity: "450",
    capacity_property_definition_id: stam.menger.capaciteit })).id as string;
  const personeel = (await post("/requirements/personnel-requirements", { procedural_element_id: eerste, code: "WEGER",
    qualification_code: "weegtraining", required_count: 1 })).id as string;
  // D149 (WP5.4): per batchfase de grondstoffen van die stap als receptmateriaal; kilogrammen schalen met de
  // batchgrootte (120 kg per 400 kg), een hulpstof in liters is een vaste hoeveelheid.
  const materialVersions = await materialCatalog(k, stam);
  for (const [s, fase] of fasen) {
    const { rows: gs } = await q(`SELECT g.code, g.eenheid FROM fabriek.stap_grondstof x JOIN fabriek.grondstof g ON g.id = x.grondstof_id
                                   WHERE x.processtap_id = $1 AND x.actief AND g.actief ORDER BY g.code`, [s]);
    for (const g of gs) {
      const m = materialVersions.get(g.code);
      if (!m) continue;
      const kg = g.eenheid === "kg";
      const requirement = (await post("/content/material-requirements", { formula_id: formule, procedural_element_id: fase, material_version_id: m, code: g.code,
        direction: "input", quantity: kg ? "120" : "2", unit: g.eenheid, scaling: kg ? "linear" : "fixed", measurement_unit_id: stam.eenheid.get(g.eenheid) })).id as string;
      if (isReference && fase === eerste && kg) await scalingRule(requirement);
    }
  }
  if (isReference) await executionOptions();
  await post("/requirements/lot-rules", { nominal_batch_count: 4, deviation_approval_required: true });
  // D151: materialen in lotfasen: hulpstof per aantal batches (3 l bij 4 batches), grondstof B nadoseren naar de gemeten
  // batchmassa (2 kg bij 1640 kg). De receptschaling is vast; de lotgrondslag bepaalt de hoeveelheid.
  if (lotfasen.PS16 && batchMassa) {
    for (const [code, grondstof, hoeveel, eenheid] of [["HS-C-LOT", "HS-C", "3", "l"], ["GS-B-LOT", "GS-B", "2", "kg"]]) {
      const m = materialVersions.get(grondstof);
      if (!m || !stam.eenheid.has(eenheid)) continue;
      const req = (await post("/content/material-requirements", { formula_id: formule, procedural_element_id: lotfasen.PS16, material_version_id: m,
        code, direction: "input", quantity: hoeveel, unit: eenheid, scaling: "fixed", measurement_unit_id: stam.eenheid.get(eenheid) })).id as string;
      await put("/requirements/lot-material-scales", eenheid === "kg"
        ? { material_requirement_id: req, basis: "measured_mass", mass_parameter_id: batchMassa, mass_unit_id: stam.eenheid.get("kg"),
            reference_mass: "1640", aggregation: "sum_participating_batches" }
        : { material_requirement_id: req, basis: "batch_count" });
    }
  }

  return { menger, personeel, stappen: stappen.map((s) => ({ id: s.id, code: s.code })), nu: () => n, zet: (x: number) => { n = x; } };
}

/** Materiaalcatalogus (D149, eenmalig per dataset) via de persoonlijke API: per grondstof één materiaal met
 * klasse en cataloguseenheid, expliciet aan die grondstof gekoppeld. Geeft grondstofcode -> materiaalversie. */
const catalogCache = new WeakMap<Kern, Promise<Map<string, string>>>();
export function materialCatalog(k: Kern, stam: Stam): Promise<Map<string, string>> {
  let pending = catalogCache.get(k);
  if (!pending) {
    pending = (async () => {
      const engineer = await sessie(k, "mes.engineer");
      const klasse = {
        GS: (await api(k, "POST", "/materials/classes", engineer, { code: "RAW", name: "Grondstof" })).id as string,
        HS: (await api(k, "POST", "/materials/classes", engineer, { code: "ADD", name: "Hulpstof" })).id as string,
      };
      const { rows } = await k.eigenaar.query("SELECT id, code, naam, eenheid FROM fabriek.grondstof WHERE actief ORDER BY code");
      for (const g of rows) {
        if (!stam.eenheid.has(g.eenheid)) continue;
        await api(k, "POST", "/materials/definitions/with-unit", engineer, { code: `MAT-${g.code}`, name: g.naam,
          material_class_id: g.code.startsWith("HS") ? klasse.HS : klasse.GS, measurement_unit_id: stam.eenheid.get(g.eenheid),
          product_id: null, raw_material_id: g.id });
      }
      const lijst = await api(k, "GET", "/materials/", engineer);
      const def = new Map<string, string>(lijst.definitions.map((d: any) => [d.id, d.raw_material_id]));
      const code = new Map<string, string>(rows.map((g: any) => [g.id, g.code]));
      return new Map<string, string>(lijst.versions.filter((v: any) => def.get(v.material_definition_id))
        .map((v: any) => [code.get(def.get(v.material_definition_id)!)!, v.id]));
    })();
    catalogCache.set(k, pending);
  }
  return pending;
}

/** MOC, beoordeling door drie domeinen en vrijgave, ingaand op het nagebootste moment. */
export async function vrijgeven(k: Kern, versie: string, basis: string, nu: () => number, zet: (n: number) => void,
  vorige: string | null, reden: string, afkeur?: string, ingang?: Date | string): Promise<string> {
  const engineer = await sessie(k, "mes.engineer");
  const moc = await api(k, "POST", basis + "/moc", engineer, { expected_change_no: nu(), baseline_version_id: vorige, reason: reden, impact_description: "Fictief" });
  zet(moc.change_no ?? nu() + 1);
  const imp = await api(k, "POST", basis + "/moc/impacts", engineer, { expected_change_no: nu(), request_id: moc.id, area: "header", explanation: "Fictief" });
  zet(imp.change_no ?? nu() + 1);
  const basisNr = vorige ? (await api(k, "GET", `/recipes/versions/${vorige}/requirements`, engineer)).change_no : null;
  const ronde = (await api(k, "POST", basis + "/reviews", engineer, { expected_change_no: nu(), expected_baseline_change_no: basisNr, password: "demo" })).round_id as string;
  zet((await api(k, "GET", basis + "/moc", engineer)).change_no ?? nu());
  for (const [wie, domein] of [["mes.eng.approver", "engineering"], ["mes.manager", "production"], ["mes.quality.approver", "quality"]] as const) {
    const besluit = afkeur && domein === "quality" ? "reject" : "approve";
    await api(k, "POST", `/recipes/reviews/${ronde}/decisions`, await sessie(k, wie),
      { expected_change_no: nu(), domain: domein, decision: besluit, reason: besluit === "reject" ? afkeur : "Akkoord", password: "demo" });
  }
  if (afkeur) return "";
  const r = await api(k, "POST", basis + "/releases", await sessie(k, "mes.eng.approver"),
    { round_id: ronde, expected_change_no: nu(), effective_from: typeof ingang === "string" ? ingang : v(ingang ?? minuten(moment(), 5)), reason: reden, password: "demo" });
  return r.release_id as string;
}

/** Nieuwe revisie (de versie wordt volledig opnieuw opgebouwd), met aangescherpte instructie; MOC met de vorige
 * versie als basis, ingaand op `ingang`. Met `afkeur` keurt Kwaliteit de ronde af en blijft de versie een concept. */
export async function reviseer(k: Kern, stam: Stam, r: Recept, ingang: Date, afkeur?: string): Promise<Recept> {
  const engineer = await sessie(k, "mes.engineer");
  const lijst = await api(k, "GET", `/recipes/?product_id=${r.product}`, engineer);
  const laatste = lijst.find((x: any) => x.id === r.recept).versions.reduce((a: any, b: any) => (b.revision > a.revision ? b : a));
  const nieuw = (await api(k, "POST", `/recipes/${r.recept}/versions`, engineer,
    { expected_revision: laatste.revision, name: `Masterrecept ${r.productCode}`, description: afkeur ? "Fictief: voorstel" : "Fictief: instructie aangescherpt" })).id as string;
  const inhoud = await vulVersie(k, stam, r.product, nieuw, "Controleer dat de menger leeg, schoon en droog is");
  const release = await vrijgeven(k, nieuw, `/recipes/versions/${nieuw}`, inhoud.nu, inhoud.zet, r.versie, `Revisie ${r.productCode}: instructie aangescherpt`, afkeur, ingang);
  if (afkeur) return r;
  return { ...r, versie: nieuw, release, menger: inhoud.menger, personeel: inhoud.personeel, stappen: inhoud.stappen };
}

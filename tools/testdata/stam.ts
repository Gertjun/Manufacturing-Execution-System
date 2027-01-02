// Stamgegevens als eigenaarfixture (#151): accounts met MES-rol, eenhedencatalogus, gebied en middelen,
// kwalificaties. Alleen wat geen eigen API-pad heeft of buiten de rollen valt (zie docs/mes/TESTDATA.md §2).
import type { Kern } from "./kern.js";

export interface Stam {
  gebruiker: Map<string, string>; // gebruikersnaam -> id
  operators: string[]; // accounts van operators op de vloer
  eenheid: Map<string, string>; // symbool -> catalogus-id
  hal: string; // gebied (hiërarchie)
  menger: { klasse: string; capaciteit: string; middelen: string[] };
  verpakker: { klasse: string }; // D151: verpakkingslijnen voor de lotstap verpakken
  referentie: { middelen: string[]; choice: string[]; direct: string[] }; // REF-MIX-1 en -2 voor het referentielot, REF-MIX-3 en -4 voor SCN-KEUZE, REF-MIX-5 t/m -7 voor SCN-DIRECT
}

export const OPERATORS = ["mes.operator", ...["b", "c", "d", "e", "f", "g"].map((l) => `mes.operator.${l}`)];
export const PLOEGLEIDERS = ["mes.supervisor", "mes.supervisor.b"];

export async function maakStam(k: Kern, beginSim: Date): Promise<Stam> {
  const q = (sql: string, args: unknown[] = []) => k.eigenaar.query(sql, args);
  const id = async (sql: string, args: unknown[] = []) => (await q(sql, args)).rows[0]?.id as string;
  await q("SET search_path = fabriek, public");
  await q("SELECT set_config('fabriek.gebruiker', 'testdata', false)");

  // Accounts en grants komen uit de MES-demo-identiteiten (db/seed_accounts_demo.sql): mes.operator, mes.operator.b t/m g,
  // mes.supervisor(.b), mes.planner enzovoort. De historische PoC-accounts worden niet gebruikt (D103).
  const gebruiker = new Map<string, string>((await q("SELECT id, gebruikersnaam FROM fabriek.gebruiker")).rows.map((r) => [r.gebruikersnaam, r.id]));

  // Eenhedencatalogus (fictief, met SI-factor waar een berekening hem nodig heeft).
  const dim = async (e: number[]) => (await id(`SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=($1,$2,$3,$4,$5,$6,$7)`, e))
    ?? id(`INSERT INTO fabriek.quantity_dimension (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING id`, e);
  const eenheid = new Map<string, string>();
  const maakEenheid = async (soort: string, naamSoort: string, d: number[], semantiek: string, code: string, symbool: string, naam: string, si?: [number, number]) => {
    const kind = await id("INSERT INTO fabriek.quantity_kind (dimension_id, code, name, value_semantics) VALUES ($1,$2,$3,$4) RETURNING id", [await dim(d), soort, naamSoort, semantiek]);
    const u = await id("INSERT INTO fabriek.measurement_unit (quantity_kind_id, code, symbol, name) VALUES ($1,$2,$3,$4) RETURNING id", [kind, code, symbool, naam]);
    if (si) await q(`INSERT INTO fabriek.measurement_unit_coherent_factor (unit_id, revision, factor_numerator, factor_denominator, source_reference, created_by)
                     VALUES ($1, 1, $2, $3, 'Fictief: SI-definitie', $4)`, [u, si[0], si[1], gebruiker.get("mes.engineer")]);
    eenheid.set(symbool, u);
    return u;
  };
  await maakEenheid("MASSA", "Massa", [0, 1, 0, 0, 0, 0, 0], "ratio", "KG", "kg", "Kilogram", [1, 1]);
  await maakEenheid("DRUK", "Druk", [-1, 1, -2, 0, 0, 0, 0], "ratio", "BAR", "bar", "Bar", [100000, 1]);
  await maakEenheid("TOERENTAL", "Toerental", [0, 0, -1, 0, 0, 0, 0], "ratio", "RPM", "rpm", "Omwentelingen per minuut", [1, 60]);
  await maakEenheid("TEMPERATUUR", "Temperatuur", [0, 0, 0, 0, 1, 0, 0], "absolute", "CEL", "°C", "Graad Celsius");
  await maakEenheid("FRACTIE", "Massafractie", [0, 0, 0, 0, 0, 0, 0], "ratio", "PROC", "%", "Procent", [1, 100]);
  await maakEenheid("DICHTHEID", "Dichtheid", [-3, 1, 0, 0, 0, 0, 0], "ratio", "GL", "g/l", "Gram per liter", [1, 1]);
  await maakEenheid("LENGTE", "Lengte", [1, 0, 0, 0, 0, 0, 0], "ratio", "UM", "µm", "Micrometer", [1, 1000000]);
  await maakEenheid("VISCOSITEIT", "Viscositeit", [-1, 1, -1, 0, 0, 0, 0], "ratio", "MPAS", "mPa·s", "Millipascalseconde", [1, 1000]);
  await maakEenheid("VOLUME", "Volume", [3, 0, 0, 0, 0, 0, 0], "ratio", "L", "l", "Liter", [1, 1000]);

  // Gebied en middelen: één site met een productiehal; acht mengers met capaciteit in kg.
  const ent = await id("INSERT INTO fabriek.equipment_hierarchy (code, name, level) VALUES ('BEDRIJF', 'Fictief bedrijf', 'enterprise') RETURNING id");
  const site = await id("INSERT INTO fabriek.equipment_hierarchy (code, name, level, parent_id) VALUES ('SITE-1', 'Fabriek Noord', 'site', $1) RETURNING id", [ent]);
  const hal = await id("INSERT INTO fabriek.equipment_hierarchy (code, name, level, parent_id) VALUES ('HAL-1', 'Productiehal 1', 'area', $1) RETURNING id", [site]);
  const klasse = await id("INSERT INTO fabriek.equipment_class (code, name) VALUES ('MENGER', 'Menger') RETURNING id");
  const kind = (await q("SELECT quantity_kind_id AS id FROM fabriek.measurement_unit WHERE id = $1", [eenheid.get("kg")])).rows[0].id;
  const capaciteit = await id("INSERT INTO fabriek.equipment_property_definition (code, name, quantity_kind_id, measurement_unit_id) VALUES ('CAP-KG', 'Capaciteit', $1, $2) RETURNING id", [kind, eenheid.get("kg")]);
  const middelen: string[] = [];
  for (let i = 1; i <= 8; i++) {
    const code = `M-${String(i).padStart(2, "0")}`;
    const e = await id("INSERT INTO fabriek.equipment (code, name, hierarchy_id) VALUES ($1, $2, $3) RETURNING id", [code, `Menger ${i}`, hal]);
    await q("INSERT INTO fabriek.equipment_class_assignment (equipment_id, equipment_class_id) VALUES ($1, $2)", [e, klasse]);
    const cap = await id("INSERT INTO fabriek.equipment_capability (equipment_id, property_definition_id) VALUES ($1, $2) RETURNING id", [e, capaciteit]);
    await q("INSERT INTO fabriek.equipment_capability_revision (capability_id, revision, value, created_by, reason) VALUES ($1, 1, $2, $3, 'Fictief: typeplaat')",
      [cap, i <= 4 ? 600 : 1000, gebruiker.get("mes.maintenance")]);
    await q("INSERT INTO fabriek.equipment_capacity (capability_id) VALUES ($1)", [cap]);
    middelen.push(e);
  }

  // D151: drie fictieve verpakkingslijnen; de operator kiest er een bij de lotstap verpakken.
  const verpakker = await id("INSERT INTO fabriek.equipment_class (code, name) VALUES ('VERPAKKER', 'Verpakkingslijn') RETURNING id");
  for (let i = 1; i <= 3; i++) {
    const e = await id("INSERT INTO fabriek.equipment (code, name, hierarchy_id) VALUES ($1, $2, $3) RETURNING id", [`V-0${i}`, `Verpakkingslijn ${i}`, hal]);
    await q("INSERT INTO fabriek.equipment_class_assignment (equipment_id, equipment_class_id) VALUES ($1, $2)", [e, verpakker]);
  }

  // Referentieset (TESTDATA.md §4): product REF-PRD met een korte route en de mengers REF-MIX-1 en REF-MIX-2; REF-MIX-3 en -4 zijn voor SCN-KEUZE, REF-MIX-5 t/m -7 voor SCN-DIRECT (D199).
  const ref = await id("INSERT INTO fabriek.product (code, naam) VALUES ('REF-PRD', 'Referentieproduct') RETURNING id");
  await q(`INSERT INTO fabriek.product_stap (product_id, processtap_id, plek)
           SELECT $1, s.id, r.plek FROM unnest($2::text[]) WITH ORDINALITY AS r(code, plek) JOIN fabriek.processtap s ON s.code = r.code`,
    [ref, ["PS1", "PS3", "PS9", "PS16", "PS18"]]);
  const refMiddelen: string[] = [];
  for (const i of [1, 2, 3, 4, 5, 6, 7]) {
    const e = await id("INSERT INTO fabriek.equipment (code, name, hierarchy_id) VALUES ($1, $2, $3) RETURNING id", [`REF-MIX-${i}`, `Referentiemenger ${i}`, hal]);
    await q("INSERT INTO fabriek.equipment_class_assignment (equipment_id, equipment_class_id) VALUES ($1, $2)", [e, klasse]);
    const cap = await id("INSERT INTO fabriek.equipment_capability (equipment_id, property_definition_id) VALUES ($1, $2) RETURNING id", [e, capaciteit]);
    await q("INSERT INTO fabriek.equipment_capability_revision (capability_id, revision, value, created_by, reason) VALUES ($1, 1, 1000, $2, 'Fictief: typeplaat')",
      [cap, gebruiker.get("mes.maintenance")]);
    await q("INSERT INTO fabriek.equipment_capacity (capability_id) VALUES ($1)", [cap]);
    refMiddelen.push(e);
  }

  // K10 (D196): zonder vastgelegde technische status is een middel onbekend en krijgt het geen nieuw werk. In de fictieve
  // fabriek heeft Maintenance elk middel gecontroleerd; dat gebeurt nooit vanzelf in een echte database.
  await q(`INSERT INTO fabriek.equipment_status_history (equipment_id, revision, status, reason, created_by)
           SELECT id, 1, 'available', 'Fictief: gecontroleerd bij ingebruikname', $1 FROM fabriek.equipment ORDER BY code`, [gebruiker.get("mes.maintenance")]);

  // Kwalificaties: weegtraining voor operators en ploegleiders, geldig vanaf vóór de periode.
  await q("INSERT INTO fabriek.qualification (code, description) VALUES ('weegtraining', 'Fictief: wegen en registreren') ON CONFLICT DO NOTHING");
  for (const naam of [...OPERATORS, ...PLOEGLEIDERS])
    await q("INSERT INTO fabriek.personnel_qualification (user_id, qualification_code, valid_from) VALUES ($1, 'weegtraining', $2)",
      [gebruiker.get(naam), new Date(beginSim.getTime() - 30 * 86400e3)]);

  // Afzonderlijke demonstratiekwalificatie, geen eis van de productierecepten.
  // Een eigenaarfixture, zoals de bestaande kwalificaties; geen operationele toekenning suggereren.
  await q("INSERT INTO fabriek.qualification (code, description) VALUES ('scn-herhaling', 'Fictief: periodieke herhalingstraining') ON CONFLICT DO NOTHING");
  await q("INSERT INTO fabriek.personnel_qualification (user_id, qualification_code, valid_from, valid_until) VALUES ($1, 'scn-herhaling', $2, $3)",
    [gebruiker.get("mes.operator.g"), new Date(beginSim.getTime() - 30 * 86400e3), new Date(beginSim.getTime() + 97 * 86400e3)]);
  return { gebruiker, operators: OPERATORS, eenheid, hal, menger: { klasse, capaciteit, middelen }, verpakker: { klasse: verpakker }, referentie: { middelen: refMiddelen.slice(0, 2), choice: refMiddelen.slice(2, 4), direct: refMiddelen.slice(4) } };
}

// Stamgegevens als eigenaarfixture (#151): accounts met MES-rol, eenhedencatalogus, gebied en middelen,
// kwalificaties. Alleen wat geen eigen API-pad heeft of buiten de rollen valt (zie docs/mes/TESTDATA.md §2).
import type { Kern } from "./kern.js";

export interface Stam {
  gebruiker: Map<string, string>; // gebruikersnaam -> id
  operators: string[]; // accounts van operators op de vloer
  eenheid: Map<string, string>; // symbool -> catalogus-id
  hal: string; // gebied (hiërarchie)
  menger: { klasse: string; capaciteit: string; middelen: string[] };
}

const OPERATORS = ["a", "b", "c", "d", "e", "f", "g", "h"];

export async function maakStam(k: Kern, beginSim: Date): Promise<Stam> {
  const q = (sql: string, args: unknown[] = []) => k.eigenaar.query(sql, args);
  const id = async (sql: string, args: unknown[] = []) => (await q(sql, args)).rows[0]?.id as string;
  await q("SET search_path = fabriek, public");
  await q("SELECT set_config('fabriek.gebruiker', 'testdata', false)");

  // Accounts: operator.a t/m h met MES-rol operator, gekoppeld aan Operator A t/m H; de ploegleiders met MES-rol.
  for (const l of OPERATORS) {
    const naam = `operator.${l}`;
    await q(`INSERT INTO fabriek.gebruiker (gebruikersnaam, rol, wachtwoord_hash)
             SELECT $1, 'operator', fabriek.wachtwoord_hash('demo') WHERE NOT EXISTS (SELECT 1 FROM fabriek.gebruiker WHERE gebruikersnaam = $1)`, [naam]);
    await q(`UPDATE fabriek.operator SET gebruiker_id = (SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam = $1)
              WHERE naam = $2 AND gebruiker_id IS NULL`, [naam, `Operator ${l.toUpperCase()}`]);
  }
  for (const [naam, rol] of [...OPERATORS.map((l) => [`operator.${l}`, "operator"]), ["ploegleider1", "shift_supervisor"], ["ploegleider2", "shift_supervisor"],
    ["ploegleider1", "operator"], ["ploegleider2", "operator"]]) {
    await q(`INSERT INTO fabriek.authorization_grant (user_id, role_code) SELECT id, $2 FROM fabriek.gebruiker g WHERE gebruikersnaam = $1
             AND NOT EXISTS (SELECT 1 FROM fabriek.authorization_grant a WHERE a.user_id = g.id AND a.role_code = $2)`, [naam, rol]);
  }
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

  // Kwalificaties: weegtraining voor de operators (Operator H nog niet), geldig vanaf vóór de periode.
  await q("INSERT INTO fabriek.qualification (code, description) VALUES ('weegtraining', 'Fictief: wegen en registreren') ON CONFLICT DO NOTHING");
  for (const l of OPERATORS.filter((l) => l !== "h").concat(["ploegleider1", "ploegleider2"].map((x) => x))) {
    const naam = l.length === 1 ? `operator.${l}` : l;
    await q("INSERT INTO fabriek.personnel_qualification (user_id, qualification_code, valid_from) VALUES ($1, 'weegtraining', $2)",
      [gebruiker.get(naam), new Date(beginSim.getTime() - 30 * 86400e3)]);
  }

  return { gebruiker, operators: OPERATORS.map((l) => `operator.${l}`), eenheid, hal, menger: { klasse, capaciteit, middelen } };
}

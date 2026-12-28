import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Materialen uit het recept in de uitvoering (WP5.4, D149), op de vaste testdata (tools/pakket/testdata.sql).
// Het recept bepaalt per receptfase welk materiaal en hoeveel; de operator legt de gekoppelde grondstof vast
// met partij en werkelijke hoeveelheid. Een vreemde grondstof, een ontbrekende hoeveelheid en completion zonder
// grondstof worden geweigerd; de vrijgave blokkeert een materiaal zonder grondstof.
// Gebruik: node e2e/materialen.mjs   (start zelf de API op poort 3474)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-materialen";
const BASIS = "http://localhost:3474";
mkdirSync(SHOTS, { recursive: true });

let failures = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) failures++;
};
const db = new pg.Client({ connectionString: DB });
await db.connect();
const q = async (sql, p = []) => (await db.query(sql, p)).rows;

const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3474", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`)).ok) break; } catch {}
  await new Promise((r) => setTimeout(r, 250));
}

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); failures++; });
const shot = (naam) => (naam === "fout" || process.env.MES_SCREENSHOTS === "review") ? page.screenshot({ path: `${SHOTS}/${naam}.png`, fullPage: true }) : Promise.resolve();
const login = async (naam) => {
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill(naam);
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
};

try {
  console.log("\nTestdata: materialen in het recept en in de Control Recipes (D149)");
  const [cat] = await q(`SELECT count(*)::int AS n FROM fabriek.material_definition WHERE raw_material_id IS NOT NULL`);
  check("Elke actieve grondstof heeft een materiaal met expliciete koppeling", cat.n === 3, JSON.stringify(cat));
  const schaal = await q(`SELECT code, scaling, quantity::float8 AS q FROM fabriek.control_recipe_material WHERE code NOT LIKE '%-LOT' GROUP BY 1,2,3 ORDER BY 1,2`);
  // GS-A staat er twee keer: gewoon meeschalend, en in REF-RECEPT met de berekende hoeveelheid DOSERING (D197).
  check("Kilogrammen schalen met de batch, de hulpstof is vast", JSON.stringify(schaal.map((x) => [x.code, x.scaling, x.q]))
    === JSON.stringify([["GS-A", "linear", 120], ["GS-A", "rule", 120], ["GS-B", "linear", 120], ["HS-C", "fixed", 2]]), JSON.stringify(schaal));
  const [zonder] = await q(`SELECT count(*)::int AS n FROM fabriek.grondstof_gebruik u JOIN fabriek.control_recipe_execution_link l ON l.stapregistratie_id = u.stapregistratie_id
      WHERE u.hoeveelheid IS NULL`);
  check("Bij receptmaterialen is elke hoeveelheid ingevuld", zonder.n === 0, JSON.stringify(zonder));

  console.log("\nTestdata: materialen in lotfasen (D151)");
  const lotQuantities = await q(`SELECT q->>'code' AS code, (q->>'quantity')::float8 AS qty, (q->>'actual')::float8 AS actual,
      (q->>'reference')::float8 AS reference FROM fabriek.lot_contract_snapshot s
      JOIN fabriek.lot n ON n.id = s.lot_id AND n.direct_product_id IS NULL -- lots zonder batches: direct-lot.mjs
      CROSS JOIN LATERAL jsonb_array_elements(s.evidence->'candidate'->'material_quantities') q`);
  check("Elk lot heeft bevroren hoeveelheden voor de lotmaterialen", lotQuantities.length > 0
    && lotQuantities.every((x) => Math.abs(x.qty - (x.code === "HS-C-LOT" ? 3 : 2) * x.actual / x.reference) < 1e-6), JSON.stringify(lotQuantities.slice(0, 3)));
  const [lotUse] = await q(`SELECT count(*)::int AS n FROM fabriek.grondstof_gebruik u JOIN fabriek.stapregistratie r ON r.id = u.stapregistratie_id
      WHERE r.lot_id IS NOT NULL AND u.hoeveelheid IS NOT NULL`);
  check("Bij de lotvorming zijn de lotmaterialen vastgelegd", lotUse.n >= 2, JSON.stringify(lotUse));

  console.log("\nDatabase: grondstof volgens de receptfase (transactie zonder blijvende wijziging)");
  await db.query("BEGIN");
  try {
    await db.query("SET LOCAL search_path = fabriek, public");
    const [ctx] = (await db.query(`SELECT b.id AS batch, b.product_id,
        (SELECT o.id FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id WHERE g.gebruikersnaam = 'mes.operator' LIMIT 1) AS op,
        (SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.quality.approver') AS kwaliteit,
        (SELECT id FROM pc ORDER BY naam LIMIT 1) AS pc,
        (SELECT id FROM grondstof WHERE code = 'GS-A') AS gs_a, (SELECT id FROM grondstof WHERE code = 'GS-B') AS gs_b
      FROM batch b JOIN stapregistratie r ON r.batch_id = b.id JOIN processtap s ON s.id = r.processtap_id
      JOIN control_recipe_execution_link l ON l.stapregistratie_id = r.id
     WHERE s.code = 'PS3' AND r.status = 'afgerond' AND b.status = 'in_productie' ORDER BY b.batchnummer LIMIT 1`)).rows;
    check("De testdata bevat een batch met Control Recipe na PS3", !!ctx);
    const refusal = async (sql, args) => { await db.query("SAVEPOINT p"); try { await db.query(sql, args); return ""; }
      catch (e) { return e.message; } finally { await db.query("ROLLBACK TO SAVEPOINT p"); } };
    await db.query("INSERT INTO herbewerking(batch_id,processtap_id,reden,aangemaakt_door) SELECT $1,id,'fictief',$2 FROM processtap WHERE code='PS3'", [ctx.batch, ctx.kwaliteit]);
    const reg = (await db.query("SELECT start_stap('PS3',$1,NULL,$2,$3) AS id", [ctx.batch, ctx.pc, ctx.op])).rows[0].id;
    const mat = (await db.query("SELECT control_recipe_registration_materials($1) AS m", [reg])).rows[0].m;
    check("De receptfase PS3 schrijft 120 kg MAT-GS-B voor", mat.governed && mat.materials.length === 1
      && mat.materials[0].material_code === "MAT-GS-B" && Number(mat.materials[0].quantity) === 120, JSON.stringify(mat));
    const gebruik = "INSERT INTO grondstof_gebruik(stapregistratie_id,grondstof_id,partij,hoeveelheid,ingevoerd_door) VALUES ($1,$2,'LEV-FICTIEF-1',$3,$4)";
    check("Een grondstof die niet bij de receptfase hoort, wordt geweigerd",
      /hoort niet bij deze receptstap/.test(await refusal(gebruik, [reg, ctx.gs_a, 120, ctx.op])));
    check("Zonder hoeveelheid wordt de grondstof geweigerd",
      /Vul de gebruikte hoeveelheid in/.test(await refusal(gebruik, [reg, ctx.gs_b, null, ctx.op])));
    await db.query(`INSERT INTO waarde(stapregistratie_id,veld_id,setting,gemeten,ingevoerd_door)
      SELECT $1,v.id,CASE WHEN v.soort='procesparameter' THEN 80 END,80,$2
        FROM veld v JOIN processtap s ON s.id=v.processtap_id WHERE s.code='PS3' AND v.gemeten_door='productie' AND v.actief AND v.verplicht`, [reg, ctx.op]);
    const completion = await refusal("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc]);
    check("Afronden zonder de receptgrondstof wordt geweigerd", /Nog niet ingevuld: .*grondstof GS-B/.test(completion), completion);
    await db.query(gebruik, [reg, ctx.gs_b, 119.4, ctx.op]);
    const done = await refusal("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc]);
    check("Met partij en hoeveelheid kan de stap worden afgerond", done === "", done);

    console.log("\nDatabase: vrijgaveblokkades voor materialen");
    const [ver] = (await db.query(`SELECT v.id, f.id AS formule, ph.id AS fase, lot.id AS lotfase, mu.id AS kg
        FROM master_recipe m JOIN master_recipe_version v ON v.master_recipe_id = m.id AND v.lifecycle_status = 'released'
        JOIN recipe_formula f ON f.recipe_version_id = v.id
        JOIN recipe_procedural_element ph ON ph.recipe_version_id = v.id AND ph.code = 'PS1'
        JOIN recipe_procedural_element lot ON lot.recipe_version_id = v.id AND lot.code = 'PS16'
        JOIN measurement_unit mu ON mu.symbol = 'kg'
       WHERE m.code = 'MR-PRD-A' ORDER BY v.revision DESC LIMIT 1`)).rows;
    const blokkades = async () => (await db.query("SELECT code FROM recipe_release_blockers($1) ORDER BY 1", [ver.id])).rows.map((x) => x.code);
    check("Het vrijgegeven recept heeft geen materiaalblokkade", !(await blokkades()).some((c) => /material/.test(c)), (await blokkades()).join(","));
    await db.query("SET LOCAL session_replication_role = replica");
    const def = (await db.query("INSERT INTO material_definition(code) VALUES ('E2E-ZONDER-GRONDSTOF') RETURNING id")).rows[0].id;
    const mv = (await db.query(`INSERT INTO material_definition_version(material_definition_id,revision,name,unit,measurement_unit_id,created_by)
      VALUES ($1,1,'Fictief zonder grondstof','kg',$2,(SELECT id FROM gebruiker WHERE gebruikersnaam='mes.engineer')) RETURNING id`, [def, ver.kg])).rows[0].id;
    await db.query(`INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id)
      VALUES ($1,$2,$3,$4,'E2E-LOS','input',5,'kg','fixed',$5),($1,$2,$6,(SELECT version_id FROM (SELECT v.id AS version_id FROM material_definition_version v
        JOIN material_definition d ON d.id=v.material_definition_id WHERE d.code='MAT-GS-A') x),'E2E-LOT','input',5,'kg','linear',$5)`,
      [ver.id, ver.formule, ver.fase, mv, ver.kg, ver.lotfase]);
    await db.query("SET LOCAL session_replication_role = origin");
    const nu = await blokkades();
    check("Een materiaal zonder grondstof in een uitvoerbare fase blokkeert de vrijgave", nu.includes("material_not_registrable"), nu.join(","));
    check("Een schalend materiaal in een lotfase blokkeert de vrijgave", nu.includes("lot_material_scaling_unsupported"), nu.join(","));
    check("Een lotmateriaal zonder lotgrondslag blokkeert de vrijgave", nu.includes("lot_material_scale_missing"), nu.join(","));

    // D184 (H2, bevinding 62): een materiaal dat de operator niet ziet of niet eenduidig kan vastleggen, houdt de vrijgave tegen.
    const materialCase = async (change, args = []) => {
      await db.query("SAVEPOINT material_case");
      await db.query("SET LOCAL session_replication_role = replica");
      await db.query("DELETE FROM recipe_material_requirement WHERE recipe_version_id = $1 AND code LIKE 'E2E-%'", [ver.id]);
      await db.query(change, args);
      const rows = (await db.query("SELECT code, detail FROM recipe_release_blockers($1) WHERE code LIKE 'material%' ORDER BY code", [ver.id])).rows;
      await db.query("ROLLBACK TO SAVEPOINT material_case");
      return rows.map((row) => `${row.code}: ${row.detail}`).join(" | ");
    };
    const addMaterial = `INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id)
      SELECT $1,$2,$3::uuid,v.id,'E2E-EXTRA',$5,40,'kg','linear',$4 FROM material_definition_version v JOIN material_definition d ON d.id=v.material_definition_id WHERE d.code='MAT-GS-A'`;
    const [parent] = (await db.query("SELECT parent_id AS id FROM recipe_procedural_element WHERE id = $1", [ver.fase])).rows;
    const clean = await materialCase("SELECT 1");
    check("D184 het recept uit de testdata heeft geen van deze blokkades", clean === "", clean);
    const loose = await materialCase(addMaterial, [ver.id, ver.formule, null, ver.kg, "input"]);
    check("D184 een ingaand materiaal zonder receptfase blokkeert de vrijgave", loose.startsWith("material_without_phase: Materiaal E2E-EXTRA hoort bij geen receptfase"), loose);
    const above = await materialCase(addMaterial, [ver.id, ver.formule, parent.id, ver.kg, "input"]);
    check("D184 een ingaand materiaal op een bewerking boven de receptfase blokkeert de vrijgave", above.startsWith("material_without_phase:"), above);
    const product = await materialCase(addMaterial, [ver.id, ver.formule, null, ver.kg, "output"]);
    check("D184 een uitgaand product zonder receptfase blijft toegestaan", product === "", product);
    const twice = await materialCase(addMaterial, [ver.id, ver.formule, ver.fase, ver.kg, "input"]);
    check("D184 hetzelfde materiaal twee keer in één receptfase blokkeert de vrijgave één keer", /^material_repeated_in_phase: Materiaal \S+ staat meer dan eens in receptfase PS1;[^|]*$/.test(twice), twice);
    const elsewhere = await materialCase(addMaterial, [ver.id, ver.formule, (await db.query("SELECT id FROM recipe_procedural_element WHERE recipe_version_id=$1 AND code='PS2'", [ver.id])).rows[0].id, ver.kg, "input"]);
    check("D184 hetzelfde materiaal in een andere receptfase mag", elsewhere === "", elsewhere);
    const unit = await materialCase("UPDATE grondstof SET eenheid = 'g' WHERE code = 'GS-A'");
    check("D184 een recept in kg met een grondstof in g blokkeert de vrijgave", unit.includes("material_unit_mismatch: Materiaal GS-A staat in kg, maar grondstof GS-A wordt vastgelegd in g"), unit);
  } finally {
    await db.query("ROLLBACK");
  }

  console.log("\nProcess Engineering: materiaal met gekoppelde grondstof");
  await login("mes.engineer");
  await page.locator(".startpagina").waitFor();
  await page.goto(`${BASIS}/portaal/#/engineering/materialen`);
  await page.getByRole("heading", { name: "MAT-GS-A — Grondstof A" }).waitFor();
  const blok = await page.locator("section.blok").filter({ has: page.getByRole("heading", { name: "MAT-GS-A — Grondstof A" }) }).innerText();
  check("Het materiaal toont zijn grondstof", blok.includes("grondstof GS-A — Grondstof A") && !/[0-9a-f]{8}-[0-9a-f]{4}-/.test(blok), blok.slice(0, 300));
  const keuzes = await page.getByLabel("Gekoppelde grondstof").evaluate((s) => [...s.options].map((o) => o.textContent));
  check("Een al gekoppelde grondstof is niet opnieuw te kiezen", keuzes[0] === "Geen" && !keuzes.some((k) => /^(GS-A|GS-B|HS-C) /.test(k)), keuzes.join("|") || "geen opties");
  await page.getByRole("button", { name: "Afmelden", exact: true }).first().click();
  await page.getByLabel("Gebruikersnaam").waitFor();

  console.log("\nInvoerscherm: grondstof met de receptmaat");
  const [reg] = await q(`SELECT r.id FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id = r.processtap_id
      JOIN fabriek.control_recipe_execution_link l ON l.stapregistratie_id = r.id
     WHERE s.code = 'PS1' AND r.status = 'afgerond' ORDER BY r.gestart_op DESC LIMIT 1`);
  await login("mes.supervisor");
  await page.locator(".startpagina").waitFor();
  await page.locator(".starttegel-invoer").click();
  const pc = page.getByRole("button", { name: /^PC-/ }).first();
  const stepHeading = page.getByRole("heading", { name: "Kies een stap" });
  await Promise.race([pc.waitFor(), stepHeading.waitFor()]);
  if (await pc.isVisible()) await pc.click();
  await stepHeading.waitFor();
  await page.goto(`${BASIS}/invoer/#/reg/${reg.id}`);
  const row = page.locator('.veld-grondstof[data-code="GS-A"]');
  await row.waitFor();
  const text = await row.innerText();
  check("De grondstofregel toont de receptmaat", text.includes("Recept: 120 kg") && (await page.locator(".step-facts").textContent()).includes("materiaal MAT-GS-A, revisie 1"), text);
  check("De gebruikte hoeveelheid staat erbij", /LEV-GS-A-[\s\S]*1\d\d([.,]\d)? kg/.test(text), text);
  await shot("01-grondstof-recept");
  await page.getByRole("button", { name: "Afmelden", exact: true }).first().click();

  // D185 (H2, bevinding 86): een grens geldt alleen als een engineer hem bewust in het recept heeft vastgelegd.
  console.log("\nD185: grenzen per meetveld in het recept");
  const call = async (method, path, token, body) => {
    const r = await fetch(BASIS + path, { method, headers: { ...(token ? { authorization: `Bearer ${token}` } : {}), ...(body ? { "content-type": "application/json" } : {}) },
      ...(body ? { body: JSON.stringify(body) } : {}) });
    const data = await r.json().catch(() => null);
    if (!r.ok) throw new Error(`${method} ${path}: ${r.status} ${JSON.stringify(data)}`);
    return data;
  };
  const session = async (name, pcName) => (await call("POST", "/auth/login", null, { gebruikersnaam: name, wachtwoord: "demo", ...(pcName ? { pc: pcName } : {}) })).token;
  const [source] = await q(`SELECT v.id, v.change_no, r.product_id FROM fabriek.master_recipe_version v JOIN fabriek.master_recipe r ON r.id = v.master_recipe_id
     WHERE r.code = 'MR-PRD-A' ORDER BY v.revision DESC LIMIT 1`);
  const engineer = await session("mes.engineer");
  const draft = (await call("POST", `/recipes/versions/${source.id}/copy`, engineer, { expected_change_no: source.change_no, new_code: "E2E-GRENZEN", name: "Grenzen", description: "Fictief" })).id;
  const base = `/recipes/versions/${draft}`;
  const bindings = () => call("GET", `${base}/execution-bindings`, engineer);
  const blockers = async () => (await call("GET", `${base}/release-validation`, engineer)).blockers.filter((b) => b.code === "field_limit_missing").map((b) => b.detail);
  const state = await bindings();
  const field = state.fields.find((f) => f.code === "S1.2");
  check("Een kopie neemt alle vastgelegde grenzen mee, ook meeschalende", state.field_limits.length > 10 && state.field_limits.every((x) => x.state !== "missing")
    && (await call("GET", `${base}/content`, engineer)).parameter_limits.some((l) => l.scaling === "linear") && (await blockers()).length === 0, JSON.stringify(state.field_limits.map((x) => x.state)));
  const bound = state.parameter_bindings.find((b) => b.veld_id === field.id);
  const content = await call("GET", `${base}/content`, engineer);
  const limit = content.parameter_limits.find((l) => l.parameter_id === bound.parameter_id);
  await call("DELETE", `${base}/content/parameter-limits/${limit.id}?expected_change_no=${content.change_no}`, engineer);
  const missing = await blockers();
  check("Zonder keuze blokkeert de vrijgave, met de naam van het meetveld", missing.length === 1 && missing[0].includes("S1.2"), missing.join("|"));

  await login("mes.engineer");
  await page.locator(".startpagina").waitFor();
  await page.goto(`${BASIS}/portaal/#/engineering/recepten`);
  await page.getByLabel("Product", { exact: true }).selectOption(source.product_id);
  const card = page.locator("section.blok").filter({ has: page.getByRole("heading", { name: "E2E-GRENZEN", exact: true }) });
  await card.getByText(/^Revisie 1 — Grenzen/).click();
  await card.getByRole("button", { name: "Receptinhoud laden / vernieuwen", exact: true }).click();
  await card.locator("details[data-record-key='section:parameters'] > summary").click();
  const line = card.locator("[data-field='S1.2']");
  await line.waitFor();
  const pane = await card.locator("details[data-record-key='section:parameters']").innerText();
  check("Het recept wijst het meetveld zonder grens aan", pane.includes("1 meetveld zonder vastgelegde grens") && (await line.innerText()).includes("nog geen keuze gemaakt"), pane.slice(0, 300));
  await shot("02-grens-ontbreekt");
  await line.getByText("Grens kiezen voor S1.2").click();
  const how = line.getByLabel(/^Grens/).first();
  const options = await how.evaluate((x) => [...x.options].map((o) => o.textContent));
  check("De stapgrens is een voorstel naast eigen grens en geen grens", options.includes("Stapgrens overnemen (380 tot 440 kg)") && options.includes("Eigen grens vastleggen") && options.includes("Bewust geen grens"), options.join("|"));
  await how.selectOption("none");
  await line.getByLabel("Waarom geen grens").fill("Fictief: alleen ter informatie");
  await line.getByRole("button", { name: "Vastleggen" }).click();
  await card.locator("[data-field='S1.2'][data-limit-state='stated_none']").waitFor();
  check("Bewust geen grens staat er met de reden", (await line.innerText()).includes("bewust geen grens: Fictief: alleen ter informatie"), await line.innerText());
  const again = (await call("POST", `/recipes/versions/${draft}/copy`, engineer, { expected_change_no: (await bindings()).change_no, new_code: "E2E-GRENZEN-2", name: "Kopie", description: "Fictief" })).id;
  const copied = (await call("GET", `/recipes/versions/${again}/content`, engineer)).parameters.map((p) => p.no_limit_reason).filter(Boolean);
  check("Een kopie neemt ook 'geen grens' met de reden mee", copied.length === 1 && copied[0] === "Fictief: alleen ter informatie", JSON.stringify(copied));
  await line.getByText("Grens kiezen voor S1.2").click();
  await how.selectOption("own");
  await line.getByLabel("Ondergrens").fill("380");
  await line.getByLabel("Bovengrens").fill("440");
  await line.getByLabel(/^Schaling/).selectOption("linear");
  await line.getByRole("button", { name: "Vastleggen" }).click();
  await card.locator("[data-field='S1.2'][data-limit-state='limit']").waitFor();
  check("Een eigen meeschalende grens staat er en vervangt de reden", (await line.innerText()).includes("procesgrens 380 tot 440 kg, schaalt mee") && (await blockers()).length === 0, await line.innerText());
  await shot("03-grens-vastgelegd");
  await page.getByRole("button", { name: "Afmelden", exact: true }).first().click();

  console.log("\nD185: een batch van 800 kg krijgt de grenzen van 800 kg");
  const planner = await session("mes.planner"), supervisor = await session("mes.supervisor");
  const [r] = await q(`SELECT l.id AS release, l.recipe_version_id AS version, rec.product_id FROM fabriek.recipe_release l JOIN fabriek.master_recipe rec ON rec.id = l.master_recipe_id
     JOIN fabriek.master_recipe_version v ON v.id = l.recipe_version_id AND v.lifecycle_status = 'released' WHERE rec.code = 'MR-PRD-A' ORDER BY l.effective_from DESC LIMIT 1`);
  // D187 (bevinding 18): de gemeten duur bij het plannen komt uit voltooide batches zonder herbewerking.
  const refs = await call("GET", `/work-planning/references/${r.product_id}`, planner);
  const minutes = (await q(`SELECT extract(epoch FROM max(s.afgerond_op)-min(s.gestart_op))::float8/60 AS m FROM fabriek.job_order j JOIN fabriek.stapregistratie s ON s.batch_id=j.batch_id
     WHERE j.recipe_release_id=$1 AND j.status='completed' AND NOT EXISTS (SELECT 1 FROM fabriek.herbewerking h WHERE h.batch_id=j.batch_id) GROUP BY j.id ORDER BY 1`, [r.release])).map((x) => x.m);
  const middle = minutes.length % 2 ? minutes[(minutes.length - 1) / 2] : (minutes[minutes.length / 2 - 1] + minutes[minutes.length / 2]) / 2;
  const known = refs.releases.find((x) => x.id === r.release).measured_duration;
  check("D187 gemeten duur gelijk aan de voltooide batches", minutes.length > 0 && known?.batches === minutes.length && Math.abs(known.median_minutes - middle) <= 1, `${JSON.stringify(known)} ${minutes.length} ${middle}`);
  const one = async (sql, args = []) => (await q(sql, args))[0].id;
  const kg = await one("SELECT id FROM fabriek.measurement_unit WHERE code = 'KG'");
  const day = (h) => new Date(Date.now() + h * 3600e3).toISOString();
  const plan = (path, body, token = planner) => call("POST", `/work-planning${path}`, token, body);
  const order = await plan("/orders", { product_id: r.product_id, requested_quantity: "800", measurement_unit_id: kg, due_at: day(72), priority: 5, external_reference: "E2E-800", description: "Fictieve batch van 800 kg" });
  await plan(`/orders/${order.id}/release`, { expected_change_no: 0 });
  const wr = await plan("/requests", { production_order_id: order.id, hierarchy_id: await one("SELECT id FROM fabriek.equipment_hierarchy WHERE code = 'HAL-1'"), norm_recipe_release_id: r.release, nominal_batch_count: 4, description: "Fictief" });
  const job = await plan("/jobs", { work_request_id: wr.id, recipe_release_id: r.release, planned_quantity: "800", measurement_unit_id: kg, planned_start: day(400), planned_end: day(406), sequence: 1 });
  const eq = await plan(`/jobs/${job.id}/equipment`, { expected_change_no: job.change_no, requirement_id: await one("SELECT id FROM fabriek.recipe_equipment_requirement WHERE recipe_version_id = $1 AND code = 'MENGER'", [r.version]),
    equipment_id: await one("SELECT id FROM fabriek.equipment WHERE code = 'M-08'") });
  await plan(`/jobs/${job.id}/personnel`, { expected_change_no: eq.change_no, requirement_id: await one("SELECT id FROM fabriek.recipe_personnel_requirement WHERE recipe_version_id = $1 AND code = 'WEGER'", [r.version]),
    user_id: await one("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam = 'mes.operator'") });
  const out = await plan("/releases", { request_id: crypto.randomUUID(), job_order_ids: [job.id], expected_released_ids: [job.id], rush: false, reason: null, valid_until: null, password: "demo" }, supervisor);
  const batch = out.items[0].batchnummer;
  // D201: werk van een latere dag start nog niet. De menger is nu bezet, dus naar voren halen kan niet;
  // de proef zet de plandag alleen voor deze start op vandaag en daarna terug (latere proeven gebruiken dezelfde database).
  const setDay = async (sql) => { await q("SET session_replication_role = replica"); await q(`UPDATE fabriek.batch b SET geplande_dag = ${sql} WHERE batchnummer = $1`, [batch]); await q("SET session_replication_role = DEFAULT"); };
  await setDay("current_date");
  const operator = await session("mes.operator", "PC-01");
  const started = await call("POST", "/registraties", operator, { stapcode: "PS1", batchnummer: batch });
  await setDay("(SELECT (j.planned_start AT TIME ZONE fabriek.fabriekstijdzone())::date FROM fabriek.job_order j WHERE j.batch_id = b.id)");
  const weight = (await call("GET", `/registraties/${started.id}`, operator)).velden.find((f) => f.code === "S1.2");
  check("De operator krijgt 760 tot 880 kg, niet de stapgrens 380 tot 440", weight.grens_min === 760 && weight.grens_max === 880 && weight.recept?.procesgrens_min === 760, JSON.stringify(weight));
  await call("POST", `/registraties/${started.id}/waarden`, operator, { waarden: [{ id: crypto.randomUUID(), veldcode: "S1.2", setting: null, gemeten: 800 }] });
  const [measured] = await q(`SELECT w.markering, w.grens_min::float8 AS min, w.grens_max::float8 AS max FROM fabriek.waarde w JOIN fabriek.veld v ON v.id = w.veld_id WHERE w.stapregistratie_id = $1 AND v.code = 'S1.2'`, [started.id]);
  check("800 kg is binnen de grenzen", measured?.markering === "ok" && measured.min === 760 && measured.max === 880, JSON.stringify(measured));
} catch (e) {
  console.log("  AFGEBROKEN", e.message);
  await shot("fout").catch(() => {});
  failures++;
} finally {
  if (failures > 0) await page.screenshot({ path: `${SHOTS}/fout-eind.png` }).catch(() => {});
  await browser.close();
  await db.end();
  await stopApi();
}
console.log(failures ? `\n${failures} fout(en)` : "\nAlles geslaagd");
process.exit(failures ? 1 : 0);

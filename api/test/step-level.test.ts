// D161/D200 (K7-A): het recept bepaalt per receptfase of een stap per batch of per lot loopt. Eigen verse database; alleen fictieve gegevens.
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { api, nieuwId, sessie, startKern, stopKern, type Kern } from "../../tools/testdata/kern.js";
import { maakStam, type Stam } from "../../tools/testdata/stam.js";
import { formLevelLot, levelDraft, levelProduct, levelRecipe, planLevelLot, runLevelStep, type LevelRecipe } from "../../tools/testdata/levels.js";

const DB_URL = process.env.TEST_DATABASE_URL!, APP_URL = process.env.TEST_APP_DATABASE_URL!;
let k: Kern, stam: Stam, recipe: LevelRecipe, work: Awaited<ReturnType<typeof planLevelLot>>, lot: string;
const one = async (sql: string, args: unknown[] = []) => (await k.eigenaar.query(sql, args)).rows[0];
const refused = (method: string, path: string, token: string, body: object, status: number[]) => api(k, method, path, token, body, status);
const waiting = async (step: string) => (await api(k, "GET", `/werkvoorraad/${step}`, await sessie(k, "mes.supervisor"))).wachtend.map((x: any) => `${x.soort} ${x.nummer}`);

before(async () => {
  if (!DB_URL || !APP_URL || DB_URL === APP_URL) throw new Error("Stel TEST_DATABASE_URL en TEST_APP_DATABASE_URL apart in (D24, #153)");
  const { default: pg } = await import("pg");
  const setup = new pg.Pool({ connectionString: DB_URL, options: "-c search_path=public" });
  for (const f of ["schema.sql", "rechten.sql", "seed_config.sql", "seed_accounts_demo.sql"]) await setup.query(readFileSync(new URL(`../../db/${f}`, import.meta.url), "utf8"));
  await setup.end();
  k = await startKern(DB_URL, APP_URL);
  stam = await maakStam(k, new Date());
});
after(async () => { if (k) await stopKern(k); });

test("K7-A: de engineer kiest per receptfase batch of lot, met bewaking van volgorde en grondslagen", async () => {
  const product = await levelProduct(k), d = await levelDraft(k, stam, product, "REF-NIV-PROEF");
  const blockers = async () => (await k.eigenaar.query("SELECT code FROM fabriek.recipe_release_blockers($1)", [d.version])).rows.map(r => r.code).filter(c => c !== "missing_moc");
  const set = (step: string, level: string, expect?: number[]) => d.call("PUT", `/execution-bindings/steps/${d.binding[step]}/level`, { execution_level: level }, expect);
  assert.deepEqual(await blockers(), []);
  // Het voorstel bij koppelen is de instelling van de stap; het recept wijkt er hier bewust van af.
  const list = await api(k, "GET", d.base + "/execution-bindings", await sessie(k, "mes.engineer"));
  assert.deepEqual(list.route_steps.map((s: any) => [s.code, s.default_level, s.forms_lot]).filter((s: any) => ["PS9", "PS16", "PS17"].includes(s[0])), [["PS9", "batch", false], ["PS16", "lot", true], ["PS17", "lot", false]]);
  await set("PS16", "batch", [409, 422]);
  // Een fase per batch na de vorming kan niet; de grondslagen van PS9 zijn weg als hij per batch loopt en komen niet stil terug.
  await set("PS9", "batch");
  assert.ok((await blockers()).includes("batch_phase_after_lot"));
  await set("PS9", "lot");
  assert.ok((await blockers()).includes("lot_parameter_scale_missing"));
  // Een fase per lot vóór de vorming kan ook niet.
  await set("PS17", "lot");
  assert.ok((await blockers()).some(c => /^lot_/.test(c)));
  await refused("PUT", `${d.base}/execution-bindings/steps/${d.binding.PS17}/level`, await sessie(k, "mes.operator"), { expected_change_no: d.change(), execution_level: "batch" }, [403]);
  recipe = await levelRecipe(k, stam, product, new Date(Date.now() + 1500));
  await assert.rejects(k.eigenaar.query("UPDATE fabriek.recipe_step_binding SET execution_level='lot' WHERE recipe_version_id=$1", [recipe.version]), /vrijgegeven|bevroren|concept|onveranderlijk/i);
  await new Promise(r => setTimeout(r, 1700));
});

test("K7-A: een lotstap uit Beheer loopt hier per batch, met werklijst en werkpakket", async () => {
  work = await planLevelLot(k, stam, recipe, new Date(Date.now() + 3000), "PROEF-NIV");
  const operator = await sessie(k, "mes.operator", "PC-17"), [a, b] = work.batches;
  assert.deepEqual((await waiting("PS1")).sort(), [`batch ${a}`, `batch ${b}`]);
  await refused("POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS17", batchnummer: a }, [409, 422]);
  await runLevelStep(k, "PS1", { batchnummer: a });
  assert.deepEqual(await waiting("PS17"), [`batch ${a}`]);
  const pack = await api(k, "GET", "/werkvoorraad/werkpakket", operator);
  assert.deepEqual(pack.batches.find((x: any) => x.batchnummer === a).ready_steps, ["PS17"]);
  // PS9 hoort in dit recept bij het lot.
  const early = await refused("POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS9", batchnummer: a }, [409, 422]);
  assert.match(early.fout, /per lot/);
  const reg = await runLevelStep(k, "PS17", { batchnummer: a });
  const w = await one("SELECT w.grens_min::float8 AS lo,w.grens_max::float8 AS hi FROM fabriek.waarde w JOIN fabriek.veld v ON v.id=w.veld_id WHERE w.stapregistratie_id=$1 AND v.code='S17.2'", [reg.id]);
  assert.deepEqual([w.lo, w.hi], [380, 420]);
  assert.equal((await one("SELECT j.status FROM fabriek.job_order j JOIN fabriek.batch b ON b.id=j.batch_id WHERE b.batchnummer=$1", [a])).status, "completed");
  assert.deepEqual(await waiting("PS9"), []);
});

test("K7-A: terug naar zo'n stap met een herbewerking, en papier nainvoeren per batch", async () => {
  const manager = await sessie(k, "mes.manager"), [a, b] = work.batches;
  assert.deepEqual((await api(k, "GET", `/herbewerkingen/stappen?nummer=${a}`, manager)).map((x: any) => x.code), ["PS1", "PS17"]);
  await api(k, "POST", "/herbewerkingen", manager, { id: nieuwId(), nummer: a, stapcode: "PS17", reden: "Fictief: opnieuw persen", wachtwoord: "demo",
    ...(await api(k, "GET", `/herbewerkingen/stappen?nummer=${a}`, manager)).filter((x: any) => x.code === "PS17").map((x: any) => x.application ? { application: x.application } : {})[0] });
  assert.deepEqual(await waiting("PS17"), [`batch ${a}`]);
  assert.equal((await runLevelStep(k, "PS17", { batchnummer: a })).poging, 2);
  await runLevelStep(k, "PS1", { batchnummer: b });
  // Papier: het nummer zegt dat het een batch is, ook al is PS17 in Beheer een lotstap.
  const { rows: fields } = await k.eigenaar.query("SELECT v.code, v.soort FROM fabriek.veld v JOIN fabriek.processtap s ON s.id=v.processtap_id WHERE s.code='PS17' AND v.actief AND v.gemeten_door<>'kwaliteit'");
  const pc = (await one("SELECT id FROM fabriek.pc WHERE naam='PC-17'")).id, operator = (await one("SELECT o.id FROM fabriek.operator o JOIN fabriek.gebruiker g ON g.id=o.gebruiker_id WHERE g.gebruikersnaam='mes.operator'")).id;
  const startedAt = new Date(), paper = { stapcode: "PS17", pc, operator, begin: startedAt.toISOString(), reden: "Fictief: storing", grondstoffen: [],
    waarden: fields.map((f: any) => ({ veldcode: f.code, setting: f.soort === "procesparameter" ? 80 : null, gemeten: f.soort === "gewicht" ? 400 : 80 })) };
  await new Promise(r => setTimeout(r, 30));
  const supervisor = await sessie(k, "mes.supervisor");
  assert.match((await refused("POST", "/nalevering", supervisor, { ...paper, stapcode: "PS9", waarden: [], nummer: b, eind: new Date().toISOString() }, [400, 409, 422])).fout, /per lot/);
  const late = await api(k, "POST", "/nalevering", supervisor, { ...paper, nummer: b, eind: new Date().toISOString() });
  assert.deepEqual([late.batchnummer, late.status], [b, "afgerond"]);
});

test("K7-A: na de vorming loopt een batchstap uit Beheer per lot", async () => {
  lot = await formLevelLot(k, work.request);
  assert.deepEqual(await waiting("PS9"), [`lot ${lot}`]);
  assert.deepEqual(await waiting("PS17"), [], "PS17 is al per batch gedaan");
  const operator = await sessie(k, "mes.operator", "PC-09");
  const pack = await api(k, "GET", "/werkvoorraad/werkpakket", operator);
  assert.deepEqual(pack.lots.map((x: any) => [x.lotnummer, x.step_code]), [[lot, "PS9"]]);
  await refused("POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS17", lotnummer: lot }, [409, 422]);
  const reg = await runLevelStep(k, "PS9", { lotnummer: lot });
  const w = await one("SELECT w.grens_min::float8 AS lo,w.grens_max::float8 AS hi FROM fabriek.waarde w JOIN fabriek.veld v ON v.id=w.veld_id WHERE w.stapregistratie_id=$1 AND v.soort='gewicht'", [reg.id]);
  assert.deepEqual([w.lo, w.hi], [760, 840]);
  const manager = await sessie(k, "mes.manager");
  assert.deepEqual((await api(k, "GET", `/herbewerkingen/stappen?nummer=${lot}`, manager)).map((x: any) => x.code), ["PS16", "PS9"]);
  await api(k, "POST", "/herbewerkingen", manager, { id: nieuwId(), nummer: lot, stapcode: "PS9", reden: "Fictief: opnieuw", wachtwoord: "demo" });
  assert.equal((await runLevelStep(k, "PS9", { lotnummer: lot })).poging, 2);
  const last = await runLevelStep(k, "PS18", { lotnummer: lot });
  await api(k, "POST", `/registraties/${last.id}/waarden`, await sessie(k, "mes.quality", "PC-20"), { waarden: [{ id: nieuwId(), veldcode: "S18.3", setting: null, gemeten: 3 }] });
  const inspection = await one("SELECT id FROM fabriek.keuring WHERE stapregistratie_id=$1", [last.id]);
  await api(k, "POST", `/keuringen/${inspection.id}/besluit`, await sessie(k, "mes.quality.approver"), { besluit: "vrijgegeven", wachtwoord: "demo" });
  assert.equal((await one("SELECT status FROM fabriek.lot WHERE lotnummer=$1", [lot])).status, "gereed");
});

test("K7-A: planning, lotgenealogie en paspoort volgen het recept", async () => {
  const supervisor = await sessie(k, "mes.supervisor"), manager = await sessie(k, "mes.quality");
  const next = await planLevelLot(k, stam, recipe, new Date(Date.now() + 3000));
  const day = new Date().toISOString().slice(0, 10), planner = await sessie(k, "mes.planner");
  assert.ok((await api(k, "GET", `/planning/kandidaten?stap=PS17&dag=${day}`, supervisor)).some((x: any) => x.soort === "batch" && x.nummer === next.batches[0]));
  assert.ok(!(await api(k, "GET", `/planning/kandidaten?stap=PS9&dag=${day}`, supervisor)).some((x: any) => x.nummer === next.batches[0]));
  const planned = await api(k, "PUT", "/planning/stappen", planner, { dag: day, stap: "PS17", items: [{ nummer: next.batches[0] }] });
  assert.deepEqual(planned.map((x: any) => [x.soort, x.nummer]), [["batch", next.batches[0]]]);
  // De batches tellen als klaar na hun eigen laatste stap (PS17), het lot na de zijne.
  const week = (await api(k, "GET", "/analyse/productie?product=REF-NIV", supervisor)).reduce((n: number[], x: any) => [n[0] + x.batches_klaar, n[1] + x.lots_gereed], [0, 0]);
  assert.deepEqual(week, [3, 1], "batch a (twee keer PS17), batch b en het lot");
  const throughput = await api(k, "GET", "/analyse/doorlooptijden?product=REF-NIV", supervisor);
  assert.equal(throughput.per_week.reduce((n: number, x: any) => n + x.lots, 0), 1);
  const genealogy = await api(k, "GET", `/lots/${lot}/genealogy`, manager);
  assert.equal(genealogy.lot.number, lot);
  const passport = await api(k, "GET", `/lots/${lot}/paspoort`, manager);
  assert.ok(passport.regels.some((r: any) => r.stap === "PS17" && r.batch_of_lot === work.batches[0]) && passport.regels.some((r: any) => r.stap === "PS9" && r.batch_of_lot === lot));
});

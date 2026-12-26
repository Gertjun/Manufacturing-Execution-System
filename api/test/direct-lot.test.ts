// D161/D199 (K7): rechtstreekse lots zonder batches, van recept tot gereed. Eigen verse database; alleen fictieve gegevens.
import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { api, nieuwId, sessie, startKern, stopKern, type Kern } from "../../tools/testdata/kern.js";
import { maakStam, type Stam } from "../../tools/testdata/stam.js";
import { directDraft, directProduct, directRecipe, fillDirectStep, issueDirectLot, planDirectLot, runDirectStep, type DirectLot, type DirectRecipe } from "../../tools/testdata/direct.js";

const DB_URL = process.env.TEST_DATABASE_URL!, APP_URL = process.env.TEST_APP_DATABASE_URL!;
let k: Kern, stam: Stam, recipe: DirectRecipe, first: DirectLot;
const one = async (sql: string, args: unknown[] = []) => (await k.eigenaar.query(sql, args)).rows[0];
const refused = (method: string, path: string, token: string, body: object, status: number[]) => api(k, method, path, token, body, status);
// 1500 kg op een recept van 1000 kg: gewichten 950-1050 worden 1425-1575.
const VALUES: Record<string, [number | null, number]> = { "S1.1": [80, 80], "S1.2": [null, 1500], "S3.1": [80, 80], "S3.2": [null, 1500], "S3.3": [5, 5], "S17.1": [80, 80], "S17.2": [null, 1500], "S18.1": [80, 80], "S18.2": [null, 1500] };
const mixer = async (code: string) => (await one("SELECT id FROM fabriek.equipment WHERE code=$1", [code])).id as string;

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

test("K7: het recept kiest rechtstreeks een lot en blokkeert alles wat batches nodig heeft", async () => {
  const product = await directProduct(k);
  const d = await directDraft(k, stam, product, ["PS1", "PS3", "PS17", "PS18"], "REF-DIR-PROEF");
  const engineer = await sessie(k, "mes.engineer");
  const requirements = await api(k, "GET", d.base + "/requirements", engineer);
  assert.equal(requirements.direct_lot, true);
  const bindings = await api(k, "GET", d.base + "/execution-bindings", engineer);
  assert.ok(bindings.step_bindings.every((b: any) => b.execution_level === "lot"), "elke stap loopt per lot, ook PS1");
  const blockers = async () => (await k.eigenaar.query("SELECT code FROM fabriek.recipe_release_blockers($1) ORDER BY 1", [d.version])).rows.map(r => r.code).filter(c => c !== "missing_moc");
  assert.deepEqual(await blockers(), []);
  await refused("POST", d.base + "/requirements/lot-rules", engineer, { expected_change_no: d.change(), nominal_batch_count: 4, deviation_approval_required: false }, [422, 409]);
  // Terug naar batches: de stappen lopen weer zoals in Beheer en de grondslagen op de lothoeveelheid zijn weg.
  await d.call("PUT", "/requirements/production-mode", { direct_lot: false });
  const back = await blockers();
  assert.ok(back.includes("missing_lot_rule") && back.includes("lot_formation_invalid"), back.join());
  const { rows: scales } = await k.eigenaar.query("SELECT basis FROM fabriek.recipe_lot_parameter_scale WHERE recipe_version_id=$1", [d.version]);
  assert.ok(scales.every(x => x.basis !== "lot_quantity"));
  await d.call("PUT", "/requirements/production-mode", { direct_lot: true });
  assert.ok((await blockers()).includes("lot_parameter_scale_missing"), "grondslagen worden niet stil ingevuld");
  recipe = await directRecipe(k, stam, product, new Date(Date.now() + 8000));
  await new Promise(r => setTimeout(r, 8300));
});

test("K7: plannen geeft één lot met nummer, zonder batches en zonder tweede opdracht", async () => {
  const planner = await sessie(k, "mes.planner");
  first = await planDirectLot(k, stam, recipe, new Date(Date.now() + 5000), await mixer("M-05"));
  assert.equal(first.number, "D-00001");
  const w = await one("SELECT w.* FROM fabriek.work_request w JOIN fabriek.job_order j ON j.work_request_id=w.id WHERE j.id=$1", [first.job]);
  assert.deepEqual([w.production_mode, w.nominal_batch_count, w.status, w.lot_id], ["direct_lot", null, "planned", null]);
  const { rows: [j] } = await k.eigenaar.query("SELECT * FROM fabriek.job_order WHERE id=$1", [first.job]);
  await refused("POST", "/work-planning/jobs", planner, { work_request_id: w.id, production_order_id: first.order, hierarchy_id: stam.hal, recipe_release_id: recipe.release, planned_quantity: "100",
    measurement_unit_id: stam.eenheid.get("kg"), planned_start: j.planned_start, planned_end: j.planned_end, sequence: 2 }, [422, 409]);
  await refused("POST", "/work-planning/jobs", planner, { production_order_id: first.order, hierarchy_id: stam.hal, recipe_release_id: recipe.release, planned_quantity: "100",
    measurement_unit_id: stam.eenheid.get("kg"), planned_start: j.planned_start, planned_end: j.planned_end, sequence: 1 }, [422, 409]);
  await refused("POST", `/work-planning/jobs/${first.job}/lot`, planner, { expected_work_request_id: w.id, work_request_id: null, reason: "proef" }, [409]);
  await assert.rejects(k.eigenaar.query("INSERT INTO fabriek.lot(lotnummer,direct_product_id) VALUES ('L-2026-0777',$1)", [recipe.product]), /zonder uitgifte en lotcontract/);
  await assert.rejects(k.db.query("INSERT INTO fabriek.lot(lotnummer) VALUES ('L-2026-0778')"), /permission|rechten/i);
});

test("K7: uitgeven maakt het lot met een bevroren contract; intrekken en opnieuw uitgeven houdt hetzelfde lot", async () => {
  const supervisor = await sessie(k, "mes.supervisor"), manager = await sessie(k, "mes.manager"), operator = await sessie(k, "mes.operator", "PC-01");
  const preview = await api(k, "POST", "/work-planning/release-preview", supervisor, { job_order_ids: [first.job] });
  assert.deepEqual(preview.items[0].blockers, []);
  const request = nieuwId();
  const issued = await issueDirectLot(k, first.job, "mes.supervisor", [first.job], request);
  assert.equal(issued.items[0].lotnummer, first.number);
  assert.equal(issued.items[0].batchnummer, null);
  const again = await issueDirectLot(k, first.job, "mes.supervisor", [first.job], request);
  assert.equal(again.status, "replayed");
  assert.equal(again.items[0].lotnummer, first.number);
  const lot = await one("SELECT l.id,s.evidence->'candidate' AS c FROM fabriek.lot l JOIN fabriek.lot_contract_snapshot s ON s.lot_id=l.id WHERE l.lotnummer=$1", [first.number]);
  const limit = lot.c.formation_limits.find((x: any) => x.basis === "lot_quantity");
  assert.deepEqual([Number(limit.lower), Number(limit.upper)], [1425, 1575]);
  assert.deepEqual(lot.c.material_quantities.map((x: any) => [x.code, Number(x.quantity)]), [["GS-A", 900], ["GS-B", 50]]);
  assert.equal((await one("SELECT count(*)::int AS n FROM fabriek.batch")).n, 0, "geen hulpbatch");
  await assert.rejects(k.eigenaar.query("INSERT INTO fabriek.batch(batchnummer,status,lot_id) VALUES ('B-2026-9001','in_lot',$1)", [lot.id]), /geen batches/);
  let job = (await api(k, "GET", `/work-planning/jobs/${first.job}`, supervisor)).job;
  await api(k, "POST", `/work-planning/jobs/${first.job}/revoke`, manager, { expected_change_no: job.change_no, reason: "Fictief: later", password: "demo" });
  await refused("POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS1", lotnummer: first.number }, [409]);
  assert.equal((await api(k, "GET", "/werkvoorraad/PS1", supervisor)).wachtend.length, 0);
  // Recept en hoeveelheid liggen vast; de tijd mag nog wel.
  job = (await api(k, "GET", `/work-planning/jobs/${first.job}`, supervisor)).job;
  const fields = { recipe_release_id: job.recipe_release_id, measurement_unit_id: job.measurement_unit_id, planned_start: job.planned_start, planned_end: job.planned_end, sequence: 1 };
  const planner = await sessie(k, "mes.planner");
  await refused("PATCH", `/work-planning/jobs/${first.job}`, planner, { expected_change_no: job.change_no, ...fields, planned_quantity: "1400" }, [409]);
  await api(k, "PATCH", `/work-planning/jobs/${first.job}`, planner, { expected_change_no: job.change_no, ...fields, planned_quantity: job.planned_quantity, planned_end: new Date(new Date(job.planned_end).getTime() + 3600e3).toISOString() });
  const reissued = await issueDirectLot(k, first.job);
  assert.equal(reissued.items[0].lotnummer, first.number);
  assert.equal((await one("SELECT count(*)::int AS n FROM fabriek.job_dispatch WHERE lot_id=$1", [lot.id])).n, 2);
  assert.equal((await one("SELECT count(*)::int AS n FROM fabriek.lot")).n, 1);
});

test("K7: uitvoeren per lot op gewone batchstappen, met recept, middel, grondstoffen en keuring", async () => {
  const supervisor = await sessie(k, "mes.supervisor"), operator = await sessie(k, "mes.operator", "PC-01");
  const waiting = (await api(k, "GET", "/werkvoorraad/PS1", supervisor)).wachtend;
  assert.deepEqual(waiting.map((x: any) => [x.soort, x.nummer, x.product]), [["lot", first.number, "REF-DIR"]]);
  await refused("POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS3", lotnummer: first.number }, [409, 422, 400]);
  const reg = await api(k, "POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS1", lotnummer: first.number });
  assert.equal((await one("SELECT status FROM fabriek.job_order WHERE id=$1", [first.job])).status, "in_execution");
  assert.deepEqual(reg.control_recipe.middelkeuze[0].kandidaten.find((x: any) => x.middel === "M-05").reden ?? null, null, "het eigen geplande middel is niet bezet");
  await fillDirectStep(k, reg, operator, VALUES, "M-05");
  await api(k, "POST", `/registraties/${reg.id}/afronden`, operator);
  // D201: het lot staat met zijn receptgegevens in het werkpakket, voor starten zonder verbinding.
  const pack = await api(k, "GET", "/werkvoorraad/werkpakket", operator), packed = pack.lots.find((x: any) => x.lotnummer === first.number);
  assert.deepEqual([packed.step_code, packed.work_context.product, packed.context.code.startsWith("LCR-"), packed.expectation.attempt, pack.held_lots], ["PS3", "REF-DIR", true, 1, []]);
  // Vasthouden houdt de volgende stap tegen, ook in de werklijst.
  await refused("POST", "/control-recipe-changes/lot-holds", operator, { id: nieuwId(), lot_number: first.number, reason: "Fictief: proef", password: "demo" }, [403]);
  const hold = await api(k, "POST", "/control-recipe-changes/lot-holds", supervisor, { id: nieuwId(), lot_number: first.number, reason: "Fictief: controle", password: "demo" });
  assert.match((await refused("POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS3", lotnummer: first.number }, [409])).fout, /vastgehouden/);
  assert.equal((await api(k, "GET", "/werkvoorraad/PS3", supervisor)).wachtend.length, 0);
  const heldPack = await api(k, "GET", "/werkvoorraad/werkpakket", operator);
  assert.deepEqual([heldPack.lots.length, heldPack.held_lots.map((x: any) => [x.lotnummer, x.step_code, x.product])], [0, [[first.number, "PS3", "REF-DIR"]]], "vastgehouden: apart en niet startbaar");
  await api(k, "POST", `/control-recipe-changes/lot-holds/${hold.id}/release`, supervisor, { id: nieuwId(), reason: "Fictief: in orde", password: "demo" });
  const value = await one("SELECT w.grens_min::float8 AS lo,w.grens_max::float8 AS hi FROM fabriek.waarde w JOIN fabriek.veld v ON v.id=w.veld_id WHERE w.stapregistratie_id=$1 AND v.code='S1.2'", [reg.id]);
  assert.deepEqual([value.lo, value.hi], [1425, 1575]);
  await runDirectStep(k, first.number, "PS3", "PC-03", VALUES);
  await runDirectStep(k, first.number, "PS17", "PC-17", VALUES);
  const last = await runDirectStep(k, first.number, "PS18", "PC-18", VALUES);
  const scaled = await one("SELECT w.grens_min::float8 AS lo FROM fabriek.waarde w JOIN fabriek.veld v ON v.id=w.veld_id WHERE w.stapregistratie_id=$1 AND v.code='S18.2'", [last.id]);
  assert.equal(scaled.lo, 1425, "grens op de weging van dit lot");
  // Kwaliteit meet en geeft vrij; pas dan is het lot gereed en de opdracht klaar.
  assert.equal((await one("SELECT status FROM fabriek.job_order WHERE id=$1", [first.job])).status, "in_execution");
  const lab = await sessie(k, "mes.quality", "PC-20");
  await api(k, "POST", `/registraties/${last.id}/waarden`, lab, { waarden: [{ id: nieuwId(), veldcode: "S18.3", setting: null, gemeten: 3 }] });
  const inspection = await one("SELECT id FROM fabriek.keuring WHERE stapregistratie_id=$1", [last.id]);
  await api(k, "POST", `/keuringen/${inspection.id}/besluit`, await sessie(k, "mes.quality.approver"), { besluit: "vrijgegeven", wachtwoord: "demo" });
  const done = await one("SELECT l.status AS lot,j.status AS job FROM fabriek.lot l JOIN fabriek.job_order j ON j.lot_id=l.id WHERE l.lotnummer=$1", [first.number]);
  assert.deepEqual([done.lot, done.job], ["gereed", "completed"]);
});

test("K7: paspoort, certificaat, lijst en herbewerking van een rechtstreeks lot", async () => {
  const manager = await sessie(k, "mes.manager"), quality = await sessie(k, "mes.quality.approver");
  const [listed] = await api(k, "GET", "/lots?product=REF-DIR", manager);
  assert.deepEqual([listed.lotnummer, listed.direct_lot, listed.product, listed.batches], [first.number, true, "REF-DIR", []]);
  const passport = await api(k, "GET", `/lots/${first.number}/paspoort`, manager);
  assert.equal(new Set(passport.regels.map((r: any) => r.stap)).size, 4);
  const direct = await api(k, "GET", `/lots/${first.number}/direct`, manager);
  assert.deepEqual([direct.recipe_code, direct.planned_quantity, direct.dispatches.length, direct.steps.map((s: any) => s.state).join()], ["REF-DIR-RECEPT", "1500", 2, "done,done,done,done"]);
  const certificate = await api(k, "GET", `/certificaten/lots/${first.number}`, quality);
  assert.ok(JSON.stringify(certificate).includes("REF-DIR"));
  await api(k, "POST", "/herbewerkingen", manager, { id: nieuwId(), nummer: first.number, stapcode: "PS3", reden: "Fictief: opnieuw mengen", wachtwoord: "demo" });
  assert.equal((await api(k, "GET", "/werkvoorraad/PS3", manager)).wachtend[0]?.nummer, first.number);
  const redo = await runDirectStep(k, first.number, "PS3", "PC-03", VALUES);
  assert.equal(redo.poging, 2);
  const state = await one("SELECT l.status AS lot,j.status AS job FROM fabriek.lot l JOIN fabriek.job_order j ON j.lot_id=l.id WHERE l.lotnummer=$1", [first.number]);
  assert.deepEqual([state.lot, state.job], ["in_productie", "completed"], "herwerk heropent de opdracht niet");
  assert.equal((await api(k, "GET", "/werkvoorraad/PS17", manager)).wachtend[0]?.nummer, first.number);
});

test("K7: annuleren vóór de start laat lot en nummer vervallen; een later gepland lot start nog niet", async () => {
  const supervisor = await sessie(k, "mes.supervisor"), operator = await sessie(k, "mes.operator", "PC-01");
  const lot = await planDirectLot(k, stam, recipe, new Date(Date.now() + 30 * 3600e3), await mixer("M-06"));
  await issueDirectLot(k, lot.job);
  const early = await refused("POST", "/registraties", operator, { id: nieuwId(), stapcode: "PS1", lotnummer: lot.number }, [409, 400, 422]);
  assert.match(early.fout, /later gepland/);
  let job = (await api(k, "GET", `/work-planning/jobs/${lot.job}`, supervisor)).job;
  assert.equal(job.can_advance, true);
  // Naar voren halen binnen de lopende dienst (D186): het lot staat klaar, het plan blijft staan.
  const advanced = await api(k, "POST", `/work-planning/jobs/${lot.job}/advance`, supervisor, { request_id: nieuwId(), expected_change_no: job.change_no, reason: "Fictief: gat in het plan", password: "demo" });
  assert.deepEqual([advanced.status, advanced.lotnummer], ["advanced", lot.number]);
  assert.ok((await api(k, "GET", "/werkvoorraad/PS1", supervisor)).wachtend.some((x: any) => x.nummer === lot.number));
  assert.ok(!(await api(k, "GET", "/werkvoorraad/werkpakket", operator)).lots.some((x: any) => x.lotnummer === lot.number), "naar voren gehaald werk start alleen met verbinding");
  job = (await api(k, "GET", `/work-planning/jobs/${lot.job}`, supervisor)).job;
  const cancelled = await api(k, "POST", `/work-planning/jobs/${lot.job}/cancel-released`, supervisor, { expected_change_no: job.change_no, reason: "Fictief: klant ziet af", password: "demo" });
  assert.equal(cancelled.lotnummer, lot.number);
  const state = await one("SELECT l.status AS lot,j.status AS job,w.status AS request FROM fabriek.lot l JOIN fabriek.job_order j ON j.lot_id=l.id JOIN fabriek.work_request w ON w.lot_id=l.id WHERE l.lotnummer=$1", [lot.number]);
  assert.deepEqual([state.lot, state.job, state.request], ["vervallen", "cancelled", "cancelled"]);
  const next = await planDirectLot(k, stam, recipe, new Date(Date.now() + 40 * 3600e3), await mixer("M-06"));
  assert.notEqual(next.number, lot.number);
  const planned = (await api(k, "GET", `/work-planning/jobs/${next.job}`, supervisor)).job;
  await api(k, "POST", `/work-planning/jobs/${next.job}/cancel`, await sessie(k, "mes.planner"), { expected_change_no: planned.change_no, reason: "Fictief" });
  assert.equal((await one("SELECT w.status FROM fabriek.work_request w JOIN fabriek.job_order j ON j.work_request_id=w.id WHERE j.id=$1", [next.job])).status, "cancelled");
});

test("K7: rechten volgen het product van het lot", async () => {
  // Eén operator met alleen recht op een ander product: niets zien, niets starten, ook niet rechtstreeks in de database.
  const user = stam.gebruiker.get("mes.operator.g"), other = await one("SELECT id FROM fabriek.product WHERE code='PRD-A'");
  const lot = await planDirectLot(k, stam, recipe, new Date(Date.now() + 3000), await mixer("M-08"));
  await issueDirectLot(k, lot.job);
  await k.eigenaar.query("UPDATE fabriek.authorization_grant SET product_id=$2 WHERE user_id=$1", [user, other.id]);
  const token = await sessie(k, "mes.operator.g", "PC-01");
  await refused("POST", "/registraties", token, { id: nieuwId(), stapcode: "PS1", lotnummer: lot.number }, [403]);
  const sees = async (name: string, number: string) => (await one("SELECT fabriek.authorization_read_lot($1,l.id) AS ok FROM fabriek.lot l WHERE l.lotnummer=$2", [stam.gebruiker.get(name), number])).ok;
  assert.equal(await sees("mes.operator.g", lot.number), false);
  assert.equal(await sees("mes.manager", lot.number), true);
  const reg = await api(k, "POST", "/registraties", await sessie(k, "mes.operator", "PC-01"), { id: nieuwId(), stapcode: "PS1", lotnummer: lot.number });
  await refused("POST", `/registraties/${reg.id}/middelen`, token, { id: nieuwId(), eis: "MENGER", middel: "M-08" }, [403]);
  await refused("POST", `/registraties/${reg.id}/waarden`, token, { waarden: [{ id: nieuwId(), veldcode: "S1.2", setting: null, gemeten: 1500 }] }, [403]);
  await refused("POST", `/registraties/${reg.id}/instructies`, token, { id: nieuwId(), code: "I-LEEG", tekst: reg.control_recipe.instructies[0].tekst }, [403]);
});

test("K7: afkeuren door Kwaliteit blokkeert het lot en sluit de opdracht", async () => {
  const lot = await planDirectLot(k, stam, recipe, new Date(Date.now() + 3000), await mixer("M-05"), "mes.operator", null, "900");
  await issueDirectLot(k, lot.job);
  const small: typeof VALUES = Object.fromEntries(Object.entries(VALUES).map(([f, [s, m]]) => [f, [s, m === 1500 ? 900 : m]]));
  const run = async (...steps: string[]) => { let last: any; for (const step of steps) last = await runDirectStep(k, lot.number, step, "PC-" + step.slice(2).padStart(2, "0"), small); return last; };
  await run("PS1", "PS3", "PS17");
  // Eerst terug naar een stap die elders per batch loopt; de opdracht blijft lopen.
  const approver = await sessie(k, "mes.quality.approver"), supervisor = await sessie(k, "mes.supervisor");
  assert.deepEqual((await api(k, "GET", `/herbewerkingen/stappen?nummer=${lot.number}`, approver)).map((x: any) => x.code), ["PS1", "PS3", "PS17"]);
  await api(k, "POST", "/herbewerkingen", approver, { id: nieuwId(), nummer: lot.number, stapcode: "PS3", reden: "Fictief: opnieuw mengen", wachtwoord: "demo" });
  const running = (await api(k, "GET", "/control-recipe-changes/lot-execution", supervisor)).find((x: any) => x.lot_number === lot.number);
  assert.deepEqual([running.state, running.may_hold], ["running", true]);
  assert.match((await api(k, "GET", `/planning/etiketten?nummers=${lot.number}`, supervisor))[0].product, /^REF-DIR /);
  await refused("POST", "/registraties", await sessie(k, "mes.operator", "PC-18"), { id: nieuwId(), stapcode: "PS18", lotnummer: lot.number }, [409, 422]);
  const last = await run("PS3", "PS17", "PS18");
  const inspection = await one("SELECT id FROM fabriek.keuring WHERE stapregistratie_id=$1", [last.id]);
  await api(k, "POST", `/keuringen/${inspection.id}/besluit`, approver, { besluit: "afgekeurd", reden: "Fictief: te nat", wachtwoord: "demo" });
  const done = await one(`SELECT l.status AS lot,j.status AS job,g.gebruikersnaam AS by FROM fabriek.lot l JOIN fabriek.job_order j ON j.lot_id=l.id
    JOIN fabriek.job_order_status_history h ON h.job_order_id=j.id AND h.change_no=j.change_no JOIN fabriek.gebruiker g ON g.id=h.changed_by WHERE l.lotnummer=$1`, [lot.number]);
  assert.deepEqual([done.lot, done.job, done.by], ["geblokkeerd", "cancelled", "mes.quality.approver"]);
});

test("K7: twee uitgiften tegelijk maken één lot", async () => {
  const lot = await planDirectLot(k, stam, recipe, new Date(Date.now() + 10 * 1000), await mixer("M-07"));
  const results = await Promise.allSettled([issueDirectLot(k, lot.job), issueDirectLot(k, lot.job, "mes.supervisor.b")]);
  assert.equal(results.filter(r => r.status === "fulfilled").length, 1, JSON.stringify(results));
  assert.equal((await one("SELECT count(*)::int AS n FROM fabriek.lot WHERE lotnummer=$1", [lot.number])).n, 1);
});

test("D201: papier nainvoeren voor een lot zonder batches, en capaciteit per lot", async () => {
  const supervisor = await sessie(k, "mes.supervisor"), planner = await sessie(k, "mes.planner");
  const lot = await planDirectLot(k, stam, recipe, new Date(Date.now() + 2000), null);
  const change = (await api(k, "GET", `/work-planning/jobs/${lot.job}`, supervisor)).job.change_no;
  await api(k, "POST", `/work-planning/jobs/${lot.job}/equipment`, planner, { expected_change_no: change, requirement_id: recipe.mixer, equipment_id: await mixer("M-06") });
  await issueDirectLot(k, lot.job);
  const began = Date.now() + 100;
  await new Promise(r => setTimeout(r, 2500));
  const pc = (await one("SELECT id FROM fabriek.pc WHERE naam='PC-01'")).id, person = (await one("SELECT o.id FROM fabriek.operator o JOIN fabriek.gebruiker g ON g.id=o.gebruiker_id WHERE g.gebruikersnaam='mes.operator'")).id;
  const paper = (step: string, begin: number, end: number, values: object[], materials: object[] = []) => ({ stapcode: step, nummer: lot.number, pc, operator: person, begin: new Date(begin).toISOString(),
    eind: new Date(end).toISOString(), reden: "Fictief: server uit", waarden: values, grondstoffen: materials });
  const value = (code: string) => ({ veldcode: code, setting: VALUES[code][0], gemeten: VALUES[code][1] });
  await refused("POST", "/nalevering", await sessie(k, "mes.operator", "PC-01"), paper("PS3", began, began + 1000, []), [403]);
  const context = (await api(k, "GET", "/werkvoorraad/werkpakket", await sessie(k, "mes.operator", "PC-01"))).lots.find((x: any) => x.lotnummer === lot.number).context;
  const values = [value("S1.1"), value("S1.2")], materials = context.materials.filter((m: any) => m.direction === "input").map((m: any) => ({ code: m.raw_material_code, partij: "P-1", hoeveelheid: m.quantity }));
  assert.match((await refused("POST", "/nalevering", supervisor, paper("PS1", began - 3600e3, began - 1800e3, values, materials), [409, 422, 400])).fout, /vóór het moment waarop dit lot is uitgegeven/);
  const done = await refused("POST", "/nalevering", supervisor, paper("PS1", began, began + 1000, values, materials), [201]);
  assert.deepEqual([done.status, done.lotnummer, done.nageleverd_door], ["afgerond", lot.number, "mes.supervisor"]);
  assert.equal((await one("SELECT status FROM fabriek.job_order WHERE id=$1", [lot.job])).status, "in_execution");
  assert.ok((await api(k, "GET", "/werkvoorraad/PS3", supervisor)).wachtend.some((x: any) => x.nummer === lot.number), "de volgende stap staat klaar");
  const factor = await one("SELECT fabriek.product_step_level(p.id,s.id) AS level,fabriek.product_lot_batches(p.id) AS batches FROM fabriek.product p,fabriek.processtap s WHERE p.code='REF-DIR' AND s.code='PS1'");
  assert.deepEqual([factor.level, factor.batches], ["lot", 1]);
});

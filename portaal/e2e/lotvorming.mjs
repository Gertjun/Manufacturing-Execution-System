import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Lotvorming volgens het vrijgegeven recept (WP5, D148) in Chrome, op de vaste testdata (tools/pakket/testdata.sql).
// Process Engineering ziet de vormingsfase en de lotgrondslagen; een lotstap toont het lotcontract met de geschaalde grens.
// Gebruik: node e2e/lotvorming.mjs   (start zelf de API op poort 3473)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-lotvorming";
const BASIS = "http://localhost:3473";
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
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3473", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname },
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
const dialoog = () => page.getByRole("dialog");
const login = async (naam) => {
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill(naam);
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
};

try {
  console.log("\nProcess Engineering: vormingsfase en lotgrondslagen (D148)");
  await login("mes.engineer");
  await page.locator(".startpagina").waitFor();
  const [prdA] = await q("SELECT id FROM fabriek.product WHERE code = 'PRD-A'");
  await page.goto(`${BASIS}/portaal/#/engineering/recepten`);
  await page.locator("#recipe-product").selectOption(prdA.id);
  await page.locator("tbody tr", { hasText: "MR-PRD-A" }).filter({ hasText: "Vrijgegeven" }).first().getByRole("link").click();
  await page.locator(".recipe-nav [data-part='moc']").waitFor();
  const part = async (key) => { await page.locator(`.recipe-nav [data-part='${key}']`).click(); return page.locator(`[data-part-view='${key}']`); };
  const lot = await part("lot");
  await lot.getByText("De batches worden samengevoegd in: Processtap 16", { exact: true }).waitFor();
  const lotText = await lot.innerText();
  check("Geen ontbrekende keuze of stap van samenvoegen", !/zonder keuze|ontbreekt/.test(lotText), lotText.slice(0, 300));
  const limits = await part("parameters");
  const limitRow = (step, name) => limits.locator("tbody tr", { hasText: new RegExp(`^${step}\\s*${name}`) }).innerText();
  check("Lotgewicht bij vorming schaalt op de gemeten batchmassa", /Per gemeten massa/.test(await limitRow("Processtap 16", "Gewicht")), await limitRow("Processtap 16", "Gewicht"));
  check("Lotgewicht in PS17 schaalt per aantal batches", /Per aantal batches/.test(await limitRow("Processtap 17", "Gewicht")));
  check("Temperatuur blijft vast", /Vast/.test(await limitRow("Processtap 16", "Temperatuur")));
  if (process.env.MES_SCREENSHOTS === "review") await lot.screenshot({ path: `${SHOTS}/01-receptinhoud-lot.png` });

  // #182 (D176): de receptgegevens vóór de start (werkpakket) zijn precies die van de registratie erna, voor elke lotstap in de testdata.
  const [same] = await q(`SELECT count(*)::int AS n, count(*) FILTER (WHERE EXISTS (SELECT 1 FROM fabriek.lot_contract_applied_scale s WHERE s.registration_id=t.registration_id))::int AS weighed,
      count(*) FILTER (WHERE nullif(c.x->'fields','[]') IS DISTINCT FROM (SELECT jsonb_agg(f-'lot_application_id'-'parameter_id' ORDER BY f->>'veld_code') FROM jsonb_array_elements(c.y->'fields') f)
        OR nullif(c.x->'instructions','[]') IS DISTINCT FROM (SELECT jsonb_agg(i-'confirmed_at'-'confirmed_by_name' ORDER BY o) FROM jsonb_array_elements(c.y->'instructions') WITH ORDINALITY z(i,o))
        OR c.x->'occurrence' IS DISTINCT FROM c.y->'occurrence' OR c.x->'code' IS DISTINCT FROM c.y->'code'
        OR jsonb_array_length(c.x->'equipment_options') <> jsonb_array_length(coalesce(c.y->'equipment_options','[]'))
        OR c.x->'materials' IS DISTINCT FROM c.m->'materials' OR c.x->'materials_governed' IS DISTINCT FROM c.m->'governed')::int AS different
    FROM fabriek.lot_contract_attempt t CROSS JOIN LATERAL (SELECT fabriek.lot_contract_application_context(t.application_id) AS x,
      fabriek.control_recipe_registration(t.registration_id) AS y, fabriek.control_recipe_registration_materials(t.registration_id) AS m) c`);
  check("#182 receptgegevens vóór de start gelijk aan die van elke bestaande lotregistratie, ook op een lotweging", same.n > 100 && same.weighed > 20 && same.different === 0, JSON.stringify(same));

  console.log("\nDatabase: instructies en kwalificaties in lotfasen (D148, transactie zonder blijvende wijziging)");
  await db.query("BEGIN");
  try {
    await db.query("SET LOCAL search_path = fabriek, public");
    const [ctx] = (await db.query(`SELECT n.id AS lot, n.lotnummer,
        (SELECT o.id FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id WHERE g.gebruikersnaam = 'mes.operator' LIMIT 1) AS op,
        (SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.operator') AS gebruiker,
        (SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.quality.approver') AS kwaliteit,
        (SELECT id FROM pc ORDER BY naam LIMIT 1) AS pc
      FROM lot n JOIN lot_contract_snapshot x ON x.lot_id = n.id WHERE n.status = 'gereed' AND n.direct_product_id IS NULL ORDER BY n.lotnummer LIMIT 1`)).rows;
    const refusal = async (sql, args) => { await db.query("SAVEPOINT p"); try { await db.query(sql, args); return ""; }
      catch (e) { return e.message; } finally { await db.query("ROLLBACK TO SAVEPOINT p"); } };
    await db.query("SAVEPOINT kwalificatie");
    await db.query("UPDATE personnel_qualification SET revoked_at = now() - interval '1 minute' WHERE user_id=$1 AND qualification_code='weegtraining' AND revoked_at IS NULL", [ctx.gebruiker]);
    await db.query("INSERT INTO herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,id,'fictief',$2 FROM processtap WHERE code='PS16'", [ctx.lot, ctx.kwaliteit]);
    const vorming = await refusal("SELECT start_stap('PS16',NULL,$1,$2,$3)", [ctx.lot, ctx.pc, ctx.op]);
    check("Zonder geldige kwalificatie start de vormingsfase niet", /kwalificatie/i.test(vorming), vorming);
    await db.query("ROLLBACK TO SAVEPOINT kwalificatie");
    await db.query("INSERT INTO herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,id,'fictief',$2 FROM processtap WHERE code='PS18'", [ctx.lot, ctx.kwaliteit]);
    const reg = (await db.query("SELECT start_stap('PS18',NULL,$1,$2,$3) AS id", [ctx.lot, ctx.pc, ctx.op])).rows[0].id;
    check("Een nieuwe lotpoging krijgt automatisch haar toepassing", (await db.query("SELECT attempt_no FROM lot_contract_attempt WHERE registration_id=$1", [reg])).rows[0]?.attempt_no === 2);
    await db.query(`INSERT INTO waarde(stapregistratie_id,veld_id,setting,gemeten,ingevoerd_door)
      SELECT $1,v.id,CASE WHEN v.soort='procesparameter' THEN 80 END,CASE WHEN v.soort='procesparameter' THEN 80 ELSE 1640 END,$2
        FROM veld v JOIN processtap s ON s.id=v.processtap_id WHERE s.code='PS18' AND v.gemeten_door='productie' AND v.actief`, [reg, ctx.op]);
    // D151: het lotgewicht in PS18 schaalt op de weging bij de vorming (PS16), vastgezet bij de start van deze poging.
    const [m] = (await db.query(`SELECT w.grens_min::float8 AS lo, w.grens_max::float8 AS hi, x.lower_value::float8 AS xlo, x.mass::float8 AS mass,
        (SELECT wa.gemeten::float8 FROM waarde_actueel wa WHERE wa.id=x.source_value_id) AS source
        FROM waarde w JOIN veld v ON v.id=w.veld_id JOIN lot_contract_applied_scale x ON x.registration_id=w.stapregistratie_id
       WHERE w.stapregistratie_id=$1 AND v.code='S18.2' LIMIT 1`, [reg])).rows;
    check("Lotgewicht in PS18 schaalt op de lotweging bij vorming (bevroren bij de start)",
      !!m && m.lo === m.xlo && m.mass === m.source && m.lo !== 1520, JSON.stringify(m));
    check("Afronden zonder bevestigde instructie wordt geweigerd",
      /Nog niet bevestigd: instructie I-ETIKET/.test(await refusal("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc])));
    await db.query(`INSERT INTO lot_contract_instruction_confirmation(id,registration_id,instruction_code,element_code,shown_text,confirmed_by,operator_id,pc_id)
      SELECT gen_random_uuid(),$1,code,element_code,text,$2,$3,$4 FROM lot_contract_step_instructions($1) WHERE code='I-ETIKET'`, [reg, ctx.gebruiker, ctx.op, ctx.pc]);
    // D151: verpakken vraagt een verpakkingslijn die de operator kiest.
    check("Afronden zonder gekozen middel wordt geweigerd",
      /Nog geen middel gekozen: LIJN/.test(await refusal("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc])));
    const problem = async (code) => (await db.query(`SELECT lot_contract_equipment_problem($1,'LIJN',(SELECT id FROM equipment WHERE code=$2)) AS p`, [reg, code])).rows[0].p;
    check("Een menger is geen verpakkingslijn", (await problem("M-01")) === "class");
    check("Een vrije verpakkingslijn kan worden gekozen", (await problem("V-02")) === null);
    await db.query("SAVEPOINT blokkade");
    await db.query("SET LOCAL session_replication_role = replica");
    await db.query(`INSERT INTO equipment_status_history(equipment_id,revision,status,reason,created_by)
      SELECT id,coalesce((SELECT max(revision) FROM equipment_status_history h WHERE h.equipment_id=e.id),0)+1,'blocked','fictief',$1
        FROM equipment e WHERE code='V-02'`, [ctx.gebruiker]);
    await db.query("SET LOCAL session_replication_role = origin");
    check("Een geblokkeerde lijn kan niet worden gekozen", (await problem("V-02")) === "blocked");
    // K10 (D196): zonder vastgelegde technische status is de lijn onbekend; kiezen kan niet, achteraf melden gaat naar de ploegleider.
    await db.query("ROLLBACK TO SAVEPOINT blokkade");
    await db.query("SET LOCAL session_replication_role = replica");
    await db.query("DELETE FROM equipment_status_history WHERE equipment_id=(SELECT id FROM equipment WHERE code='V-02')");
    await db.query("SET LOCAL session_replication_role = origin");
    check("Een lijn zonder technische status kan niet worden gekozen", (await problem("V-02")) === "status_unknown");
    check("Achteraf gemeld gebruik van die lijn gaat naar de ploegleider", (await db.query(
      "SELECT lot_contract_equipment_problem_at($1,'LIJN',(SELECT id FROM equipment WHERE code='V-02'),clock_timestamp()) AS p", [reg])).rows[0].p === "status_unknown");
    await db.query("ROLLBACK TO SAVEPOINT blokkade");
    const options = (await db.query("SELECT lot_contract_equipment_options($1) AS o", [reg])).rows[0].o;
    check("De keuzelijst toont de drie verpakkingslijnen", options.length === 1 && options[0].candidates.length === 3, JSON.stringify(options));
    await db.query(`INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id)
      SELECT gen_random_uuid(),$1,'LIJN',id,$2,$3,$4 FROM equipment WHERE code='V-01'`, [reg, ctx.gebruiker, ctx.op, ctx.pc]);
    await db.query("SAVEPOINT afhankelijkheid");
    await db.query("SET LOCAL session_replication_role = replica");
    const [deps] = (await db.query(`INSERT INTO recipe_dependency(recipe_version_id,predecessor_id,successor_id)
      SELECT d.recipe_version_id,d.successor_id,d.predecessor_id FROM recipe_dependency d
       WHERE d.recipe_version_id=(SELECT recipe_version_id FROM lot_contract_snapshot WHERE lot_id=$1)
      RETURNING recipe_version_id`, [ctx.lot])).rows;
    await db.query("SET LOCAL session_replication_role = origin");
    const order = (await db.query("SELECT code FROM recipe_lot_contract_blockers($1)", [deps?.recipe_version_id])).rows.map((x) => x.code);
    check("Een afhankelijkheid tegen de receptvolgorde in blokkeert de vrijgave", order.includes("lot_dependency_order"), order.join(","));
    await db.query("ROLLBACK TO SAVEPOINT afhankelijkheid");
    check("Met de bevestiging en de gekozen lijn kan de lotstap worden afgerond", (await refusal("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc])) === "");
    await db.query("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc]);
  } finally {
    await db.query("ROLLBACK");
  }

  console.log("\nInvoerscherm: lotstap van een lot van 3 batches");
  const [reg] = await q(`SELECT r.id, n.lotnummer FROM fabriek.lot_control_recipe c JOIN fabriek.lot n ON n.id = c.lot_id
      JOIN fabriek.stapregistratie r ON r.lot_id = c.lot_id JOIN fabriek.processtap s ON s.id = r.processtap_id
     WHERE c.actual_batch_count = 3 AND c.nominal_batch_count = 4 AND s.code = 'PS17' ORDER BY r.gestart_op LIMIT 1`);
  check("De testdata bevat een lot van 3 van de 4 batches", !!reg);
  const [poging] = await q("SELECT count(*)::int AS n FROM fabriek.lot_contract_attempt WHERE registration_id = $1", [reg.id]);
  check("De lotregistratie heeft haar exacte toepassing en poging", poging.n === 1);
  const [grens] = await q(`SELECT w.grens_min::float8 AS lo, w.grens_max::float8 AS hi FROM fabriek.waarde_actueel w
      JOIN fabriek.veld v ON v.id = w.veld_id WHERE w.stapregistratie_id = $1 AND v.code = 'S17.2'`, [reg.id]);
  check("Gewichtsgrens geschaald naar 3 van 4 batches", grens?.lo === 1140 && grens?.hi === 1320, JSON.stringify(grens));
  await page.goto(`${BASIS}/portaal/#/`);
  await page.getByRole("button", { name: "Afmelden", exact: true }).first().click();
  await page.getByLabel("Gebruikersnaam").waitFor();
  await login("mes.supervisor");
  await page.locator(".startpagina").waitFor();
  await page.locator(".starttegel-invoer").click();
  const pc = page.getByRole("button", { name: /^PC-/ }).first();
  const done = page.getByRole("heading", { name: "Kies een stap" });
  await Promise.race([pc.waitFor(), done.waitFor()]);
  if (await pc.isVisible()) await pc.click();
  await done.waitFor();
  await page.goto(`${BASIS}/invoer/#/reg/${reg.id}`);
  await page.locator(".step-more > summary").click(); // het recept staat achter Meer over deze stap (D203)
  await page.getByText(`Lot-Control Recipe van lot ${reg.lotnummer}`).waitFor();
  const screenText = await page.locator("main").innerText();
  check("Het invoerscherm noemt het lotcontract", screenText.includes(`Lot-Control Recipe van lot ${reg.lotnummer}`));
  check("Het invoerscherm toont de receptfase", screenText.includes("Receptfase PS17"));
  check("De geschaalde gewichtsgrens staat op het scherm", /1[.]?140/.test(screenText) && /1[.]?320/.test(screenText), screenText.slice(0, 600));
  await shot("02-lotstap");

  console.log("\nHerhaalde lotstap: PS17 voor en na het verpakken (D151)");
  const [repeat] = await q(`SELECT n.id AS lot, n.lotnummer, n.status FROM fabriek.lot n JOIN fabriek.lot_control_recipe x ON x.lot_id = n.id
      WHERE x.lot_route = '["PS16","PS17","PS18","PS17"]'::jsonb AND n.status = 'gereed' AND n.direct_product_id IS NULL ORDER BY n.lotnummer LIMIT 1`);
  check("De testdata bevat een gereed lot met PS17 twee keer", !!repeat);
  const regs = await q(`SELECT s.code, r.poging, e.code AS element FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id = r.processtap_id
      LEFT JOIN fabriek.recipe_procedural_element e ON e.id = r.procedural_element_id WHERE r.lot_id = $1 AND s.code = 'PS17' ORDER BY r.gestart_op`, [repeat.lot]);
  check("Beide PS17-toepassingen hebben hun eigen eerste poging",
    regs.length === 2 && regs.every((r) => r.poging === 1) && regs[0].element === "PS17" && regs[1].element === "PS17-NA", JSON.stringify(regs));
  await db.query("BEGIN");
  try {
    await db.query("SET LOCAL search_path = fabriek, public");
    const [c2] = (await db.query(`SELECT (SELECT o.id FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id WHERE g.gebruikersnaam = 'mes.operator' LIMIT 1) AS op,
        (SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.operator') AS gebruiker,
        (SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.quality.approver') AS kwaliteit, (SELECT id FROM pc ORDER BY naam LIMIT 1) AS pc`)).rows;
    const refusal = async (sql, args) => { await db.query("SAVEPOINT p"); try { await db.query(sql, args); return ""; }
      catch (e) { return e.message; } finally { await db.query("ROLLBACK TO SAVEPOINT p"); } };
    await db.query("INSERT INTO herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,id,'fictief',$2 FROM processtap WHERE code='PS18'", [repeat.lot, c2.kwaliteit]);
    const redo = (await db.query("SELECT start_stap('PS18',NULL,$1,$2,$3) AS id", [repeat.lot, c2.pc, c2.op])).rows[0].id;
    const [redoRow] = (await db.query("SELECT r.poging, e.code FROM stapregistratie r JOIN recipe_procedural_element e ON e.id=r.procedural_element_id WHERE r.id=$1", [redo])).rows;
    check("Herbewerking van verpakken is poging 2 van die toepassing", redoRow?.poging === 2 && redoRow?.code === "PS18", JSON.stringify(redoRow));
    await db.query(`INSERT INTO waarde(stapregistratie_id,veld_id,setting,gemeten,ingevoerd_door)
      SELECT $1,v.id,CASE WHEN v.soort='procesparameter' THEN 80 END,CASE WHEN v.soort='procesparameter' THEN 80 ELSE 1640 END,$2
        FROM veld v JOIN processtap s ON s.id=v.processtap_id WHERE s.code='PS18' AND v.gemeten_door='productie' AND v.actief`, [redo, c2.op]);
    await db.query(`INSERT INTO lot_contract_instruction_confirmation(id,registration_id,instruction_code,element_code,shown_text,confirmed_by,operator_id,pc_id)
      SELECT gen_random_uuid(),$1,code,element_code,text,$2,$3,$4 FROM lot_contract_step_instructions($1) WHERE confirmation_required`, [redo, c2.gebruiker, c2.op, c2.pc]);
    await db.query(`INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by)
      SELECT gen_random_uuid(),$1,'LIJN',id,$2 FROM equipment WHERE code='V-03'`, [redo, c2.gebruiker]);
    await db.query("SELECT rond_stap_af($1,$2,$3)", [redo, c2.op, c2.pc]);
    await db.query("UPDATE keuring SET status='vrijgegeven', besloten_door=$2, besloten_op=now() WHERE stapregistratie_id=$1 AND status='open'", [redo, c2.kwaliteit]);
    check("Na de herbewerking is het lot niet gereed tot de nacontrole opnieuw is gedaan",
      (await db.query("SELECT status FROM lot WHERE id=$1", [repeat.lot])).rows[0].status !== "gereed"
      || (await db.query("SELECT state FROM lot_contract_progress($1) ORDER BY position DESC LIMIT 1", [repeat.lot])).rows[0].state === "todo");
    const next = (await db.query("SELECT start_stap('PS17',NULL,$1,$2,$3) AS id", [repeat.lot, c2.pc, c2.op])).rows[0].id;
    const [nextRow] = (await db.query("SELECT r.poging, e.code FROM stapregistratie r JOIN recipe_procedural_element e ON e.id=r.procedural_element_id WHERE r.id=$1", [next])).rows;
    check("PS17 starten gaat naar de nacontrole, poging 2", nextRow?.code === "PS17-NA" && nextRow?.poging === 2, JSON.stringify(nextRow));
    check("Een stap die nu niet aan de beurt is wordt geweigerd",
      /staat nog open|nog een open stap/.test(await refusal("SELECT start_stap('PS18',NULL,$1,$2,$3)", [repeat.lot, c2.pc, c2.op])));
  } finally {
    await db.query("ROLLBACK");
  }
  const [na] = await q(`SELECT r.id FROM fabriek.stapregistratie r JOIN fabriek.recipe_procedural_element e ON e.id = r.procedural_element_id
      WHERE r.lot_id = $1 AND e.code = 'PS17-NA'`, [repeat.lot]);
  await page.goto(`${BASIS}/invoer/#/reg/${na.id}`);
  await page.getByRole("heading", { name: repeat.lotnummer }).waitFor();
  await page.locator(".step-more > summary").click();
  await page.getByText(/Receptfase PS17-NA/).waitFor();
  const naText = await page.locator("main").innerText();
  check("Het invoerscherm toont de tweede PS17", naText.includes("PS17 (2e)"), naText.slice(0, 400));

  console.log("\nInvoerscherm: gekozen verpakkingslijn bij verpakken (D151)");
  const [packed] = await q(`SELECT r.id, e.code FROM fabriek.lot_contract_equipment_use u JOIN fabriek.stapregistratie r ON r.id = u.registration_id
      JOIN fabriek.equipment e ON e.id = u.equipment_id ORDER BY r.gestart_op LIMIT 1`);
  check("De testdata bevat verpakken met een gekozen lijn", !!packed);
  await page.goto(`${BASIS}/invoer/#/reg/${packed.id}`);
  await page.getByRole("heading", { name: "Middelen" }).waitFor();
  const lineRow = await page.locator('.veld[data-code="LIJN"]').innerText();
  check("Het invoerscherm toont de gekozen lijn", lineRow.includes(packed.code), lineRow);
  await shot("03-verpakken");

  console.log("\nInvoerscherm: middel kiezen met en zonder verbinding (#163, D165)");
  // Verwachtingen vooraf: zonder verbinding is Kiezen uit en ontstaat niets; met verbinding legt de server precies één
  // keuze vast, ook bij herhaling van hetzelfde verzoek; zonder productrecht of met een vreemde eis weigert de server.
  const [open] = await q(`SELECT n.id AS lot, n.lotnummer,
      (SELECT o.id FROM fabriek.operator o JOIN fabriek.gebruiker g ON g.id = o.gebruiker_id WHERE g.gebruikersnaam = 'mes.operator' LIMIT 1) AS op,
      (SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam = 'mes.quality.approver') AS quality,
      (SELECT id FROM fabriek.pc ORDER BY naam LIMIT 1) AS pc
    FROM fabriek.lot n JOIN fabriek.lot_contract_snapshot x ON x.lot_id = n.id WHERE n.status = 'gereed' AND n.direct_product_id IS NULL ORDER BY n.lotnummer LIMIT 1`);
  await q("INSERT INTO fabriek.herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,id,'fictief',$2 FROM fabriek.processtap WHERE code='PS18'", [open.lot, open.quality]);
  await db.query("BEGIN");
  await db.query("SET LOCAL search_path = fabriek, public");
  const packing = (await db.query("SELECT start_stap('PS18',NULL,$1,$2,$3) AS id", [open.lot, open.pc, open.op])).rows[0].id;
  await db.query("COMMIT");
  const uses = async () => q(`SELECT u.id, e.code, g.gebruikersnaam AS who FROM fabriek.lot_contract_equipment_use u JOIN fabriek.equipment e ON e.id = u.equipment_id
      JOIN fabriek.gebruiker g ON g.id = u.selected_by WHERE u.registration_id = $1`, [packing]);
  const queued = () => page.evaluate(() => new Promise((ok, fail) => {
    const request = indexedDB.open("batch-invoer");
    request.onerror = () => fail(request.error);
    request.onsuccess = () => { const all = request.result.transaction("wachtrij").objectStore("wachtrij").getAll(); all.onsuccess = () => { ok(all.result.length); request.result.close(); }; };
  }));
  const row = page.locator('.veld[data-code="LIJN"]');
  const chooseButton = row.getByRole("button", { name: "Kiezen", exact: true });
  const notice = page.getByText("Een middel kiezen kan alleen met verbinding.");
  const reopen = async () => {
    await page.evaluate(() => { location.hash = "#/wachtrij"; });
    await page.getByRole("heading", { level: 1 }).waitFor();
    await page.evaluate((id) => { location.hash = `#/reg/${id}`; }, packing);
    await page.getByRole("heading", { name: "Middelen", exact: true }).waitFor();
  };
  await page.goto(`${BASIS}/invoer/#/reg/${packing}`);
  await chooseButton.waitFor();
  const freeLine = await row.locator("select").evaluate((s) => [...s.options].find((o) => o.value && !o.disabled)?.value);
  check("Er is een vrije verpakkingslijn te kiezen", !!freeLine);
  await context.setOffline(true);
  await notice.waitFor();
  check("Zonder verbinding: knop Kiezen uit, reden zichtbaar", await chooseButton.isDisabled());
  await shot("04-middel-zonder-verbinding");
  await reopen();
  check("Heropenen zonder verbinding: nog geen keuze, knop uit", await chooseButton.isDisabled() && (await uses()).length === 0 && (await queued()) === 0);
  await context.setOffline(false);
  await page.waitForFunction(() => ![...document.querySelectorAll("button")].find((b) => b.textContent === "Kiezen")?.disabled, null, { timeout: 20000 });
  await row.locator("select").selectOption(freeLine);
  const sentRequest = page.waitForRequest((r) => r.url().endsWith(`/registraties/${packing}/middelen`) && r.method() === "POST");
  await chooseButton.click();
  const request = await sentRequest;
  await row.locator(".veld-waarde").waitFor();
  const stored = await uses();
  check("Met verbinding: de server legt precies één keuze vast op naam van de gebruiker", stored.length === 1 && stored[0].code === freeLine && stored[0].who === "mes.supervisor", JSON.stringify(stored));
  check("Het scherm toont de bevestigde keuze, niets in de wachtrij", (await row.locator(".veld-waarde").innerText()).trim() === freeLine && (await queued()) === 0);
  await shot("05-middel-gekozen");
  const post = async (body, authorization = request.headers().authorization) => (await fetch(`${BASIS}/registraties/${packing}/middelen`, {
    method: "POST", headers: { "content-type": "application/json", authorization }, body: JSON.stringify(body) })).status;
  check("Hetzelfde verzoek nogmaals: geaccepteerd zonder tweede keuze", (await post(request.postDataJSON())) === 200 && (await uses()).length === 1);
  check("Hetzelfde verzoek-id met een ander middel: geweigerd", (await post({ ...request.postDataJSON(), middel: "M-01" })) >= 400 && (await uses()).length === 1);
  check("Een eis die niet bij deze stap hoort: geweigerd", (await post({ id: crypto.randomUUID(), eis: "ONBEKEND", middel: freeLine })) >= 400);
  const [station] = await q("SELECT naam FROM fabriek.pc WHERE id = $1", [open.pc]);
  const signIn = await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: "mes.quality.approver", wachtwoord: "demo", pc: station.naam }) })).json();
  const denied = await post({ id: crypto.randomUUID(), eis: "LIJN", middel: freeLine }, `Bearer ${signIn.token}`);
  check("Zonder uitvoeringsrecht: geweigerd", !!signIn.token && denied === 403 && (await uses()).length === 1, String(denied));
  await reopen();
  check("Heropenen met verbinding: keuze staat er", (await row.innerText()).includes(freeLine));
  await context.setOffline(true);
  await reopen();
  check("Heropenen zonder verbinding: bevestigde keuze staat er", (await row.innerText()).includes(freeLine));
  await context.setOffline(false);

  console.log("\nInvoerscherm: server nog bezig na de tijdslimiet (G-163-B1 V02)");
  // Verwachtingen vooraf: de eerste transactie hangt echt (rij vergrendeld). Na de tijdslimiet is alleen Controleer
  // mogelijk; die wacht op de eerste poging en er ontstaat precies één keuze, met het eerste verzoek-id. Daarna herladen.
  const [late] = await q(`SELECT n.id AS lot FROM fabriek.lot n JOIN fabriek.lot_contract_snapshot x ON x.lot_id = n.id
    WHERE n.status = 'gereed' AND n.direct_product_id IS NULL AND n.id <> $1 AND NOT EXISTS (SELECT 1 FROM fabriek.herbewerking h WHERE h.lot_id = n.id) ORDER BY n.lotnummer LIMIT 1`, [open.lot]);
  await q("INSERT INTO fabriek.herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,id,'fictief',$2 FROM fabriek.processtap WHERE code='PS18'", [late.lot, open.quality]);
  await db.query("BEGIN");
  await db.query("SET LOCAL search_path = fabriek, public");
  const latePacking = (await db.query("SELECT start_stap('PS18',NULL,$1,$2,$3) AS id", [late.lot, open.pc, open.op])).rows[0].id;
  await db.query("COMMIT");
  const lateUses = () => q(`SELECT u.id, e.code FROM fabriek.lot_contract_equipment_use u JOIN fabriek.equipment e ON e.id = u.equipment_id WHERE u.registration_id = $1`, [latePacking]);
  await page.evaluate((id) => { location.hash = `#/reg/${id}`; }, latePacking);
  await page.waitForFunction(() => [...document.querySelectorAll("button")].find((b) => b.textContent === "Kiezen")?.disabled === false, null, { timeout: 20000 });
  const lateLine = await row.locator("select").evaluate((s) => [...s.options].find((o) => o.value && !o.disabled)?.value);

  console.log("\nUitzondering van de ploegleider bij niet-verzonden invoer (D166)");
  // Verwachtingen vooraf: invoer van een ander op deze pc houdt de keuze tegen; alleen een ploegleider met reden en
  // wachtwoord kan dat opheffen; de server bewaart precies één open zaak zonder inhoud van de ander.
  await page.evaluate((id) => new Promise((ok, fail) => {
    const request = indexedDB.open("batch-invoer");
    request.onerror = () => fail(request.error);
    request.onsuccess = () => { const tx = request.result.transaction("wachtrij", "readwrite");
      tx.objectStore("wachtrij").add({ omschrijving: "Fictieve meting", methode: "POST", pad: `/registraties/${id}/waarden`, registratieId: id, status: "beoordeling",
        body: { waarden: [{ id: crypto.randomUUID(), veldcode: "S18.1", gemeten: 81 }] }, fout: "Persoonlijke herkomst niet bevestigd; bewaard voor gecontroleerde beoordeling",
        aangemaakt: new Date().toISOString(), userId: "00000000-0000-4000-8000-00000000000b", operatorId: "00000000-0000-4000-8000-00000000000c" });
      tx.oncomplete = () => { request.result.close(); ok(); }; };
  }), latePacking);
  const cases = () => q("SELECT c.*, g.gebruikersnaam AS who FROM fabriek.execution_input_case c JOIN fabriek.gebruiker g ON g.id = c.user_id WHERE c.source_path = $1", [`/registraties/${latePacking}/middelen/uitzondering`]);
  await row.locator("select").selectOption(lateLine);
  await chooseButton.click();
  await page.getByText("Een ploegleider kan hier een uitzondering maken.").waitFor();
  check("Niet-verzonden invoer van een ander houdt de keuze tegen", (await lateUses()).length === 0);
  const exception = page.getByRole("button", { name: "Uitzondering maken", exact: true });
  await exception.waitFor();
  await shot("06a-uitzondering-nodig");
  const confirmException = async (password) => {
    await exception.click();
    await page.getByLabel("Reden").fill("Fictief: collega naar huis, lijn moet door");
    await page.getByLabel("Je wachtwoord (bevestiging)").fill(password);
    await shot("06b-uitzondering-venster");
    await page.getByRole("button", { name: "Uitzondering vastleggen", exact: true }).click();
  };
  // G-163-B2 N05: ook mét de kop van de offline wachtrij mag een geweigerd verzoek nergens met wachtwoord terechtkomen,
  // en het verzoek-id moet bruikbaar blijven voor de herhaling met het juiste wachtwoord.
  const queueHeaders = { "x-batchgui-moment": "2026-12-17T08:00:00.000Z", "x-batchgui-request-key": "00000000-0000-4000-8000-0000000005aa" };
  await page.route("**/middelen/uitzondering", (route) => route.continue({ headers: { ...route.request().headers(), ...queueHeaders } }));
  const attemptsBefore = (await q("SELECT count(*)::int AS n FROM fabriek.inlogpoging"))[0].n;
  const rejectedRequest = page.waitForRequest((r) => r.url().endsWith("/middelen/uitzondering") && r.method() === "POST");
  await confirmException("onjuist-fictief-5aa");
  const rejectedId = (await rejectedRequest).postDataJSON().id;
  await page.getByText("Het wachtwoord klopt niet").waitFor();
  await page.waitForTimeout(500);
  check("Onjuist wachtwoord: geen uitzondering, poging geteld", (await cases()).length === 0 && (await q("SELECT count(*)::int AS n FROM fabriek.inlogpoging"))[0].n > attemptsBefore);
  const leaks = async () => (await q(`SELECT (SELECT count(*) FROM fabriek.execution_input_case c WHERE c::text LIKE '%onjuist-fictief-5aa%' OR c.payload ? 'wachtwoord')
    + (SELECT count(*) FROM fabriek.config_log l WHERE l::text LIKE '%onjuist-fictief-5aa%') AS n`))[0].n;
  check("N05 het wachtwoord staat in geen enkele zaak of logregel", Number(await leaks()) === 0);
  const exceptionRequest = page.waitForRequest((r) => r.url().endsWith("/middelen/uitzondering") && r.method() === "POST");
  await confirmException("demo");
  const recorded = await exceptionRequest;
  await page.getByText("Uitzondering vastgelegd.").waitFor();
  await page.unroute("**/middelen/uitzondering");
  check("N05 herhaling met het juiste wachtwoord slaagt met hetzelfde verzoek-id", recorded.postDataJSON().id === rejectedId);
  const [made, ...more] = await cases();
  check("De server bewaart wie, waar, welk lot en waarom; geen inhoud en geen wachtwoord", more.length === 0 && made.who === "mes.supervisor" && made.status === "open" && made.pc_id && made.batchnummer &&
    made.stapcode === "PS18" && made.reason === "Fictief: collega naar huis, lijn moet door" && JSON.stringify(made.payload) === JSON.stringify({ scope: "equipment_selection", held_input_count: 1 }), JSON.stringify(made));
  check("De melding is weg en de invoer van de ander staat er nog", !(await exception.isVisible()) && (await queued()) === 1);
  const ask = async (change, authorization = recorded.headers().authorization, id = latePacking) => (await fetch(`${BASIS}/registraties/${id}/middelen/uitzondering`, { method: "POST",
    headers: { "content-type": "application/json", authorization }, body: JSON.stringify({ ...recorded.postDataJSON(), ...change }) })).status;
  check("Herhaling met hetzelfde verzoek-id: zelfde zaak", (await ask({})) === 200 && (await cases()).length === 1);
  check("Zelfde verzoek-id met andere reden: geweigerd", (await ask({ reden: "Iets anders" })) === 409);
  const tokenFor = async (user) => (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: user, wachtwoord: "demo", pc: (await q("SELECT naam FROM fabriek.pc WHERE id = $1", [open.pc]))[0].naam }) })).json()).token;
  const operatorToken = await tokenFor("mes.operator");
  check("Een operator kan geen uitzondering maken", !!operatorToken && (await ask({ id: crypto.randomUUID() }, `Bearer ${operatorToken}`)) === 403 && (await cases()).length === 1);
  const [batchStep] = await q("SELECT r.id FROM fabriek.stapregistratie r WHERE r.batch_id IS NOT NULL ORDER BY r.gestart_op DESC LIMIT 1");
  check("Geen uitzondering buiten een lotstap", [403, 409].includes(await ask({ id: crypto.randomUUID() }, undefined, batchStep.id)));
  // G-163-B2 N07: dezelfde persoon op een andere pc is geen herhaling van dit verzoek.
  const [otherStation] = await q("SELECT naam FROM fabriek.pc WHERE id <> $1 AND actief ORDER BY naam LIMIT 1", [open.pc]);
  const otherStationToken = (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: "mes.supervisor", wachtwoord: "demo", pc: otherStation.naam }) })).json()).token;
  check("N07 zelfde verzoek-id vanaf een andere pc: geweigerd", !!otherStationToken && (await ask({}, `Bearer ${otherStationToken}`)) === 409 && (await cases()).length === 1);
  // G-163-B2 N06 en N01: een uitzondering die de server niet kent geeft een vaste weigering; hetzelfde verzoek kan later niets meer vastleggen.
  const choose = async (body, extra = {}) => { const r = await fetch(`${BASIS}/registraties/${latePacking}/middelen`, { method: "POST",
    headers: { "content-type": "application/json", authorization: recorded.headers().authorization, ...extra }, body: JSON.stringify({ eis: "LIJN", middel: lateLine, ...body }) }); return { status: r.status, body: await r.json() }; };
  const lostException = crypto.randomUUID(), refusedId = crypto.randomUUID();
  const refused = await choose({ id: refusedId, uitzonderingen: [made.id, lostException] });
  check("N06 uitzondering bestaat niet op de server: geweigerd en precies die genoemd", refused.status === 409 && refused.body.outcome === "refused" &&
    JSON.stringify(refused.body.missing_exceptions) === JSON.stringify([lostException]) && (await lateUses()).length === 0, JSON.stringify(refused));
  const lateDuplicate = await choose({ id: refusedId });
  check("N01 een geweigerd verzoek dat later nog eens binnenkomt, legt niets vast", lateDuplicate.status === 409 && lateDuplicate.body.outcome === "refused" && (await lateUses()).length === 0 &&
    (await q("SELECT count(*)::int AS n FROM fabriek.lot_contract_equipment_refusal WHERE registration_id = $1", [latePacking]))[0].n === 1, JSON.stringify(lateDuplicate));
  const choiceCases = () => q("SELECT * FROM fabriek.execution_input_case WHERE source_path = $1", [`/registraties/${latePacking}/middelen`]);
  check("Rechtstreekse middelkeuze (nieuw invoerscherm): een weigering is geen offline zaak", (await choiceCases()).length === 0);
  // G-163-B3 V02 (D18, D124): een oudere pc heeft nog een middelkeuze in de wachtrij; de weigering wordt één zaak, ook bij herhaling.
  const oldRow = { id: crypto.randomUUID(), eis: "LIJN", middel: "ONBEKEND-F" };
  const oldHeaders = { "x-batchgui-moment": "2026-12-17T07:55:00.000Z", "x-batchgui-request-key": oldRow.id };
  const oldFirst = await choose(oldRow, oldHeaders), oldAgain = await choose(oldRow, oldHeaders);
  const [oldCase, ...extraCases] = await choiceCases();
  check("V02 oude wachtrijregel geweigerd: precies één zaak met de oorspronkelijke tijd en inhoud, ook na herhaling", oldFirst.status === 409 && oldAgain.status === 409 &&
    !!oldCase && extraCases.length === 0 && oldCase.status === "open" && oldCase.request_key === oldRow.id && new Date(oldCase.registered_at).toISOString() === oldHeaders["x-batchgui-moment"] &&
    JSON.stringify(oldCase.payload) === JSON.stringify(oldRow) && (await lateUses()).length === 0, JSON.stringify({ oldFirst, oldCase }));
  check("V02 en de weigering is ook als vaste uitslag vastgelegd", (await q("SELECT count(*)::int AS n FROM fabriek.lot_contract_equipment_refusal WHERE id = $1", [oldRow.id]))[0].n === 1);
  await page.waitForFunction(() => [...document.querySelectorAll("button")].find((b) => b.textContent === "Kiezen")?.disabled === false, null, { timeout: 20000 });

  console.log("\nVervolg: server nog bezig na de tijdslimiet");
  const sent = [];
  page.on("request", (r) => { if (r.method() === "POST" && r.url().endsWith(`/registraties/${latePacking}/middelen`)) sent.push(r.postDataJSON()); });
  await db.query("BEGIN");
  await db.query("SELECT id FROM fabriek.stapregistratie WHERE id = $1 FOR UPDATE", [latePacking]);
  await row.locator("select").selectOption(lateLine);
  await chooseButton.click();
  const verify = row.getByRole("button", { name: `Controleer ${lateLine}`, exact: true });
  await verify.waitFor({ timeout: 30000 });
  check("Na de tijdslimiet: uitkomst onzeker, geen ander middel te kiezen", sent.length === 1 && await row.locator("select").isDisabled() && (await chooseButton.count()) === 0);
  await shot("06-middel-onzeker");
  check("De server heeft nog niets vastgelegd", (await lateUses()).length === 0);
  await page.waitForFunction((name) => [...document.querySelectorAll("button")].find((b) => b.textContent === name)?.disabled === false, `Controleer ${lateLine}`, { timeout: 20000 });
  await verify.click();
  await page.waitForTimeout(1000);
  const waiting = sent.length === 2 && (await row.locator(".veld-waarde").count()) === 0;
  await db.query("COMMIT");
  await row.locator(".veld-waarde").waitFor({ timeout: 20000 });
  const lateStored = await lateUses();
  check("Controleer wacht op de eerste poging en geeft precies één keuze met het eerste verzoek-id", waiting && lateStored.length === 1 && lateStored[0].code === lateLine &&
    lateStored[0].id === sent[0].id && sent[1].id === sent[0].id, JSON.stringify({ sent, lateStored }));
  check("N06 de keuze steunt op de vastgelegde uitzondering", JSON.stringify(sent[0].uitzonderingen) === JSON.stringify([made.id]));
  // G-163-B2 N02: twee eisen met hetzelfde middel als kandidaat. De tweede eis bestaat alleen binnen deze teruggedraaide transactie.
  await db.query("BEGIN");
  try {
    await db.query("SET LOCAL search_path = fabriek, public");
    const { rows: [person] } = await db.query("SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.supervisor'");
    const { rows: [session] } = await db.query("SELECT session_proof FROM execution_session_login('mes.supervisor','demo',$1)", [station.naam]);
    await db.query("SELECT execution_bind_transaction($1,$2)", [session.session_proof, person.id]);
    await db.query("ALTER FUNCTION lot_contract_step_equipment(uuid) RENAME TO lot_contract_step_equipment_frozen");
    await db.query(`CREATE FUNCTION lot_contract_step_equipment(p_reg uuid) RETURNS TABLE(requirement_code text,element_code text,description text,equipment_class_id uuid,
      equipment_class_code text,required_count integer,minimum_capacity numeric,capacity_unit_id uuid,capacity_property_definition_id uuid) LANGUAGE sql STABLE AS $f$
      SELECT * FROM fabriek.lot_contract_step_equipment_frozen(p_reg) UNION ALL
      SELECT 'E2',element_code,description,equipment_class_id,equipment_class_code,required_count,minimum_capacity,capacity_unit_id,capacity_property_definition_id
        FROM fabriek.lot_contract_step_equipment_frozen(p_reg) WHERE requirement_code = 'LIJN' $f$`);
    const decide = async (id, need) => (await db.query("SELECT lot_contract_equipment_decide($1,$2,$3,$4,'{}',NULL,$5,$6) AS d", [id, latePacking, need, lateLine, made.operator_id, open.pc])).rows[0].d;
    const id = crypto.randomUUID();
    const other = await decide(id, "E2"), again = await decide(id, "E2"), same = await decide(crypto.randomUUID(), "LIJN");
    check("N02 middel al gekozen voor een andere eis: vaste weigering met reden, ook bij herhaling", other.status === "refused" && other.reason.includes("al gekozen voor LIJN") &&
      again.status === "refused" && again.reason === other.reason, JSON.stringify(other));
    check("N02 middel al gekozen voor dezelfde eis: bevestigd", same.status === "already_chosen", JSON.stringify(same));
    // N07: ook buiten de API om zijn pc en invoerder verplicht en moeten ze kloppen.
    for (const [label, operator, pc] of [["zonder pc", made.operator_id, null], ["zonder invoerder", null, open.pc], ["met onbekende pc", made.operator_id, crypto.randomUUID()]]) {
      await db.query("SAVEPOINT identity");
      const code = await db.query("SELECT held_input_exception_record($1,$2,1,'Fictieve reden','demo',$3,$4)", [crypto.randomUUID(), latePacking, operator, pc]).then(() => "gelukt", (e) => e.code);
      await db.query("ROLLBACK TO SAVEPOINT identity");
      check(`N07 uitzondering ${label}: geweigerd`, code === "42501", code);
    }
  } finally { await db.query("ROLLBACK"); }
  await page.reload();
  await row.locator(".veld-waarde").waitFor({ timeout: 20000 });
  check("Na herladen: de keuze staat er en er is niets meer te controleren", (await row.locator(".veld-waarde").innerText()).trim() === lateLine && (await verify.count()) === 0);
  await page.goto(`${BASIS}/portaal/#/productie/offline-invoer`);
  const card = page.locator(".offline-zaak").filter({ hasText: "Middel gekozen terwijl er nog invoer op de pc stond" });
  await card.waitFor();
  const cardText = await card.innerText();
  check("Portaal: uitzondering zichtbaar met reden en alleen Nagekeken", cardText.includes("Reden van de ploegleider: Fictief: collega naar huis") && cardText.includes("mes.supervisor") &&
    await card.getByRole("button", { name: "Nagekeken", exact: true }).count() === 1 && await card.getByRole("button", { name: "Afwijzen", exact: true }).count() === 0);
  await shot("07-portaal-uitzondering");
  await card.getByRole("button", { name: "Nagekeken", exact: true }).click();
  await page.getByLabel("Reden").fill("Zelf nagekeken");
  await page.getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await page.locator("dialog").getByRole("button", { name: "Afgehandeld", exact: true }).click();
  await page.waitForTimeout(800);
  check("De maker kan zijn eigen uitzondering niet sluiten", (await cases())[0].status === "open");
  // G-163-B2 N08: een tweede bevoegde kan haar niet afwijzen, wel nakijken; daarna blijft zij geldig voor de keuze.
  await q("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f163.reviewer','pending',fabriek.wachtwoord_hash('demo'))");
  await q("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,'shift_supervisor' FROM fabriek.gebruiker WHERE gebruikersnaam = 'f163.reviewer'");
  const reviewer = (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ gebruikersnaam: "f163.reviewer", wachtwoord: "demo" }) })).json()).token;
  const resolve = async (besluit) => (await fetch(`${BASIS}/conflicten/offline-invoer/${made.id}/afhandelen`, { method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${reviewer}` }, body: JSON.stringify({ besluit, reden: "Fictief nagekeken", wachtwoord: "demo" }) })).status;
  check("N08 tweede bevoegde: afwijzen geweigerd, zaak blijft open", !!reviewer && (await resolve("rejected")) === 422 && (await cases())[0].status === "open");
  check("N08 tweede bevoegde: nagekeken", (await resolve("handled")) === 200 && (await cases())[0].status === "handled");
  check("N06 een nagekeken uitzondering blijft geldig", JSON.stringify((await q("SELECT fabriek.held_input_exception_missing($1,ARRAY[$2]::uuid[]) AS m", [latePacking, made.id]))[0].m) === "[]");

  console.log("\nWerk klaar zonder verbinding: gebruikt middel melden (#169 pakket 3, D172)");
  // Verwachtingen vooraf:
  // - Zonder verbinding is Kiezen uit en staat "Werk klaar melden" klaar. De melding gaat in de wachtrij met de tijd van de
  //   melding; er wordt niets gekozen en afronden blijft uit.
  // - Met verbinding toetst de server het middel op het gemelde moment. Vrij toen: het staat vast als gekozen, met die tijd.
  //   Toen elders in gebruik: een open zaak "Gebruikt middel gemeld"; niets vastgelegd, Kiezen niet aangeboden.
  // - Akkoord van een ándere ploegleider legt het middel vast op naam van de melder met de tijd van de melding; de melder zelf
  //   kan dat niet. Geblokkeerd op het gemelde moment: geen Akkoord mogelijk, Niet akkoord legt niets vast. Pas na dat
  //   moment geblokkeerd: gewoon gekozen. Een moment in de toekomst gaat naar de ploegleider.
  // - Hetzelfde verzoek nog eens: dezelfde uitkomst, geen tweede vastlegging. Zonder uitvoeringsrecht: geweigerd.
  const newPacking = async () => {
    const [lot] = await q(`SELECT n.id FROM fabriek.lot n JOIN fabriek.lot_contract_snapshot x ON x.lot_id = n.id
      WHERE n.status = 'gereed' AND n.direct_product_id IS NULL AND NOT EXISTS (SELECT 1 FROM fabriek.herbewerking h WHERE h.lot_id = n.id) ORDER BY n.lotnummer LIMIT 1`);
    await q("INSERT INTO fabriek.herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,id,'fictief',$2 FROM fabriek.processtap WHERE code='PS18'", [lot.id, open.quality]);
    await db.query("BEGIN");
    await db.query("SET LOCAL search_path = fabriek, public");
    const id = (await db.query("SELECT start_stap('PS18',NULL,$1,$2,$3) AS id", [lot.id, open.pc, open.op])).rows[0].id;
    await db.query("COMMIT");
    return id;
  };
  const usesOf = (id) => q(`SELECT u.id, e.code, g.gebruikersnaam AS who, u.device_at FROM fabriek.lot_contract_equipment_use u JOIN fabriek.equipment e ON e.id = u.equipment_id
      JOIN fabriek.gebruiker g ON g.id = u.selected_by WHERE u.registration_id = $1`, [id]);
  const reportsOf = (id) => q(`SELECT x.*, c.status AS case_status, c.reason_code FROM fabriek.lot_contract_equipment_report x
      LEFT JOIN fabriek.execution_input_case c ON c.id = x.case_id WHERE x.registration_id = $1 ORDER BY x.recorded_at`, [id]);
  // Eerst weg van het oude scherm, zodat het wachten op "Middelen" niet het vorige scherm vindt.
  const openReg = async (id) => {
    await page.evaluate(() => { location.hash = "#/wachtrij"; });
    await page.getByRole("heading", { level: 1 }).waitFor();
    await page.waitForFunction(() => !document.querySelector(".veld-code"));
    await page.evaluate((x) => { location.hash = `#/reg/${x}`; }, id);
    await page.getByRole("heading", { name: "Middelen", exact: true }).waitFor();
  };
  const reportButton = row.getByRole("button", { name: "Werk klaar melden", exact: true });
  const reportLine = async (line) => {
    await row.locator("select").selectOption(line);
    await reportButton.click();
    await dialoog().getByRole("button", { name: "Werk klaar melden", exact: true }).click();
    await row.getByText(`${line} gemeld als gebruikt, nog niet verstuurd`).waitFor();
  };
  const finish = page.getByRole("button", { name: "Stap afronden", exact: true });
  const p3 = await newPacking(), p4 = await newPacking();
  const busyLines = await q(`SELECT e.code FROM fabriek.lot_contract_equipment_use u JOIN fabriek.equipment e ON e.id = u.equipment_id
      JOIN fabriek.stapregistratie r ON r.id = u.registration_id WHERE r.status = 'open'`);
  // Beide stappen eerst met verbinding openen: de pc kent dan de lijnen zoals ze toen waren.
  await page.goto(`${BASIS}/invoer/#/reg/${p4}`);
  await chooseButton.waitFor();
  const reportedLine = await row.locator("select").evaluate((s) => [...s.options].find((o) => o.value && !o.disabled)?.value);
  await openReg(p3);
  await chooseButton.waitFor();
  check("Pakket 3: er is een vrije lijn om te melden", !!reportedLine && !busyLines.some((b) => b.code === reportedLine), reportedLine);
  await page.waitForFunction(() => [...document.querySelectorAll("button")].find((b) => b.textContent === "Kiezen")?.disabled === false, null, { timeout: 20000 });
  check("Met verbinding: geen knop Werk klaar melden", await reportButton.isHidden() && await row.locator("button", { hasText: "Werk klaar melden" }).count() === 1);
  const reports = () => page.evaluate(() => new Promise((ok, fail) => {
    const request = indexedDB.open("batch-invoer");
    request.onerror = () => fail(request.error);
    request.onsuccess = () => { const all = request.result.transaction("wachtrij").objectStore("wachtrij").getAll();
      all.onsuccess = () => { ok(all.result.filter((a) => a.pad.endsWith("/middelen/gemeld"))); request.result.close(); }; };
  }));
  const reportRequests = [];
  // Alleen verzoeken die de server werkelijk bereikten (een poging zonder verbinding telt niet).
  page.on("response", (r) => { if (r.request().method() === "POST" && r.url().endsWith("/middelen/gemeld")) reportRequests.push(r.request()); });
  await context.setOffline(true);
  await reportButton.waitFor();
  check("Zonder verbinding: Kiezen uit, Werk klaar melden zichtbaar", await chooseButton.isDisabled() && await reportButton.isVisible());
  await row.locator("select").selectOption(reportedLine);
  await reportButton.click();
  await dialoog().getByText(/bewaart dit met de tijd van nu/).waitFor();
  await shot("08-werk-klaar-melden-venster");
  await dialoog().getByRole("button", { name: "Werk klaar melden", exact: true }).click();
  await row.getByText(`${reportedLine} gemeld als gebruikt, nog niet verstuurd`).waitFor();
  const t3 = Date.now();
  const [pending3] = await reports();
  check("Melding staat in de wachtrij met eis en middel, niets gekozen, afronden uit", (await reports()).length === 1 && pending3.status === "wacht" &&
    pending3.body.eis === "LIJN" && pending3.body.middel === reportedLine && (await usesOf(p3)).length === 0 && await finish.isDisabled(),
    JSON.stringify(pending3));
  await shot("09-werk-klaar-gemeld");
  // Dezelfde lijn in de tweede stap, iets later; de pc wist nog niet dat die lijn intussen in de eerste stap is gebruikt.
  await page.waitForTimeout(1200);
  await openReg(p4);
  await reportLine(reportedLine);
  check("Tweede melding in de wachtrij; niets verstuurd", (await reports()).length === 2 && reportRequests.length === 0);
  await page.waitForTimeout(1500);
  await context.setOffline(false);
  for (let i = 0; i < 60 && (await reports()).length; i++) await page.waitForTimeout(500);
  check("Met verbinding: beide meldingen verstuurd en uit de wachtrij", (await reports()).length === 0 && reportRequests.length === 2);
  const [used3] = await usesOf(p3);
  const [rep3] = await reportsOf(p3);
  check("Met verbinding: de eerste melding staat vast als gekozen, op naam van de melder", !!used3 && used3.code === reportedLine && used3.who === "mes.supervisor" &&
    rep3?.outcome === "chosen" && rep3.use_id === used3.id, JSON.stringify([used3, rep3]));
  check("Met de tijd van de melding op de pc, niet die van het versturen", !!used3 && Math.abs(new Date(used3.device_at).getTime() - new Date(pending3.aangemaakt).getTime()) < 1000 &&
    new Date(used3.device_at).getTime() <= t3, `${used3?.device_at} ${pending3.aangemaakt}`);
  const [rep4] = await reportsOf(p4);
  check("Tweede melding: lijn was toen elders in gebruik, dus open zaak en niets vastgelegd",
    rep4?.outcome === "review" && rep4.problem === "in_use" && rep4.case_status === "open" && rep4.reason_code === "equipment_reported" && (await usesOf(p4)).length === 0,
    JSON.stringify(rep4));
  await page.reload();
  await row.getByText(/de ploegleider beoordeelt het/).waitFor({ timeout: 20000 });
  check("Het scherm toont dat de ploegleider beoordeelt; Kiezen niet aangeboden, afronden uit",
    (await chooseButton.count()) === 0 && await finish.isDisabled() && (await row.innerText()).includes("elders in gebruik"));
  await shot("10-gemeld-ploegleider-beoordeelt");
  await openReg(p3);
  check("Eerste stap: lijn gekozen, geen melding meer", (await row.locator(".veld-waarde").innerText()).trim() === reportedLine && !(await row.innerText()).includes("gemeld"));

  // Herhaling en bevoegdheid, met de koppen die de wachtrij meestuurde.
  const sentReport = reportRequests[0];
  const resend = async (body, headers = {}) => (await fetch(sentReport.url(), { method: "POST",
    headers: { ...sentReport.headers(), "content-type": "application/json", ...headers }, body: JSON.stringify(body) })).status;
  check("Hetzelfde verzoek nog eens: aangenomen, geen tweede vastlegging", (await resend(sentReport.postDataJSON())) === 200 &&
    (await usesOf(p3)).length === 1 && (await reportsOf(p3)).length === 1);
  check("Hetzelfde verzoek-id met een ander middel: geweigerd", (await resend({ ...sentReport.postDataJSON(), middel: "V-01" })) >= 400 && (await reportsOf(p3)).length === 1);
  const [station3] = await q("SELECT naam FROM fabriek.pc WHERE id = $1", [open.pc]);
  const qa = (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: "mes.quality.approver", wachtwoord: "demo", pc: station3.naam }) })).json()).token;
  check("Zonder uitvoeringsrecht: geweigerd", (await resend({ id: crypto.randomUUID(), eis: "LIJN", middel: reportedLine }, { authorization: `Bearer ${qa}` })) === 403);

  // Portaal: de melder ziet de zaak, maar beslist niet zelf; een andere ploegleider geeft akkoord.
  await page.goto(`${BASIS}/portaal/#/productie/offline-invoer`);
  const reportCard = page.locator(".offline-zaak").filter({ hasText: "Gebruikt middel gemeld zonder verbinding" });
  await reportCard.waitFor();
  const reportText = await reportCard.innerText();
  check("Portaal: zaak met middel, eis, tijd van de melding, reden en Akkoord/Niet akkoord",
    reportText.includes(`Gemeld: ${reportedLine} gebruikt voor LIJN`) && reportText.includes("elders in gebruik") && reportText.includes("mes.supervisor") &&
    await reportCard.getByRole("button", { name: "Akkoord", exact: true }).count() === 1 && await reportCard.getByRole("button", { name: "Niet akkoord", exact: true }).count() === 1);
  await shot("11-portaal-gemeld-middel");
  await reportCard.getByRole("button", { name: "Akkoord", exact: true }).click();
  await page.getByLabel("Reden").fill("Zelf akkoord");
  await page.getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await page.locator("dialog").getByRole("button", { name: "Akkoord", exact: true }).click();
  await page.waitForTimeout(800);
  check("De melder kan zijn eigen melding niet goedkeuren", (await reportsOf(p4))[0].case_status === "open" && (await usesOf(p4)).length === 0);
  await q("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f172.reviewer','pending',fabriek.wachtwoord_hash('demo'))");
  await q("INSERT INTO fabriek.authorization_grant(user_id,role_code) SELECT id,'shift_supervisor' FROM fabriek.gebruiker WHERE gebruikersnaam = 'f172.reviewer'");
  const reviewer172 = (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: "f172.reviewer", wachtwoord: "demo" }) })).json()).token;
  const decide = async (caseId, besluit) => (await fetch(`${BASIS}/conflicten/offline-invoer/${caseId}/afhandelen`, { method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${reviewer172}` }, body: JSON.stringify({ besluit, reden: "Fictief beoordeeld", wachtwoord: "demo" }) })).status;
  check("Andere ploegleider: Akkoord", !!reviewer172 && (await decide(rep4.case_id, "handled")) === 200);
  const [used4] = await usesOf(p4);
  const [after4] = await reportsOf(p4);
  check("Akkoord: lijn vastgelegd op naam van de melder, met de tijd van de melding; zaak afgehandeld",
    used4?.code === reportedLine && used4.who === "mes.supervisor" && used4.device_at?.getTime() === rep4.device_at?.getTime() &&
    after4.decision === "accepted" && after4.use_id === used4.id && after4.case_status === "handled", JSON.stringify([used4, after4]));
  await page.goto(`${BASIS}/invoer/#/reg/${p4}`);
  await row.locator(".veld-waarde").waitFor({ timeout: 20000 });
  check("Invoerscherm na akkoord: lijn gekozen, geen melding meer", (await row.locator(".veld-waarde").innerText()).trim() === reportedLine && !(await row.innerText()).includes("gemeld"));

  // Het gemelde moment telt. Een lijn die pas ná de melding werd geblokkeerd: gekozen. Een lijn die toen al geblokkeerd
  // was: geen Akkoord mogelijk. Een moment in de toekomst: naar de ploegleider.
  const p5 = await newPacking(), p6 = await newPacking();
  const [others] = await q(`SELECT array_agg(e.code ORDER BY e.code) AS codes FROM fabriek.equipment e WHERE e.code IN ('V-01','V-02','V-03') AND e.code <> $1`, [reportedLine]);
  const [lineA, lineB] = others.codes;
  const [lastUseA] = await q(`SELECT max(coalesce(u.device_at,u.recorded_at)) AS t FROM fabriek.lot_contract_equipment_use u JOIN fabriek.equipment e ON e.id = u.equipment_id WHERE e.code = $1`, [lineA]);
  const before = new Date((lastUseA.t ? new Date(lastUseA.t).getTime() : Date.now()) - 60_000);
  const block = async (code, status) => q(`INSERT INTO fabriek.equipment_status_history(equipment_id,revision,status,reason,created_by)
      SELECT e.id, coalesce((SELECT max(revision) FROM fabriek.equipment_status_history h WHERE h.equipment_id = e.id),0)+1, $2, 'Fictief', $3
        FROM fabriek.equipment e WHERE e.code = $1`, [code, status, open.quality]);
  await block(lineA, "blocked");
  const reportAt = async (reg, line, at) => (await fetch(`${BASIS}/registraties/${reg}/middelen/gemeld`, { method: "POST",
    headers: { ...sentReport.headers(), "content-type": "application/json", "x-batchgui-moment": at.toISOString(), "x-batchgui-verzonden": new Date().toISOString() },
    body: JSON.stringify({ id: crypto.randomUUID(), eis: "LIJN", middel: line }) })).status;
  check("Geblokkeerd pas na het gemelde moment (en toen vrij): gekozen", (await reportAt(p5, lineA, before)) === 200 &&
    (await usesOf(p5))[0]?.code === lineA && (await reportsOf(p5))[0]?.outcome === "chosen", JSON.stringify(await reportsOf(p5)));
  check("Een moment in de toekomst: naar de ploegleider", (await reportAt(p6, lineB, new Date(Date.now() + 3_600_000))) === 200 &&
    (await reportsOf(p6))[0]?.problem === "time" && (await usesOf(p6)).length === 0);
  await block(lineB, "blocked");
  check("Geblokkeerd op het gemelde moment: naar de ploegleider", (await reportAt(p6, lineB, new Date())) === 200 &&
    (await reportsOf(p6))[1]?.problem === "blocked" && (await usesOf(p6)).length === 0, JSON.stringify(await reportsOf(p6)));
  const [timeCase, blockedCase] = await reportsOf(p6);
  await page.goto(`${BASIS}/portaal/#/productie/offline-invoer`);
  const blockedCard = page.locator(".offline-zaak").filter({ hasText: "geblokkeerd tijdens deze stap" });
  await blockedCard.waitFor();
  check("Portaal: bij een geblokkeerd middel alleen Niet akkoord", await blockedCard.getByRole("button", { name: "Akkoord", exact: true }).count() === 0 &&
    await blockedCard.getByRole("button", { name: "Niet akkoord", exact: true }).count() === 1 && (await blockedCard.innerText()).includes("ook niet met akkoord"));
  await shot("12-portaal-geblokkeerd-middel");
  check("Akkoord op een geblokkeerd middel: geweigerd, niets vastgelegd", (await decide(blockedCase.case_id, "handled")) >= 400 &&
    (await usesOf(p6)).length === 0 && (await reportsOf(p6))[1].case_status === "open");
  check("Niet akkoord: besluit vastgelegd, niets gekozen", (await decide(blockedCase.case_id, "rejected")) === 200 &&
    (await reportsOf(p6))[1].decision === "rejected" && (await reportsOf(p6))[1].case_status === "rejected" && (await usesOf(p6)).length === 0);
  // G-169-B6 S01: de melding met een onbruikbaar moment ging naar de ploegleider vóór de blokkade; nu is de lijn tijdens de
  // stap geblokkeerd geweest. Dan geen Akkoord, ook al staat er een andere reden bij de zaak.
  check("S01 onbruikbaar moment en tijdens de stap geblokkeerd: Akkoord geweigerd", (await decide(timeCase.case_id, "handled")) >= 400 &&
    (await usesOf(p6)).length === 0 && (await reportsOf(p6))[0].case_status === "open");
  check("Niet akkoord op het toekomstige moment", (await decide(timeCase.case_id, "rejected")) === 200);
  await block(lineB, "available");

  // #178 / D173 (S05 uit G-169-B7): een melding die bij ontvangst net te ver vooruit lag, blijft ook later "zonder bruikbaar
  // moment". Een korte blokkade tijdens de stap (daarna weer vrij) telt dan bij Akkoord, ook als de klok het gemelde moment
  // inmiddels heeft ingehaald. Een lijn zonder recente blokkade, zodat de melding om de tijd (niet de blokkade) naar de
  // ploegleider gaat. Ook niet een lijn die nu (al langer) geblokkeerd is (G-178-B1 T02): die zou om de blokkade gaan.
  const [calmLine] = await q(`SELECT e.code FROM fabriek.equipment e WHERE e.code IN ('V-01','V-02','V-03')
      AND NOT EXISTS (SELECT 1 FROM fabriek.equipment_status_history h WHERE h.equipment_id = e.id AND h.status = 'blocked' AND h.created_at > now() - interval '2 hours')
      AND (SELECT h.status FROM fabriek.equipment_status_history h WHERE h.equipment_id = e.id ORDER BY h.revision DESC LIMIT 1) IS DISTINCT FROM 'blocked'
      ORDER BY e.code LIMIT 1`);
  check("S05 voorbereiding: een lijn zonder recente blokkade", !!calmLine, "geen vrije lijn");
  if (calmLine) {
    const p8 = await newPacking();
    const aheadMs = 15 * 60_000 + 4_000;
    const reportedAhead = new Date(Date.now() + aheadMs);
    check("S05 net te ver vooruit gemeld: naar de ploegleider om de tijd", (await reportAt(p8, calmLine.code, reportedAhead)) === 200 &&
      (await reportsOf(p8))[0]?.problem === "time" && (await usesOf(p8)).length === 0, JSON.stringify(await reportsOf(p8)));
    const [aheadCase] = await reportsOf(p8);
    await block(calmLine.code, "blocked");
    await block(calmLine.code, "available");
    // Wachten tot de klok van de server het gemelde moment heeft ingehaald (binnen de speling van 15 minuten).
    const [{ wait }] = await q("SELECT greatest(0, extract(epoch FROM ($1::timestamptz - interval '15 minutes' - clock_timestamp())) * 1000 + 1500)::int AS wait", [aheadCase.device_at]);
    await page.waitForTimeout(wait);
    const [{ caught }] = await q("SELECT $1::timestamptz <= clock_timestamp() + interval '15 minutes' AS caught", [aheadCase.device_at]);
    check("S05 de klok heeft het gemelde moment ingehaald", caught === true);
    // G-178-B2 T02: de weigering moet om de blokkade gaan, niet om een andere reden (een andere fout zou hier anders ook groen geven).
    const refusal = await fetch(`${BASIS}/conflicten/offline-invoer/${aheadCase.case_id}/afhandelen`, { method: "POST",
      headers: { "content-type": "application/json", authorization: `Bearer ${reviewer172}` }, body: JSON.stringify({ besluit: "handled", reden: "Fictief beoordeeld", wachtwoord: "demo" }) });
    const refusalBody = await refusal.json().catch(() => ({}));
    check("S05 Akkoord geweigerd om de blokkade tijdens de stap, niets vastgelegd", refusal.status >= 400 && /geblokkeerd tijdens deze stap/.test(refusalBody?.fout ?? "") &&
      (await usesOf(p8)).length === 0 && (await reportsOf(p8))[0].case_status === "open" && !(await reportsOf(p8))[0].decision, `${refusal.status} ${JSON.stringify(refusalBody)}`);
    check("S05 Niet akkoord blijft mogelijk", (await decide(aheadCase.case_id, "rejected")) === 200 && (await reportsOf(p8))[0].decision === "rejected");
  }

  // G-169-B6 S01: geblokkeerd én een andere reden (een menger is geen verpakkingslijn): de zaak noemt de blokkade en Akkoord
  // kan niet. G-169-B6 S02: een ploegleider zonder bevoegdheid voor dit product kan ook Niet akkoord niet geven.
  const p7 = await newPacking();
  const [mixer] = await q("SELECT code FROM fabriek.equipment WHERE code LIKE 'M-%' ORDER BY code DESC LIMIT 1");
  await block(mixer.code, "blocked");
  check("S01 geblokkeerd en van een andere soort: de zaak noemt de blokkade", (await reportAt(p7, mixer.code, new Date())) === 200 &&
    (await reportsOf(p7))[0]?.problem === "blocked", JSON.stringify(await reportsOf(p7)));
  const [mixerCase] = await reportsOf(p7);
  check("S01 Akkoord daarop geweigerd, niets vastgelegd", (await decide(mixerCase.case_id, "handled")) >= 400 && (await usesOf(p7)).length === 0);
  const [otherProduct] = await q(`SELECT p.id FROM fabriek.product p WHERE p.code LIKE 'PRD-%' AND p.id NOT IN
      (SELECT b.product_id FROM fabriek.batch b JOIN fabriek.stapregistratie r ON r.lot_id = b.lot_id WHERE r.id = $1) ORDER BY p.code LIMIT 1`, [p7]);
  await q("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ('f172.other','pending',fabriek.wachtwoord_hash('demo'))");
  await q("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'shift_supervisor',$1 FROM fabriek.gebruiker WHERE gebruikersnaam = 'f172.other'", [otherProduct.id]);
  const otherSupervisor = (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: "f172.other", wachtwoord: "demo" }) })).json()).token;
  const rejectAs = async (token) => (await fetch(`${BASIS}/conflicten/offline-invoer/${mixerCase.case_id}/afhandelen`, { method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${token}` }, body: JSON.stringify({ besluit: "rejected", reden: "Fictief beoordeeld", wachtwoord: "demo" }) })).status;
  check("S02 ploegleider voor een ander product: Niet akkoord geweigerd, zaak blijft open", !!otherSupervisor && (await rejectAs(otherSupervisor)) >= 400 &&
    (await reportsOf(p7))[0].case_status === "open" && !(await reportsOf(p7))[0].decision);
  check("S02 ploegleider voor dit lot: Niet akkoord", (await decide(mixerCase.case_id, "rejected")) === 200 && (await reportsOf(p7))[0].decision === "rejected");
  await block(mixer.code, "available");
  await page.goto(`${BASIS}/invoer/#/reg/${p6}`);
  await row.getByText(/geen akkoord van de ploegleider/).first().waitFor({ timeout: 20000 });
  check("Invoerscherm na Niet akkoord: melding zichtbaar en Kiezen weer mogelijk", await chooseButton.count() === 1 && await finish.isDisabled());
  await shot("13-geen-akkoord");

  console.log("\nLots in het werkpakket (#182, D176)");
  const [readyLot] = await q("SELECT n.id, n.lotnummer FROM fabriek.lot n JOIN fabriek.lot_contract_snapshot s ON s.lot_id = n.id WHERE n.status = 'gereed' AND n.direct_product_id IS NULL AND NOT EXISTS (SELECT 1 FROM fabriek.stapregistratie r WHERE r.lot_id = n.id AND r.status = 'open') AND NOT EXISTS (SELECT 1 FROM fabriek.herbewerking h WHERE h.lot_id = n.id AND h.status = 'open') ORDER BY n.lotnummer DESC LIMIT 1");
  await q("INSERT INTO fabriek.herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,(SELECT id FROM fabriek.processtap WHERE code='PS18'),'Fictief: opnieuw verpakken',id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.quality.approver'", [readyLot.id]);
  const [workstation] = await q("SELECT naam FROM fabriek.pc WHERE actief ORDER BY naam LIMIT 1");
  const operator = (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ gebruikersnaam: "mes.operator", wachtwoord: "demo", pc: workstation.naam }) })).json()).token;
  const asOperator = async (method, path, body) => { const r = await fetch(BASIS + path, { method, headers: { authorization: `Bearer ${operator}`, ...(body ? { "content-type": "application/json" } : {}) }, body: body && JSON.stringify(body) }); return { status: r.status, body: await r.json() }; };
  const packaged = (await asOperator("GET", "/werkvoorraad/werkpakket")).body.lots?.find((l) => l.lotnummer === readyLot.lotnummer);
  check("Lot met herbewerking in het pakket: stap, reden en receptgegevens", packaged?.step_code === "PS18" && packaged.rework === "Fictief: opnieuw verpakken" && packaged.context?.code === `LCR-${readyLot.lotnummer}` && packaged.context.fields.length > 0, JSON.stringify(packaged)?.slice(0, 300));
  const [other] = await q("SELECT id FROM fabriek.lot_contract_application WHERE lot_id = $1 AND id <> $2 LIMIT 1", [readyLot.id, packaged.application_id]);
  const wrongId = crypto.randomUUID();
  const wrong = await asOperator("POST", "/registraties", { id: wrongId, stapcode: "PS18", lotnummer: readyLot.lotnummer, lot_application_id: other.id });
  check("Start voor een andere receptfase geweigerd, niets vastgelegd", wrong.status === 409 && /andere receptfase/.test(wrong.body.fout) && (await q("SELECT 1 FROM fabriek.stapregistratie WHERE id = $1", [wrongId])).length === 0
    && (await q("SELECT 1 FROM fabriek.herbewerking WHERE lot_id = $1 AND status = 'open'", [readyLot.id])).length === 1, JSON.stringify(wrong));
  const rightId = crypto.randomUUID(), rightBody = { id: rightId, stapcode: "PS18", lotnummer: readyLot.lotnummer, lot_application_id: packaged.application_id };
  const right = await asOperator("POST", "/registraties", rightBody);
  const bounds = (fields, code, lo, hi) => { const f = fields.find((x) => (x.veld_code ?? x.code) === code); return f && [lo(f), hi(f)]; };
  const weighedField = packaged.context.fields.find((f) => f.process_lower !== null);
  check("Start met de juiste receptfase: de server geeft dezelfde grenzen als het pakket", right.status === 201 && JSON.stringify(bounds(right.body.velden, weighedField.veld_code, (v) => v.recept.procesgrens_min, (v) => v.recept.procesgrens_max))
    === JSON.stringify([weighedField.process_lower, weighedField.process_upper]), JSON.stringify(right.body).slice(0, 300));
  check("Dezelfde start nog eens geeft dezelfde registratie", (await asOperator("POST", "/registraties", rightBody)).status === 200);
  check("Een gestart lot staat niet meer in het pakket", !(await asOperator("GET", "/werkvoorraad/werkpakket")).body.lots.some((l) => l.lotnummer === readyLot.lotnummer));

  console.log("\nGecorrigeerde weging en verwachte start (G-H1-B1-01 en 02, D177)");
  const asUser = async (token, method, path, body) => { const r = await fetch(BASIS + path, { method, headers: { authorization: `Bearer ${token}`, ...(body ? { "content-type": "application/json" } : {}) }, body: body && JSON.stringify(body) }); return { status: r.status, body: await r.json() }; };
  const tokenOf = async (name) => (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ gebruikersnaam: name, wachtwoord: "demo", pc: workstation.naam }) })).json()).token;
  const supervisorToken = await tokenOf("mes.supervisor");
  // Lots die klaar zijn, met grenzen in PS18 op een eerdere lotweging.
  const weighedLots = await q(`SELECT DISTINCT n.id, n.lotnummer FROM fabriek.lot n JOIN fabriek.lot_contract_attempt a ON true JOIN fabriek.lot_contract_application p ON p.id = a.application_id AND p.lot_id = n.id
      JOIN fabriek.lot_contract_applied_scale s ON s.registration_id = a.registration_id JOIN fabriek.stapregistratie r ON r.id = a.registration_id JOIN fabriek.processtap ps ON ps.id = r.processtap_id AND ps.code = 'PS18'
    WHERE n.status = 'gereed' AND n.direct_product_id IS NULL AND n.id <> $1 AND NOT EXISTS (SELECT 1 FROM fabriek.stapregistratie x WHERE x.lot_id = n.id AND x.status = 'open')
      AND NOT EXISTS (SELECT 1 FROM fabriek.herbewerking h WHERE h.lot_id = n.id AND h.status = 'open')
      AND (SELECT count(*) FROM fabriek.lot_contract_application c WHERE c.lot_id = n.id AND c.application->>'step_id' = ps.id::text) = 1 ORDER BY n.lotnummer DESC LIMIT 4`, [readyLot.id]);
  check("Testdata heeft vier lots met grenzen op een lotweging", weighedLots.length === 4, JSON.stringify(weighedLots));
  const [corrected, unchanged, reordered, legacy] = weighedLots;
  const order = async (target, step = "PS18") => (await q("INSERT INTO fabriek.herbewerking(lot_id,processtap_id,reden,aangemaakt_door) SELECT $1,(SELECT id FROM fabriek.processtap WHERE code=$2),'Fictief: opnieuw',id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.quality.approver' RETURNING id", [target.id, step]))[0].id;
  const inPackage = async (target, token = operator) => (await asUser(token, "GET", "/werkvoorraad/werkpakket")).body.lots?.find((l) => l.lotnummer === target.lotnummer);
  const startBody = (target, l, extra = {}) => ({ id: crypto.randomUUID(), stapcode: "PS18", lotnummer: target.lotnummer, lot_application_id: l.application_id, weighing_basis: l.context.weighing_basis,
    expected_attempt: l.expectation.attempt, expected_rework_id: l.expectation.rework_id, ...extra });
  const orderId = await order(corrected), shown = await inPackage(corrected);
  check("Pakket noemt de weging, de verwachte poging en de herbewerkingsopdracht", shown?.context?.weighing_basis.length > 0 && shown.expectation.attempt === 2 && shown.expectation.rework_id === orderId, JSON.stringify(shown?.expectation));
  const waitingRow = (await asOperator("GET", "/werkvoorraad/PS18")).body.wachtend.find((w) => w.nummer === corrected.lotnummer);
  check("Werkvoorraad: lotcontract en dezelfde verwachting", waitingRow?.lot_contract_required === true && JSON.stringify(waitingRow.start_expectation) === JSON.stringify(shown.expectation), JSON.stringify(waitingRow));
  check("Pakket van iemand zonder startrecht voor dit product bevat geen lots", (await inPackage(corrected, await tokenOf("f172.other"))) === undefined);
  // De weging wordt 10% lager gecorrigeerd nadat de pc de gegevens ophaalde.
  const [weighing] = await q("SELECT w.stapregistratie_id AS reg, v.code, w.gemeten::float8 AS value FROM fabriek.waarde w JOIN fabriek.veld v ON v.id = w.veld_id WHERE w.id = $1", [shown.context.weighing_basis[0]]);
  const lower = Math.round(weighing.value * 9) / 10;
  const correction = await asUser(supervisorToken, "POST", `/registraties/${weighing.reg}/waarden/${weighing.code}/correctie`, { gemeten: lower, reden: "Fictief: verkeerd afgelezen" });
  check("Lotweging gecorrigeerd", [200, 201].includes(correction.status), JSON.stringify(correction.body).slice(0, 200));
  const staleBody = startBody(corrected, shown), staleStart = await asOperator("POST", "/registraties", staleBody);
  const scaled = shown.context.fields.find((f) => f.veld_code === "S18.2"), change = staleStart.body.start_context_changes?.find((c) => c.kind === "field" && c.code === scaled.veld_code);
  const near = (a, b) => Math.abs(a - b) <= Math.abs(b) * 1e-6, ratio = lower / weighing.value;
  check("01 start wordt aangenomen, met de oude en de nieuwe grenzen", staleStart.status === 201 && change?.shown.process_lower === scaled.process_lower && change.shown.process_upper === scaled.process_upper
    && near(change.applied.process_lower, scaled.process_lower * ratio) && near(change.applied.process_upper, scaled.process_upper * ratio), JSON.stringify(staleStart.body.start_context_changes ?? staleStart.body).slice(0, 400));
  const oldTarget = (scaled.process_lower + scaled.process_upper) / 2;
  const judged = await asOperator("POST", `/registraties/${staleBody.id}/waarden`, { waarden: [{ id: crypto.randomUUID(), veldcode: scaled.veld_code, gemeten: Math.round(oldTarget) }] });
  const judgedField = judged.body.velden?.find((v) => v.code === scaled.veld_code);
  check("01 de server keurt op de nieuwe grenzen en de melding blijft staan", judgedField?.waarde?.markering === (oldTarget > scaled.process_upper * ratio ? "buiten_grens" : "ok") && near(judgedField.recept.procesgrens_max, scaled.process_upper * ratio) && !!judged.body.start_context_changes, JSON.stringify(judgedField));
  check("01 dezelfde start nog eens: zelfde registratie, zelfde melding", await (async () => { const again = await asOperator("POST", "/registraties", staleBody); return again.status === 200 && again.body.id === staleBody.id && JSON.stringify(again.body.start_context_changes) === JSON.stringify(staleStart.body.start_context_changes); })());
  const notices = async () => ((await asOperator("GET", "/werkvoorraad/PS18")).body.start_notices ?? []).map((n) => n.id);
  const listed = (await notices()).includes(staleBody.id);
  const reader = await asUser(await tokenOf("mes.quality.approver"), "POST", `/registraties/${staleBody.id}/startgegevens/bevestigen`);
  const confirm = await asOperator("POST", `/registraties/${staleBody.id}/startgegevens/bevestigen`), twice = await asOperator("POST", `/registraties/${staleBody.id}/startgegevens/bevestigen`);
  check("01 melding staat bij de stap tot de medewerker bevestigt; niet door wie hier niet mag invoeren", listed && reader.status === 403 && confirm.status === 200 && !confirm.body.start_context_changes && twice.status === 200 && !(await notices()).includes(staleBody.id), JSON.stringify([listed, reader, confirm.status, twice.status]).slice(0, 300));
  const [log] = await q("SELECT count(*)::int AS n, bool_and(n.acknowledged_by = g.id) AS own FROM fabriek.lot_start_context_notice n JOIN fabriek.gebruiker g ON g.gebruikersnaam = 'mes.operator' WHERE n.registration_id = $1", [staleBody.id]);
  check("01 vastgelegd wie bevestigde", log.n === 1 && log.own);
  // Geen verschil, een ouder scherm en een onbekende weging.
  await order(unchanged); const same2 = await inPackage(unchanged), plain = await asOperator("POST", "/registraties", startBody(unchanged, same2));
  check("01 zonder wijziging geen melding", plain.status === 201 && !plain.body.start_context_changes, JSON.stringify(plain.body).slice(0, 200));
  await order(legacy); const legacyPackage = await inPackage(legacy);
  const strange = await asOperator("POST", "/registraties", startBody(legacy, legacyPackage, { weighing_basis: shown.context.weighing_basis }));
  check("01 weging van een ander lot geweigerd, niets vastgelegd", strange.status === 409 && (await inPackage(legacy))?.application_id === legacyPackage.application_id, JSON.stringify(strange));
  const oldClient = await asOperator("POST", "/registraties", { id: crypto.randomUUID(), stapcode: "PS18", lotnummer: legacy.lotnummer });
  check("Ouder invoerscherm zonder de nieuwe velden kan nog starten (D18)", oldClient.status === 201 && !oldClient.body.start_context_changes, JSON.stringify(oldClient.body).slice(0, 200));

  // 02: een start van vóór de herbewerking wordt nooit de uitvoering daarvan.
  const first = { attempt: 1, rework_id: null }, reorderId = await order(reordered), fresh = await inPackage(reordered);
  const early = await asOperator("POST", "/registraties", startBody(reordered, fresh, { expected_attempt: first.attempt, expected_rework_id: first.rework_id }));
  const stillOpen = async (id) => (await q("SELECT status FROM fabriek.herbewerking WHERE id = $1", [id]))[0].status === "open";
  check("02 oude start na een later bestelde herbewerking geweigerd; de opdracht blijft open", early.status === 409 && /intussen opnieuw besteld/.test(early.body.fout) && await stillOpen(reorderId), JSON.stringify(early.body));
  const wrongOrder = await asOperator("POST", "/registraties", startBody(reordered, fresh, { expected_rework_id: orderId }));
  const wrongAttempt = await asOperator("POST", "/registraties", startBody(reordered, fresh, { expected_attempt: fresh.expectation.attempt + 1 }));
  check("02 andere opdracht of andere poging geweigerd", wrongOrder.status === 409 && wrongAttempt.status === 409 && await stillOpen(reorderId));
  const goodBody = startBody(reordered, fresh), good = await asOperator("POST", "/registraties", goodBody);
  check("02 start van de herbewerking zelf werkt, ook opnieuw verstuurd", good.status === 201 && !(await stillOpen(reorderId)) && (await asOperator("POST", "/registraties", goodBody)).status === 200, JSON.stringify(good.body).slice(0, 200));

  console.log("\nReceptgegevens vóór de start en lots in het pakket (G-H1-B1-05)");
  const PS18_CONTEXT = "SELECT fabriek.lot_contract_application_context($1) AS c";
  const trial = async (fn) => { await db.query("BEGIN"); try { await db.query("SET LOCAL session_replication_role = replica"); return await fn(); } finally { await db.query("ROLLBACK"); } };
  const newerWeighing = await trial(async () => {
    const [copy] = await q(`INSERT INTO fabriek.stapregistratie(processtap_id,lot_id,poging,pc_id,operator_id,gestart_op,afgerond_op,status,product_id) SELECT processtap_id,lot_id,poging+90,pc_id,operator_id,now(),now(),'afgerond',product_id FROM fabriek.stapregistratie WHERE id = $1 RETURNING id`, [weighing.reg]);
    await q("INSERT INTO fabriek.lot_contract_attempt SELECT (jsonb_populate_record(a, jsonb_build_object('registration_id',$2::uuid,'attempt_no',a.attempt_no+90))).* FROM fabriek.lot_contract_attempt a WHERE a.registration_id = $1", [weighing.reg, copy.id]);
    await q("INSERT INTO fabriek.waarde(stapregistratie_id,veld_id,gemeten,markering,ingevoerd_door) SELECT $2,veld_id,$3,'ok',(SELECT id FROM fabriek.operator LIMIT 1) FROM fabriek.waarde WHERE id = $1", [shown.context.weighing_basis[0], copy.id, weighing.value * 2]);
    return (await q(PS18_CONTEXT, [shown.application_id]))[0].c;
  });
  check("De laatste weging geldt", near(newerWeighing.fields.find((f) => f.veld_code === scaled.veld_code).process_lower, scaled.process_lower * 2), JSON.stringify(newerWeighing.fields).slice(0, 200));
  const noWeighing = await trial(async () => { await q("UPDATE fabriek.stapregistratie SET status='open', afgerond_op=NULL WHERE id = $1", [weighing.reg]); return (await q(PS18_CONTEXT, [shown.application_id]))[0].c; });
  check("Zonder afgeronde weging geen receptgegevens", noWeighing === null);
  const [{ application, candidate }] = await q(`SELECT a.id AS application, c->>'equipment_code' AS candidate FROM fabriek.lot_contract_application a JOIN fabriek.lot n ON n.id=a.lot_id 
    CROSS JOIN LATERAL jsonb_array_elements(fabriek.lot_contract_application_context(a.id)->'equipment_options') o CROSS JOIN LATERAL jsonb_array_elements(o->'candidates') c WHERE coalesce(c->>'problem','in_use')='in_use' LIMIT 1`);
  const blockedContext = await trial(async () => { await block(candidate, "blocked"); return (await q(PS18_CONTEXT, [application]))[0].c; });
  check("Geblokkeerd middel is in de gegevens vóór de start herkenbaar", blockedContext.equipment_options.flatMap((o) => o.candidates).find((c) => c.equipment_code === candidate).problem === "blocked");
  const doubled = await q(`SELECT l.lotnummer FROM fabriek.herbewerking h JOIN fabriek.lot l ON l.id = h.lot_id WHERE h.status = 'open'
    AND (SELECT count(*) FROM fabriek.lot_contract_application c WHERE c.lot_id = l.id AND c.application->>'step_id' = h.processtap_id::text) > 1`);
  const packageNow = (await asOperator("GET", "/werkvoorraad/werkpakket")).body.lots.map((l) => l.lotnummer);
  check("Herbewerking van een stap die twee keer in het recept staat: niet te raden, dus niet in het pakket", doubled.length > 0 && doubled.every((d) => !packageNow.includes(d.lotnummer)), JSON.stringify([doubled, packageNow]));
  // De geschiedenis van een lot staat op volgorde van uitvoering, ook bij een herhaalde of opnieuw gedane stap.
  const history = (await asOperator("GET", `/lots/${corrected.lotnummer}`)).body.registraties;
  const chronological = [...history].sort((a, b) => Date.parse(a.gestart_op) - Date.parse(b.gestart_op));
  const [mixed] = await q(`SELECT l.lotnummer FROM fabriek.lot l JOIN fabriek.stapregistratie a ON a.lot_id=l.id JOIN fabriek.processtap pa ON pa.id=a.processtap_id JOIN fabriek.stapregistratie b ON b.lot_id=l.id JOIN fabriek.processtap pb ON pb.id=b.processtap_id
    WHERE a.gestart_op < b.gestart_op AND pa.volgorde > pb.volgorde AND EXISTS (SELECT 1 FROM fabriek.lot_contract_snapshot s WHERE s.lot_id=l.id) LIMIT 1`);
  const mixedHistory = mixed ? (await asOperator("GET", `/lots/${mixed.lotnummer}`)).body.registraties.map((r) => Date.parse(r.gestart_op)) : [];
  check("Geschiedenis van het lot op volgorde van uitvoering", history.at(-1).id === staleBody.id && JSON.stringify(history.map((r) => r.id)) === JSON.stringify(chronological.map((r) => r.id))
    && mixedHistory.length > 1 && mixedHistory.every((x, i) => i === 0 || x >= mixedHistory[i - 1]), JSON.stringify([mixed, mixedHistory]));

  console.log("\nHerbewerking open in Batchuitvoering (#181, D176)");
  const [reworked] = await q("SELECT b.batchnummer, fabriek.batch_rework(b.id) AS rework FROM fabriek.batch b JOIN fabriek.control_recipe c ON c.batch_id = b.id WHERE fabriek.batch_rework(b.id) IS NOT NULL LIMIT 1");
  check("Testdata bevat een batch met lopende herbewerking", !!reworked);
  const reworkPage = await (await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" })).newPage();
  await reworkPage.goto(`${BASIS}/portaal/#/login`);
  await reworkPage.getByLabel("Gebruikersnaam").fill("mes.supervisor"); await reworkPage.getByLabel("Wachtwoord").fill("demo");
  await reworkPage.getByRole("button", { name: "Inloggen" }).click();
  await reworkPage.locator(".startpagina").waitFor();
  await reworkPage.goto(`${BASIS}/portaal/#/productie/uitvoering`);
  await reworkPage.getByLabel("Toon").selectOption("rework");
  const reworkCard = reworkPage.locator(`tr[data-batch="${reworked.batchnummer}"]`);
  await reworkCard.waitFor();
  const reworkText = await reworkCard.innerText();
  check("Kaart toont Herbewerking open met stap en reden, niet Voltooid", reworkText.includes("Herbewerking open") && !reworkText.includes("Voltooid")
    && reworkText.includes(`Herbewerking vanaf ${reworked.rework.processtap_name}`) && reworkText.includes(reworked.rework.reason), reworkText.slice(0, 300));
  // G-H1-B1-07 (D177): ook na een eerder kwaliteitsbesluit kan de ploegleider de herbewerking vasthouden en vrijgeven.
  const [finished] = await q(`SELECT b.id, b.batchnummer FROM fabriek.batch b JOIN fabriek.job_order j ON j.batch_id=b.id WHERE j.status='completed' AND b.status='in_productie' AND fabriek.batch_rework(b.id) IS NULL
    AND NOT EXISTS (SELECT 1 FROM fabriek.stapregistratie r WHERE r.batch_id=b.id AND r.status='open') AND NOT EXISTS (SELECT 1 FROM fabriek.batch_execution_hold h WHERE h.batch_id=b.id) ORDER BY b.batchnummer DESC LIMIT 1`);
  check("Testdata bevat een voltooide batch die nog niet in een lot zit", !!finished);
  const holdRequest = (id) => asUser(supervisorToken, "POST", "/control-recipe-changes/holds", { id, batch_id: finished.id, reason: "Fictief: navraag", password: "demo" });
  const withoutRework = await holdRequest(crypto.randomUUID());
  check("07 voltooide batch zonder herbewerking blijft niet vast te houden", withoutRework.status === 409, JSON.stringify(withoutRework));
  await q("INSERT INTO fabriek.herbewerking(batch_id,processtap_id,reden,aangemaakt_door) SELECT $1,(SELECT processtap_id FROM fabriek.stapregistratie WHERE batch_id=$1 ORDER BY gestart_op DESC LIMIT 1),'Fictief: nakijken',id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.quality.approver'", [finished.id]);
  await reworkPage.goto(`${BASIS}/portaal/#/`); await reworkPage.goto(`${BASIS}/portaal/#/productie/uitvoering/${finished.batchnummer}`);
  const heldCard = reworkPage.locator(`[data-batch="${finished.batchnummer}"]`);
  for (const [button, confirm, after] of [["Vasthouden", "Vasthouden", "Vrijgeven"], ["Vrijgeven", "Vrijgeven", "Vasthouden"]]) {
    await heldCard.getByRole("button", { name: button, exact: true }).click();
    const box = reworkPage.getByRole("dialog"); await box.locator("textarea").fill("Fictief: navraag"); await box.locator("input[type=password]").fill("demo");
    await box.getByRole("button", { name: confirm, exact: true }).click();
    await heldCard.getByRole("button", { name: after, exact: true }).waitFor();
  }
  const holdRows = await q("SELECT released_at IS NOT NULL AS released FROM fabriek.batch_execution_hold WHERE batch_id=$1", [finished.id]);
  check("07 herbewerking na voltooiing vastgehouden en vrijgegeven in Batchuitvoering", holdRows.length === 1 && holdRows[0].released && (await heldCard.innerText()).includes("Herbewerking open"));
  // G-H1-B2-03 (D178): nog eens vasthouden en dan de herbewerking intrekken. Het vasthouden geldt tot vrijgeven.
  const confirmHold = async (button, done) => {
    await heldCard.getByRole("button", { name: button, exact: true }).click();
    const box = reworkPage.getByRole("dialog"); await box.locator("textarea").fill("Fictief: navraag"); await box.locator("input[type=password]").fill("demo");
    await box.getByRole("button", { name: button, exact: true }).click();
    await reworkPage.getByText(`${finished.batchnummer} ${done}`).first().waitFor();
  };
  const readyForLot = async () => (await q("SELECT fabriek.batch_klaar_voor_lot($1) AS r", [finished.id]))[0].r;
  // Eerst het oude scherm echt weg laten zijn: anders klikt de proef op een kaart die nog wordt vervangen.
  const reopenCard = async () => { await reworkPage.goto(`${BASIS}/portaal/#/`); await reworkPage.locator(".startpagina").waitFor(); await reworkPage.goto(`${BASIS}/portaal/#/productie/uitvoering/${finished.batchnummer}`); };
  await confirmHold("Vasthouden", "wordt vastgehouden"); await heldCard.getByRole("button", { name: "Vrijgeven", exact: true }).waitFor();
  const [openRework] = await q("SELECT id FROM fabriek.herbewerking WHERE batch_id=$1 AND status='open'", [finished.id]);
  const withdrawn = await asUser(await tokenOf("mes.quality.approver"), "POST", `/herbewerkingen/${openRework.id}/intrekken`, { reden: "Fictief: niet nodig", wachtwoord: "demo" });
  await reopenCard(); await heldCard.waitFor({ timeout: 10000 }).catch(() => {});
  check("B2-03 herbewerking ingetrokken: batch blijft vastgehouden, zichtbaar en niet klaar voor een lot", withdrawn.status < 300 && (await heldCard.count()) === 1 && (await heldCard.innerText()).includes("Vastgehouden") && !(await readyForLot()), JSON.stringify([withdrawn, await readyForLot()]).slice(0, 300));
  await confirmHold("Vrijgeven", "vrijgegeven"); await reopenCard(); await reworkPage.waitForTimeout(800);
  check("B2-03 na vrijgeven in Batchuitvoering is de batch weer klaar voor een lot", await readyForLot() && (await heldCard.getByRole("button", { name: "Vrijgeven", exact: true }).count()) === 0);
  // De volgende schermtests gebruiken dezelfde gegevens: er staat nu geen opdracht en geen vasthouden meer open.
  await reworkPage.close();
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

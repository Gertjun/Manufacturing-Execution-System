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
  await page.getByLabel("Product", { exact: true }).selectOption(prdA.id);
  const recipe = page.locator("section.blok").filter({ has: page.getByRole("heading", { name: "MR-PRD-A", exact: true }) });
  await recipe.getByText(/^Revisie \d+ — .* · Formeel vrijgegeven$/).first().click();
  await recipe.getByRole("button", { name: "Receptinhoud laden / vernieuwen", exact: true }).first().click();
  await recipe.getByRole("button", { name: "Alles openklappen", exact: true }).first().click();
  const lot = recipe.locator("details.content-section[data-record-key='section:lot']").first();
  await lot.getByText("Vormingsfase: PS16", { exact: true }).waitFor();
  const text = await lot.innerText();
  check("Vormingsfase PS16 aangewezen", text.includes("Vormingsfase: PS16"));
  check("Lotgewicht bij vorming schaalt op de gemeten batchmassa", /S16_2 · Procesgrens: Per gemeten massa/.test(text), text.slice(0, 300));
  check("Lotgewicht in PS17 schaalt per aantal batches", /S17_2 · Procesgrens: Per aantal batches/.test(text));
  check("Temperatuur blijft vast", /S16_1 · Doelwaarde: Vast/.test(text));
  check("Geen ontbrekende grondslag of vormingsfase", !/zonder grondslag|Vormingsfase ontbreekt/.test(text));
  if (process.env.MES_SCREENSHOTS === "review") await lot.screenshot({ path: `${SHOTS}/01-receptinhoud-lot.png` });

  console.log("\nDatabase: instructies en kwalificaties in lotfasen (D148, transactie zonder blijvende wijziging)");
  await db.query("BEGIN");
  try {
    await db.query("SET LOCAL search_path = fabriek, public");
    const [ctx] = (await db.query(`SELECT n.id AS lot, n.lotnummer,
        (SELECT o.id FROM operator o JOIN gebruiker g ON g.id = o.gebruiker_id WHERE g.gebruikersnaam = 'mes.operator' LIMIT 1) AS op,
        (SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.operator') AS gebruiker,
        (SELECT id FROM gebruiker WHERE gebruikersnaam = 'mes.quality.approver') AS kwaliteit,
        (SELECT id FROM pc ORDER BY naam LIMIT 1) AS pc
      FROM lot n JOIN lot_contract_snapshot x ON x.lot_id = n.id WHERE n.status = 'gereed' ORDER BY n.lotnummer LIMIT 1`)).rows;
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
    const [m] = (await db.query(`SELECT w.grens_min::float8 AS lo, w.grens_max::float8 AS hi, (f->>'lower')::float8 AS flo
        FROM waarde w JOIN veld v ON v.id=w.veld_id, lot_contract_snapshot x CROSS JOIN LATERAL jsonb_array_elements(x.evidence->'candidate'->'formation_limits') f
       WHERE w.stapregistratie_id=$1 AND v.code='S18.2' AND x.lot_id=$2 AND f->>'basis'='measured_mass' LIMIT 1`, [reg, ctx.lot])).rows;
    check("Lotgewicht schaalt op de gemeten batchmassa (bevroren bij vorming)", !!m && m.lo === m.flo && m.lo !== 1520, JSON.stringify(m));
    check("Afronden zonder bevestigde instructie wordt geweigerd",
      /Nog niet bevestigd: instructie I-ETIKET/.test(await refusal("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc])));
    await db.query(`INSERT INTO lot_contract_instruction_confirmation(id,registration_id,instruction_code,element_code,shown_text,confirmed_by,operator_id,pc_id)
      SELECT gen_random_uuid(),$1,code,element_code,text,$2,$3,$4 FROM lot_contract_step_instructions($1) WHERE code='I-ETIKET'`, [reg, ctx.gebruiker, ctx.op, ctx.pc]);
    check("Met de bevestiging kan de lotstap worden afgerond", (await refusal("SELECT rond_stap_af($1,$2,$3)", [reg, ctx.op, ctx.pc])) === "");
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
  await page.getByText(`Lot-Control Recipe van lot ${reg.lotnummer}`).waitFor();
  const screenText = await page.locator("main").innerText();
  check("Het invoerscherm noemt het lotcontract", screenText.includes(`Lot-Control Recipe van lot ${reg.lotnummer}`));
  check("Het invoerscherm toont de receptfase", screenText.includes("Receptfase PS17"));
  check("De geschaalde gewichtsgrens staat op het scherm", /1[.]?140/.test(screenText) && /1[.]?320/.test(screenText), screenText.slice(0, 600));
  await shot("02-lotstap");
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

import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// D161/D200 (K7-A): per receptfase batch of lot, in Process Engineering, Planning en op het invoerscherm, in Chrome.
// Gebruik: node e2e/step-level.mjs   (start zelf de API op poort 3481; vraagt de vaste fictieve testdata, order SCN-NIVEAU)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import pg from "pg";
import { chromium } from "playwright-core";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-step-level";
const BASIS = "http://localhost:3481";
mkdirSync(SHOTS, { recursive: true });

let failures = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) failures++;
};
const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3481", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname, INVOER_MAP: new URL("../../invoer/dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`)).ok) break; } catch {}
  await new Promise((r) => setTimeout(r, 250));
}
const db = new pg.Client({ connectionString: DB });
await db.connect();
await db.query("SET search_path = fabriek");
const q = async (sql, args) => (await db.query(sql, args)).rows;

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); failures++; });
const questions = [];
page.on("dialog", (d) => { questions.push(d.message()); void d.accept(); });
const shot = (n) => page.screenshot({ path: `${SHOTS}/${n}.png` });
const signIn = async (name) => {
  await page.goto(`${BASIS}/portaal/#/`); await page.evaluate(() => { localStorage.clear(); sessionStorage.clear(); }); await page.reload();
  await page.getByLabel("Gebruikersnaam").fill(name); await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click(); await page.locator("#topbar").getByText(name, { exact: true }).waitFor();
};
const text = async (locator) => (await locator.innerText()).replace(/\s+/g, " ").trim();

try {
  const [ctx] = await q(`SELECT p.id AS product, m.id AS recipe, v.id AS version FROM product p JOIN master_recipe m ON m.product_id=p.id
    JOIN master_recipe_version v ON v.master_recipe_id=m.id WHERE p.code='REF-NIV'`);
  const [lot] = await q("SELECT l.id, l.lotnummer FROM lot l WHERE lot_product(l.id)=$1 AND l.status='in_productie'", [ctx.product]);
  const [batch] = await q("SELECT b.batchnummer FROM batch b JOIN stapregistratie r ON r.batch_id=b.id WHERE b.product_id=$1 AND b.lot_id IS NULL AND r.status='afgerond'", [ctx.product]);
  check("Testdata SCN-NIVEAU: een lot en een lopende batch", !!lot && !!batch);

  const [plan] = await q("SELECT count(*)::int AS n FROM batch b JOIN job_order j ON j.batch_id=b.id WHERE abs(b.geplande_dag - j.planned_start::date) > 1");
  check("Testdata: de plandag van een batch hoort bij zijn job order", plan.n === 0, String(plan.n));

  console.log("\nProcess Engineering: per receptfase batch of lot");
  await signIn("mes.engineer");
  await page.goto(`${BASIS}/portaal/#/engineering/recepten`);
  await page.getByLabel("Product", { exact: true }).selectOption(ctx.product);
  const card = page.locator("section.blok").filter({ has: page.getByRole("heading", { name: "REF-NIV-RECEPT", exact: true }) });
  const openProcedure = async (state) => {
    await card.getByText(new RegExp(`^Revisie \\d+ — .* · ${state}$`)).first().click();
    const revision = card.locator("details").filter({ has: page.getByText(new RegExp(`^Revisie \\d+ — .* · ${state}$`)) }).last();
    const pane = revision.locator("section.engineering-paneel").filter({ has: page.getByRole("heading", { name: "Procedure en afhankelijkheden" }) });
    await pane.getByRole("button").first().click();
    await pane.locator(".procedure-branch").first().waitFor();
    return { revision, pane };
  };
  let { pane } = await openProcedure("Formeel vrijgegeven");
  let t = await text(pane);
  check("De boom toont per fase batch of lot", /PS17 per batch/.test(t) && /PS9 per lot/.test(t) && /PS16 per lot/.test(t), t.slice(0, 500));
  const open = async (p, code) => { const b = p.locator(".procedure-branch").filter({ has: page.locator("summary", { hasText: new RegExp(`Phase · ${code} `) }) }).last(); if (!await b.evaluate((e) => e.open)) await b.locator("summary").first().click(); return b; };
  let phase = await open(pane, "PS17");
  check("Afwijking van Beheer is zichtbaar en niet te wijzigen na vrijgave", /Loopt per batch \(voorstel uit Beheer: per lot\)/.test(await text(phase)) && await phase.getByRole("button", { name: /laten lopen/ }).count() === 0, await text(phase));

  const copy = card.locator("details").filter({ has: page.locator("summary", { hasText: "Kopiëren als nieuwe revisie van REF-NIV-RECEPT" }) }).last();
  await copy.locator("summary").click();
  await copy.getByLabel("Naam", { exact: true }).fill("Fictieve kopie");
  await copy.getByRole("button", { name: "Kopie maken", exact: true }).click();
  await card.getByText(/^Revisie 2 — .* · Concept$/).first().waitFor();
  ({ pane } = await openProcedure("Concept"));
  phase = await open(pane, "PS16");
  check("De stap die het lot maakt loopt altijd per lot", /loopt altijd per lot/.test(await text(phase)) && await phase.getByRole("button", { name: /laten lopen/ }).count() === 0, await text(phase));
  phase = await open(pane, "PS9");
  await phase.scrollIntoViewIfNeeded(); await shot("01-receptfase");
  await phase.getByRole("button", { name: "Per batch laten lopen" }).click();
  await pane.locator("[data-level='batch']").nth(2).waitFor({ state: "attached" });
  const [level] = await q(`SELECT b.execution_level, (SELECT count(*)::int FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id WHERE s.recipe_version_id=v.id AND p.procedural_element_id=b.procedural_element_id) AS scales
    FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id WHERE v.master_recipe_id=$1 AND v.revision=2 AND b.processtap_code='PS9'`, [ctx.recipe]);
  check("Wisselen na een vraag; de lotgrondslagen vervallen", level.execution_level === "batch" && level.scales === 0 && questions.some((x) => /lotgrondslagen/.test(x)), JSON.stringify([level, questions]));

  console.log("\nPlanning: de stap toont batches en lots door elkaar");
  await signIn("mes.planner");
  const today = new Intl.DateTimeFormat("sv-SE", { timeZone: "Europe/Amsterdam" }).format(new Date());
  await page.goto(`${BASIS}/portaal/#/planning/dag/${today}/PS17`);
  await page.getByRole("button", { name: "Toevoegen", exact: true }).click();
  const options = await page.getByRole("dialog").innerText();
  check("Een batch is te plannen in een stap die in Beheer per lot loopt", options.includes(batch.batchnummer), options.slice(0, 300));
  await shot("02-planning");

  console.log("\nInvoerscherm");
  await page.evaluate(() => { localStorage.clear(); sessionStorage.clear(); });
  await page.goto(`${BASIS}/invoer/`);
  const pc = page.getByRole("button", { name: /^PC-01/ }), user = page.getByLabel("Gebruikersnaam");
  await Promise.race([pc.waitFor(), user.waitFor()]);
  if (await pc.isVisible()) await pc.click();
  await user.fill("mes.operator"); await page.getByLabel("Wachtwoord").fill("demo"); await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.goto(`${BASIS}/invoer/#/stap/PS17`);
  const row = page.locator("li.rij", { hasText: batch.batchnummer });
  await row.getByRole("button", { name: "Start", exact: true }).waitFor();
  t = await text(page.locator("main"));
  check("De stap zegt per batch, en de batch kan starten", /Per batch/.test(t), t.slice(0, 200));
  await shot("03-werklijst");
  // Ook zonder verbinding: de gegevens komen uit het werkpakket.
  await page.waitForTimeout(1500);
  await context.setOffline(true);
  await row.getByRole("button", { name: "Start", exact: true }).click();
  await page.getByRole("heading", { name: batch.batchnummer }).waitFor();
  await page.getByRole("heading", { name: "Metingen", exact: true }).waitFor();
  t = await text(page.locator("main"));
  check("Zonder verbinding gestart, met de receptgrens per batch (380 tot 420)", /Recept REF-NIV/.test(t) && /380/.test(t) && /420/.test(t), t.slice(0, 500));
  await shot("04-registratie");
  await context.setOffline(false);
  let registered = [];
  for (let i = 0; i < 60 && !registered.length; i++) { await page.waitForTimeout(500);
    registered = await q("SELECT r.id FROM stapregistratie r JOIN batch b ON b.id=r.batch_id JOIN processtap s ON s.id=r.processtap_id WHERE b.batchnummer=$1 AND s.code='PS17'", [batch.batchnummer]); }
  check("De server neemt de start aan na het herstel van de verbinding", registered.length === 1);
  await page.goto(`${BASIS}/invoer/#/zoek/${lot.lotnummer}`);
  await page.getByText(/^Batches: /).waitFor();
  check("Zoeken toont PS9 in de geschiedenis van het lot", /PS9|Processtap 9/.test(await text(page.locator("main"))));

  console.log("\nLotpaspoort en genealogie");
  await signIn("mes.quality");
  await page.goto(`${BASIS}/portaal/#/kwaliteit/lotpaspoort/${lot.lotnummer}`);
  await page.locator("h1", { hasText: lot.lotnummer }).waitFor();
  await page.getByText("Technische gegevens", { exact: true }).click();
  await page.locator(".formation-evidence").waitFor();
  t = await text(page.locator("main"));
  check("Lotpaspoort met genealogie, zonder tegenspraak", !/niet beschikbaar|kan niet worden opgehaald|tegenspraak/i.test(t), t.slice(0, 600));
  await shot("05-paspoort");
} catch (e) {
  console.log("  FOUT Onverwacht:", e.message.split("\n").slice(0, 6).join(" | ")); failures++;
  await shot("fout").catch(() => {});
} finally {
  await browser.close();
  await db.end();
  await stopApi();
}
console.log(failures ? `\n${failures} fout(en)` : "\nAlles goed");
process.exit(failures ? 1 : 0);

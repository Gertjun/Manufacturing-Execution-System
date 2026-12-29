import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// D161/D199 (K7): rechtstreekse lots zonder batches, van recept tot vasthouden, in Chrome.
// Gebruik: node e2e/direct-lot.mjs   (start zelf de API op poort 3480; vraagt de vaste fictieve testdata, order SCN-DIRECT)
import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdirSync } from "node:fs";
import pg from "pg";
import { chromium } from "playwright-core";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-direct-lot";
const BASIS = "http://localhost:3480";
mkdirSync(SHOTS, { recursive: true });

let failures = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) failures++;
};
const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3480", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname, INVOER_MAP: new URL("../../invoer/dist", import.meta.url).pathname },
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
const shot = (n, target = page) => target.screenshot({ path: `${SHOTS}/${n}.png` });
const signIn = async (name) => {
  await page.goto(`${BASIS}/portaal/#/`); await page.evaluate(() => { localStorage.clear(); sessionStorage.clear(); }); await page.reload();
  await page.getByLabel("Gebruikersnaam").fill(name); await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click(); await page.locator("#topbar").getByText(name, { exact: true }).waitFor();
};
const token = async (name) => (await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ gebruikersnaam: name, wachtwoord: "demo" }) })).json()).token;
const call = async (name, method, path, body) => {
  const r = await fetch(`${BASIS}${path}`, { method, headers: { authorization: `Bearer ${await token(name)}`, ...(body ? { "content-type": "application/json" } : {}) }, body: body && JSON.stringify(body) });
  const data = await r.json().catch(() => null);
  if (!r.ok) throw new Error(`${method} ${path}: ${r.status} ${JSON.stringify(data)}`);
  return data;
};
const text = async (locator) => (await locator.innerText()).replace(/\s+/g, " ").trim();
const local = (d) => new Intl.DateTimeFormat("sv-SE", { timeZone: "Europe/Amsterdam", dateStyle: "short", timeStyle: "short" }).format(d).replace(" ", "T");

try {
  const [ctx] = await q(`SELECT p.id AS product, m.id AS recipe, v.id AS version, v.revision, r.id AS release FROM product p JOIN master_recipe m ON m.product_id=p.id
    JOIN master_recipe_version v ON v.master_recipe_id=m.id JOIN recipe_release r ON r.recipe_version_id=v.id WHERE p.code='REF-DIR'`);
  const lots = Object.fromEntries((await q(`SELECT l.lotnummer, j.status FROM lot l JOIN job_order j ON j.lot_id=l.id WHERE l.direct_product_id=$1`, [ctx.product])).map(x => [x.status, x.lotnummer]));
  check("Testdata SCN-DIRECT: een gereed, een lopend en een uitgegeven lot", !!(lots.completed && lots.in_execution && lots.dispatched), JSON.stringify(lots));

  console.log("\nProcess Engineering: met batches of rechtstreeks een lot");
  await signIn("mes.engineer");
  const recipeCard = async () => {
    await page.goto(`${BASIS}/portaal/#/start`);
    await page.goto(`${BASIS}/portaal/#/engineering/recepten`);
    await page.getByLabel("Product", { exact: true }).selectOption(ctx.product);
    const card = page.locator("section.blok").filter({ has: page.getByRole("heading", { name: "REF-DIR-RECEPT", exact: true }) });
    await card.waitFor();
    return card;
  };
  const openLot = async (card, state) => {
    await card.getByText(new RegExp(`^Revisie \\d+ — .* · ${state}$`)).first().click();
    const revision = card.locator("details").filter({ has: page.getByText(new RegExp(`^Revisie \\d+ — .* · ${state}$`)) }).last();
    await revision.getByRole("button", { name: "Receptinhoud laden / vernieuwen", exact: true }).first().click();
    const lot = revision.locator("details.content-section[data-record-key='section:lot']").first();
    await lot.locator("summary").first().click();
    await lot.getByText("Hoe ontstaat het lot?").waitFor();
    return lot;
  };
  let lot = await openLot(await recipeCard(), "Formeel vrijgegeven");
  let t = await text(lot);
  check("Vrijgegeven recept: rechtstreeks een lot, geen lotnorm of vormingsfase", /maakt rechtstreeks een lot, zonder batches/.test(t) && !/Lotnorm ontbreekt|Vormingsfase|Nog geen lotnorm/.test(t), t.slice(0, 500));
  check("Gewichten schalen met de lothoeveelheid of met een weging van dit lot", /Procesgrens: Met de lothoeveelheid mee/.test(t) && /Procesgrens: Per gemeten massa/.test(t));
  check("In een vrijgegeven recept is wisselen niet mogelijk", await lot.getByRole("button", { name: "Terug naar batches" }).count() === 0);
  await lot.scrollIntoViewIfNeeded(); await shot("01-recept");

  const made = await call("mes.engineer", "POST", `/recipes/${ctx.recipe}/versions`, { expected_revision: ctx.revision, name: "Recept zonder batches", description: "Fictief: proef" });
  lot = await openLot(await recipeCard(), "Concept");
  const change = lot.getByRole("button", { name: /^(Zonder batches: rechtstreeks een lot|Terug naar batches)$/ });
  const before = await change.innerText();
  await change.click();
  await page.getByRole("dialog").getByRole("button", { name: before.startsWith("Zonder") ? "Zonder batches" : "Met batches" }).click();
  await lot.getByRole("button", { name: before.startsWith("Zonder") ? "Terug naar batches" : "Zonder batches: rechtstreeks een lot" }).waitFor();
  const [mode] = await q("SELECT recipe_is_direct_lot($1) AS direct", [made.id]);
  check("Een engineer wisselt in een concept van manier, met bevestiging", mode.direct === before.startsWith("Zonder"), before);
  await shot("02-concept");

  console.log("\nPlanning: lot zonder batches toevoegen");
  const kg = (await q("SELECT id FROM measurement_unit WHERE symbol='kg'"))[0].id;
  const order = await call("mes.planner", "POST", "/work-planning/orders", { product_id: ctx.product, requested_quantity: "1200", measurement_unit_id: kg,
    due_at: new Date(Date.now() + 3 * 86400e3).toISOString(), priority: 4, external_reference: "PROEF-DIRECT", description: "" });
  await call("mes.planner", "POST", `/work-planning/orders/${order.id}/release`, { expected_change_no: 0 });
  await signIn("mes.planner");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByLabel("Zoeken").fill("PROEF-DIRECT");
  const card = page.locator(".order-card:visible");
  await card.getByText("Lot zonder batches toevoegen", { exact: true }).click();
  const form = card.locator("details").filter({ hasText: "Lot zonder batches toevoegen" }).last();
  await form.getByLabel("Gebied").selectOption({ index: 1 });
  await form.getByLabel("Receptrevisie").selectOption(ctx.release);
  await form.getByLabel(/^Hoeveelheid van het lot/).fill("1200");
  const start = new Date();
  await form.getByLabel("Begin (lokale tijd)").fill(local(start)); await form.getByLabel("Eind (lokale tijd)").fill(local(new Date(start.getTime() + 6 * 3600e3)));
  await shot("03-lot-toevoegen");
  await form.getByRole("button", { name: "Opslaan" }).click();
  const block = card.locator(".direct-lot");
  await block.waitFor();
  const [job] = await q(`SELECT j.id, j.code, n.number FROM job_order j JOIN lot_number n ON n.work_request_id=j.work_request_id WHERE j.production_order_id=$1`, [order.id]);
  t = await text(block);
  check("Het lot heeft meteen een lotnummer en geen lotnorm", t.includes(`Lot ${job.number}`) && /Zonder batches/.test(t) && !/Lotnorm|norm/.test(t), t.slice(0, 300));
  check("Telt als lot, niet als batch; geen formulieren voor batches", /1 lot, 0 batches/.test(await text(card)) && !await card.getByText("Lot toevoegen", { exact: true }).isVisible() && !await card.getByText("Batches zonder lot").isVisible());
  check("Geen knop om te wisselen van lot", await block.locator("button", { hasText: /Ander lot|Lot kiezen/ }).count() === 0);
  check("Opdracht en nummer lopen niet in elkaar over", await block.locator("tbody tr").first().evaluate((tr) => [...tr.cells].every((c) => c.scrollWidth <= c.clientWidth + 1)));
  await block.scrollIntoViewIfNeeded(); await shot("04-gepland");
  await block.getByRole("link", { name: "Bezetting" }).click();
  await page.getByRole("heading", { name: `Bezetting ${job.number}` }).waitFor();
  check("Bezetting: recept van dit lot in plaats van een Control Recipe", /Recept van dit lot/.test(await page.locator(".staffing-recipe").textContent()) && !/Control Recipe/.test(await text(page.locator("main"))));
  await page.getByLabel("Kies voor MENGER").selectOption({ label: await page.getByLabel("Kies voor MENGER").locator("option").filter({ hasText: "REF-MIX-5" }).innerText() });
  await page.getByRole("button", { name: "Toevoegen" }).first().click();
  await page.getByText("Opgeslagen").first().waitFor();
  await page.getByLabel("Kies voor WEGER").waitFor();
  await page.getByLabel("Kies voor WEGER").selectOption({ label: await page.getByLabel("Kies voor WEGER").locator("option").filter({ hasText: /^mes\.operator(?!\.)/ }).first().innerText() });
  await page.getByRole("button", { name: "Toevoegen" }).last().click();
  await page.locator(".assigned", { hasText: "mes.operator" }).waitFor();
  await shot("05-bezetting");

  console.log("\nWerkuitgifte door de ploegleider");
  await signIn("mes.supervisor");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByLabel("Zoeken").fill("PROEF-DIRECT");
  await page.getByLabel("Selecteer " + job.code).check();
  await page.getByRole("button", { name: "Gekozen batches controleren" }).click();
  await page.getByRole("button", { name: /^Bevestig uitgifte/ }).click();
  await page.getByRole("dialog").getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await page.getByRole("dialog").getByRole("button", { name: "Werk uitgeven" }).click();
  await page.getByText(`Uitgegeven: ${job.number}`).waitFor();
  check("De melding noemt het lotnummer", true);
  check("Er is geen batch ontstaan", (await q("SELECT 1 FROM job_order WHERE id=$1 AND batch_id IS NULL AND lot_id IS NOT NULL", [job.id])).length === 1);

  console.log("\nInvoerscherm: lot op een gewone batchstap");
  await page.evaluate(() => { localStorage.clear(); sessionStorage.clear(); });
  await page.goto(`${BASIS}/invoer/`);
  const pc = page.getByRole("button", { name: /^PC-01/ }), user = page.getByLabel("Gebruikersnaam");
  await Promise.race([pc.waitFor(), user.waitFor()]);
  if (await pc.isVisible()) await pc.click();
  await user.fill("mes.operator"); await page.getByLabel("Wachtwoord").fill("demo"); await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  const row = page.locator("li.rij", { hasText: job.number });
  await row.getByRole("button", { name: "Start", exact: true }).waitFor();
  t = await text(row);
  check("De werklijst toont recept en order, zonder lotsamenstelling", /Recept REF-DIR-RECEPT revisie 1 · Order PO-/.test(t) && !/Lotsamenstelling/.test(t), t);
  await shot("06-werklijst");

  // D201: de ploegleider houdt een lopend lot vast tussen twee stappen; het staat dan apart, met reden en zonder startknop.
  const holdId = randomUUID(), waiting = page.locator("li.rij", { hasText: lots.in_execution });
  await call("mes.supervisor", "POST", "/control-recipe-changes/lot-holds", { id: holdId, lot_number: lots.in_execution, reason: "Fictief: menger nakijken", password: "demo" });
  await page.goto(`${BASIS}/invoer/#/stap/PS3`);
  await page.getByRole("heading", { name: /^Kan nu niet starten/ }).waitFor();
  t = await text(waiting);
  check("Een vastgehouden lot staat in de werklijst als Vastgehouden, zonder startknop", /Vastgehouden/.test(t) && /houdt dit lot vast/.test(t) && await waiting.getByRole("button", { name: "Start", exact: true }).count() === 0, t);
  await shot("06b-vastgehouden");
  await call("mes.supervisor", "POST", `/control-recipe-changes/lot-holds/${holdId}/release`, { id: randomUUID(), reason: "Fictief: in orde", password: "demo" });
  await page.reload();
  await waiting.getByRole("button", { name: "Start", exact: true }).waitFor();
  check("Na vrijgeven door de ploegleider kan het lot weer starten", true);
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await row.getByRole("button", { name: "Start", exact: true }).waitFor();
  await page.waitForTimeout(1500);

  // D201: zonder verbinding opnieuw geladen; lijst en receptgegevens komen uit het werkpakket.
  await context.setOffline(true);
  await page.reload();
  await row.getByRole("button", { name: "Start", exact: true }).waitFor();
  t = await text(row);
  check("Zonder verbinding na opnieuw laden: het lot staat klaar, met recept en order", /Recept REF-DIR-RECEPT revisie 1/.test(t) && !/Lotsamenstelling/.test(t), t);
  await row.getByRole("button", { name: "Start", exact: true }).click();
  await page.getByRole("heading", { name: "Metingen", exact: true }).waitFor();
  t = await page.locator("main").textContent();
  check("Zonder verbinding gestart, met de grens voor 1200 kg", /1[.]?140/.test(t) && /1[.]?260/.test(t) && t.includes(`Lot-Control Recipe van lot ${job.number}`), t.slice(0, 500));
  await shot("06c-zonder-verbinding");
  await context.setOffline(false);
  let received = [];
  for (let i = 0; i < 60 && !received.length; i++) { await page.waitForTimeout(500); received = await q("SELECT r.id FROM stapregistratie r JOIN lot l ON l.id=r.lot_id WHERE l.lotnummer=$1", [job.number]); }
  check("De server neemt de start aan na het herstel van de verbinding", received.length === 1);
  await page.reload();
  await page.getByRole("heading", { name: "Middelen", exact: true }).waitFor();
  const screen = await page.locator("main").textContent();
  check("Het invoerscherm noemt het lot en het lotrecept", screen.includes(`Lot-Control Recipe van lot ${job.number}`) && screen.includes(`${job.number} · `), screen.slice(0, 400));
  check("De gewichtsgrens is omgerekend naar 1200 kg (1140 tot 1260)", /1[.]?140/.test(screen) && /1[.]?260/.test(screen));
  check("Het geplande middel is herkenbaar", (await page.locator(".veld option").allInnerTexts()).filter((x) => /gepland/.test(x)).join() === "REF-MIX-5 Referentiemenger 5 · gepland");
  await shot("07-registratie");
  await page.setViewportSize({ width: 820, height: 1180 }); await shot("08-registratie-tablet");
  check("Past op een tablet zonder zijwaarts schuiven", await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  await page.setViewportSize({ width: 1280, height: 900 });

  console.log("\nBatchuitvoering: vasthouden en vrijgeven");
  await signIn("mes.supervisor");
  await page.goto(`${BASIS}/portaal/#/productie/uitvoering`);
  const running = page.locator(`[data-lot='${job.number}']`);
  await running.waitFor();
  check("Het lopende lot staat onder Lots zonder batches", /Actief/.test(await text(running)) && /Bezig: PS1/.test(await text(running)), await text(running));
  const confirm = async (button) => {
    await running.getByRole("button", { name: button, exact: true }).click();
    const d = page.getByRole("dialog");
    await d.getByLabel("Reden").fill("Fictief: controle"); await d.getByLabel("Je wachtwoord (bevestiging)").fill("demo");
    await d.getByRole("button", { name: button, exact: true }).click();
  };
  await confirm("Vasthouden");
  await running.getByText(/^Vastgehouden door mes\.supervisor/).waitFor();
  await running.scrollIntoViewIfNeeded(); await shot("09-vastgehouden");
  await confirm("Vrijgeven");
  await running.getByRole("button", { name: "Vasthouden", exact: true }).waitFor();
  check("Vasthouden en vrijgeven met reden en wachtwoord", true);

  console.log("\nLotpaspoort van een lot zonder batches");
  await signIn("mes.manager");
  await page.goto(`${BASIS}/portaal/#/productie/lot/${lots.completed}`);
  await page.locator("#direct-lot").waitFor();
  t = await text(page.locator("main"));
  check("Paspoort toont recept, uitgifte en alle stappen", /Zonder batches gemaakt/.test(t) && /REF-DIR-RECEPT revisie 1/.test(t) && (t.match(/Afgerond/g) ?? []).length >= 4 && /Werkuitgifte/.test(t), t.slice(0, 600));
  check("Geen melding dat de samenstelling ontbreekt", !/Lot niet beschikbaar|genealogie kan niet/i.test(t));
  await shot("10-paspoort");
  await signIn("mes.quality");
  await page.goto(`${BASIS}/portaal/#/kwaliteit/lotpaspoort`);
  await page.getByLabel("Zoeken op lot of batch").fill(lots.completed);
  await page.locator("tr", { hasText: lots.completed }).getByText("Zonder batches", { exact: true }).waitFor();
  check("De lotlijst noemt het lot zonder batches", true);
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

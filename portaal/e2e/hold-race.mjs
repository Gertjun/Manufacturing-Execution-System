import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// #160 H6: starten zonder verbinding terwijl de ploegleider de batch vasthoudt, in één browser tegen de echte server
// (bevindingen 48, 49, 52, 53, 73 en 74). Alleen fictieve gegevens.
// Gebruik: node e2e/hold-race.mjs   (start zelf de API op poort 3482; vraagt de vaste fictieve testdata, order SCN-NIVEAU)
import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdirSync } from "node:fs";
import pg from "pg";
import { chromium } from "playwright-core";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-hold-race";
const BASIS = "http://localhost:3482";
mkdirSync(SHOTS, { recursive: true });

let failures = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) failures++;
};
const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3482", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname, INVOER_MAP: new URL("../../invoer/dist", import.meta.url).pathname },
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
const shot = (n) => page.screenshot({ path: `${SHOTS}/${n}.png` });
const call = async (method, path, token, body) => {
  const r = await fetch(BASIS + path, { method, headers: { ...(body ? { "content-type": "application/json" } : {}), ...(token ? { authorization: `Bearer ${token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
  const data = await r.json().catch(() => null);
  if (!r.ok) throw new Error(`${method} ${path}: ${r.status} ${JSON.stringify(data)}`);
  return data;
};
const login = async (gebruikersnaam, pc) => (await call("POST", "/auth/login", null, { gebruikersnaam, wachtwoord: "demo", ...(pc ? { pc } : {}) })).token;
const text = async (locator) => (await locator.innerText()).replace(/\s+/g, " ").trim();

try {
  // Voorbereiding op de server: een batch van REF-NIV met PS1 klaar, zodat PS17 wacht.
  const [batch] = await q(`SELECT b.id, b.batchnummer FROM batch b JOIN product p ON p.id=b.product_id
    WHERE p.code='REF-NIV' AND b.lot_id IS NULL AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=b.id) ORDER BY b.batchnummer LIMIT 1`);
  check("Testdata: een batch van REF-NIV die nog niet is gestart", !!batch);
  const operator = await login("mes.operator", "PC-01"), supervisor = await login("mes.supervisor");
  const work = (await call("GET", "/werkvoorraad/werkpakket", operator)).batches.find((b) => b.batchnummer === batch.batchnummer);
  let reg = await call("POST", "/registraties", operator, { id: randomUUID(), stapcode: "PS1", batchnummer: batch.batchnummer,
    control_recipe_revisie_id: work.control_recipe.revision_id, control_recipe_stap_id: work.steps.find((x) => x.processtap_code === "PS1").control_recipe_stap_id });
  if (reg.grondstoffen?.length) await call("POST", `/registraties/${reg.id}/grondstoffen`, operator,
    { grondstoffen: reg.grondstoffen.map((g) => ({ id: randomUUID(), code: g.code, partij: `P-${g.code}-01`, hoeveelheid: 1 })) });
  await call("POST", `/registraties/${reg.id}/waarden`, operator, { waarden: reg.velden.filter((f) => f.gemeten_door !== "kwaliteit").map((f) => {
    const lo = f.recept?.procesgrens_min, hi = f.recept?.procesgrens_max, middle = lo != null && hi != null ? (Number(lo) + Number(hi)) / 2 : 1;
    return { id: randomUUID(), veldcode: f.code, setting: f.soort === "procesparameter" ? middle : null, gemeten: middle };
  }) });
  await call("POST", `/registraties/${reg.id}/afronden`, operator);

  console.log("\nZonder verbinding gestart, intussen vastgehouden");
  await page.goto(`${BASIS}/invoer/`);
  const choice = page.getByRole("button", { name: /^PC-01/ }), user = page.getByLabel("Gebruikersnaam");
  await Promise.race([choice.waitFor(), user.waitFor()]);
  if (await choice.isVisible()) await choice.click();
  await user.fill("mes.operator"); await page.getByLabel("Wachtwoord").fill("demo"); await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.goto(`${BASIS}/invoer/#/stap/PS17`);
  const row = page.locator("li.rij", { hasText: batch.batchnummer });
  await row.getByRole("button", { name: "Start", exact: true }).waitFor();
  await page.waitForTimeout(1500);
  await context.setOffline(true);
  const holdId = randomUUID();
  await call("POST", "/control-recipe-changes/holds", supervisor, { id: holdId, batch_id: batch.id, reason: "Fictief: weegschaal nakijken", password: "demo" });
  await row.getByRole("button", { name: "Start", exact: true }).click();
  await page.getByRole("heading", { name: batch.batchnummer }).waitFor();
  const input = page.locator("#scherm input").last();
  await input.fill("400");
  await page.getByRole("button", { name: "Opslaan", exact: true }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan", exact: true }).click();
  await page.getByText(/2 nog te versturen/).waitFor();
  const registrationUrl = page.url();
  await page.goto(`${BASIS}/invoer/#/wachtrij`);
  await page.getByRole("heading", { name: "Verzenden" }).waitFor();
  const waiting = await text(page.locator("main"));
  check("Verzenden toont de start en de meting die wachten", waiting.includes(batch.batchnummer) && /Wacht/.test(waiting), waiting.slice(0, 400));

  console.log("\nVerbinding terug: de server weigert de start");
  await context.setOffline(false);
  await page.locator(".lijst.centraal .rij", { hasText: batch.batchnummer }).waitFor({ timeout: 45000 });
  const refused = await text(page.locator("main"));
  check("53 Verzenden werkt zichzelf bij na het automatisch versturen", /Ter beoordeling/.test(refused));
  check("49 de reden van de weigering staat erbij", /vastgehouden/i.test(refused), refused.slice(0, 600));
  await shot("01-verzenden");
  const cases = await q("SELECT id, status, payload->>'id' AS registration FROM execution_input_case WHERE batchnummer=$1 AND source_path='/registraties'", [batch.batchnummer]);
  check("74 één centrale zaak, voor precies deze registratie", cases.length === 1 && cases[0].status === "open" && registrationUrl.endsWith(cases[0].registration), JSON.stringify([cases, registrationUrl]));
  await page.goto(registrationUrl);
  await page.getByRole("heading", { name: "Start geweigerd" }).waitFor();
  check("73 op de geweigerde registratie kun je niets meer invullen, met reden en uitweg",
    (await page.locator("#scherm input").count()) === 0 && /vastgehouden/i.test(await text(page.locator("main"))) && (await page.getByRole("link", { name: /Opnieuw starten/ }).count()) === 1, await text(page.locator("main")));
  await shot("02-geweigerd");
  await page.goto(`${BASIS}/invoer/#/stap/PS17`);
  await page.getByRole("heading", { name: /^Kan nu niet starten/ }).waitFor();
  const held = page.locator("li", { hasText: batch.batchnummer });
  check("48 vastgehouden batch zonder startknop, met de reden", (await held.getByRole("button", { name: /^(Start|Opnieuw)/ }).count()) === 0 && /weegschaal|vastgehouden/i.test(await text(page.locator("main"))), await text(page.locator("main")));
  await shot("03-vastgehouden");

  console.log("\nZaak afgewezen en batch vrijgegeven: verder in dezelfde browser");
  await call("POST", `/conflicten/offline-invoer/${cases[0].id}/afhandelen`, supervisor, { besluit: "rejected", reden: "Fictief: batch stond vast", wachtwoord: "demo" });
  await call("POST", `/control-recipe-changes/holds/${holdId}/release`, supervisor, { request_id: randomUUID(), reason: "Fictief: weegschaal in orde", password: "demo" });
  await page.reload();
  const again = page.locator("li", { hasText: batch.batchnummer }).getByRole("button", { name: /^(Opnieuw starten|Start)$/ });
  await again.waitFor({ timeout: 20000 });
  await shot("04-opnieuw");
  await again.click();
  await page.getByRole("heading", { name: batch.batchnummer }).waitFor();
  await page.getByRole("heading", { name: "Metingen", exact: true }).waitFor();
  let started = [];
  for (let i = 0; i < 40 && !started.length; i++) { await page.waitForTimeout(500);
    started = await q("SELECT r.id FROM stapregistratie r JOIN processtap s ON s.id=r.processtap_id WHERE r.batch_id=$1 AND s.code='PS17'", [batch.id]); }
  check("52 opnieuw gestart in dezelfde browser, zonder gegevens te wissen", started.length === 1 && started[0].id !== cases[0].registration, JSON.stringify(started));
  check("52 de invoervelden zijn er weer", (await page.locator("#scherm input").count()) > 0);
  await shot("05-gestart");
  // #195 (D201): de meting op de geweigerde start is mee gearchiveerd: leesbaar, nooit verstuurd, geen rood meer.
  await page.goto(`${BASIS}/invoer/#/wachtrij`);
  await page.getByRole("heading", { name: "Verzenden" }).waitFor();
  const archive = page.locator("details.archief");
  await archive.locator("summary").click();
  const kept = await text(archive), bar = await text(page.locator("header"));
  check("195 de meting staat bij Afgehandeld op de server, met de waarde", /Afgehandeld op de server \(2\)/.test(kept) && /Ingevoerd: S17\.2: 400/.test(kept) && /Niet verstuurd/.test(kept), kept);
  check("195 bovenin staat niets meer als geweigerd", !/geweigerd/i.test(bar) && !/Beoordeling nodig/.test(await text(page.locator("main"))), bar);
  check("195 de oude meting is nooit verstuurd", (await q("SELECT 1 FROM waarde w JOIN stapregistratie r ON r.id=w.stapregistratie_id JOIN processtap s ON s.id=r.processtap_id WHERE r.batch_id=$1 AND s.code='PS17'", [batch.id])).length === 0);
  await shot("06-afgehandeld");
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

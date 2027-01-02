import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van meldingen in Chrome, op de vaste testdata (tools/pakket/testdata.sql, #151).
// Gebruik: node e2e/meldingen.mjs   (start zelf de API op poort 3465)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-meldingen";
const BASIS = "http://localhost:3465";
mkdirSync(SHOTS, { recursive: true });

let fouten = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) fouten++;
};
const db = new pg.Client({ connectionString: DB });
await db.connect();
const q = async (sql, p = []) => (await db.query(sql, p)).rows;

const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3465", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`)).ok) break; } catch {}
  await new Promise((r) => setTimeout(r, 250));
}

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1920, height: 1080 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); fouten++; });
const shot = (naam) => (naam === "fout" || process.env.MES_SCREENSHOTS === "review") ? page.screenshot({ path: `${SHOTS}/${naam}.png` }) : Promise.resolve();
const inloggen = async (naam) => {
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill(naam);
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.locator(".starttegel-"+(naam === "beheerder1" ? "beheer" : "kwaliteit")).click();
};

try {
  console.log("\nKwaliteit");
  await inloggen("kwaliteit1");
  // Wacht op de eerste telling: die zet ook de taken klaar die nu openstaan (D204).
  await page.waitForFunction(() => !!document.querySelector(".bar-messages .teller")?.textContent);
  const [{ n }] = await q(`SELECT count(*)::int AS n FROM fabriek.melding m CROSS JOIN fabriek.gebruiker ik WHERE ik.gebruikersnaam = 'kwaliteit1' AND m.voor_rollen && ARRAY['kwaliteit','kwaliteit_meten']
                             -- D204: een taak telt zolang het werk openstaat; een gewone melding 30 dagen.
                             AND coalesce(fabriek.notification_task_open(ik.id, m.soort, m.bron_id, m.product_id), m.aangemaakt_op > now() - interval '30 days')
                             AND NOT EXISTS (SELECT 1 FROM fabriek.melding_gelezen g JOIN fabriek.gebruiker u ON u.id = g.gebruiker_id WHERE g.melding_id = m.id AND u.gebruikersnaam = 'kwaliteit1')`);
  await page.waitForFunction((x) => document.querySelector(".bar-messages .teller")?.textContent === String(x), n);
  check(`Teller in het menu toont ${n} ongelezen`, n > 0, String(n));
  await page.locator(".bar-messages").click();
  await page.getByRole("heading", { name: "Meldingen" }).waitFor();
  await page.locator(".melding-rij").first().waitFor();
  const shown = await page.locator(".melding-rij").count(), earlier = await page.locator(".melding-rij .sub", { hasText: /^Eerder,/ }).count();
  check("Lijst met ongelezen meldingen; dezelfde soort over hetzelfde werk staat samen (78)", shown + earlier === Math.min(n, 200) && shown <= n, `${shown} + ${earlier} van ${n}`);
  check("32 een beoordelaar ziet alleen wat nog speelt", n < 40, String(n));
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/01-meldingen.png`, fullPage: true });
  await page.locator(".melding-rij").filter({ hasNotText: "Eerder," }).first().getByRole("button", { name: "Gelezen" }).click();
  await page.waitForFunction((x) => document.querySelector(".bar-messages .teller")?.textContent === String(x - 1) || (x === 1 && document.querySelector(".bar-messages .teller")?.textContent === ""), n);
  check("Gelezen: teller één lager", true);

  console.log("\nNieuwe melding");
  // Versnel uitsluitend de browserklok; echte API en database blijven in gebruik.
  await page.clock.install();
  const initTeller = page.waitForResponse(r=>new URL(r.url()).pathname==="/meldingen" && r.ok());
  await page.goto(`${BASIS}/portaal/#/kwaliteit/overzicht`);
  await initTeller;
  await page.waitForFunction(x=>document.querySelector(".bar-messages .teller")?.textContent === (x ? String(x) : ""), n-1);
  const [b] = await q("SELECT batchnummer FROM fabriek.batch WHERE status = 'in_productie' ORDER BY batchnummer LIMIT 1");
  await q(`INSERT INTO fabriek.batch_besluit (batch_id, besluit, reden, besloten_door)
           SELECT b.id, 'in_beoordeling', 'e2e: kleur wijkt af', g.id FROM fabriek.batch b, fabriek.gebruiker g
            WHERE b.batchnummer = $1 AND g.gebruikersnaam = 'ploegleider1'`, [b.batchnummer]);
  const poll = page.waitForResponse(r => new URL(r.url()).pathname === "/meldingen" && new URL(r.url()).searchParams.get("limiet") === "20" && r.ok());
  await page.clock.fastForward(60_000);
  await poll;
  await page.locator("#melding", { hasText: "Nieuwe melding" }).waitFor({ timeout: 15000 });
  check("Nieuwe melding verschijnt onderin beeld", (await page.locator("#melding").innerText()).includes(b.batchnummer));
  await page.locator(".bar-messages").click();
  await page.locator(".melding-rij", { hasText: "e2e: kleur wijkt af" }).getByRole("link", { name: "Bekijken" }).click();
  await page.waitForFunction((nr) => location.hash === `#/kwaliteit/batch/${nr}`, b.batchnummer);
  check("Bekijken opent de batch", true);
  await page.locator(".bar-messages").click();
  await page.getByRole("button", { name: "Alles gelezen" }).click();
  await page.getByText("Geen ongelezen meldingen.").waitFor();
  check("Alles gelezen: lijst leeg, teller weg", (await page.locator(".bar-messages .teller").innerText()) === "");

  console.log("\nRollen");
  await page.evaluate(() => localStorage.clear());
  await inloggen("beheerder1");
  await page.getByRole("heading", { name: "Accounts" }).waitFor();
  check("Technisch beheer heeft geen operationele meldingen", await page.locator(".bar-messages").count() === 0);
} catch (e) {
  console.log("  AFGEBROKEN", e.message.split("\n")[0]);
  await shot("fout").catch(() => {});
  fouten++;
} finally {
  if (fouten > 0) await page.screenshot({ path: `${SHOTS}/fout-eind.png` }).catch(() => {});
  await browser.close();
  await db.end();
  await stopApi();
}
console.log(fouten ? `\n${fouten} fout(en)` : "\nAlles geslaagd");
process.exit(fouten ? 1 : 0);

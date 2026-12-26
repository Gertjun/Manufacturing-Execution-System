import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// H4-T08: elk scherm is zonder muis te bedienen. Per scherm: elke knop, link en elk veld heeft een naam, niets werkt
// alleen met de muis, Tab loopt overal langs zonder vast te lopen, en je ziet steeds waar je bent.
// Gebruik: node e2e/keyboard.mjs   (start zelf de API op poort 3482; vraagt de vaste testdata uit tools/pakket/testdata.sql)
import { spawn } from "node:child_process";
import pg from "pg";
import { chromium } from "playwright-core";
import { screenRoutes } from "../../tests/screen-routes.mjs";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const BASE = "http://localhost:3482";
const MAX_STOPS = 90; // genoeg voor menu, filters, knoppen en de eerste rijen van een lange tabel

let failures = 0;
const check = (name, ok, extra = "") => { console.log(`${ok ? "  OK  " : "  FOUT"} ${name}${!ok && extra ? `  [${extra}]` : ""}`); if (!ok) failures++; };
const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3482", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname, INVOER_MAP: new URL("../../invoer/dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"], detached: true,
});
for (let i = 0; i < 40; i++) { try { if ((await fetch(`${BASE}/gezondheid`)).ok) break; } catch {} await new Promise((r) => setTimeout(r, 250)); }
const db = new pg.Client({ connectionString: DB });
await db.connect();
const routes = await screenRoutes(async (sql) => (await db.query(sql)).rows);
await db.end();
const token = async (name) => (await (await fetch(`${BASE}/auth/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ gebruikersnaam: name, wachtwoord: "demo" }) })).json()).token;

/** Onderdelen zonder naam, onderdelen die alleen op de muis reageren en afwijkende tabvolgorde. */
const inspect = (page) => page.evaluate(() => {
  const INTERACTIVE = "a[href],button,input,select,textarea,summary,[tabindex]:not([tabindex='-1'])";
  const shown = (e) => { const r = e.getBoundingClientRect(); return r.width > 1 && r.height > 1 && e.checkVisibility({ checkVisibilityCSS: true, checkOpacity: true }); };
  const label = (e) => (e.getAttribute("aria-label") || (e.getAttribute("aria-labelledby") ?? "").split(/\s+/).map((id) => document.getElementById(id)?.textContent ?? "").join(" ")
    || [...(e.labels ?? [])].map((l) => l.textContent).join(" ") || (e.matches("input,select,textarea") ? "" : e.textContent) || e.getAttribute("title") || "").trim();
  const show = (e) => `${e.tagName.toLowerCase()}${e.id ? "#" + e.id : ""}.${[...e.classList].join(".")} "${(e.textContent ?? "").trim().slice(0, 30)}"`;
  const all = [...document.querySelectorAll(INTERACTIVE)].filter(shown);
  const mouseOnly = [...document.querySelectorAll("body *")].filter((e) => getComputedStyle(e).cursor === "pointer" && shown(e) && !e.closest(INTERACTIVE + ",label,option,[tabindex]") && getComputedStyle(e.parentElement).cursor !== "pointer"
    && !e.querySelector(INTERACTIVE));
  return { unnamed: all.filter((e) => !label(e)).map(show), mouseOnly: mouseOnly.map(show), order: all.filter((e) => e.tabIndex > 0).map(show), count: all.filter((e) => !e.disabled && e.tabIndex >= 0).length };
});

/** Loopt met Tab langs het scherm en noteert waar de markering ontbreekt, verstopt zit of vastloopt. */
async function walk(page, count) {
  const problems = new Set();
  await page.evaluate(() => { document.activeElement?.blur(); window.scrollTo(0, 0); window.__seen = new Set(); });
  let stops = 0, native = false; // een datumveld kost meer stappen: dag, maand, jaar, kalender
  for (let i = 0; i < Math.min(MAX_STOPS, count + 3); i++) {
    await page.keyboard.press("Tab");
    const at = await page.evaluate(() => {
      const e = document.activeElement;
      if (!e || e === document.body) return null;
      const again = window.__last === e; window.__last = e;
      const isNew = !window.__seen.has(e); window.__seen.add(e);
      const name = `${e.tagName.toLowerCase()}${e.id ? "#" + e.id : ""}.${[...e.classList].join(".")} "${(e.textContent ?? "").trim().slice(0, 25)}"`;
      const marked = [e, e.parentElement].some((x) => { const s = getComputedStyle(x); return (s.outlineStyle !== "none" && parseFloat(s.outlineWidth) > 0) || (x === e && s.boxShadow !== "none"); });
      const r = e.getBoundingClientRect(), x = Math.min(innerWidth - 2, Math.max(1, r.left + Math.min(r.width / 2, 40))), y = r.top + Math.min(r.height / 2, 20);
      const top = y >= 0 && y < innerHeight ? document.elementFromPoint(x, y) : null;
      const reachable = !!top && (e.contains(top) || top.contains(e) || [...(e.labels ?? [])].some((l) => l.contains(top)));
      return { name, again, isNew, marked, reachable, native: e.matches("input[type=date],input[type=datetime-local],input[type=time],input[type=week],input[type=month]") };
    });
    if (!at) continue;
    if (at.isNew) stops++;
    native ||= at.native;
    if (at.again && !at.native) { problems.add("vast op " + at.name); break; }
    if (!at.marked && (at.isNew || !at.native)) problems.add("geen markering: " + at.name);
    if (!at.reachable) problems.add("buiten beeld of bedekt: " + at.name);
  }
  if (stops < Math.min(MAX_STOPS, count) * 0.8 && !native) problems.add(`${stops} van ${count} bereikt`);
  return [...problems];
}
/** Teksten die een mens niet hoort te zien: ruwe computertijd, "1 batches", liter als l, oude woorden, lege plekken (D202). */
const WORDING = [/\b20\d\d-\d\d-\d\dT[\d:.]+/, /(?<![\d.,])1 (batches|lots|metingen|herbewerkingen|stappen|signalen|afwijkingen|keuringen|meldingen|regels|fasen|partijen|orders)\b/, /\d l\b/, /[Ww]erkvrijgave/, /\b(undefined|NaN|null)\b/];
const review = async (page, name) => {
  const found = await inspect(page);
  const problems = [...found.unnamed.map((x) => "zonder naam: " + x), ...found.mouseOnly.map((x) => "alleen met de muis: " + x), ...found.order.map((x) => "eigen tabvolgorde: " + x), ...await walk(page, found.count)];
  const shownText = (await page.locator("body").innerText()).replace(/\s+/g, " ");
  for (const pattern of WORDING) { const hit = shownText.match(pattern); if (hit) problems.push(`tekst: "${shownText.slice(Math.max(0, hit.index - 25), hit.index + 35)}"`); }
  check(name, problems.length === 0, problems.slice(0, 6).join(" ; "));
};
const settled = (page) => page.waitForFunction(() => { const el = document.querySelector("#scherm"); return el && el.children.length && !el.querySelector(".laden") && !/Bevoegdheden ophalen…|Laden…/.test(el.textContent); }, null, { timeout: 15000 }).then(() => page.waitForLoadState("networkidle"));

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
try {
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
  const page = await context.newPage();
  page.on("pageerror", (e) => check("Geen scriptfouten", false, e.message));

  console.log("\nPortalen");
  await page.goto(`${BASE}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").waitFor();
  await review(page, "Aanmelden");
  for (const [name, list] of Object.entries(routes.portal)) {
    await page.goto(`${BASE}/portaal/#/login`);
    const t = await token(name);
    await page.evaluate((x) => localStorage.setItem("portaal.token", x), t);
    for (const route of list) { await page.goto(`${BASE}/portaal/${route}`); await page.reload(); await settled(page); await review(page, `${name} ${route}`); }
  }

  console.log("\nInvoerscherm");
  await page.evaluate(() => localStorage.clear());
  await page.goto(`${BASE}/invoer/`);
  const pc = page.getByRole("button", { name: /^PC-01/ });
  await pc.waitFor();
  await review(page, "Pc kiezen");
  await pc.press("Enter");
  await page.getByLabel("Gebruikersnaam").fill("mes.operator");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByLabel("Wachtwoord").press("Enter");
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  for (const [route, heading] of Object.entries(routes.input)) {
    await page.goto(`${BASE}/invoer/${route}`);
    await page.locator("#scherm").getByRole("heading", { level: 1, name: heading }).waitFor();
    await settled(page);
    await review(page, `mes.operator ${route}`);
  }

  console.log("\nVensters");
  const dialog = page.getByRole("dialog");
  const viaKeyboard = async (name, opener) => {
    await opener.waitFor(); await settled(page);
    await opener.focus(); await page.keyboard.press("Enter"); await dialog.waitFor();
    const inside = () => page.evaluate(() => !!document.activeElement?.closest("dialog,[role=dialog]"));
    const first = await inside(); let kept = true;
    for (let i = 0; i < 12; i++) { await page.keyboard.press("Tab"); kept &&= await page.evaluate(() => { const a = document.activeElement; return !a || a === document.body || !!a.closest("dialog,[role=dialog]"); }); }
    await page.keyboard.press("Escape"); await dialog.waitFor({ state: "hidden" });
    // Ververst het scherm net, dan staat de markering er weer zodra het getekend is.
    const target = await opener.innerText().catch(() => "");
    const back = await page.waitForFunction((text) => document.activeElement?.textContent?.trim() === text.trim(), target, { timeout: 8000 }).then(() => true, () => false);
    check(name, first && kept && back, JSON.stringify({ first, kept, back: await page.evaluate(() => document.activeElement?.outerHTML?.slice(0, 80)) }));
  };
  await page.goto(`${BASE}/invoer/#/stap/PS3`);
  await viaKeyboard("Invoerscherm: venster openen, erbinnen blijven, sluiten met Escape en terug op de knop", page.getByRole("button", { name: "Stilstand melden" }));
  // Het scherm tekent zichzelf opnieuw (zoals na verzenden of verbinding terug): de markering blijft op dezelfde knop.
  const report = page.getByRole("button", { name: "Stilstand melden" }), old = await report.elementHandle();
  await page.keyboard.press("Shift+Tab"); await report.focus();
  await page.evaluate(() => { window.dispatchEvent(new Event("offline")); window.dispatchEvent(new Event("online")); });
  await page.waitForFunction((el) => !el.isConnected, old, { timeout: 15000 });
  await settled(page);
  check("Invoerscherm: na verversen staat de markering nog op dezelfde knop", await report.evaluate((e) => document.activeElement === e));
  await page.goto(`${BASE}/portaal/#/login`);
  const supervisor = await token("mes.supervisor");
  await page.evaluate((x) => localStorage.setItem("portaal.token", x), supervisor);
  await page.goto(`${BASE}/portaal/#/productie/uitvoering/B-2026-0541`); await page.reload(); await settled(page);
  await viaKeyboard("Portaal: venster openen, erbinnen blijven, sluiten met Escape en terug op de knop", page.getByRole("button", { name: "Vasthouden", exact: true }).first());

  console.log("\nRegelkaart");
  const quality = await token("kwaliteit1");
  await page.evaluate((x) => localStorage.setItem("portaal.token", x), quality);
  await page.goto(`${BASE}/portaal/#/kwaliteit/regelkaarten/S18.3`); await page.reload(); await settled(page);
  const points = page.locator(".regelkaart").first().locator("circle.raakvlak"), tip = page.locator(".grafiek .tip").first();
  await points.last().focus();
  const last = (await tip.innerText()).trim();
  await page.keyboard.press("ArrowLeft");
  const previous = (await tip.innerText()).trim();
  check("Met de pijltjes langs de metingen, met de waarde erbij", /\d/.test(last) && /\d/.test(previous) && last !== previous && await points.nth(-2).evaluate((e) => document.activeElement === e), `${last} | ${previous}`);
  await page.screenshot({ path: `${process.env.SHOTS ?? "/tmp"}/keyboard-chart.png` });
} catch (e) {
  console.log("  AFGEBROKEN", e.message); failures++;
} finally {
  await browser.close();
  await stopTestApi(api);
}
console.log(failures ? `\n${failures} fout(en)` : "\nAlles geslaagd");
process.exit(failures ? 1 : 0);

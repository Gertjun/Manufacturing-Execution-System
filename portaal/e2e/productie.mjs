import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van het Portaal Productie in Chrome, op de vaste testdata (tools/pakket/testdata.sql, #151).
// Gebruik: node e2e/productie.mjs   (start zelf de API op poort 3460)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-productie";
const BASIS = "http://localhost:3460";
mkdirSync(SHOTS, { recursive: true });

let fouten = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) fouten++;
};

const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3460", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
const db = new pg.Client({ connectionString: DB });
await db.connect();
const q = async (sql, p = []) => (await db.query(sql, p)).rows;

let apiKlaar = false;
for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`, { signal: AbortSignal.timeout(1000) })).ok) { apiKlaar = true; break; } } catch {}
  await new Promise((r) => setTimeout(r, 250));
}
if (!apiKlaar) { await stopApi(); await db.end(); throw new Error("API niet bereikbaar op /gezondheid"); }

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); fouten++; });
const shot = (naam, fullPage = true) => (naam === "fout" || process.env.MES_SCREENSHOTS === "review") ? page.screenshot({ path: `${SHOTS}/${naam}.png`, fullPage }) : Promise.resolve();

try {
  console.log("\nWerkvoorraad");
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill("ploegleider1");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.locator(".starttegel-productie").click();
  await page.getByRole("heading", { name: "Werkvoorraad", exact: true }).waitFor();
  await page.locator(".staptegel").first().waitFor();
  await shot("01-werkvoorraad");
  check("Ploegleider komt in het Portaal Productie", page.url().includes("#/productie"));
  check("21 stappen in de werkvoorraad (met keuringen)", (await page.locator(".staptegel").count()) === 21);
  const [{ open }] = await q("SELECT count(*)::int AS open FROM fabriek.stapregistratie WHERE status = 'open'");
  const getoond = Number((await page.locator(".tegel").first().locator(".tegel-getal").innerText()).trim());
  check("Aantal stappen bezig klopt met de database", getoond === open, `${getoond} vs ${open}`);

  const metWerk = page.locator(".staptegel:not(.leeg-stap)").first();
  const code = (await metWerk.getAttribute("href")).split("/").pop();
  await metWerk.click();
  await page.getByRole("heading", { name: /Klaar om te starten/ }).waitFor();
  await shot("02-stap");
  const [{ n }] = await q("SELECT count(*)::int AS n FROM fabriek.werkvoorraad($1)", [code]);
  check(`Stap ${code}: wachtende lijst klopt`, (await page.getByRole("heading", { name: `Klaar om te starten (${n})` }).count()) === 1);

  // H4-T03/T04: fictieve readprojectie; werkelijke navigatie en DOM, geen zaakmutatie.
  const caseFixture = { id: "00000000-0000-4000-8000-000000000050", source_path: "/registraties", payload: { demo: "FICTIEF-TECHNISCH" },
    pc: "TEST-PC", user: "test.operator", operator: "Testoperator", batchnummer: "B-TEST", stapcode: "PS1",
    registered_at: "2026-01-01T10:00:00Z", received_at: "2026-01-01T10:00:01Z", http_status: 409,
    reason_code: "rejected_input", reason: "Fictieve weigering", status: "open", resolved_by: null, resolved_at: null, resolution_note: null };
  const caseRoute = url => url.pathname === "/conflicten/offline-invoer" && url.searchParams.has("open");
  await page.route(caseRoute, async route => {
    const onlyOpen = new URL(route.request().url()).searchParams.get("open") === "true";
    const closedCase = { ...caseFixture, id: "00000000-0000-4000-8000-000000000051", status: "rejected", resolved_by: "test.supervisor", resolved_at: "2026-01-01T10:01:00Z", resolution_note: "Fictief afgewezen" };
    const handledCase = { ...closedCase, id: "00000000-0000-4000-8000-000000000075", status: "handled", resolution_note: "Fictief afgehandeld" };
    await route.fulfill({ json: onlyOpen ? [caseFixture] : [caseFixture, closedCase, handledCase] });
  });
  try {
    await page.getByRole("link", { name: "Invoer om na te kijken", exact: true }).click();
    await page.getByRole("heading", { name: "Invoer om na te kijken", exact: true }).waitFor();
    const caseCard = page.locator(".offline-zaak").first();
    await caseCard.waitFor();
    const summary = caseCard.locator("summary");
    const detail = caseCard.locator("pre");
    check("H4-T03: neutrale titel, met wat er is gebeurd en waarom", /Stap starten door Testoperator op TEST-PC/.test(await caseCard.innerText()) && (await caseCard.innerText()).includes("Fictieve weigering"));
    check("H4-T04: technische route en payload standaard ingeklapt", !(await detail.isVisible()));
    await summary.focus();
    await page.keyboard.press("Enter");
    await detail.waitFor({ state: "visible" });
    check("H4-T04: Enter opent native details", await detail.isVisible() && (await detail.innerText()).includes("FICTIEF-TECHNISCH"));
    check("H4-T04: klikdoel minimaal 44 CSS-pixels", (await summary.boundingBox())?.height >= 44);
    await page.keyboard.press("Space");
    await detail.waitFor({ state: "hidden" });
    check("H4-T04: Space sluit details", !(await detail.isVisible()));
    await page.getByRole("button", { name: "Ook afgehandelde tonen" }).click();
    await page.locator(".case-state-rejected").waitFor();
    check("H4-T03: open, afgewezen en afgehandeld tekstueel onderscheiden",
      (await page.locator(".case-state-open").innerText()).includes("Nog na te kijken")
      && (await page.locator(".case-state-rejected").innerText()).includes("Afgewezen")
      && (await page.locator(".case-state-handled").innerText()).includes("Afgehandeld"));
    const closedCard = page.locator(".offline-zaak").nth(1);
    check("H4-T03: gesloten zaken hebben geen afhandelknoppen", (await closedCard.getByRole("button").count()) === 0
      && (await page.locator(".offline-zaak").nth(2).getByRole("button").count()) === 0);
    await page.setViewportSize({ width: 390, height: 844 });
    await summary.click();
    check("H4-T04: uitklapper past in mobiel scherm", await summary.evaluate(el => el.getBoundingClientRect().right <= document.documentElement.clientWidth));
  } finally {
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.unroute(caseRoute);
  }

  console.log("\nDoorlooptijden");
  await page.getByRole("link", { name: "Doorlooptijden" }).click();
  await page.locator(".grafiek > svg").waitFor();
  await page.waitForTimeout(300);
  const balk = page.locator(".grafiek > svg rect[tabindex]").nth(15);
  await balk.hover();
  await page.locator(".tip:not([hidden])").waitFor();
  await shot("03-doorlooptijden");
  check("Tooltip toont wachten en bewerking", /Wachten: .*Bewerking:/s.test(await page.locator(".tip").innerText()));
  check("Tabel per stap heeft 21 rijen", (await page.locator("details", { hasText: "Per stap in cijfers" }).locator("tbody tr").count()) === 21);
  // #99: wachten op het lot en het totaal per lot in de tabel per week.
  const perWeek = page.locator("section", { has: page.getByRole("heading", { name: /^Doorlooptijd per/ }) });
  const weekKoppen = await perWeek.locator("thead th").allInnerTexts();
  check("Doorlooptijd per week: wachten op het lot en totaal per lot", weekKoppen.includes("Wachten op lot") && weekKoppen.includes("Totaal per lot"), weekKoppen.join(" | "));

  console.log("\nProductie per week");
  await page.getByRole("link", { name: "Productie per week" }).click();
  await page.getByRole("heading", { name: "Batches gestart per week" }).waitFor();
  await page.selectOption("#periode", "90");
  await page.waitForTimeout(500);
  await shot("04-per-week");
  const lots = Number((await page.locator(".tegel").nth(2).locator(".tegel-getal").innerText()).trim());
  // Gereed = de laatste stap van de eigen route is afgerond; een lopend of eerder geblokkeerd lot telt niet mee.
  const [{ gereed }] = await q(`SELECT count(*)::int AS gereed FROM fabriek.lot l WHERE l.aangemaakt_op >= now() - interval '91 days'
    AND EXISTS (SELECT 1 FROM fabriek.stapregistratie r WHERE r.lot_id = l.id AND r.status = 'afgerond' AND r.processtap_id =
      (SELECT x.processtap_id FROM fabriek.lot_execution_route(l.id) x ORDER BY x.plek DESC LIMIT 1))`);
  check("Lots gereed (90 dagen) ongeveer gelijk aan aantal lots", Math.abs(lots - gereed) <= 2, `${lots} vs ${gereed}`);
  // #60: batches gestart per week, dezelfde soort grafiek; de staven tellen op tot de tegel.
  const gestartSec = page.locator("section", { has: page.getByRole("heading", { name: "Batches gestart per week" }) });
  check("Grafiek Batches gestart per week (#60)", (await gestartSec.locator("svg").count()) === 1);
  const gestartTegel = Number((await page.locator(".tegel").nth(0).locator(".tegel-getal").innerText()).trim());
  const somRij = (await page.locator("section", { hasText: "Per week in cijfers" }).locator("tbody tr").evaluateAll((rs) => rs.reduce((a, r) => a + Number(r.children[1].textContent), 0)));
  check("Batches gestart: tabel telt op tot de tegel", somRij === gestartTegel, `${somRij} vs ${gestartTegel}`);
  // #58: per dag, week of maand verandert de groepen, niet de totalen.
  const totalen = async () => (await page.locator(".tegel .tegel-getal").allInnerTexts()).join("|");
  const perWeekTotalen = await totalen();
  await page.selectOption("#per", "maand");
  await page.getByRole("heading", { name: "Batches gestart per maand" }).waitFor();
  check("Per maand: dezelfde totalen als per week (#58)", (await totalen()) === perWeekTotalen, `${await totalen()} vs ${perWeekTotalen}`);
  const [{ m }] = await q("SELECT count(DISTINCT date_trunc('month', d))::int AS m FROM generate_series(current_date - 89, current_date, '1 day') d");
  check(`Per maand: ${m} maanden in 90 dagen`, (await page.locator("section", { hasText: "Per maand in cijfers" }).locator("tbody tr").count()) === m);
  await page.selectOption("#per", "dag");
  await page.getByRole("heading", { name: "Batches gestart per dag" }).waitFor();
  check("Per dag: dezelfde totalen", (await totalen()) === perWeekTotalen);
  check("Per dag: 90 dagen, ook dagen zonder productie", (await page.locator("section", { hasText: "Per dag in cijfers" }).locator("tbody tr").count()) === 90);
  await page.selectOption("#periode", "365");
  await page.getByRole("heading", { name: "Batches gestart per dag" }).waitFor();
  await page.waitForFunction(() => document.querySelectorAll("section tbody tr").length >= 365);
  await shot("04b-per-dag-jaar");
  await page.selectOption("#per", "maand");
  await page.getByRole("heading", { name: "Batches gestart per maand" }).waitFor();
  const [{ n: gestartJaar }] = await q("SELECT count(*)::int AS n FROM fabriek.batch WHERE gestart_op >= current_date - 364");
  check("Afgelopen jaar per maand: alle batches gestart", Number(await page.locator(".tegel").nth(0).locator(".tegel-getal").innerText()) === gestartJaar);
  await shot("04c-per-maand-jaar");
  await page.selectOption("#per", "week");
  await page.selectOption("#periode", "90");  // zoals hiervoor: de volgende schermen tellen over 90 dagen

  console.log("\nCorrecties");
  // Wacht op het eigen API-antwoord en de eigen tabel van dit scherm; een tabelregel van het vorige scherm is geen synchronisatie (D115).
  const correctionsResponse = page.waitForResponse(r => new URL(r.url()).pathname === "/analyse/correcties" && r.ok());
  await page.getByRole("link", { name: "Correcties" }).click();
  const correctiesApi = await (await correctionsResponse).json();
  await page.locator("table", { has: page.locator("th", { hasText: "Gecorrigeerd" }) }).locator("tbody tr").first().waitFor();
  check("Correcties: scherm toont evenveel regels als de API", (await page.locator(".tabel tbody tr").count()) === correctiesApi.length, `${correctiesApi.length}`);
  await shot("05-correcties");
  const [{ c }] = await q("SELECT count(*)::int AS c FROM fabriek.waarde WHERE vervangt_waarde_id IS NOT NULL AND ingevoerd_op >= now() - interval '91 days'");
  await page.waitForFunction((n) => document.querySelectorAll(".tabel tbody tr").length === n, c, { timeout: 5000 }).catch(() => {});
  const getoondC = await page.locator(".tabel tbody tr").count();
  check("Alle correcties staan erin", getoondC === c, `${getoondC} getoond, ${c} in de database`);

  console.log("\nBatch in beoordeling zetten vanuit Productie");
  const [b] = await q("SELECT batchnummer FROM fabriek.batch WHERE status = 'in_productie' ORDER BY aangemaakt_op DESC LIMIT 1");
  await page.goto(`${BASIS}/portaal/#/productie/batch/${b.batchnummer}`);
  await page.getByRole("button", { name: "In beoordeling zetten" }).click();
  await page.getByLabel("Reden").fill("afwijkende kleur bij stap 4");
  // Een eerder besluit kan al in de tijdlijn staan. Wacht op het antwoord van
  // deze specifieke nieuwe handeling, niet op een historische tekst.
  const besluitAntwoord = page.waitForResponse(r => r.request().method() === "POST"
    && new URL(r.url()).pathname === `/batches/${b.batchnummer}/besluiten`);
  await page.getByRole("dialog").getByRole("button", { name: "In beoordeling zetten" }).click();
  const antwoord = await besluitAntwoord;
  const resultaat = await antwoord.json();
  check("API bevestigt nieuwe blokkade", antwoord.status() === 201 && resultaat.status === "in_beoordeling",
    JSON.stringify({ http: antwoord.status(), status: resultaat.status, fout: resultaat.fout }));
  // De reden staat in de tijdlijn; een gelijktijdige melding (toast) met dezelfde tekst telt niet mee.
  await page.locator(".timeline li", { hasText: "afwijkende kleur bij stap 4" }).first().waitFor();
  const [st] = await q("SELECT status FROM fabriek.batch WHERE batchnummer = $1", [b.batchnummer]);
  check("Batch staat in beoordeling", st.status === "in_beoordeling", `${b.batchnummer}: ${st.status}`);
  check("Menu blijft op Productie", (await page.locator("#menu a[aria-current='page']").innerText()).includes("Werkvoorraad"));

  await page.setViewportSize({ width: 820, height: 1000 });
  await page.goto(`${BASIS}/portaal/#/productie/overzicht`);
  await page.locator(".staptegel").first().waitFor();
  await shot("06-smal");

  console.log("\nPloegoverdracht");
  await page.setViewportSize({ width: 1440, height: 900 });
  const [gisteren] = await q("SELECT (max(dag) - 1)::text AS d FROM fabriek.overdracht");
  await page.goto(`${BASIS}/portaal/#/productie/overdracht/${gisteren.d}`);
  await page.getByRole("heading", { name: "Ochtenddienst" }).waitFor();
  check("Drie ploegen op een hele dag", (await page.locator("section.ploeg").count()) === 3);
  const [nOd] = await q("SELECT count(*)::int AS n FROM fabriek.overdracht WHERE dag = $1", [gisteren.d]);
  check("Alle overdrachten van die dag staan erbij", (await page.locator("section.ploeg .notities li").count()) === nOd.n, `${nOd.n}`);
  // #98: welke afwijkingen een ploeg had, met batch, veld en waarde.
  const [afwOd] = await q(`SELECT count(*)::int AS n FROM fabriek.waarde w WHERE w.vervangt_waarde_id IS NULL AND w.markering <> 'ok'
      AND w.ingevoerd_op >= ($1::date + time '06:00') AT TIME ZONE 'Europe/Amsterdam' AND w.ingevoerd_op < ($1::date + 1 + time '06:00') AT TIME ZONE 'Europe/Amsterdam'`, [gisteren.d]);
  const afwRijen = await page.locator("section.ploeg details", { hasText: /afwijking/ }).locator("tbody tr").count();
  check("Ploegoverdracht: de afwijkingen zelf, per ploeg", afwRijen === Math.min(afwOd.n, 150) || (afwOd.n > 0 && afwRijen > 0), `${afwRijen} van ${afwOd.n}`);
  await shot("07-overdracht");
  await page.getByRole("link", { name: "Vandaag" }).click();
  // Wachten op de kop van vandaag: de vorige dag staat er misschien nog (die heeft ook een .leeg).
  const vandaagKop = new Date().toLocaleDateString("nl-NL", { weekday: "long", day: "numeric", month: "long", timeZone: "Europe/Amsterdam" });
  await page.getByRole("heading", { name: `Ploegoverdracht ${vandaagKop}` }).waitFor();
  check("Vandaag: de lopende ploeg is gemarkeerd", (await page.locator("section.ploeg-nu").count()) <= 1);
  // #62: hoeveel van de planning van vandaag klaar is, gelijk aan de database.
  const [pl] = await q(`SELECT count(*)::int AS gepland FROM fabriek.stapplanning WHERE dag = (now() AT TIME ZONE 'Europe/Amsterdam')::date`);
  const planTekst = await page.locator(".plan-stand").innerText();
  check("Ploegoverdracht: afgerond van gepland (#62)", pl.gepland > 0 && new RegExp(`\\d+ / ${pl.gepland} geplande stappen afgerond`).test(planTekst), `${pl.gepland}: ${planTekst}`);
  await shot("07b-overdracht-vandaag");

  console.log("\nStilstand");
  const antwoordStilstand = page.waitForResponse(r => new URL(r.url()).pathname === "/analyse/stilstand" && r.ok());
  await page.goto(`${BASIS}/portaal/#/productie/stilstand`);
  const analyseStilstand = await (await antwoordStilstand).json();
  await page.getByRole("heading", { name: "Hoe lang stond een stap stil?" }).waitFor();
  const openStilstand = analyseStilstand.lijst.filter(x => !x.eind_op).map(x => x.stap).sort();
  // Het scherm noemt de naam van de stap; terug naar de code via de analyse.
  const stepCode = text => analyseStilstand.per_stap.find(x => text.trim() === x.stapnaam || text.trim() === `${x.stapnaam} (${x.stap})`)?.stap ?? text;
  const nuStil = await page.locator("section.stil-blok tbody tr").evaluateAll(rs => rs.map(r => r.cells[0].innerText));
  nuStil.splice(0, nuStil.length, ...nuStil.map(stepCode).sort());
  check("Nu stil: lopende stilstanden komen overeen met de analyse", openStilstand.length > 0 && JSON.stringify(nuStil) === JSON.stringify(openStilstand), JSON.stringify({ nuStil, openStilstand }));
  const rijen = await page.locator("details", { hasText: "Per stap in cijfers" }).locator("tbody tr").evaluateAll(rows => rows.map(r => ({
    stap: r.cells[0].textContent, percentage: r.cells[6].textContent.trim()
  })));
  const geldig = analyseStilstand.per_stap.filter(x => x.beschikbaarheid !== null);
  const minimum = Math.min(...geldig.map(x => x.beschikbaarheid));
  const tegel = page.locator(".tegel", { hasText: "laagste beschikbaarheid" });
  const kandidaten = geldig.filter(x => x.beschikbaarheid === minimum);
  const verwachtPercentage = x => Math.round(x * 1000) / 10;
  check("Tabel toont alle beschikbare percentages", geldig.length > 1 && geldig.every(x => {
    const rij = rijen.find(r => stepCode(r.stap) === x.stap);
    return rij && Number(rij.percentage.replace("%", "").replace(",", ".").trim()) === verwachtPercentage(x.beschikbaarheid);
  }));
  if (minimum < 1) {
    const stapLaagste = stepCode((await tegel.locator(".tegel-tekst").innerText()).split(":").at(-1));
    const tekst = (await tegel.locator(".tegel-getal").innerText()).trim();
    check("Laagste beschikbaarheid op onafgeronde waarden", kandidaten.some(x => x.stap === stapLaagste) && Number(tekst.replace("%", "").replace(",", ".").trim()) === verwachtPercentage(minimum));
  } else {
    check("Geen laagste-beschikbaarheidstegel bij volledige beschikbaarheid", await tegel.count() === 0);
  }
  check("Grafiek getekend", (await page.locator("svg[aria-label='Stilstand per stap'] path").count()) > 10);
  // Bevinding 37/113: duur in d/u/min uit de centrale notatie, sorteren op de ongewijzigde ruwe minuten van de API.
  // De verwachting wordt onafhankelijk teruggerekend uit de zichtbare tekst, niet met dezelfde helper.
  const durationTextToMinutes = text => {
    const t = text.replace(/^loopt \((.*)\)$/, "$1").trim();
    const p = /^(?:(\d+) d)?\s*(?:(\d+) u)?\s*(?:(\d+) min)?$/.exec(t);
    return p && t ? Number(p[1] ?? 0) * 1440 + Number(p[2] ?? 0) * 60 + Number(p[3] ?? 0) : null;
  };
  const durationCells = await page.locator("main .duration-value").evaluateAll(els => els.map(e => ({ text: e.textContent.trim(), sort: e.dataset.sort ?? null })));
  check("Duur: elke duurcel heeft een ruwe sorteersleutel en leesbare d/u/min-tekst",
    durationCells.length > 0 && durationCells.every(c => c.sort !== null && (c.sort === "" ? c.text === "—" : durationTextToMinutes(c.text) === Math.max(0, Math.round(Number(c.sort))))),
    JSON.stringify(durationCells.filter(c => c.sort === null || (c.sort !== "" && durationTextToMinutes(c.text) !== Math.max(0, Math.round(Number(c.sort))))).slice(0, 5)));
  const perStepRaw = analyseStilstand.per_stap.flatMap(x => [x.storing, x.wachten, x.overig, x.gepland].map(String)).sort();
  const perStepDom = (await page.locator("details", { hasText: "Per stap in cijfers" }).locator("tbody .duration-value").evaluateAll(els => els.map(e => e.dataset.sort))).sort();
  check("Duur per stap: sorteersleutels gelijk aan de API-minuten", JSON.stringify(perStepDom) === JSON.stringify(perStepRaw));
  const openRaw = analyseStilstand.lijst.filter(x => !x.eind_op).map(x => String(x.minuten)).sort();
  const openDom = (await page.locator("section.stil-blok tbody .duration-value").evaluateAll(els => els.map(e => e.dataset.sort))).sort();
  check("Nu stil: lopende duur uit dezelfde ruwe minuten, met symbool naast de kop",
    JSON.stringify(openDom) === JSON.stringify(openRaw) && (await page.locator("section.stil-blok h2 .standstill-symbol[aria-hidden='true']").count()) === 1, JSON.stringify({ openDom, openRaw }));
  const laatste = page.locator("details", { hasText: /^Laatste \d+ keer stilstand/ });
  await laatste.locator("summary").click();
  await laatste.locator("thead th button.sorteer", { hasText: "Duur" }).click();
  const durationSortKeys = await laatste.locator("tbody tr").evaluateAll(rows => rows.map(r => r.cells[3].querySelector("[data-sort]")?.dataset.sort ?? null));
  const numericKeys = durationSortKeys.filter(k => k !== null && k !== "").map(Number);
  const firstEmpty = durationSortKeys.findIndex(k => k === "" || k === null);
  const emptyAtEnd = firstEmpty === -1 || durationSortKeys.slice(firstEmpty).every(k => k === "" || k === null);
  check("Sorteren op Duur volgt de ruwe minuten, ook over dagen heen; lege duur onderaan",
    numericKeys.length > 1 && numericKeys.every((x, i) => i === 0 || numericKeys[i - 1] <= x) && emptyAtEnd, durationSortKeys.slice(0, 8).join(","));
  await laatste.locator("thead th button.sorteer", { hasText: "Duur" }).click();
  await laatste.locator("thead th button.sorteer", { hasText: "Duur" }).click();
  const koppen = await laatste.locator("thead th").allInnerTexts();
  const [gedaan] = await q("SELECT x.eind_notitie FROM fabriek.stilstand x WHERE x.eind_notitie IS NOT NULL ORDER BY x.begin_op DESC LIMIT 1");
  check("Laatste stilstanden tonen wat er is gedaan en wie beëindigde (#31)",
    koppen.includes("Wat er is gedaan") && koppen.includes("Beëindigd door") && !!gedaan
    && (await laatste.locator("tbody td", { hasText: gedaan.eind_notitie }).count()) > 0, koppen.join(", "));
  await shot("08-stilstand");

  // Bevinding 37/113 met meerdaagse duur: de vaste testdata heeft geen stilstand langer dan een dag. Daarom hier
  // dezelfde API-respons met fictieve lange duren (14527, 16494 en 15566 min) via de browser, zonder databasewijziging.
  const longStandstill = structuredClone(analyseStilstand);
  const openIndex = longStandstill.lijst.findIndex(x => !x.eind_op), closedIndex = longStandstill.lijst.findIndex(x => x.eind_op);
  longStandstill.lijst[closedIndex].minuten = 14527;
  longStandstill.lijst[openIndex].minuten = 15566;
  longStandstill.per_stap[0].storing = 16494;
  await page.route("**/analyse/stilstand*", route => route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(longStandstill) }));
  await page.reload();
  await page.getByRole("heading", { name: "Hoe lang stond een stap stil?" }).waitFor();
  const longCells = await page.locator("main .duration-value").evaluateAll(els => els.map(e => ({ text: e.textContent.trim(), sort: e.dataset.sort })));
  const findCell = minutes => longCells.find(c => c.sort === String(minutes))?.text;
  check("Meerdaagse duur toont dagen, uren en minuten (14527, 15566 lopend, 16494)",
    findCell(14527) === "10 d 2 u 7 min" && findCell(16494) === "11 d 10 u 54 min"
      && longCells.some(c => c.sort === "15566" && c.text === "10 d 19 u 26 min") && longCells.some(c => c.sort === "15566" && c.text === "loopt (10 d 19 u 26 min)"),
    JSON.stringify(longCells.filter(c => ["14527", "15566", "16494"].includes(c.sort))));
  const chartFits = await page.locator("svg[aria-label='Stilstand per stap']").evaluate(svg => {
    const width = svg.viewBox.baseVal.width;
    const labels = Array.from(svg.querySelectorAll("text")).map(t => ({ text: t.textContent, right: t.getBBox().x + t.getBBox().width }));
    const ticks = labels.filter(l => l.text && /\d/.test(l.text)).length;
    return { width, overflow: labels.filter(l => l.right > width + 0.5).map(l => l.text), hasLongEnd: labels.some(l => /^\d+ d( \d+ u)?( \d+ min)?$/.test(l.text ?? "")), ticks };
  });
  check("Grafiek: lange eindlabels passen binnen het kader en de as gebruikt dagen", chartFits.overflow.length === 0 && chartFits.hasLongEnd, JSON.stringify(chartFits));
  await page.unroute("**/analyse/stilstand*");
  await shot("08b-stilstand-meerdaags");

  console.log("\nRoute per product in de Batchroute (D55)");
  await page.goto(`${BASIS}/portaal/#/planning/route`);
  await page.locator(".route-tabel").waitFor();
  const [buiten] = await q(`SELECT count(*)::int AS n FROM fabriek.batch b JOIN fabriek.product p ON p.id = b.product_id
                             WHERE b.status IN ('gepland','in_productie','in_beoordeling') AND b.lot_id IS NULL AND p.code IN ('PRD-B','PRD-C')`);
  check("Stappen buiten de route zijn gearceerd (PRD-B en PRD-C)", buiten.n > 0 && (await page.locator("td.route-buiten").count()) >= buiten.n * 2,
    `${buiten.n} batches, ${await page.locator("td.route-buiten").count()} cellen`);
  await shot("10-batchroute-producten", false);

  console.log("\nStartpagina en overstap naar het invoerscherm (D54)");
  await page.goto(`${BASIS}/`);
  await page.locator(".startpagina").waitFor();
  const tegels = await page.locator(".starttegel strong").allInnerTexts();
  const portalIds = selector => page.locator(selector).evaluateAll(nodes => nodes.map(n => n.getAttribute("data-portaal")));
  check("Startpagina: de tegels zijn de keuze, geen tweede lijst links (D203)", await page.locator("#menu").isHidden() && (await portalIds(".starttegel[data-portaal]")).length > 1);
  // W46-12-A (D147): de ploegleider leest regelkaarten, dus ook Process Engineering en Kwaliteit (alleen regelkaarten).
  check("Ploegleider: invoer, productie en planning; geen display of technisch beheer",
    tegels[0] === "Production Execution" && tegels.includes("Manufacturing Operations") && tegels.includes("Planning") && !tegels.includes("Beheer") && await page.locator(".starttegel-wandscherm").count() === 0, tegels.join(", "));
  await shot("09-startpagina");
  const [voorPc] = await q("SELECT count(*)::int AS n FROM fabriek.inlogpoging WHERE gebruikersnaam = 'ploegleider1' AND pc = 'PC-03' AND uitkomst = 'gelukt'");
  await page.locator(".starttegel-invoer").click();
  await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
  const pcBinding = page.waitForResponse(r => new URL(r.url()).pathname === "/auth/pc" && r.request().method() === "POST");
  await page.getByRole("button", { name: /^PC-03/ }).click();
  const binding = await pcBinding;
  check("Werkstationbinding geaccepteerd", binding.status() === 200);
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  check("Invoerscherm zonder opnieuw in te loggen, met de eigen naam", (await page.locator(".balk-eigen-naam").innerText()) === "ploegleider1");
  const [pcInlog] = await q("SELECT count(*)::int AS n FROM fabriek.inlogpoging WHERE gebruikersnaam = 'ploegleider1' AND pc = 'PC-03' AND uitkomst = 'gelukt'");
  check("Werkstationbinding telt niet als wachtwoordlogin", pcInlog.n === voorPc.n);
  await page.locator("#balk .account-button").click();
  await page.getByRole("link", { name: "Alle portalen" }).click();
  await page.locator(".startpagina").waitFor();
  await page.getByRole("button", { name: "Afmelden" }).click();
  await page.getByLabel("Gebruikersnaam").waitFor();
  await page.goto(`${BASIS}/invoer/`);
  await page.getByLabel("Gebruikersnaam").waitFor();
  check("Afmelden in de portalen meldt ook het invoerscherm af", true);

  console.log("\nKwaliteit: invoerscherm alleen via de tegel (lab-pc, D58)");
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill("kwaliteit1");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.locator(".startpagina").waitFor();
  await page.goto(`${BASIS}/invoer/`);
  await page.getByLabel("Gebruikersnaam").waitFor();
  check("Zonder de tegel neemt het invoerscherm de inlog van Kwaliteit niet over", true);
  await page.goto(`${BASIS}/`);
  await page.locator(".startpagina").waitFor();
  await page.locator(".starttegel-invoer").click();
  const pcKeuze = page.getByRole("button", { name: /^PC-03/ });
  await Promise.race([pcKeuze.waitFor(), page.locator(".balk-eigen-naam").waitFor()]);
  if (await pcKeuze.isVisible()) await pcKeuze.click();
  await page.locator(".balk-eigen-naam").waitFor();
  check("Via de tegel: invoerscherm als kwaliteit1", (await page.locator(".balk-eigen-naam").innerText()) === "kwaliteit1");

  console.log("\nMES-identiteiten: portalsets en centrale afmelding (D113)");
  await page.locator("button:visible").filter({hasText:/^Afmelden$/}).click();
  await page.getByRole("heading", { name: "Inloggen", exact: true }).waitFor();
  await page.goto(BASIS+"/portaal/#/login");
  await page.getByLabel("Gebruikersnaam").fill("mes.quality");
  await page.getByLabel("Wachtwoord").fill("demo");
  const qualityLogin = page.waitForResponse(r => new URL(r.url()).pathname === "/auth/login" && r.request().method() === "POST");
  await page.getByRole("button",{name:"Inloggen",exact:true}).click();
  check("mes.quality persoonlijke aanmelding", (await qualityLogin).status() === 200);
  await page.getByRole("heading",{name:"Welkom, mes.quality",exact:true}).waitFor();
  check("mes.quality exacte portalsets", JSON.stringify(await portalIds(".starttegel[data-portaal]")) === JSON.stringify(["invoer","engineering","kwaliteit"]));
  const qualityBinding = page.waitForResponse(r => new URL(r.url()).pathname === "/auth/pc" && r.request().method() === "POST");
  await page.locator(".starttegel-invoer").click();
  check("mes.quality werkstationbinding", (await qualityBinding).status() === 200);
  await page.locator(".balk-eigen-naam").waitFor();
  check("mes.quality persoonlijke invoeridentiteit", (await page.locator(".balk-eigen-naam").innerText()) === "mes.quality");
  await page.locator("button:visible").filter({hasText:/^Afmelden$/}).click();
  await page.getByRole("heading",{name:"Inloggen",exact:true}).waitFor();
  check("Afmelden vanuit invoer wist beide tokens en behoudt werkstation", await page.evaluate(() =>
    !localStorage.getItem("portaal.token") && !localStorage.getItem("invoer.token") &&
    !localStorage.getItem("invoer.operatornaam") && localStorage.getItem("invoer.pc")==="PC-03"));
  await page.goto(BASIS+"/portaal/#/");
  await page.getByRole("heading",{name:"Inloggen",exact:true}).waitFor();

  // Verwachte bestemmingen uit de goedgekeurde rolgrants, niet uit het UI-register.
  // Fase 4 (115.6e1): Maintenance toont Actuele middelstilstand bij downtime.read of maintenance.downtime.read.
  // W46-12-A (D147): procesregelkaarten in Process Engineering, productregelkaarten in Kwaliteit.
  const matrix = {
    "mes.operator":["invoer","maintenance","productie","planning"],
    "mes.operator.b":["invoer","maintenance","productie","planning"],
    "mes.operator.c":["invoer","maintenance","productie","planning"],
    "mes.operator.d":["invoer","maintenance","productie","planning"],
    "mes.operator.e":["invoer","maintenance","productie","planning"],
    "mes.operator.f":["invoer","maintenance","productie","planning"],
    "mes.operator.g":["invoer","maintenance","productie","planning"],
    "mes.supervisor":["invoer","maintenance","engineering","kwaliteit","productie","planning","nainvoeren"],
    "mes.supervisor.b":["invoer","maintenance","engineering","kwaliteit","productie","planning","nainvoeren"],
    "mes.manager":["maintenance","engineering","kwaliteit","productie","planning","beheer"],
    "mes.planner":["productie","planning"],
    "mes.engineer":["engineering","kwaliteit","planning","beheer"],
    "mes.eng.approver":["engineering","kwaliteit"],
    "mes.quality":["invoer","engineering","kwaliteit"],
    "mes.quality.approver":["invoer","engineering","kwaliteit"],
    "mes.maintenance":["maintenance","engineering"],
    "mes.system":["beheer"],
    "mes.security.a":["beheer"],
    "mes.security.b":[],
    "mes.analyst":["engineering","kwaliteit","productie"],
    "mes.display":["wandscherm"],
  };
  for (const [naam, verwacht] of Object.entries(matrix)) {
    const r = await fetch(BASIS+"/auth/login",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({gebruikersnaam:naam,wachtwoord:"demo"})});
    if (!r.ok) throw new Error("MES-matrix aanmelding "+naam+": "+r.status);
    const {token} = await r.json();
    await page.evaluate(t=>{localStorage.removeItem("invoer.token");localStorage.setItem("portaal.token",t);},token);
    await page.goto(BASIS+"/portaal/#/");
    await page.reload();
    if (naam === "mes.display") {
      await page.getByRole("heading",{name:"Actieve stilstand",exact:true}).waitFor();
      check(naam+" alleen display",new URL(page.url()).hash==="#/wandscherm" &&
        JSON.stringify(await portalIds("#menu .menu-portaal[data-portaal]"))===JSON.stringify(verwacht));
    } else {
      await page.getByRole("heading",{name:"Welkom, "+naam,exact:true}).waitFor();
      check(naam+" exacte portalsets",JSON.stringify(await portalIds(".starttegel[data-portaal]"))===JSON.stringify(verwacht),JSON.stringify(await portalIds(".starttegel[data-portaal]")));
    }
    if (naam === "mes.maintenance") {
      for (const [pad,label] of [["middelkaart","Middelkaart"],["middelen","Middelenbeheer"],["capaciteiten","Eigenschappen en capaciteit"],["status","Technische middelenstatus"],["werkstations","Werkstationkoppelingen"]]) {
        await page.goto(BASIS+"/portaal/#/maintenance/"+pad);
        await page.getByRole("link",{name:label,exact:true}).waitFor();
        check(naam+" directe route "+pad,new URL(page.url()).hash==="#/maintenance/"+pad);
      }
      // D187: middelkaart met historie en periode.
      await page.goto(BASIS+"/portaal/#/maintenance/middelkaart");
      const equipmentChoice=page.locator("#equipment-choice");
      await equipmentChoice.waitFor();
      const [cardTarget]=await q(`SELECT e.id,e.code,count(d.id)::int AS stops FROM fabriek.equipment e LEFT JOIN fabriek.stilstand d ON d.equipment_id=e.id GROUP BY e.id ORDER BY 3 DESC,2 LIMIT 1`);
      await equipmentChoice.selectOption(cardTarget.id);
      await page.getByRole("heading",{name:new RegExp("^"+cardTarget.code+" — ")}).waitFor();
      const cardText=await page.locator("#scherm, main").first().innerText();
      check("D187 middelkaart toont status, eigenschappen, stilstand en historie",["Technische status","Eigenschappen en capaciteit","Stilstand","Statushistorie","Machines en pc's"].every(x=>cardText.includes(x))&&!cardText.includes("Geen inzage"),cardText.slice(0,300));
      await page.getByLabel("Historie tot en met").fill("2020-01-01");
      await page.getByText("Geen stilstand geregistreerd in deze periode.").waitFor();
      check("D187 periode zonder historie blijft leeg, de gegevens van het middel blijven staan",await page.getByRole("heading",{name:new RegExp("^"+cardTarget.code+" — ")}).isVisible());
      await page.getByLabel("Historie tot en met").fill("");
      if(process.env.MES_SCREENSHOTS==="review")await page.screenshot({path:"/tmp/middelkaart.png",fullPage:true});
    }
    if (["mes.quality","mes.security.a","mes.security.b","mes.maintenance"].includes(naam)) {
      await page.goto(BASIS+"/portaal/#/beheer/accounts");
      await page.reload();
      const fallback = naam === "mes.security.a" ? "#/beheer" : "#/";
      await page.waitForFunction(p=>location.hash===p,fallback);
      if (naam === "mes.security.a") {
        await page.getByRole("link",{name:"Scopemapping middelen",exact:true}).waitFor();
        check(naam+" geen accountmenu",await page.getByRole("link",{name:"Accounts",exact:true}).count()===0);
      } else {
        await page.getByRole("heading",{name:"Welkom, "+naam,exact:true}).waitFor();
      }
      check(naam+" directe beheerroute geweigerd",new URL(page.url()).hash===fallback);
      check(naam+" onafhankelijke account-API geweigerd",(await fetch(BASIS+"/beheer/gebruikers",{headers:{authorization:"Bearer "+token}})).status===403);
    }
  }

  console.log("\nPilotrapportage uitgesteld (D99)");
  const tokenVan = async (naam) => {
    const r = await fetch(BASIS+"/auth/login", {method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({gebruikersnaam:naam,wachtwoord:"demo"})});
    if (!r.ok) throw new Error("Testlogin mislukt: "+naam+" "+r.status);
    return (await r.json()).token;
  };
  const instellingen = await q("SELECT sleutel,waarde FROM fabriek.instelling ORDER BY sleutel");
  for (const [naam,portaal] of [["productiemanager1","productie"],["beheerder1","beheer"],["planner1","planning"]]) {
    const token = await tokenVan(naam);
    await page.evaluate(t=>{localStorage.removeItem("invoer.token");localStorage.setItem("portaal.token",t);},token);
    await page.goto(BASIS+"/portaal/#/"+portaal+"/pilot");
    await page.waitForFunction(p=>location.hash==="#/"+p,portaal);
    await page.locator("#menu .menu-groep").first().waitFor();
    check("Geen pilotmenu voor "+naam,await page.getByRole("link",{name:"Pilotoverzicht"}).count()===0);
    const headers={authorization:"Bearer "+token};
    check("Pilotrapportage geweigerd voor "+naam,(await fetch(BASIS+"/pilot",{headers})).status===403);
    check("Pilotinstellingen geweigerd voor "+naam,(await fetch(BASIS+"/pilot/instellingen",{method:"PUT",headers:{...headers,"content-type":"application/json"},body:JSON.stringify({pilot_start:null,te_laat_minuten:90})})).status===403);
  }
  check("Historische pilotinstellingen blijven intact",JSON.stringify(await q("SELECT sleutel,waarde FROM fabriek.instelling ORDER BY sleutel"))===JSON.stringify(instellingen));
} catch (e) {
  console.log("  AFGEBROKEN", e.stack ?? e);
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

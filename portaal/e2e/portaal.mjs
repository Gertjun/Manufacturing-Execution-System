import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van het Portaal Kwaliteit in Chrome, op de vaste testdata (tools/pakket/testdata.sql, #151).
// Gebruik: node e2e/portaal.mjs   (start zelf de API op poort 3457)
import { execFileSync, spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-portaal";
const BASIS = "http://localhost:3457";
mkdirSync(SHOTS, { recursive: true });

let fouten = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) fouten++;
};

const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3457",
    PORTAAL_MAP: new URL("../dist", import.meta.url).pathname, INVOER_MAP: new URL("../../invoer/dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
const db = new pg.Client({ connectionString: DB });
await db.connect();
const q = async (sql, p = []) => (await db.query(sql, p)).rows;

for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`)).ok) break; } catch {}
  await new Promise((r) => setTimeout(r, 250));
}

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); fouten++; });
const shot = (naam, fullPage = true) => (naam === "fout" || process.env.MES_SCREENSHOTS === "review") ? page.screenshot({ path: `${SHOTS}/${naam}.png`, fullPage }) : Promise.resolve();

async function login(naam) {
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill(naam);
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();

}

try {
  console.log("\nInloggen");
  await login("operator.a");
  await page.locator(".starttegel-invoer").waitFor();
  check("Operator heeft productie-invoer, geen kwaliteitsportaal", await page.locator(".starttegel-kwaliteit").count() === 0);
  await page.locator(".starttegel-invoer").click();
  await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
  await page.evaluate(() => localStorage.clear());

  await login("kwaliteit1");
  await page.locator(".starttegel-kwaliteit").click();
  await page.getByRole("heading", { name: "Kwaliteit", exact: true }).waitFor();
  await page.locator(".tegel").first().waitFor();
  await page.locator(".grafiek > svg").first().waitFor();
  await page.waitForTimeout(300);
  await shot("01-overzicht");
  check("Kop boven een getalkolom staat rechts (#43)", (await page.locator("th.rechts", { hasText: "Afwijkend" }).count()) === 1);
  check("Kop boven een tekstkolom staat links", (await page.locator("th.rechts", { hasText: "Meting" }).count()) === 0);
  await page.getByRole("link", { name: /Te beoordelen/ }).locator(".teller:not(:empty)").waitFor();
  const inBeoordeling = Number((await q("SELECT count(*) AS n FROM fabriek.batch WHERE status = 'in_beoordeling'"))[0].n);
  const keuringOpen = Number((await q("SELECT count(*) AS n FROM fabriek.keuring WHERE status = 'open'"))[0].n);
  // 30: een batch in beoordeling met een open keuring telt één keer.
  const [{ n: teDoen, w: alleenKeuring }] = await q(`WITH k AS (SELECT DISTINCT coalesce(b.batchnummer,l.lotnummer) AS nr, coalesce(b.status='in_beoordeling',false) AS in_review FROM fabriek.keuring k JOIN fabriek.stapregistratie r ON r.id=k.stapregistratie_id
      LEFT JOIN fabriek.batch b ON b.id=r.batch_id LEFT JOIN fabriek.lot l ON l.id=r.lot_id WHERE k.status='open'), b AS (SELECT batchnummer AS nr FROM fabriek.batch WHERE status='in_beoordeling')
    SELECT (SELECT count(*) FROM (SELECT nr FROM k UNION SELECT nr FROM b) x)::int AS n, (SELECT count(*) FROM k WHERE NOT in_review)::int AS w`);
  check(`30 teller in het menu: ${teDoen} batches en lots, elk één keer`, inBeoordeling >= 2 && keuringOpen >= 1 && teDoen <= inBeoordeling + keuringOpen
    && (await page.getByRole("link", { name: /Te beoordelen/ }).locator(".teller:not(:empty)").innerText()) === String(teDoen));
  check("Grafiek afwijkingen per week staat er", (await page.locator(".grafiek > svg path").count()) > 3);
  check("Temperatuur in stap 5 staat bovenaan bij de meeste afwijkingen", (await page.locator(".tabel tbody tr").first().innerText()).includes("Temperatuur in stap 5"));
  // #59: een week kiezen geeft de lijst met afwijkingen van die week.
  const week = page.locator(".grafiek rect.kiesbaar").last();
  const weekLabel = await week.getAttribute("aria-label");
  const [, wTol, wGr] = weekLabel.match(/(\d+) buiten tolerantie, (\d+) buiten grens/);
  await week.click();
  await page.locator(".week-lijst h2").waitFor();
  const weekRijen = await page.locator(".week-lijst tbody tr").count();
  check("Klik op een week: lijst met precies de afwijkingen van die week (#59)", weekRijen === Number(wTol) + Number(wGr), `${weekRijen} vs ${weekLabel}`);
  check("De gekozen week is gemarkeerd", (await page.locator(".grafiek rect.gekozen[aria-pressed='true']").count()) === 1);
  await page.locator(".week-lijst").scrollIntoViewIfNeeded();
  await shot("01b-overzicht-week-gekozen");
  await page.locator(".grafiek rect.kiesbaar").first().focus();
  await page.keyboard.press("Enter");
  await page.waitForFunction((l) => document.querySelector(".week-lijst h2") && document.querySelector(".grafiek rect.gekozen")?.getAttribute("aria-label") !== l, weekLabel);
  check("Ook met het toetsenbord een week kiezen", true);
  // #58: per dag; een dag kiezen geeft de afwijkingen van die dag.
  await page.selectOption("#per", "dag");
  await page.getByRole("heading", { name: "Afwijkingen per dag" }).waitFor();
  const dagen = await page.locator(".grafiek rect[tabindex]").count();
  check("Per dag: elke dag van de periode een staaf, ook zonder afwijkingen (#58)", dagen === 30, `${dagen}`);
  const dag = page.locator(".grafiek rect.kiesbaar").last();
  const dagLabel = await dag.getAttribute("aria-label");
  const [, dTol, dGr] = dagLabel.match(/(\d+) buiten tolerantie, (\d+) buiten grens/);
  await dag.click();
  await page.waitForFunction(() => document.querySelector(".week-lijst h2"));
  await page.waitForFunction((n) => document.querySelectorAll(".week-lijst tbody tr").length === n, Number(dTol) + Number(dGr), { timeout: 5000 }).catch(() => {});
  check("Klik op een dag: de afwijkingen van die dag", (await page.locator(".week-lijst tbody tr").count()) === Number(dTol) + Number(dGr), dagLabel);
  await shot("01c-overzicht-per-dag");
  await page.selectOption("#per", "week");
  await page.getByRole("heading", { name: "Afwijkingen per week" }).waitFor();
  await page.selectOption("#periode", "90");
  await page.locator(".tegel").first().waitFor();
  await page.waitForTimeout(400);
  await shot("02-overzicht-90-dagen");

  // Voorstel 8 (W46-12, D154): "Trend per veld" is vervangen door de regelkaart; elke soort in zijn eigen portaal.
  console.log("\nRegelkaart vanuit het overzicht");
  await page.locator(".tabel tbody tr").first().getByRole("link").click();
  await page.locator("svg.regelkaart").waitFor();
  await page.waitForTimeout(300);
  const box = await page.locator("svg.regelkaart").boundingBox();
  await page.mouse.move(box.x + box.width * 0.8, box.y + box.height * 0.5);
  await page.locator(".raakvlak").last().hover({ force: true });
  await page.locator(".tip:not([hidden])").waitFor();
  await shot("03-regelkaart-uit-overzicht", false);
  check("Tooltip toont batch of lot", /[BL]-\d{4}-\d{4}/.test(await page.locator(".tip").innerText()));
  check("Tooltip zegt niet 'setting'", !/setting/.test(await page.locator(".tip").innerText()));

  console.log("\nProcesparameter: verschil met instelling of gemeten waarde");
  await page.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten/S5.1`);
  await page.locator('.kop[data-field="S5.1"]').waitFor();
  check("Procesregelkaart vanuit Kwaliteit opent in Process Engineering", page.url().includes("#/engineering/regelkaarten/S5.1"), page.url());
  check("Middenlijn heet 'Gemiddeld', met plus of min", (await page.locator("svg.regelkaart text", { hasText: /^Gemiddeld [+−]/ }).count()) === 1);
  let previousChart = await page.$("svg.regelkaart");
  await page.getByLabel("Weergave").selectOption("gemeten");
  await page.waitForFunction((el) => !el.isConnected, previousChart);
  await page.locator('svg.regelkaart[aria-label^="Gemeten waarde"]').waitFor();
  check("Gemeten waarde: middenlijn 'Gemiddeld', geen signalen of regelgrenzen",
    (await page.locator("svg.regelkaart text", { hasText: /^Gemiddeld \d/ }).count()) === 1
    && (await page.locator(".chart-plot .rk-signaal").count()) === 0 && (await page.locator("svg.regelkaart .rk-grens").count()) === 0);
  await shot("04-regelkaart-S5.1-gemeten", false);
  previousChart = await page.$("svg.regelkaart");
  await page.getByLabel("Weergave").selectOption("verschil");
  await page.waitForFunction((el) => !el.isConnected, previousChart);

  console.log("\nOude link Trend per veld");
  await page.goto(`${BASIS}/portaal/#/kwaliteit/trend/S9.2`);
  await page.locator('.kop[data-field="S9.2"]').waitFor();
  check("#/kwaliteit/trend/S9.2 komt uit bij de regelkaart", page.url().includes("/regelkaarten/S9.2"), page.url());
  await page.locator("svg.regelkaart").waitFor();

  console.log("\nProductkiezer en grenzen per product (D55)");
  const metingen = async () => Number(/van (\d+) metingen/.exec(await page.locator(".figure-strip").innerText())[1]);
  const alleN = await metingen();
  // #161: S9.2 is een procesmeting (D147/D154). Een procesregelkaart tekent geen actuele veldgrenzen als specificatie
  // en geeft dus ook geen uitleg over grenzen per product (7eb524e). De D55-uitleg bij een productmeting met eigen
  // grenzen per product wordt getoetst op S18.3 in regelkaarten.mjs.
  check("Alle producten: procesregelkaart S9.2 zonder specificatie en zonder uitleg over grenzen per product",
    (await page.locator(".legenda", { hasText: "Specificatie" }).count()) === 0 && (await page.locator("main p", { hasText: "eigen grenzen per product" }).count()) === 0);
  // #93: de productkeuze staat geel in de filterbalk, niet meer in het menu.
  check("Productkeuze in de filterbalk, niet in het menu", (await page.locator(".filter-product #product-keuze").count()) === 1
    && (await page.locator("#menu #product-keuze").count()) === 0);
  const oudeFilter = await page.$(".filter-product");
  await page.selectOption("#product-keuze", "PRD-C");
  await page.waitForFunction((el) => !el.isConnected, oudeFilter);
  check("Gekozen product: voller blauw (D143)", await page.locator(".filter-product.gekozen").waitFor({ timeout: 10000 }).then(() => true, () => false));
  await page.locator("svg.regelkaart").waitFor();
  const cN = await metingen();
  check("PRD-C: alleen de metingen van dat product", cN > 0 && cN < alleN, `${cN} van ${alleN}`);
  check("PRD-C: procesregelkaart S9.2 ook met gekozen product zonder specificatie en zonder uitleg", (await page.locator(".legenda", { hasText: "Specificatie" }).count()) === 0
    && (await page.locator("main p", { hasText: "eigen grenzen per product" }).count()) === 0);
  await page.waitForTimeout(300);
  await shot("04b-regelkaart-S9.2-PRD-C", false);
  // W46-12-A (D147, herzien in D154): S9.2 is een procesmeting; die staat in Process Engineering, zonder keuze Soort.
  await page.goto(`${BASIS}/portaal/#/engineering/regelkaarten`);
  check("Menu toont alleen het gekozen portaal (D203)", (await page.locator("#menu .menu-portaal").allInnerTexts()).join() === "Process Engineering");
  await page.getByRole("heading", { name: "Procesregelkaarten" }).waitFor();
  await page.locator(".tabel tbody tr", { hasText: "S9.2" }).waitFor();
  check("Geen keuze Soort meer", (await page.getByLabel("Soort").count()) === 0);
  check("Link naar de productregelkaarten in Kwaliteit", (await page.locator('main a[href="#/kwaliteit/regelkaarten"]').count()) === 1);
  check("Productkiezer onthouden bij een ander scherm", (await page.locator("#product-keuze").inputValue()) === "PRD-C");
  const rij92 = await page.locator(".tabel tbody tr", { hasText: "S9.2" }).innerText();
  check("Regelkaarten met PRD-C: S9.2 heeft een Cpk", /\d,\d/.test(rij92) && !rij92.includes("kies een product"), rij92);
  await page.reload();
  await page.locator(".tabel tbody tr").first().waitFor();
  check("Ook na herladen nog PRD-C", (await page.locator("#product-keuze").inputValue()) === "PRD-C");
  await page.selectOption("#product-keuze", "");
  await page.locator(".tabel tbody tr", { hasText: "kies een product" }).first().waitFor();
  check("Alle producten: bij S9.2 staat 'kies een product' in plaats van een Cpk",
    (await page.locator(".tabel tbody tr", { hasText: "S9.2" }).innerText()).includes("kies een product"));
  await page.goto(`${BASIS}/portaal/#/kwaliteit/overzicht`);
  await page.getByRole("heading", { name: "Kwaliteit", exact: true }).waitFor();
  check("Kwaliteit: geen menupunt Trend per veld meer", (await page.locator("#menu").getByRole("link", { name: "Trend per veld" }).count()) === 0);
  await page.getByRole("link", { name: "Lotpaspoort" }).click();
  await page.getByRole("heading", { name: "Lotpaspoort" }).waitFor();
  await page.locator(".tabel tbody tr").first().waitFor();
  const alleLots = await page.locator(".tabel tbody tr").count();
  await page.selectOption("#product-keuze", "PRD-C");
  await page.waitForFunction((n) => document.querySelectorAll(".tabel tbody tr").length !== n || [...document.querySelectorAll(".tabel tbody tr")].every((r) => r.children[1]?.textContent === "Product C grof"), alleLots);
  const lotProducten = await page.locator(".tabel tbody tr td:nth-child(2)").allInnerTexts();
  check("Lotpaspoort: productkeuze toont alleen lots van PRD-C (#93)", lotProducten.length > 0 && lotProducten.every((t) => t === "Product C grof"), lotProducten.join(","));
  await page.selectOption("#product-keuze", "");

  console.log("\nTe beoordelen");
  await page.getByRole("link", { name: /Te beoordelen/ }).click();
  await page.getByRole("heading", { name: "Te beoordelen" }).waitFor();
  await page.locator(".tabel tbody tr").first().waitFor();
  await shot("05-te-beoordelen");
  // Eerste tabel: batches in beoordeling; daaronder wat op een meting van Kwaliteit wacht (#64).
  const tabelBeoordeling = page.locator("main .tabel").first();
  const rijen = await tabelBeoordeling.locator("tbody tr").count();
  check("Alle batches in beoordeling staan in de lijst", rijen === inBeoordeling, String(rijen));
  check("Wacht op Kwaliteit staat eronder", (await page.locator("section", { has: page.getByRole("heading", { name: `Meten en keuren (${alleenKeuring})`, exact: true }) }).locator("tbody tr").count()) === alleenKeuring);
  const eerste = (await page.locator(".tabel tbody tr").first().locator("a").innerText()).trim();
  const tweede = (await page.locator(".tabel tbody tr").nth(1).locator("a").innerText()).trim();
  await page.locator(".tabel tbody tr").first().getByRole("button", { name: "Vrijgeven", exact: true }).click();
  await page.getByLabel("Toelichting").fill("binnen specificatie na hermeting");
  await page.getByLabel("Bevestig met je eigen wachtwoord").fill("demo");
  await page.getByRole("dialog").getByRole("button", { name: "Vrijgeven", exact: true }).click();
  await page.waitForFunction((n) => document.querySelector("main .tabel")?.querySelectorAll("tbody tr").length === n, inBeoordeling - 1);
  await page.locator(".tabel tbody tr").first().getByRole("button", { name: "Afkeuren", exact: true }).click();
  await page.getByLabel("Reden van afkeur").fill("kleur buiten specificatie");
  await page.getByLabel("Bevestig met je eigen wachtwoord").fill("demo");
  await page.getByRole("dialog").getByRole("button", { name: "Afkeuren", exact: true }).click();
  if (inBeoordeling === 2) await page.getByText("Er staan geen batches in beoordeling.").waitFor();
  else await page.waitForFunction((n) => document.querySelector("main .tabel")?.querySelectorAll("tbody tr").length === n, inBeoordeling - 2);
  const st = Object.fromEntries((await q("SELECT batchnummer, status FROM fabriek.batch WHERE batchnummer = ANY($1)", [[eerste, tweede]])).map((r) => [r.batchnummer, r.status]));
  check("Vrijgeven: batch weer in productie", st[eerste] === "in_productie", JSON.stringify(st));
  check("Afkeuren: batch afgekeurd", st[tweede] === "afgekeurd", JSON.stringify(st));

  await page.goto(`${BASIS}/portaal/#/kwaliteit/batch/${tweede}`);
  await page.getByRole("heading", { name: "Tijdlijn" }).waitFor();
  check("134 de batchpagina zegt wat er nu moet gebeuren", (await page.locator("#next-action").innerText()).includes("Deze batch is afgekeurd. Er hoeft niets meer te gebeuren."));
  { const li = await page.locator(".timeline li").first().innerText(); check("135 het besluit staat in de tijdlijn, met reden en naam", /^Afgekeurd\s[\s\S]*kwaliteit1 · kleur buiten specificatie/.test(li), li); }
  check("137 een weg terug vanaf de batchpagina", (await page.locator(".terug a").count()) === 1);
  await shot("06-batch-afgekeurd");

  console.log("\nHerbewerkingen met stand (#61)");
  await page.getByRole("link", { name: "Herbewerkingen en afkeur" }).click();
  await page.getByRole("heading", { name: /Lopende herbewerkingen/ }).waitFor();
  const [hs] = await q(`SELECT count(*) FILTER (WHERE stand = 'te_plannen')::int AS t, count(*) FILTER (WHERE stand = 'gepland')::int AS g FROM fabriek.herbewerking_stand`);
  const tegelGetal = async (t) => Number(await page.locator(".tegel", { hasText: t }).first().locator(".tegel-getal").innerText());
  check("Tegels: nog te plannen en gepland zoals in de database", (await tegelGetal("nog te plannen")) === hs.t && (await tegelGetal(/ gepland$/)) === hs.g && hs.t >= 1 && hs.g >= 1, JSON.stringify(hs));
  check("Lopende herbewerking met stand en wie hem aanmaakte",
    (await page.locator("section", { hasText: "Lopende herbewerkingen" }).innerText()).includes("mes.manager")
    && (await page.locator(".label-stand-te_plannen").count()) >= 1);
  await shot("11b-herbewerkingen");
  // Kwaliteit maakt een herbewerking aan bij een batch in productie.
  const [hbatch] = await q(`SELECT b.batchnummer FROM fabriek.batch b WHERE b.status = 'in_productie'
      AND NOT EXISTS (SELECT 1 FROM fabriek.herbewerking h WHERE h.batch_id = b.id AND h.status = 'open')
      AND (SELECT count(*) FROM fabriek.stapregistratie r WHERE r.batch_id = b.id AND r.status = 'afgerond') >= 2 ORDER BY b.batchnummer DESC LIMIT 1`);
  await page.goto(`${BASIS}/portaal/#/kwaliteit/batch/${hbatch.batchnummer}`);
  await page.getByRole("button", { name: "Herbewerking", exact: true }).click();
  await page.locator("#v-stap").selectOption({ index: 0 });
  await page.locator("#v-reden").fill("test: opnieuw mengen");
  await page.getByLabel("Bevestig met je eigen wachtwoord").fill("demo");
  await shot("11c-herbewerking-aanmaken");
  await page.getByRole("button", { name: "Herbewerking aanmaken" }).click();
  await page.getByRole("heading", { name: "Herbewerkingen" }).waitFor();
  const [nieuwH] = await q("SELECT stand, door FROM fabriek.herbewerking_stand WHERE nummer = $1 AND stand <> 'ingetrokken'", [hbatch.batchnummer]);
  check("Herbewerking aangemaakt door kwaliteit1, nog te plannen", nieuwH?.stand === "te_plannen" && nieuwH?.door === "kwaliteit1", JSON.stringify(nieuwH));
  check("55 knop Herbewerking blijft staan, uit en met de reden", await page.getByRole("button", { name: "Herbewerking", exact: true }).isDisabled()
    && (await page.locator(".button-with-reason").innerText()).includes("Er staat al een herbewerking open"));
  await page.getByRole("button", { name: "Intrekken" }).click();
  await page.locator("#v-reden").fill("test klaar");
  await page.getByLabel("Bevestig met je eigen wachtwoord").fill("demo");
  await page.getByRole("dialog").getByRole("button", { name: "Intrekken" }).click();
  await page.locator(".label-stand-ingetrokken").waitFor();
  check("Intrekken: stand ingetrokken", true);

  console.log("\nLotpaspoort");
  // Selecteer een lot met beide vereiste eigenschappen, onafhankelijk van de
  // kalenderdatum en volgorde van de gegenereerde fictieve productie.
  const [herb] = await q(`SELECT l.lotnummer FROM fabriek.lot l
    WHERE EXISTS (SELECT 1 FROM fabriek.stapregistratie r WHERE r.lot_id=l.id AND r.herbewerking_start AND r.reden='te nat na verpakken')
      AND EXISTS (SELECT 1 FROM fabriek.lotpaspoort p WHERE p.lotnummer=l.lotnummer AND p.veld='S18.3' AND p.markering<>'ok')
    ORDER BY l.aangemaakt_op DESC,l.lotnummer DESC LIMIT 1`);
  if (!herb) throw new Error("Fictieve dataset bevat geen lot met vochtgehalteafwijking S18.3 én herbewerking te nat na verpakken");
  await page.getByRole("link", { name: "Lotpaspoort" }).click();
  await page.getByRole("heading", { name: "Lotpaspoort", exact: true }).waitFor();
  await page.getByLabel("Zoeken op lot of batch").fill(herb.lotnummer.slice(-4));
  await page.waitForTimeout(600);
  await shot("07-lots-zoeken");
  await page.getByRole("link", { name: herb.lotnummer }).click();
  await page.getByRole("heading", { level: 1, name: new RegExp(`^${herb.lotnummer} · Product`) }).waitFor();
  await shot("08-lotpaspoort");
  // #161: het lotpaspoort heeft meerdere feitenblokken die na elkaar verschijnen; zoek gericht het blok met de herbewerking.
  const herbFeiten = page.locator(".fact-line", { hasText: "te nat na verpakken" }).first();
  await herbFeiten.waitFor({ timeout: 10000 });
  check("Lotpaspoort toont de herbewerking", (await herbFeiten.innerText()).includes("te nat na verpakken"));
  const afwijkingenBlok = page.locator("#lot-deviations");
  check("Kop van het blok telt de afwijkingen", /^\d+ afwijking(en)?/.test(await afwijkingenBlok.locator("h2").innerText()));
  check("Afwijking (vochtgehalte) staat in het blok", /vochtgehalte in stap 18/i.test(await afwijkingenBlok.innerText()));
  // 138: elke batch één regel, met recept, afwijkingen en per grondstof hoeveelheid en partij.
  const [lotRow] = await q(`SELECT (SELECT count(*)::int FROM fabriek.batch b WHERE b.lot_id=l.id) AS batches, (SELECT count(*)::int FROM fabriek.grondstof_gebruik_actueel u JOIN fabriek.stapregistratie r ON r.id=u.stapregistratie_id
    LEFT JOIN fabriek.batch b ON b.id=r.batch_id WHERE coalesce(r.lot_id,b.lot_id)=l.id) AS materials FROM fabriek.lot l WHERE l.lotnummer=$1`, [herb.lotnummer]);
  check("138 waar bestaat dit lot uit: een regel per batch en alle grondstoffen", (await page.locator("#lot-origin h2").innerText()) === "Waar bestaat dit lot uit?"
    && (await page.locator("#lot-origin tbody a[href*='/batch/']").count()) === lotRow.batches && (await page.locator("#lot-origin .material-use").count()) === lotRow.materials, JSON.stringify(lotRow));
  check("133 eigen kolommen voor ondergrens en bovengrens", /Ondergrens[\s\S]*Gemeten[\s\S]*Bovengrens/.test(await afwijkingenBlok.locator("thead").innerText()));
  // #56: klik op een resultaat voor de meting, correcties en het keurresultaat.
  const knopMeting = afwijkingenBlok.locator("button.label-knop").first();
  await knopMeting.click();
  await page.locator("tr.meting-detail .feiten").first().waitFor();
  const detail = await page.locator("tr.meting-detail").first().innerText();
  check("Resultaat openklikken: meting met grenzen van toen en wie het invoerde (#56)", detail.includes("Grenzen toen") && detail.includes("Oorspronkelijke invoer"), detail.slice(0, 200));
  check("Knop zegt dat hij open is", (await knopMeting.getAttribute("aria-expanded")) === "true");
  await shot("08b-lotpaspoort-meting");
  await knopMeting.click();
  check("Nog een klik: weer dicht", (await page.locator("tr.meting-detail").count()) === 0);
  const [n] = await q("SELECT count(*)::int AS n FROM fabriek.lotpaspoort WHERE lotnummer = $1", [herb.lotnummer]);
  await page.locator("#all-good > summary").click();
  const getoond = await afwijkingenBlok.locator("tbody tr").count() + await page.locator("#all-good tbody tr").count();
  check("Alle metingen van lot en batches staan erin", getoond === n.n, `${getoond} vs ${n.n}`);
  await page.emulateMedia({ media: "print" });
  await shot("09-lotpaspoort-afdruk");
  // 58 en 59: op een A4 staan alle kolommen binnen het blad, en elke bladzijde begint met de koppen.
  await page.pdf({ path: `${SHOTS}/lotpaspoort.pdf`, format: "A4", preferCSSPageSize: true });
  const pages = execFileSync("pdftotext", ["-layout", `${SHOTS}/lotpaspoort.pdf`, "-"], { encoding: "utf8" }).split("\f").filter((x) => x.trim());
  const headed = pages.filter((x) => /Ondergrens\s+Gemeten\s+Bovengrens\s+Wanneer\s+Wie/.test(x)).length;
  check("59 kolomkoppen op elke bladzijde met metingen", pages.length > 2 && headed >= pages.length - 1, `${headed} van ${pages.length}`);
  await page.setViewportSize({ width: 680, height: 960 });
  const cut = await page.evaluate(() => [...document.querySelectorAll("#scherm table")].filter((t) => t.getClientRects().length).map((t) => t.getBoundingClientRect().right - document.querySelector("#scherm").getBoundingClientRect().right).filter((x) => x > 1));
  check("58 geen kolom valt van het blad af", cut.length === 0, cut.join());
  await page.setViewportSize({ width: 1920, height: 1080 });
  await page.emulateMedia({ media: "screen" });

  console.log("\nAfwijkingen en herbewerkingen");
  // D193 (95): fictieve toelichting bij de nieuwste afwijking; de lijst toont recept, stand en toelichting.
  const [noted] = await q(`SELECT w.id, w.stapregistratie_id FROM fabriek.waarde_actueel w JOIN fabriek.control_recipe_execution_link x ON x.stapregistratie_id = w.stapregistratie_id
    WHERE w.markering <> 'ok' AND w.ingevoerd_op > now() - interval '25 days' ORDER BY w.ingevoerd_op DESC, w.id LIMIT 1`);
  await q("INSERT INTO fabriek.measurement_note(id,value_id,note,written_by) SELECT gen_random_uuid(),$1,'Fictief: koeling viel even uit',id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.operator'", [noted.id]);
  await page.getByRole("link", { name: "Afwijkingen" }).click();
  const notedRow = page.locator("tbody tr", { hasText: "Fictief: koeling viel even uit" });
  await notedRow.waitFor();
  const notedText = await notedRow.innerText();
  check("D193 Afwijkingen: recept met revisie, stand en toelichting met naam in de regel", /revisie \d+/.test(notedText) && notedText.includes("mes.operator")
    && /revisie/.test(notedText) && /Wacht op besluit|Stap vrijgegeven|Afgekeurd|Herbewerken|Batch in beoordeling|Geen keuring in deze stap|Batch afgekeurd/.test(notedText), notedText);
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/d193-afwijkingen.png` });
  await page.locator(".tabel tbody tr").first().waitFor();
  await page.selectOption("#f-soort", "buiten_grens");
  await page.waitForTimeout(500);
  const soorten = await page.locator(".tabel tbody tr .label").allInnerTexts();
  check("Filter 'buiten grens' werkt", soorten.length > 0 && soorten.every((t) => t === "Buiten grens"), soorten.slice(0, 3).join("|"));
  await shot("10-afwijkingen");

  console.log("\nSorteren en filteren per kolom (#94)");
  const kolom = async (naam) => page.locator(`.tabel tbody tr:not([hidden]) td[data-kop="${naam}"]`).allInnerTexts();
  const getal = (t) => { const m = /([−-]?)([\d.]+)(?:,(\d+))?/.exec(t); return m ? (m[1] ? -1 : 1) * Number(`${m[2].replace(/\./g, "")}.${m[3] ?? 0}`) : NaN; };
  await page.selectOption("#f-soort", "");
  await page.waitForFunction(() => document.querySelectorAll(".tabel tbody tr").length > 10);
  await page.getByRole("button", { name: "Filteren" }).waitFor();
  // #161: sinds de traceerbaarheidsscheiding (f6e0cd7) heet de tijdkolom "Laatste vastlegging" en de operator
  // "Oorspronkelijk ingevoerd door"; met de oude namen werden deze controles leeg (en dus ongemerkt) uitgevoerd.
  const voor = await kolom("Wanneer");
  await page.locator("th", { hasText: "Gemeten" }).getByRole("button").click();
  const op = (await kolom("Gemeten")).map(getal);
  check("Klik op Gemeten: oplopend", op.length > 1 && op.every((x, i) => i === 0 || op[i - 1] <= x) && (await page.locator('th[aria-sort="ascending"]').innerText()).includes("Gemeten"), op.slice(0, 5).join(","));
  await page.locator("th", { hasText: "Gemeten" }).getByRole("button").click();
  const af = (await kolom("Gemeten")).map(getal);
  check("Nog een klik: aflopend", af.every((x, i) => i === 0 || af[i - 1] >= x) && (await page.locator('th[aria-sort="descending"]').count()) === 1);
  await page.locator("th", { hasText: "Gemeten" }).getByRole("button").click();
  check("Derde klik: weer de oorspronkelijke volgorde", voor.length > 1 && JSON.stringify(await kolom("Wanneer")) === JSON.stringify(voor) && (await page.locator("th[aria-sort]").count()) === 0);
  await page.locator("th", { hasText: "Wanneer" }).getByRole("button").click();
  const opTijd = await kolom("Wanneer");
  // De lijst staat nieuwste eerst; oplopend op tijd begint dus bij de oudste.
  check("Sorteren op datum: oudste eerst", opTijd.length > 1 && opTijd[0] === voor[voor.length - 1] && opTijd[opTijd.length - 1] === voor[0], `${opTijd[0]} / ${voor[voor.length - 1]}`);
  await page.locator("th", { hasText: "Wanneer" }).getByRole("button").click();
  await page.locator("th", { hasText: "Wanneer" }).getByRole("button").click();
  const operators = await kolom("Wie");
  const deel = operators[0];
  await page.getByRole("button", { name: "Filteren" }).click();
  await page.locator(".tabel-filters").waitFor();
  const opVeld = page.locator(".tabel-filters").getByLabel(/^Wie/);
  // Weinig verschillende waarden: een keuzelijst; veel: een zoekveld.
  // Een keuzelijst filtert op precies die waarde, een zoekveld op "bevat" ("mes.operator" past ook op "mes.operator.b").
  const isSelect = (await opVeld.evaluate((el) => el.tagName)) === "SELECT";
  if (isSelect) await opVeld.selectOption(operators[0]); else await opVeld.fill(deel);
  const past = (o) => isSelect ? o === deel : o.toLowerCase().includes(deel.toLowerCase());
  const gefilterd = await kolom("Wie");
  const verwacht = operators.filter(past).length;
  check("Filter per kolom: alleen regels met die operator", operators.length > 0 && gefilterd.length === verwacht && gefilterd.every(past), `${gefilterd.length} / ${verwacht}`);
  check("De knop zegt hoeveel regels je ziet", verwacht === operators.length || (await page.getByRole("button", { name: /^Filteren \(\d+ van \d+\)$/ }).count()) === 1);
  await page.getByRole("button", { name: "Filters wissen" }).click();
  check("Filters wissen: alles weer zichtbaar", (await kolom("Wie")).length === operators.length);
  await shot("10b-afwijkingen-filteren");
  await page.getByRole("link", { name: "Herbewerkingen en afkeur" }).click();
  await page.getByText(/^Afgekeurde batches \(\d+\)$/).waitFor();
  await shot("11-herbewerkingen-afkeur");

  console.log("\nPloegleider");
  await page.getByRole("button", { name: "Afmelden" }).click();
  await login("ploegleider1");
  await page.locator(".starttegel-productie").waitFor();
  // W46-12-A (D147): de ploegleider leest regelkaarten, dus Kwaliteit met alleen Productregelkaarten; geen keuringsbesluiten.
  check("Ploegleider heeft Manufacturing Operations; Kwaliteit alleen voor regelkaarten", await page.locator(".starttegel-kwaliteit").count() === 1);
  await page.goto(BASIS+"/portaal/#/kwaliteit/batch/"+eerste);
  await page.waitForFunction(() => location.hash === "#/kwaliteit");
  // De gekozen soort (proces of product) blijft op deze computer staan; de kop is dus een van beide.
  await page.getByRole("heading", { name: /^(Product|Proces)regelkaarten$/ }).waitFor();
  check("Ploegleider: in Kwaliteit geen batchbeoordeling of lotpaspoort",
    await page.locator("#menu").getByRole("link", { name: /Te beoordelen|Lotpaspoort|Afwijkingen/ }).count() === 0);
  await page.goto(BASIS+"/portaal/#/");
  await page.locator(".starttegel-productie").click();
  await page.goto(BASIS+"/portaal/#/productie/batch/"+eerste);
  await page.getByRole("button", { name: "In beoordeling zetten" }).waitFor();
  check("Ploegleider kan in beoordeling zetten maar niet keuren", await page.getByRole("button", { name: "Afkeuren", exact: true }).count() === 0);
  check("Ploegleider maakt geen herbewerking aan", await page.getByRole("button", { name: "Herbewerking", exact: true }).count() === 0);

  console.log("\nProductiemanager");
  await page.getByRole("button", { name: "Afmelden" }).click();
  await login("productiemanager1");
  await page.locator(".starttegel-productie").waitFor();
  check("Productiemanager heeft productie, planning en beperkte herbewerkingstoegang", await page.locator(".starttegel-planning").count() === 1 && await page.locator(".starttegel-kwaliteit").count() === 1);
  await page.goto(BASIS+"/portaal/#/kwaliteit/batch/"+hbatch.batchnummer);
  await page.waitForFunction(() => location.hash === "#/kwaliteit");
  // W46-12-A: Productregelkaarten staat in het menu vóór Herbewerkingen en afkeur.
  await page.getByRole("heading",{name:/^(Product|Proces)regelkaarten$/}).waitFor();
  await page.locator("#menu").getByRole("link",{name:"Herbewerkingen en afkeur"}).click();
  await page.getByRole("heading",{name:"Herbewerkingen en afkeur",exact:true}).waitFor();
  check("Geen kwaliteitsbesluitmenu",await page.getByRole("link",{name:/Te beoordelen/}).count()===0);
  await page.goto(BASIS+"/portaal/#/productie");
  await page.goto(BASIS+"/portaal/#/productie/batch/"+hbatch.batchnummer);
  await page.getByRole("button", { name: "Herbewerking", exact: true }).waitFor();
  check("Productiemanager kan herbewerking aanmaken en in beoordeling zetten, niet keuren",
    await page.getByRole("button", { name: "In beoordeling zetten" }).count() === 1 && await page.getByRole("button", { name: "Afkeuren", exact: true }).count() === 0);

  await page.getByRole("button", { name: "Afmelden" }).click();
  await login("kwaliteit1");
  await page.locator(".starttegel-kwaliteit").click();
  await page.setViewportSize({ width: 820, height: 1000 });
  await page.goto(`${BASIS}/portaal/#/kwaliteit/overzicht`);
  await page.locator(".grafiek > svg").waitFor();
  await shot("12-smal");
  // Smal scherm: menu dicht achter een knop, inhoud meteen in beeld (#44).
  check("Smal: menu staat dicht", !(await page.getByRole("link", { name: "Lotpaspoort" }).isVisible()));
  // Onder het menu staan Meldingen en (bij analyses) de productkiezer (D55): samen nog geen kwart van het scherm.
  check("Smal: titel boven in beeld", (await page.getByRole("heading", { level: 1 }).boundingBox()).y < 250);
  await page.getByRole("button", { name: /^Menu/ }).click();
  check("Smal: menu gaat open", await page.getByRole("link", { name: "Lotpaspoort" }).isVisible());
  await page.getByRole("link", { name: "Lotpaspoort" }).click();
  await page.waitForFunction(() => location.hash.includes("lotpaspoort") || location.hash.includes("lots"));
  // Het menu wordt na de navigatie opnieuw getekend; wacht daarop in plaats van meteen te kijken.
  const dicht = await page.getByRole("link", { name: "Afwijkingen" }).waitFor({ state: "hidden", timeout: 5000 }).then(() => true, () => false);
  check("Smal: na kiezen is het menu weer dicht", dicht);
  await page.setViewportSize({ width: 1440, height: 900 });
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

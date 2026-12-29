import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// End-to-end test van het invoerscherm in Chrome, inclusief offline invoer.
// Verwacht: database met seed_config.sql + seed_accounts_demo.sql + seed_demo.sql, en een gebouwde app (npm run build).
// Gebruik: node e2e/flow.mjs   (start zelf de API op poort 3456)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots";
const BASIS = "http://localhost:3456";
mkdirSync(SHOTS, { recursive: true });

let fouten = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) fouten++;
};

const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3456", INVOER_MAP: new URL("../dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
const db = new pg.Client({ connectionString: DB });
await db.connect();
const q = async (sql, p = []) => (await db.query(`SET search_path = fabriek; ${sql}`.includes("$") ? sql : sql, p)).rows;
await db.query("SET search_path = fabriek");

for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`)).ok) break; } catch {}
  await new Promise((r) => setTimeout(r, 250));
}

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1280, height: 860 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); fouten++; });
const shot = (naam) => (naam === "fout" || process.env.MES_SCREENSHOTS === "review") ? page.screenshot({ path: `${SHOTS}/${naam}.png`, fullPage: true }) : Promise.resolve();

try {
  console.log("\nStarten en inloggen");
  await page.goto(`${BASIS}/invoer/`);
  await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
  await shot("01-pc-kiezen");
  await page.getByRole("button", { name: /^PC-01/ }).click();
  // D93: gedeelde identiteit krijgt geen sessie, ook niet op een gekoppelde pc.
  await page.getByLabel("Gebruikersnaam").fill("operator");
  await page.getByLabel("Wachtwoord").fill("demo");
  await shot("02-inloggen");
  const geweigerd = page.waitForResponse(r => r.url().endsWith("/auth/login") && r.request().method() === "POST");
  await page.getByRole("button", { name: "Inloggen" }).click();
  check("Gedeeld account: login geweigerd", (await geweigerd).status() === 401);
  await page.getByRole("alert").filter({ hasText: "Onjuiste gebruikersnaam of wachtwoord" }).waitFor();
  check("Gedeeld account: geen invoertoken", await page.evaluate(() => localStorage.getItem("invoer.token") === null));
  await page.getByRole("heading", { name: "Inloggen" }).waitFor();
  // Eigen account (D53): meteen naar de stappen, naam vast in de balk.
  await page.getByLabel("Gebruikersnaam").fill("operator.a");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  check("Eigen account: geen naam kiezen, naam in de balk", (await page.locator(".balk-eigen-naam").innerText()) === "Operator A");
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor();
  await page.locator(".tegel").first().waitFor();
  await shot("04-stappen");
  check("Stappenoverzicht toont 18 stappen", (await page.locator(".tegel").count()) === 18);
  check("PS7 staat als bezig", (await page.locator(".tegel.bezig").count()) === 1);
  // Een tegel met werk dat loopt moet klikbaar blijven (de klasse "bezig" van knoppen blokkeert klikken).
  await page.locator(".tegel.bezig").click();
  await page.getByRole("heading", { name: "Processtap 7" }).waitFor({ timeout: 5000 });
  check("Tegel van een stap die bezig is opent de stap", true);

  console.log("\nEen gestarte stap overnemen (#55)");
  const bezigRij = page.locator(".rij", { hasText: "B-2026-0005" });
  check("Bij Bezig: wie startte en op welke pc", (await bezigRij.innerText()).includes("Gestart door Operator C") && (await bezigRij.innerText()).includes("op PC-05"), await bezigRij.innerText());
  check("Bevinding 100: werk van een ander neem je over", (await bezigRij.locator(".knop", { hasText: "Overnemen" }).count()) === 1);
  await bezigRij.click();
  await page.locator(".overname").waitFor();
  await shot("04b-stap-overnemen");
  check("In de stap: je maakt de stap af die Operator C startte", (await page.locator(".overname").innerText()).includes("Operator C is deze stap gestart"));
  // Afronden door een ander staat in de API-test; deze PS7 blijft open voor het keurresultaat verderop.
  await page.getByRole("link", { name: "Stappen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();

  console.log("\nPlanning in PS1");
  await page.locator(".tegel", { hasText: "Processtap 1" }).first().click();
  await page.getByRole("heading", { name: "Gepland voor vandaag" }).waitFor();
  const plan = await page.locator(".plan .planlijst li").allInnerTexts();
  check("Planning van vandaag in volgorde, met opmerking", plan.length === 2 && plan[0].includes("B-2026-0008") && plan[0].includes("Spoed"), plan.join(" | "));
  const klaar = await page.locator("ul.lijst .rij-hoofd").allInnerTexts();
  check("Geplande batches staan klaar, in de volgorde van de planning", klaar[0]?.startsWith("Batch B-2026-0008") && klaar[1]?.startsWith("Batch B-2026-0007"), klaar.join(" | "));
  check("Ongeplande batch aanmaken wordt niet meer aangeboden (D98/D124 C4)", (await page.getByText("Ongeplande batch").count()) === 0 && (await page.getByLabel("Nieuwe batch").count()) === 0);
  await shot("04b-ps1-planning");
  await page.locator(".rij", { hasText: "B-2026-0008" }).getByRole("button", { name: "Start" }).click();
  await page.getByRole("heading", { name: "B-2026-0008" }).waitFor();
  await page.waitForTimeout(1200);
  const [gestart] = await q("SELECT status, gestart_op IS NOT NULL AS g FROM fabriek.batch WHERE batchnummer = 'B-2026-0008'");
  check("Geplande batch gestart: in productie", gestart.status === "in_productie" && gestart.g);
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await page.locator(".plan-bezig", { hasText: "B-2026-0008" }).waitFor();
  check("Planning toont de batch als bezig", true);
  // Handscanner: typt de code heel snel en drukt op Enter.
  await page.locator("body").click({ position: { x: 5, y: 300 } });
  await page.keyboard.type("B-2026-0007", { delay: 5 });
  await page.keyboard.press("Enter");
  await page.getByRole("heading", { name: "B-2026-0007" }).waitFor();
  check("Scannen van een geplande batch start hem", page.url().includes("#/reg/"));
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await page.locator(".plan-bezig", { hasText: "B-2026-0007" }).waitFor();
  await page.locator("body").click({ position: { x: 5, y: 300 } });
  await page.keyboard.type("B-2026-0007", { delay: 5 });
  await page.keyboard.press("Enter");
  await page.getByRole("heading", { name: "B-2026-0007" }).waitFor();
  check("Scannen van een batch die bezig is opent hem", true);
  await page.evaluate(() => { window.print = () => { window.__geprint = document.querySelectorAll("#print-etiketten .etiket").length; }; });
  await page.getByRole("button", { name: "Etiket" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Printen" }).click();
  await page.waitForFunction(() => window.__geprint !== undefined);
  check("Etiket printen maakt één etiket", (await page.evaluate(() => window.__geprint)) === 1);
  await page.keyboard.type("b-2026-0005", { delay: 5 });
  await page.keyboard.press("Enter");
  await page.waitForFunction(() => location.hash.startsWith("#/zoek/B-2026-0005"));
  check("Scannen buiten een stap zoekt de batch op", true);
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);

  console.log("\nHerbewerking met opdracht (#61)");
  // B-2026-0004 heeft alle batchstappen gedaan; de productiemanager stuurt hem terug naar PS15 (en trekt dat daarna in,
  // zodat het lot verderop gewoon kan worden samengesteld).
  const pmLogin = await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: "productiemanager1", wachtwoord: "demo" }) })).json();
  const pm = { "content-type": "application/json", authorization: `Bearer ${pmLogin.token}` };
  const aanmaak = await fetch(`${BASIS}/herbewerkingen`, { method: "POST", headers: pm, body: JSON.stringify({ nummer: "B-2026-0004", stapcode: "PS15", reden: "test: opnieuw", wachtwoord: "demo" }) });
  const hb = await aanmaak.json();
  check("Productiemanager maakt een herbewerking aan", aanmaak.status === 201, `${aanmaak.status} ${JSON.stringify(hb)}`);
  await page.goto(`${BASIS}/invoer/#/stap/PS15`);
  const rij = page.locator(".rij", { hasText: "B-2026-0004" });
  await rij.waitFor();
  check("Invoerscherm: de batch staat klaar in PS15, met 'Herbewerking' en de reden",
    (await rij.locator(".label-herbewerking").count()) === 1 && (await rij.innerText()).includes("test: opnieuw"));
  await shot("04c-herbewerking-klaar");
  await page.goto(`${BASIS}/invoer/#/stap/PS16`);
  await page.getByRole("heading", { name: "Processtap 16" }).waitFor();
  check("... en zolang hij niet gedaan is, niet klaar voor een lot", !(await page.locator("main").innerText()).includes("B-2026-0004"));
  const intrek = await fetch(`${BASIS}/herbewerkingen/${hb.id}/intrekken`, { method: "POST", headers: pm, body: JSON.stringify({ reden: "test klaar", wachtwoord: "demo" }) });
  check("Herbewerking ingetrokken", intrek.status === 200);
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await page.getByRole("heading", { name: "Gepland voor vandaag" }).waitFor();

  console.log("\nGeplande batch in PS1 met een afwijking (ongepland aanmaken is gesloten, D124/C4)");
  await q("INSERT INTO fabriek.batch(batchnummer,bron,status,geplande_dag,gepland_door) VALUES ('B-2026-0100','planner','gepland',(now() AT TIME ZONE 'Europe/Amsterdam')::date,(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='planner1'))");
  // Zelfde adres: herladen, zodat de werkvoorraad de nieuw geplande batch ophaalt.
  await page.reload();
  await page.locator(".rij", { hasText: "B-2026-0100" }).getByRole("button", { name: "Start" }).click();
  await page.getByRole("heading", { name: "B-2026-0100" }).waitFor();
  // Foutmelding onder het veld: niet tijdens het typen, wel na het verlaten van de rij (#43, D50).
  await page.locator("#s-S1\\.1").fill("8x");
  check("Geen foutmelding tijdens het typen", (await page.locator("#f-S1\\.1").textContent()) === "");
  await page.locator("#g-S1\\.2").focus();
  check("Foutmelding onder het veld na verlaten", (await page.locator("#f-S1\\.1").textContent())?.includes("Vul een getal in"));
  check("Veld gemarkeerd als ongeldig", (await page.locator("#s-S1\\.1").getAttribute("aria-invalid")) === "true");
  await page.locator("#s-S1\\.1").fill("80");
  await page.locator("#g-S1\\.1").fill("86,5");
  check("Foutmelding weg na verbeteren", (await page.locator("#f-S1\\.1").textContent()) === "");
  await page.locator("#g-S1\\.2").fill("410");
  await page.locator("#p-GS-A").fill("LEV-GS-A-E2E-01");
  await page.locator("#h-GS-A").fill("118,5");
  await page.locator(".veld[data-markering='buiten_tolerantie']").waitFor();
  check("Afwijking zichtbaar tijdens typen", (await page.locator(".label-buiten_tolerantie", { hasText: "Buiten tolerantie" }).count()) === 1);
  await shot("05-formulier-ingevuld");
  await page.getByRole("button", { name: "Opslaan" }).click();
  await page.getByRole("dialog").waitFor();
  check("Bevestiging waarschuwt voor afwijking", await page.getByText("1 waarde wijkt af").isVisible());
  await shot("06-bevestigen");
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await page.waitForFunction(() => document.querySelectorAll(".label-wacht, .label-info").length === 0, null, { timeout: 8000 }).catch(() => {});
  await page.getByRole("button", { name: "Stap afronden" }).click();
  const completeDialog = page.getByRole("dialog");
  check("H6-087: afrondvraag noemt exacte batch", await completeDialog.getByRole("heading", { name: /afronden voor batch B-2026-0100/ }).isVisible());
  check("H6-087: opgeslagen afwijking in afrondvraag", await completeDialog.getByText("1 opgeslagen afwijkende waarde:").isVisible() && await completeDialog.getByText("Buiten tolerantie", { exact: true }).isVisible());
  await completeDialog.getByRole("button", { name: "Afronden" }).click();
  await page.getByRole("heading", { name: "Processtap 1" }).waitFor();
  await page.waitForTimeout(1200);
  const [ps1] = await q(`SELECT r.status, (SELECT count(*) FROM fabriek.waarde w WHERE w.stapregistratie_id = r.id) AS n,
      (SELECT markering FROM fabriek.waarde w JOIN fabriek.veld v ON v.id = w.veld_id WHERE w.stapregistratie_id = r.id AND v.code = 'S1.1') AS m
      FROM fabriek.stapregistratie r JOIN fabriek.batch b ON b.id = r.batch_id WHERE b.batchnummer = 'B-2026-0100'`);
  check("PS1 afgerond in de database met 2 waarden", ps1?.status === "afgerond" && Number(ps1?.n) === 2, JSON.stringify(ps1));
  check("Database markeert 86,5 als buiten tolerantie", ps1?.m === "buiten_tolerantie");
  const [gs] = await q(`SELECT u.partij, u.hoeveelheid FROM fabriek.grondstof_gebruik u JOIN fabriek.stapregistratie r ON r.id = u.stapregistratie_id
      JOIN fabriek.batch b ON b.id = r.batch_id WHERE b.batchnummer = 'B-2026-0100'`);
  check("Grondstofpartij en hoeveelheid in de database", gs?.partij === "LEV-GS-A-E2E-01" && Number(gs?.hoeveelheid) === 118.5, JSON.stringify(gs));

  console.log("\nLot samenstellen in PS16");
  await page.goto(`${BASIS}/invoer/#/stap/PS16`);
  // D191: geen lot van losse batches meer; een lot komt uit de planning.
  await page.getByText("Er is nu geen lot om te vormen.").waitFor();
  check("D191 lotstap zonder losse batches of lotvoorstellen", (await page.getByRole("button", { name: "Lot samenstellen" }).count()) === 0 && (await page.getByText("Lotvoorstel").count()) === 0);
  await shot("07-lotstap-leeg");
  // Een lot zonder recept bestaat alleen nog als historie: de eigenaar bouwt het na.
  const legacyRegistration = crypto.randomUUID();
  await q(`SELECT fabriek.maak_lot('L-2026-0001', ARRAY(SELECT id FROM fabriek.batch WHERE batchnummer IN ('B-2026-0001','B-2026-0002','B-2026-0003','B-2026-0004')),
      (SELECT id FROM fabriek.pc ORDER BY naam LIMIT 1), (SELECT id FROM fabriek.operator WHERE actief ORDER BY naam LIMIT 1), NULL, $1, 'B-2026-0005 nog niet klaar')`, [legacyRegistration]);
  await page.goto(`${BASIS}/invoer/#/reg/${legacyRegistration}`);
  await page.getByRole("heading", { name: "L-2026-0001" }).waitFor();
  await page.waitForTimeout(1200);
  const [lot] = await q("SELECT count(*) AS n FROM fabriek.batch b JOIN fabriek.lot l ON l.id = b.lot_id WHERE l.lotnummer = 'L-2026-0001'");
  check("Lot met 4 batches in de database", Number(lot.n) === 4);
  const lotMembers = ["B-2026-0001", "B-2026-0002", "B-2026-0003", "B-2026-0004"];
  const lotPanel = page.locator("details.lot-composition");
  await page.locator(".step-more > summary").click(); // D203: de samenstelling staat achter Meer over deze stap en is dan meteen open
  await lotPanel.getByText(lotMembers[0], { exact: true }).waitFor();
  check("H6-082: lotregistratie toont alle actuele leden", JSON.stringify(await lotPanel.locator("li").allTextContents()) === JSON.stringify(lotMembers));
  await lotPanel.locator(":scope > summary").click();
  const memberRoute = "**/lots/L-2026-0001/genealogy";
  await page.route(memberRoute, route => route.fulfill({ status: 404, contentType: "application/json", body: JSON.stringify({ fout: "Lot niet gevonden" }) }));
  try {
    await lotPanel.locator(":scope > summary").click();
    await lotPanel.getByText("Lot niet beschikbaar", { exact: false }).waitFor();
    check("H6-082: weigering toont geen eerder gelezen batchleden", await lotPanel.locator("li").count() === 0);
    await lotPanel.locator(":scope > summary").click();
  } finally { await page.unroute(memberRoute); }
  await page.goto(`${BASIS}/invoer/#/stap/PS16`);
  const lotCard = page.locator("li").filter({ has: page.locator("a.rij").filter({ hasText: "L-2026-0001" }) }).filter({ has: page.locator("details.lot-composition") }).last();
  await lotCard.locator("details.lot-composition > summary").click();
  await lotCard.getByText(lotMembers[0], { exact: true }).waitFor();
  check("H6-082: lotkaart toont dezelfde samenstelling zonder startactie", JSON.stringify(await lotCard.locator("details.lot-composition li").allTextContents()) === JSON.stringify(lotMembers) && page.url().endsWith("#/stap/PS16"));
  const [vs] = await q("SELECT status, afwijking_reden FROM fabriek.lot_voorstel WHERE nummer = 1");
  check("Lotvoorstel staat als afgeweken, met de reden", vs.status === "afgeweken" && vs.afwijking_reden === "B-2026-0005 nog niet klaar", JSON.stringify(vs));

  console.log("\nOffline invoer");
  await page.goto(`${BASIS}/invoer/#/stap/PS2`);
  await page.locator(".rij", { hasText: "B-2026-0100" }).waitFor();
  await context.setOffline(true);
  await page.locator(".rij", { hasText: "B-2026-0100" }).getByRole("button", { name: "Start" }).click();
  await page.getByRole("heading", { name: "B-2026-0100" }).waitFor();
  await page.locator("#s-S2\\.1").fill("80");
  await page.locator("#g-S2\\.1").fill("79");
  await page.locator("#g-S2\\.2").fill("412");
  await page.getByRole("button", { name: "Opslaan" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await page.getByRole("button", { name: "Stap afronden" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Afronden" }).click();
  await page.locator(".verbinding.uit").waitFor();
  // D99: pilotfeedback is uitgesteld; uitsluitend de drie productieacties mogen in de wachtrij.
  check("Geen pilotfeedbackknop", await page.getByRole("button", { name: "Iets melden" }).count() === 0);
  // Wacht op de asynchrone opslag én statuspublicatie; screenshot is geen synchronisatie.
  const offlineStatus = page.locator(".verbinding.uit");
  await page.waitForFunction(() => document.querySelector(".verbinding.uit")?.textContent?.trim() === "Geen verbinding, 3 nog te versturen", null, {timeout: 10000}).catch(() => {});
  const statusTekst = await offlineStatus.innerText();
  check("Statusbalk meldt drie wachtende productieacties", statusTekst.trim() === "Geen verbinding, 3 nog te versturen", statusTekst);
  await shot("08-offline-wachtrij");
  const [voor] = await q("SELECT count(*) AS n FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id = r.processtap_id JOIN fabriek.batch b ON b.id = r.batch_id WHERE b.batchnummer = 'B-2026-0100' AND s.code = 'PS2'");
  check("Zonder verbinding nog niets in de database", Number(voor.n) === 0);

  // Pagina herladen zonder verbinding: app opent uit de cache en de wachtrij blijft.
  await page.reload();
  await page.locator(".verbinding.uit").waitFor({ timeout: 8000 });
  check("App opent zonder verbinding na herladen", await page.locator("#balk").isVisible());
  await page.goto(`${BASIS}/invoer/#/wachtrij`).catch(() => {});
  await page.getByRole("heading", { name: "Verzenden" }).waitFor();
  await shot("09-wachtrij-scherm");
  await page.waitForTimeout(3000); // een tijdje offline, zodat invoer en versturen duidelijk verschillen

  await context.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 15000 });
  const [na] = await q(`SELECT r.status, (SELECT count(*) FROM fabriek.waarde w WHERE w.stapregistratie_id = r.id) AS n
      FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id = r.processtap_id JOIN fabriek.batch b ON b.id = r.batch_id
      WHERE b.batchnummer = 'B-2026-0100' AND s.code = 'PS2'`);
  check("Na herstel van de verbinding staat PS2 afgerond in de database", na?.status === "afgerond" && Number(na?.n) === 2, JSON.stringify(na));
  const [tijden] = await q(`SELECT extract(epoch FROM r.gestart_ontvangen_op - r.gestart_op)::float AS start,
                                   extract(epoch FROM r.afgerond_ontvangen_op - r.afgerond_op)::float AS af
      FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id = r.processtap_id JOIN fabriek.batch b ON b.id = r.batch_id
      WHERE b.batchnummer = 'B-2026-0100' AND s.code = 'PS2'`);
  check("Offline stap kreeg het moment van invoer, niet van versturen", tijden.start > 3 && tijden.af > 3, JSON.stringify(tijden));

  console.log("\nGeweigerde offline invoer en conflictproces (D124/C4)");
  await q("INSERT INTO fabriek.batch(batchnummer,bron,status,geplande_dag,gepland_door) VALUES ('B-2026-0101','planner','gepland',(now() AT TIME ZONE 'Europe/Amsterdam')::date,(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='planner1'))");
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await page.reload();
  await page.locator(".rij", { hasText: "B-2026-0101" }).waitFor();
  // Zonder verbinding starten; intussen vervalt de batch centraal. De server weigert later en bewaart de invoer.
  await context.setOffline(true);
  await page.locator(".rij", { hasText: "B-2026-0101" }).getByRole("button", { name: "Start" }).click();
  await page.getByRole("heading", { name: "B-2026-0101" }).waitFor();
  await q("UPDATE fabriek.batch SET status='vervallen', vervallen_reden='Fictief vervallen tijdens offline werken' WHERE batchnummer='B-2026-0101'");
  await context.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  // #161 (besluit Geert, keuze A): centraal bewaard en wacht op beoordeling: rustige melding, geen storing.
  // De zaak wordt pas rustig na bevestiging door de server (D164); dat kan één synchronisatieronde duren.
  await page.locator(".verbinding.review", { hasText: "1 ter beoordeling" }).waitFor({ timeout: 30000 });
  check("Statusbalk: verbonden, 1 ter beoordeling, niet rood", (await page.locator(".verbinding.probleem").count()) === 0
    && (await page.locator(".verbinding").innerText()).includes("Verbonden"), await page.locator(".verbinding").innerText());
  // G-161-B1 F06: de exacte regel in IndexedDB, met de door de server bevestigde zaak.
  const queueRows = () => page.evaluate(() => new Promise((resolve, reject) => {
    const open = indexedDB.open("batch-invoer");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => { const db = open.result; const read = db.transaction("wachtrij").objectStore("wachtrij").getAll();
      read.onsuccess = () => { db.close(); resolve(read.result.map(a => ({ volgnr: a.volgnr, pad: a.pad, status: a.status, caseId: a.caseId ?? null, caseStatus: a.caseStatus ?? null, batch: a.body?.batchnummer ?? null, id: a.body?.id ?? null }))); };
      read.onerror = () => reject(read.error); };
  }));
  await page.goto(`${BASIS}/invoer/#/wachtrij`);
  await page.getByRole("heading", { name: "Centraal ter beoordeling" }).waitFor();
  await shot("10-geweigerd");
  const reviewRow = page.locator(".lijst.centraal .rij", { hasText: "B-2026-0101" });
  check("Geweigerde offline start staat ter beoordeling met uitleg, zonder verwijderknop",
    (await reviewRow.count()) === 1 && (await reviewRow.innerText()).includes("Ter beoordeling")
    && (await reviewRow.innerText()).includes("gaat na afhandeling naar Afgehandeld")
    && (await page.getByRole("button", { name: "Verwijderen" }).count()) === 0, await reviewRow.innerText());
  // #122 (D129 V5): dezelfde start staat bij de eigen zaken op de server, met reden.
  const zaakRij = page.locator(".lijst.zaken .rij", { hasText: "B-2026-0101" });
  await zaakRij.waitFor();
  check("Mijn zaken toont de geweigerde start met reden en status", (await zaakRij.innerText()).includes("Reden:") && (await zaakRij.innerText()).includes("Wacht op beoordeling"), await zaakRij.innerText());
  const zaken = await q("SELECT id, source_path, payload->>'stapcode' AS stap, registered_at IS NOT NULL AS tijd, status FROM fabriek.execution_input_case WHERE batchnummer='B-2026-0101'");
  check("Geweigerde offline invoer centraal bewaard voor beoordeling, één keer (D124/C4)",
    zaken.length === 1 && zaken[0].source_path === "/registraties" && zaken[0].stap === "PS1" && zaken[0].tijd && zaken[0].status === "open", JSON.stringify(zaken));
  const rowsBefore = (await queueRows()).filter(a => a.pad === "/registraties" && a.batch === "B-2026-0101");
  check("IndexedDB: precies de geweigerde start, gekoppeld aan de eigen centrale zaak", rowsBefore.length === 1 && rowsBefore[0].status === "beoordeling" && rowsBefore[0].caseId === zaken[0].id, JSON.stringify(rowsBefore));
  // Herladen terwijl de zaak open is: de lokale kopie blijft (er gaat niets verloren).
  await page.reload();
  await page.getByRole("heading", { name: "Centraal ter beoordeling" }).waitFor();
  check("Open zaak: lokale kopie blijft na herladen", (await reviewRow.count()) === 1 && (await queueRows()).some(a => a.caseId === zaken[0].id && a.volgnr === rowsBefore[0].volgnr));
  // Een ploegleider handelt de zaak centraal af; daarna wordt de lokale kopie op deze pc gearchiveerd (D164).
  const svLogin = await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: "mes.supervisor", wachtwoord: "demo" }) })).json();
  const afhandeling = await fetch(`${BASIS}/conflicten/offline-invoer/${zaken[0].id}/afhandelen`, { method: "POST",
    headers: { "content-type": "application/json", authorization: `Bearer ${svLogin.token}` },
    body: JSON.stringify({ besluit: "handled", reden: "Fictief: batch was vervallen, niets opnieuw invoeren", wachtwoord: "demo" }) });
  check("Ploegleider handelt de zaak centraal af", afhandeling.status === 200, `${afhandeling.status} ${await afhandeling.clone().text()}`);
  await page.reload();
  await page.locator(".lijst.zaken .rij", { hasText: "B-2026-0101" }).filter({ hasText: "Afgehandeld" }).waitFor();
  // D164 (na G-161-B2): afgehandeld wordt gearchiveerd op de pc, nooit automatisch gewist.
  await page.locator("details.archief summary", { hasText: "Afgehandeld op de server (1)" }).waitFor({ timeout: 15000 });
  const rowsAfter = (await queueRows()).filter(a => a.pad === "/registraties" && a.batch === "B-2026-0101");
  check("Na afhandeling: dezelfde regel gearchiveerd in IndexedDB, niet meer onder Centraal ter beoordeling",
    rowsAfter.length === 1 && rowsAfter[0].volgnr === rowsBefore[0].volgnr && rowsAfter[0].id === rowsBefore[0].id &&
    rowsAfter[0].caseId === zaken[0].id && rowsAfter[0].caseStatus === "handled" &&
    (await page.getByRole("heading", { name: "Centraal ter beoordeling" }).count()) === 0, JSON.stringify(rowsAfter));
  // Archief openklappen en zichtbaar controleren (G-161-B3).
  await page.locator("details.archief summary").click();
  const archiveRow = page.locator(".archief-lijst .rij", { hasText: "B-2026-0101" });
  await archiveRow.waitFor();
  check("Archiefregel zichtbaar na openklappen, zonder knoppen, met label Afgehandeld", (await archiveRow.count()) === 1 &&
    (await archiveRow.innerText()).includes("Afgehandeld") && (await archiveRow.innerText()).includes("wordt niet opnieuw verstuurd") &&
    (await page.locator("details.archief button").count()) === 0, await archiveRow.innerText());
  check("Centrale zaak blijft bewaard als afgehandeld", (await q("SELECT status FROM fabriek.execution_input_case WHERE id=$1", [zaken[0].id]))[0]?.status === "handled");
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor();
  check("Statusbalk na archiveren: gewoon Verbonden", (await page.locator(".verbinding").innerText()).trim() === "Verbonden" &&
    (await page.locator(".verbinding.review, .verbinding.probleem").count()) === 0, await page.locator(".verbinding").innerText());

  console.log("\nStilstand");
  await page.goto(`${BASIS}/invoer/#/stap/PS4`);
  await page.getByRole("button", { name: "Stilstand melden" }).click();
  await page.getByRole("dialog").getByLabel("Oorzaak").selectOption("STOR-MACH");
  await page.getByRole("dialog").getByLabel(/Toelichting/).fill("transportband loopt vast");
  await page.getByRole("dialog").getByRole("button", { name: "Stilstand melden" }).click();
  await page.getByRole("heading", { name: "Stilstand: Machinestoring" }).waitFor();
  await page.waitForTimeout(1200);
  const [stil1] = await q("SELECT x.eind_op, o.code FROM fabriek.stilstand x JOIN fabriek.stilstand_oorzaak o ON o.id = x.oorzaak_id JOIN fabriek.processtap s ON s.id = x.processtap_id WHERE s.code = 'PS4'");
  check("Stilstand loopt in de database", stil1?.code === "STOR-MACH" && stil1.eind_op === null, JSON.stringify(stil1));
  await shot("10b-stilstand");
  await page.goto(`${BASIS}/invoer/#/stappen`);
  await page.locator(".tegel.tile-down", { hasText: "Staat stil: Machinestoring" }).waitFor();
  check("Bevinding 45: de tegel meldt de stilstand", true);
  await page.goto(`${BASIS}/invoer/#/stap/PS4`);
  await page.getByRole("heading", { name: "Stilstand: Machinestoring" }).waitFor();
  await page.getByRole("button", { name: "Stilstand beëindigen" }).click();
  // D118 (#116.4): no new end note for process-step downtime; repair notes belong to resource downtime.
  const endDialog = page.getByRole("dialog");
  await endDialog.getByText(/leg je vast bij de middelstilstand/).waitFor();
  check("Geen nieuwe eindnotitie bij processtapstilstand (D118)", (await endDialog.locator("textarea, input, select").count()) === 0);
  await endDialog.getByRole("button", { name: "Beëindigen" }).click();
  await page.getByRole("button", { name: "Stilstand melden" }).waitFor();
  await page.waitForTimeout(1200);
  const [stil2] = await q("SELECT x.eind_op, x.eind_notitie FROM fabriek.stilstand x JOIN fabriek.processtap s ON s.id = x.processtap_id WHERE s.code = 'PS4'");
  check("Stilstand beëindigd zonder nieuwe eindnotitie (D118)", stil2?.eind_op !== null && stil2.eind_notitie === null, JSON.stringify(stil2));

  console.log("\nStarten tijdens een stilstand (D203)");
  await q("INSERT INTO fabriek.batch(batchnummer,bron,status,geplande_dag,gepland_door) VALUES ('B-2026-0203','planner','gepland',(now() AT TIME ZONE 'Europe/Amsterdam')::date,(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='planner1'))");
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await page.locator(".rij", { hasText: "B-2026-0203" }).waitFor();
  await page.getByRole("button", { name: "Stilstand melden" }).click();
  check("Bevinding 108: geen oorzaak vooraf ingevuld", (await page.getByRole("dialog").getByLabel("Oorzaak").inputValue()) === "");
  await page.getByRole("dialog").getByLabel("Oorzaak").selectOption("SCHOON");
  await page.getByRole("dialog").getByRole("button", { name: "Stilstand melden" }).click();
  await page.getByRole("heading", { name: "Stilstand: Schoonmaken" }).waitFor();
  check("Bevinding 109: schoonmaken is geen rode storing", (await page.locator(".stilstand-blok.downtime-fault").count()) === 0);
  await page.waitForTimeout(1200);
  const login203 = await (await fetch(`${BASIS}/auth/login`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ gebruikersnaam: "operator.b", wachtwoord: "demo", pc: "PC-02" }) })).json();
  const start203 = await fetch(`${BASIS}/registraties`, { method: "POST", headers: { "content-type": "application/json", authorization: `Bearer ${login203.token}` }, body: JSON.stringify({ stapcode: "PS1", batchnummer: "B-2026-0203" }) });
  const body203 = await start203.json();
  check("De server start niets tijdens een stilstand en zegt waarom", start203.status >= 400 && start203.status < 500 && /staat stil \(Schoonmaken\)/.test(body203.fout), `${start203.status} ${body203.fout}`);
  const row203 = page.locator(".rij", { hasText: "B-2026-0203" });
  check("Geen gewone startknop tijdens de stilstand", (await row203.getByRole("button", { name: "Start", exact: true }).count()) === 0);
  await shot("10c-stilstand-starten");
  await row203.getByRole("button", { name: "Stilstand beëindigen en starten" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Beëindigen en starten" }).click();
  await page.getByRole("heading", { name: "B-2026-0203" }).waitFor();
  await page.waitForTimeout(1500);
  const [after203] = await q(`SELECT x.eind_op, r.status, r.gestart_op >= x.eind_op AS later FROM fabriek.stilstand x JOIN fabriek.processtap s ON s.id=x.processtap_id
      LEFT JOIN fabriek.batch b ON b.batchnummer='B-2026-0203' LEFT JOIN fabriek.stapregistratie r ON r.batch_id=b.id WHERE s.code='PS1' ORDER BY x.begin_op DESC LIMIT 1`);
  check("Eén knop beëindigt de stilstand en start", after203?.eind_op !== null && after203?.status === "open" && after203.later, JSON.stringify(after203));

  console.log("\nLijst blijft staan na verversen zonder verbinding (bevinding 41)");
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await page.locator(".rij", { hasText: "B-2026-0203" }).getByText("Verder invullen").waitFor();
  await page.waitForTimeout(500);
  await context.setOffline(true);
  await page.reload();
  await page.locator(".rij", { hasText: "B-2026-0203" }).getByText("Verder invullen").waitFor({ timeout: 15000 });
  check("Na verversen zonder verbinding staat lopend werk er nog, met Laatst bekende stand", (await page.getByText("Laatst bekende stand").count()) === 1 && (await page.getByText("Er staat niets open").count()) === 0);
  await context.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 15000 });

  console.log("\nF4-115-G: middelstilstand via het volledige operatorstapscherm");
  const [resourceActor] = await q("SELECT id FROM gebruiker WHERE gebruikersnaam='operator.a'");
  const [resourceStation] = await q("SELECT id FROM pc WHERE naam='PC-01'");
  const [resourceHierarchy] = await q("INSERT INTO equipment_hierarchy(code,name,level) VALUES ('F115-FLOW-ENT','Fictief','enterprise') RETURNING id");
  const [resourceEquipment] = await q("INSERT INTO equipment(code,name,hierarchy_id) VALUES ('F115-FLOW-E','Fictief testmiddel',$1) RETURNING id",[resourceHierarchy.id]);
  // Demo PC-01 shows all steps without explicit pc_stap assignments. Since D156 the resource API
  // only requires the equipment link; the step assignment below is kept as ordinary context.
  const [resourceStep] = await q("SELECT id FROM processtap WHERE code='PS4' AND actief AND soort='proces'");
  await q("INSERT INTO pc_stap(pc_id,processtap_id) VALUES ($1,$2) ON CONFLICT DO NOTHING",[resourceStation.id,resourceStep.id]);
  await q("INSERT INTO equipment_workstation(pc_id,equipment_id,opened_by,open_reason) VALUES ($1,$2,$3,'Fictieve schermtest')",[resourceStation.id,resourceEquipment.id,resourceActor.id]);
  // The preceding legacy close has already rendered PS4 with no linked equipment.
  // Leave the route before returning so the SPA requests a fresh projection.
  await page.getByRole("link",{name:"Stappen",exact:true}).click();
  await page.getByRole("heading",{name:"Kies een stap",exact:true}).waitFor();
  const resourceChoices=page.waitForResponse(r=>r.url().includes("/stilstand/middelen/keuzes?stapcode=PS4")&&r.request().method()==="GET");
  await page.goto(`${BASIS}/invoer/#/stap/PS4`);
  const choicesResponse=await resourceChoices;
  const choicesBody=await choicesResponse.json();
  if(choicesResponse.status()!==200||!Array.isArray(choicesBody)||!choicesBody.some(x=>x.id===resourceEquipment.id))
    throw new Error("F4-115-G actuele middelkeuze: "+choicesResponse.status()+" "+JSON.stringify(choicesBody));
  const resourceSection = page.locator("section").filter({has:page.getByRole("heading",{name:"Machines die stilstaan",exact:true})});
  const resourceRow = resourceSection.locator(".rij").filter({hasText:"F115-FLOW-E"});
  // D187 (D160/K4): one entry for step and equipment downtime.
  // A slow answer: the button waits for the equipment of this workstation instead of silently leaving it out.
  await page.route("**/stilstand/middelen/keuzes**",async route=>{await new Promise(r=>setTimeout(r,1500));await route.continue();});
  await page.getByRole("link",{name:"Stappen",exact:true}).click();
  await page.getByRole("heading",{name:"Kies een stap",exact:true}).waitFor();
  await page.goto(`${BASIS}/invoer/#/stap/PS4`);
  await page.getByRole("button",{name:"Stilstand melden",exact:true}).click();
  const targetChoice=page.getByRole("dialog").getByLabel(/Wat staat stil/);
  await targetChoice.waitFor();
  check("D187 één ingang: de hele stap of een middel",(await targetChoice.locator("option").allInnerTexts()).join("|").includes("Middel F115-FLOW-E — Fictief testmiddel")&&(await targetChoice.inputValue())==="step");
  await page.unroute("**/stilstand/middelen/keuzes**");
  await targetChoice.selectOption(resourceEquipment.id);
  await page.getByRole("dialog").getByLabel("Oorzaak").selectOption("STOR-MACH");
  await page.getByRole("dialog").getByLabel(/Toelichting/).fill("Fictieve middelstoring");
  const resourceOpen = page.waitForResponse(r=>r.url().endsWith("/stilstand/middelen")&&r.request().method()==="POST");
  await page.getByRole("dialog").getByRole("button",{name:"Stilstand melden",exact:true}).click();
  const resourceResponse = await resourceOpen;
  check("F4-115-G echte API-opening",resourceResponse.status()===200);
  const resourceRecord = await resourceResponse.json();
  await resourceRow.getByRole("button",{name:"Beëindigen",exact:true}).waitFor();
  const [resourceStored] = await q("SELECT equipment_id,gemeld_door,eind_op FROM stilstand WHERE id=$1",[resourceRecord.id]);
  check("F4-115-G juiste middelcontext en actor",resourceStored?.equipment_id===resourceEquipment.id&&resourceStored?.gemeld_door===resourceActor.id&&resourceStored?.eind_op===null);
  check("F4-115-G middelstoring blokkeert geen stapbediening",await page.getByRole("button",{name:"Stilstand melden",exact:true}).isVisible());
  await resourceRow.getByRole("button",{name:"Beëindigen",exact:true}).click();
  await page.getByRole("dialog").getByLabel("Wat is er gedaan?").fill("Fictief hersteld");
  const resourceClose = page.waitForResponse(r=>r.url().endsWith("/stilstand/middelen/"+resourceRecord.id+"/einde")&&r.request().method()==="POST");
  await page.getByRole("dialog").getByRole("button",{name:"Beëindigen",exact:true}).click();
  check("F4-115-G echte API-afsluiting",(await resourceClose).status()===200);
  await resourceSection.waitFor({state:"detached"});
  const [resourceClosed] = await q("SELECT eind_op,eind_notitie FROM stilstand WHERE id=$1",[resourceRecord.id]);
  check("F4-115-G afgesloten registratie met notitie",resourceClosed?.eind_op!=null&&resourceClosed.eind_notitie==="Fictief hersteld");
  const [resourceStatus] = await q("SELECT count(*)::int AS n FROM equipment_status_history WHERE equipment_id=$1",[resourceEquipment.id]);
  check("F4-115-G geen automatische technische vrijgave",resourceStatus.n===0);

  console.log("\nPloegoverdracht");
  await page.goto(`${BASIS}/invoer/#/overdracht`);
  await page.getByRole("heading", { name: /^Overdracht \w+dienst$/ }).waitFor();
  check("Overdracht noemt de ploegen volgens het rooster (#86)", /ploegen [A-E][12] en [A-E][12]/.test(await page.locator(".kop .sub").first().innerText()));
  await page.getByLabel(/Bijzonderheden/).fill("Menger 2 hersteld na storing");
  await page.getByLabel(/Aandachtspunten/).fill("Filter PS7 morgen vervangen");
  await page.getByRole("button", { name: "Overdracht opslaan" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await page.locator(".notitie", { hasText: "Filter PS7" }).waitFor();
  await page.waitForTimeout(1200);
  const [od] = await q("SELECT o.aandachtspunten, op.naam FROM fabriek.overdracht o JOIN fabriek.operator op ON op.id = o.operator_id ORDER BY geschreven_op DESC LIMIT 1");
  check("Overdracht in de database, met de operatornaam", od?.aandachtspunten === "Filter PS7 morgen vervangen" && od?.naam === "Operator A", JSON.stringify(od));
  await context.setOffline(true);
  await page.getByLabel(/Bijzonderheden/).fill("Aanvulling zonder verbinding");
  await page.getByRole("button", { name: "Overdracht opslaan" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await page.locator(".notitie", { hasText: "Aanvulling zonder verbinding" }).getByText("Nog niet verstuurd").waitFor();
  check("Zonder verbinding: overdracht staat klaar om te versturen", true);
  await shot("11-overdracht");
  await context.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 15000 });
  const [n] = await q("SELECT count(*)::int AS n FROM fabriek.overdracht");
  check("Na herstel van de verbinding staan beide overdrachten in de database", n.n === 2, JSON.stringify(n));

  console.log("\nAfmelden met wachtende acties");
  await page.goto(`${BASIS}/invoer/#/stap/PS3`);
  await page.locator(".rij", { hasText: "B-2026-0100" }).waitFor();
  await context.setOffline(true);
  await page.locator(".rij", { hasText: "B-2026-0100" }).getByRole("button", { name: "Start" }).click();
  await page.getByRole("heading", { name: "B-2026-0100" }).waitFor();
  await page.getByRole("button", { name: "Afmelden" }).click();
  await page.getByRole("dialog").getByText("Nog niet verstuurd (1):").waitFor();
  check("Afmelden met een wachtende actie vraagt eerst om bevestiging", true);
  await shot("10b-afmelden-met-wachtrij");
  await page.getByRole("dialog").getByRole("button", { name: "Afmelden" }).click();
  await page.getByLabel("Gebruikersnaam").waitFor();
  await context.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event("online")));

  console.log("\nPloegleider: correctie en besluit");
  await page.getByLabel("Gebruikersnaam").fill("ploegleider1");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.locator(".balk-eigen-naam", { hasText: "ploegleider1" }).waitFor();

  const leesWachtrij = () => new Promise((resolve,reject) => {
    const req = indexedDB.open("batch-invoer",1);
    req.onerror = () => reject(req.error);
    req.onsuccess = () => {
      const db = req.result;
      const read = db.transaction("wachtrij","readonly").objectStore("wachtrij").getAll();
      read.onerror = () => { db.close(); reject(read.error); };
      read.onsuccess = () => { db.close(); resolve(read.result); };
    };
  });
  const [oorsprong] = await q("SELECT g.id::text AS gebruiker,o.id::text AS operator FROM fabriek.gebruiker g JOIN fabriek.operator o ON o.gebruiker_id=g.id WHERE g.gebruikersnaam='operator.a'");
  const herken = a => a.status === "beoordeling" && a.userId === oorsprong.gebruiker && a.operatorId === oorsprong.operator && a.pad === "/registraties" && a.body?.stapcode === "PS3" && a.body?.batchnummer === "B-2026-0100";
  await page.waitForFunction(({gebruiker,operator}) => new Promise((resolve,reject) => {
    const req=indexedDB.open("batch-invoer",1);
    req.onerror=()=>reject(req.error);
    req.onsuccess=()=>{
      const db=req.result;
      const read=db.transaction("wachtrij","readonly").objectStore("wachtrij").getAll();
      read.onerror=()=>{db.close();reject(read.error);};
      read.onsuccess=()=>{db.close();resolve(read.result.some(a=>a.status==="beoordeling" && a.userId===gebruiker && a.operatorId===operator && a.pad==="/registraties" && a.body?.stapcode==="PS3" && a.body?.batchnummer==="B-2026-0100"));};
    };
  }), oorsprong, {timeout:15000});
  const bewaard=await page.evaluate(leesWachtrij);
  check("Actie bewaard met oorspronkelijke identiteit voor beoordeling",bewaard.some(herken),JSON.stringify(bewaard));
  const [ps3] = await q(`SELECT o.naam FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id = r.processtap_id
      JOIN fabriek.batch b ON b.id = r.batch_id JOIN fabriek.operator o ON o.id = r.operator_id
      WHERE b.batchnummer = 'B-2026-0100' AND s.code = 'PS3'`);
  check("Andere sessie verstuurt de wachtende start niet", ps3 === undefined, JSON.stringify(ps3));
  await page.getByRole("link", { name: "Zoeken" }).click();
  await page.getByLabel("Batch- of lotnummer").fill("B-2026-0100");
  await page.getByRole("button", { name: "Zoeken" }).click();
  await page.getByRole("heading", { name: "Geschiedenis van de batch" }).waitFor();
  await shot("11-batch-zoeken");
  await page.locator("a.rij", { hasText: "Processtap 1" }).click();
  await page.locator('.veld[data-code="S1.1"]').getByRole("button", { name: "Corrigeer" }).click();
  await page.getByLabel(/Instelling/).fill("80");
  await page.getByLabel(/Gemeten/).fill("82");
  await page.getByLabel("Reden van de correctie").fill("verkeerd afgelezen");
  await page.getByRole("button", { name: "Correctie opslaan" }).click();
  await page.locator(".label", { hasText: "Gecorrigeerd" }).waitFor();
  await shot("12-gecorrigeerd");
  const [corr] = await q("SELECT gemeten, markering FROM fabriek.waarde_actueel w JOIN fabriek.veld v ON v.id = w.veld_id JOIN fabriek.stapregistratie r ON r.id = w.stapregistratie_id JOIN fabriek.batch b ON b.id = r.batch_id WHERE b.batchnummer = 'B-2026-0100' AND v.code = 'S1.1'");
  check("Correctie in de database, nu binnen tolerantie", Number(corr.gemeten) === 82 && corr.markering === "ok");

  console.log("\nTwee keer ingevuld (#85)");
  // Een tweede pc vulde S1.2 ook in, met een andere waarde: de server bewaart dat als conflict.
  await q(`SELECT fabriek.leg_invoerconflict_vast(r.id, v.id, NULL, 999, (SELECT id FROM fabriek.operator WHERE naam = 'Operator B'),
             (SELECT id FROM fabriek.pc WHERE naam = 'PC-02'))
             FROM fabriek.stapregistratie r JOIN fabriek.batch b ON b.id = r.batch_id JOIN fabriek.processtap s ON s.id = r.processtap_id
             JOIN fabriek.veld v ON v.processtap_id = s.id
            WHERE b.batchnummer = 'B-2026-0100' AND s.code = 'PS1' AND v.code = 'S1.2'`);
  await page.reload();
  const conflict = page.locator('.veld[data-code="S1.2"]').locator(".conflict");
  await conflict.waitFor();
  check("Conflict bij het veld: wat er staat en wat Operator B invulde", (await conflict.innerText()).includes("999") && (await conflict.innerText()).includes("Operator B"));
  check("Bovenaan: twee keer ingevuld", (await page.locator(".waarschuwing", { hasText: "Twee keer ingevuld: " }).count()) === 1);
  await shot("12b-conflict");
  await conflict.getByRole("button", { name: "999 nemen" }).click();
  await page.getByRole("dialog").getByLabel("Reden van de keuze").fill("Tweede meting Operator B gecontroleerd");
  await page.getByRole("dialog").getByRole("button", { name: "999 nemen" }).click();
  await page.locator(".conflict").waitFor({ state: "detached" });
  const [s12] = await q("SELECT gemeten, correctie_reden FROM fabriek.waarde_actueel w JOIN fabriek.veld v ON v.id = w.veld_id JOIN fabriek.stapregistratie r ON r.id = w.stapregistratie_id JOIN fabriek.batch b ON b.id = r.batch_id WHERE b.batchnummer = 'B-2026-0100' AND v.code = 'S1.2'");
  check("Gekozen voor de tweede: nu 999, als correctie met de naam erbij", Number(s12.gemeten) === 999 && s12.correctie_reden.includes("Operator B"), JSON.stringify(s12));

  await page.goto(`${BASIS}/invoer/#/zoek/B-2026-0005`);
  await page.getByRole("button", { name: "In beoordeling zetten" }).click();
  await page.getByLabel("Reden").fill("kleur wijkt af");
  await page.getByRole("dialog").getByRole("button", { name: "In beoordeling zetten" }).click();
  await page.getByText("wacht op het besluit van Kwaliteit").waitFor();
  await shot("13-in-beoordeling");
  const [st] = await q("SELECT status FROM fabriek.batch WHERE batchnummer = 'B-2026-0005'");
  check("Batch staat in beoordeling", st.status === "in_beoordeling");
  check("Ploegleider ziet geen knoppen voor het besluit", (await page.getByRole("button", { name: /^(Vrijgeven|Afkeuren)$/ }).count()) === 0);
  await page.getByRole("link", { name: /^Meldingen/ }).click();
  await page.getByRole("heading", { name: "Meldingen", level: 1 }).waitFor();
  await page.waitForFunction(() => !document.querySelector("#scherm .laden"));
  // D207 (77): wat je zelf deed, is geen nieuws; Kwaliteit krijgt de melding wel.
  const [told] = await q(`SELECT fabriek.notification_permits(k.id, m.voor_rollen, m.product_id) AS quality, m.actor_id = p.id AS own FROM fabriek.melding m, fabriek.gebruiker k, fabriek.gebruiker p
    WHERE m.batchnummer = 'B-2026-0005' AND m.soort = 'beoordeling' AND k.gebruikersnaam = 'kwaliteit1' AND p.gebruikersnaam = 'ploegleider1'`);
  check("Geen melding van je eigen handeling, wel voor Kwaliteit", told.quality && told.own && (await page.locator(".rij", { hasText: "B-2026-0005 in beoordeling gezet" }).count()) === 0, JSON.stringify(told));

  console.log("\nKwaliteit: keurresultaat");
  await page.getByRole("button", { name: "Afmelden" }).click();
  await page.getByLabel("Gebruikersnaam").fill("kwaliteit1");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  // Afmelden landt op de startpagina (#82); Kwaliteit kiest daar zelf het invoerscherm (lab-pc, D58).
  check("Afmelden in het invoerscherm landt op de startpagina", page.url().includes("/portaal/"), page.url());
  await page.locator(".starttegel-invoer").click();
  // Kwaliteit heeft een eigen startscherm (#88): wat nu te doen is en wat eraan komt, zonder aantallen per processtap.
  await page.getByRole("heading", { name: "Keuringen", level: 1 }).waitFor();
  await page.getByRole("heading", { name: /^Nu te doen/ }).waitFor();
  check("Kwaliteit: Nu te doen, geen uitgestelde voorspelling of tegels per processtap",
    (await page.getByRole("heading", { name: "Verwacht", exact: true }).count()) === 0 && (await page.getByRole("heading", { name: "Per batch" }).count()) === 0);
  await shot("13b-kwaliteit-start");
  await page.goto(`${BASIS}/invoer/#/stap/PS1`);
  await page.getByRole("heading", { name: "Processtap 1" }).waitFor();
  check("Kwaliteit kan geen batch aanmaken", (await page.getByLabel("Nieuwe batch").count()) === 0);
  await page.goto(`${BASIS}/invoer/#/zoek/B-2026-0005`);
  await page.getByRole("button", { name: "Afkeuren", exact: true }).click();
  await page.getByLabel("Reden").fill("kleur buiten specificatie");
  await page.getByLabel("Bevestig met je eigen wachtwoord").fill("demo");
  await page.getByRole("dialog").getByRole("button", { name: "Afkeuren", exact: true }).click();
  await page.locator(".rij-hoofd", { hasText: /^Afgekeurd$/ }).waitFor();
  await shot("14-keurresultaat-nok");
  const [st2] = await q("SELECT status FROM fabriek.batch WHERE batchnummer = 'B-2026-0005'");
  check("Afkeuren: batch afgekeurd", st2.status === "afgekeurd");
  const [ps7] = await q("SELECT r.status, r.reden FROM fabriek.stapregistratie r JOIN fabriek.processtap s ON s.id = r.processtap_id JOIN fabriek.batch b ON b.id = r.batch_id WHERE b.batchnummer = 'B-2026-0005' AND s.code = 'PS7'");
  check("Open PS7 is afgebroken met de reden", ps7.status === "afgebroken" && ps7.reden === "Batch afgekeurd: kleur buiten specificatie", JSON.stringify(ps7));
  check("Geschiedenis toont 'Afgebroken'", (await page.locator(".rij", { hasText: "Processtap 7" }).getByText("Afgebroken").count()) === 1);

  console.log("\nKwaliteit meet en geeft vrij op de lab-pc (#64)");
  const api = async (methode, pad, token, body) => {
    const r = await fetch(`${BASIS}${pad}`, { method: methode, headers: { ...(body === undefined ? {} : { "content-type": "application/json" }), ...(token ? { authorization: `Bearer ${token}` } : {}) },
      body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json().catch(() => null) };
  };
  const bh = (await api("POST", "/auth/login", null, { gebruikersnaam: "beheerder1", wachtwoord: "demo" })).body.token;
  const engineer = (await api("POST", "/auth/login", null, { gebruikersnaam: "mes.engineer", wachtwoord: "demo" })).body.token;
  check("Process Engineer zet S2.2 op 'Kwaliteit meet'", (await api("PATCH", "/beheer/velden/S2.2", engineer, { gemeten_door: "kwaliteit" })).status === 200);
  // B-2026-0006 staat nog voor PS1: de operator doet PS1, en PS2 zonder S2.2.
  const kb = { batchnummer: "B-2026-0006" };
  const opT = (await api("POST", "/auth/login", null, { gebruikersnaam: "operator.a", wachtwoord: "demo", pc: "PC-02" })).body.token;
  const regPs1 = await api("POST", "/registraties", opT, { stapcode: "PS1", batchnummer: kb.batchnummer });
  await api("POST", `/registraties/${regPs1.body.id}/waarden`, opT, { waarden: [{ veldcode: "S1.1", setting: 80, gemeten: 81 }, { veldcode: "S1.2", gemeten: 410 }] });
  await api("POST", `/registraties/${regPs1.body.id}/grondstoffen`, opT, { grondstoffen: [{ code: "GS-A", partij: "LEV-TEST-01" }] });
  await api("POST", `/registraties/${regPs1.body.id}/afronden`, opT);
  const regPs2 = await api("POST", "/registraties", opT, { stapcode: "PS2", batchnummer: kb.batchnummer });
  await api("POST", `/registraties/${regPs2.body.id}/waarden`, opT, { waarden: [{ veldcode: "S2.1", setting: 80, gemeten: 81 }] });
  const afPs2 = await api("POST", `/registraties/${regPs2.body.id}/afronden`, opT);
  check("Operator rondt PS2 af zonder S2.2; de stap wacht op Kwaliteit", afPs2.body?.keuring?.status === "open", JSON.stringify([regPs1.status, regPs2.status, regPs2.body?.fout, afPs2.body?.fout ?? afPs2.body?.keuring]));
  await page.goto(`${BASIS}/invoer/#/stappen`);
  await page.getByRole("heading", { name: /^Nu te doen \(\d+\)$/ }).waitFor();
  check("Lab-pc: wat op Kwaliteit wacht staat bij Nu te doen", (await page.locator(".keuring-blok").first().innerText()).includes(kb.batchnummer));
  await shot("14c-wacht-op-kwaliteit");
  await page.locator(".keuring-blok a", { hasText: kb.batchnummer }).first().click();
  await page.locator("#g-S2\\.2").fill("412");
  check("Vrijgeven kan pas als alles gemeten is", await page.getByRole("button", { name: "Vrijgeven" }).isDisabled());
  await page.getByRole("button", { name: "Opslaan" }).click();
  const qualitySaveDialog = page.getByRole("dialog");
  check("H6-092: kwaliteitsinvoer belooft geen directe correctie", (await qualitySaveDialog.innerText()).includes("Na opslaan kun je de meting niet meer zelf aanpassen") && !(await qualitySaveDialog.innerText()).includes("alleen de ploegleider"));
  await qualitySaveDialog.getByRole("button", { name: "Opslaan" }).click();
  await page.getByRole("button", { name: "Vrijgeven" }).and(page.locator(":not([disabled])")).waitFor();
  const qualityField = page.locator(".entry-card", { hasText: "Alle metingen" }); // D203: Kwaliteit ziet alle metingen in één tabel
  check("H6-092: opgeslagen kwaliteitsmeting heeft geen directe correctieknop", (await qualityField.getByRole("button", { name: "Corrigeer", exact: true }).count()) === 0);
  await shot("14d-meting-kwaliteit");
  // D192: tikfout melden; de waarde verandert pas als iemand anders van Kwaliteit de melding goedkeurt.
  await qualityField.getByRole("button", { name: "Tikfout melden" }).click();
  const typing = page.getByRole("dialog");
  await typing.getByLabel(/^Juiste waarde/).fill("415"); await typing.getByLabel("Wat ging er mis?").fill("Cijfers verwisseld");
  await typing.getByRole("button", { name: "Melden", exact: true }).click();
  await qualityField.getByText("Tikfout gemeld").waitFor();
  const reported = await qualityField.innerText();
  check("D192 gemeld: de oude waarde geldt nog, de juiste staat erbij, en je beoordeelt je eigen melding niet", reported.includes("412") && reported.includes("415") && reported.includes("Cijfers verwisseld")
    && reported.includes("Iemand anders van Kwaliteit beoordeelt je melding") && (await qualityField.getByRole("button", { name: "Goedkeuren" }).count()) === 0, reported);
  check("D192 vrijgeven kan niet met een open melding, met uitleg", await page.getByRole("button", { name: "Vrijgeven", exact: true }).isDisabled() && (await page.locator(".balk-onder .hint").innerText()).includes("gemelde tikfout"));
  await shot("14d-tikfout-gemeld");
  const second = (await api("POST", "/auth/login", null, { gebruikersnaam: "mes.quality.approver", wachtwoord: "demo", pc: "PC-02" })).body.token;
  const pending192 = (await api("GET", `/registraties/${regPs2.body.id}`, second)).body.velden.find((v) => v.code === "S2.2").correction;
  const approved = await api("POST", `/registraties/${regPs2.body.id}/tikfouten/${pending192.id}/besluit`, second, { besluit: "goedkeuren", wachtwoord: "demo" });
  check("D192 een tweede persoon keurt goed", approved.status === 200, JSON.stringify(approved.body));
  await page.reload();
  await qualityField.getByText("Gecorrigeerd", { exact: true }).waitFor();
  check("D192 de juiste waarde geldt nu, en vrijgeven kan weer", (await qualityField.locator('tr[data-code="S2.2"] .veld-waarde').innerText()).includes("415") && (await qualityField.getByText("Tikfout gemeld").count()) === 0
    && await page.getByRole("button", { name: "Vrijgeven", exact: true }).isEnabled());
  await page.getByRole("button", { name: "Vrijgeven" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Vrijgeven" }).click();
  await page.getByRole("dialog").getByLabel("Je eigen wachtwoord").fill("demo");
  await page.getByRole("dialog").getByRole("button", { name: "Besluit bevestigen" }).click();
  await page.locator(".label-keuring-vrijgegeven").waitFor();
  let vrij = null;
  for (let i = 0; i < 20 && vrij?.status !== "vrijgegeven"; i++) {
    [vrij] = await q("SELECT k.status FROM fabriek.keuring k WHERE k.stapregistratie_id = $1", [regPs2.body.id]);
    if (vrij?.status !== "vrijgegeven") await page.waitForTimeout(250);
  }
  check("Vrijgegeven, ook in de database (online persoonlijk besluit)", vrij?.status === "vrijgegeven", JSON.stringify(vrij));
  await api("PATCH", "/beheer/velden/S2.2", engineer, { gemeten_door: "productie" });

  console.log("\nTijdelijk wachtwoord op het invoerscherm (#76)");
  const nieuwAcc = await api("POST", "/beheer/gebruikers", bh, { gebruikersnaam: "operator.f", wachtwoord: "tijdelijk-1" });
  check("Beheerder maakt een onbevoegd persoonlijk account met tijdelijk wachtwoord", nieuwAcc.status === 201 && nieuwAcc.body.tijdelijk === true && nieuwAcc.body.rol === "pending", JSON.stringify(nieuwAcc.body));
  // Alleen fictieve fixture: aparte eigenaar bereidt een persoonlijke koppeling en expliciete grant voor.
  // Accountaanmaak zelf verleent geen van beide.
  const [pending] = await q("SELECT g.id, (SELECT count(*)::int FROM fabriek.authorization_grant a WHERE a.user_id=g.id) AS grants, (SELECT count(*)::int FROM fabriek.operator o WHERE o.gebruiker_id=g.id) AS personen FROM fabriek.gebruiker g WHERE g.gebruikersnaam=$1", ["operator.f"]);
  check("Geen automatische grant of personeelskoppeling", pending.grants === 0 && pending.personen === 0);
  await q("INSERT INTO fabriek.operator(naam,gebruiker_id) VALUES ($1,$2)", ["Operator Nieuw",pending.id]);
  await q("INSERT INTO fabriek.authorization_grant(user_id,role_code) VALUES ($1,'operator')",[pending.id]);
  await page.goto(`${BASIS}/invoer/#/stappen`);
  await page.getByRole("button", { name: "Afmelden" }).click();
  const bevestigAf = page.getByRole("dialog").getByRole("button", { name: "Afmelden" });
  if (await bevestigAf.isVisible().catch(() => false)) await bevestigAf.click();
  await page.waitForURL(u => u.pathname.startsWith("/portaal/") && u.hash === "#/login");
  await page.goto(`${BASIS}/invoer/#/login`);
  await page.getByLabel("Gebruikersnaam").fill("operator.f");
  await page.getByLabel("Wachtwoord").fill("tijdelijk-1");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een eigen wachtwoord" }).waitFor();
  check("Eerst een eigen wachtwoord; het tijdelijke token is niet bewaard", (await page.evaluate(() => localStorage.getItem("invoer.token"))) === null);
  await page.locator("#ww-nieuw").fill("eigen-ww-f");
  await page.locator("#ww-nogmaals").fill("eigen-ww-f");
  await shot("14e-eigen-wachtwoord");
  const gewijzigd = page.waitForResponse(r => new URL(r.url()).pathname === "/auth/wachtwoord" && r.request().method() === "POST");
  await page.getByRole("button", { name: "Opslaan en verder" }).click();
  const gewijzigdRes = await gewijzigd;
  check("Eigen wachtwoord door server bevestigd", gewijzigdRes.status() === 200);
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  check("Daarna de stappen, met de eigen naam", (await page.locator(".balk-eigen-naam").innerText()) === "Operator Nieuw");

  // Smal scherm
  await page.setViewportSize({ width: 420, height: 860 });
  await page.goto(`${BASIS}/invoer/#/stappen`);
  await page.locator(".tegel").first().waitFor();
  await shot("15-smal");
} catch (e) {
  console.log("  AFGEBROKEN", e.message);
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

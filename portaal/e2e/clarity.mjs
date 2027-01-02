import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van de duidelijkere schermen uit herstelfase 6.1-H4 (bevindingen 20-24, 45, 55, 60, 63, 66, 72, 85, 96, 114, 115, 117-121, 124, 129) in Chrome.
// Gebruik: node e2e/clarity.mjs   (start zelf de API op poort 3479; vraagt de vaste fictieve testdata)
import { spawn } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import pg from "pg";
import { chromium } from "playwright-core";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-clarity";
const BASIS = "http://localhost:3479";
mkdirSync(SHOTS, { recursive: true });

let failures = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) failures++;
};

const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3479", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname, INVOER_MAP: new URL("../../invoer/dist", import.meta.url).pathname },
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

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); failures++; });
const shot = (n) => page.screenshot({ path: `${SHOTS}/${n}.png` });
const signIn = async (name) => {
  await page.goto(`${BASIS}/portaal/#/`); await page.evaluate(() => { localStorage.clear(); sessionStorage.clear(); }); await page.reload();
  await page.getByLabel("Gebruikersnaam").fill(name); await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click(); await page.locator("#topbar").getByText(name, { exact: true }).waitFor();
};
const open = async (hash, heading) => { await page.goto(`${BASIS}/portaal/${hash}`); await page.getByRole("heading", { name: heading, exact: true, level: 1 }).waitFor(); };
const text = async (locator) => (await locator.innerText()).replace(/\s+/g, " ").trim();

try {
  // Eén geplande batch met een eigen middel; een tweede batch van dezelfde planning gebruikt dat middel in dezelfde tijd.
  const [job] = (await db.query(`SELECT j.id, j.code, o.code AS order_code, p.equipment_id, e.code AS equipment, o.requested_quantity FROM job_order j JOIN production_order o ON o.id=j.production_order_id
    JOIN job_order_equipment_plan p ON p.job_order_id=j.id AND p.removed_at IS NULL JOIN equipment e ON e.id=p.equipment_id WHERE j.status='planned' ORDER BY j.planned_start, j.code LIMIT 1`)).rows;
  const [other] = (await db.query(`SELECT j.id, j.code, o.code AS order_code FROM job_order j JOIN production_order o ON o.id=j.production_order_id JOIN job_order_equipment_plan p ON p.job_order_id=j.id AND p.removed_at IS NULL
    WHERE j.status='planned' AND j.id<>$1 AND p.equipment_id<>$2 AND j.recipe_release_id=(SELECT recipe_release_id FROM job_order WHERE id=$1) ORDER BY j.planned_start, j.code LIMIT 1`, [job.id, job.equipment_id])).rows;
  // Alleen in de testopbouw: de tijd van de eerste is voorbij, de tweede valt er samen mee en mist zijn middel.
  await db.query("SET session_replication_role = replica");
  await db.query("UPDATE job_order SET planned_start=now()-interval '5 hours', planned_end=now()-interval '1 hour' WHERE id=ANY($1::uuid[])", [[job.id, other.id]]);
  await db.query("UPDATE job_order_equipment_plan SET removed_at=now(), removed_by=created_by WHERE job_order_id=$1 AND removed_at IS NULL", [other.id]);
  await db.query("SET session_replication_role = origin");

  console.log("\nPlanning");
  await signIn("mes.supervisor");
  check("66 en 157 startpagina noemt wat er te doen is, met een link", await page.locator(".start-taken a").first().waitFor().then(() => true));
  await open("#/planning/werkvrijgave", "Productieorders en werkuitgifte");
  const release = page.locator(".werkvrijgave-controle");
  await page.getByRole("button", { name: "Gekozen batches controleren", exact: true }).click();
  check("23 niets gekozen: uitleg, en er blijft geen 'Selectie controleren' staan", await page.getByText("Kies eerst een of meer geplande batches").isVisible() && !(await page.locator("main").innerText()).includes("Selectie controleren"));
  await page.locator("#order-search").fill(job.order_code);
  const orderCard = page.locator(".order-card:visible"), quantity = Number(job.requested_quantity).toLocaleString("nl-NL");
  check("24 hoeveelheid van de order in Nederlandse notatie", (await orderCard.innerText()).includes(`${quantity} kg`), quantity);
  const row = orderCard.locator("tr", { hasText: job.code });
  check("22 rij zegt dat de bezetting rond is", (await row.innerText()).includes("Middelen en personeel gekozen"));
  check("85 rij waarschuwt dat de geplande tijd voorbij is", (await row.innerText()).includes("Geplande tijd is voorbij"));
  await row.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Gekozen batches controleren", exact: true }).click();
  await page.locator(".release-check").waitFor();
  check("85 ook bij de controle staat de waarschuwing", (await page.locator(".release-check").innerText()).includes("Geplande tijd is al voorbij"));
  await page.locator("#order-search").fill(other.order_code);
  const otherCard = page.locator(".order-card:visible");
  check("22 rij noemt wat nog gekozen moet worden", (await otherCard.locator("tr", { hasText: other.code }).innerText()).includes("Nog kiezen: middelen"));
  await otherCard.locator("tr", { hasText: other.code }).getByRole("checkbox").check();
  await page.getByRole("button", { name: "Gekozen batches controleren", exact: true }).click();
  await page.locator(".release-check tr", { hasText: other.code }).waitFor();
  const why = await page.locator(".release-check tr", { hasText: other.code }).innerText();
  check("160 de controle noemt wat er ontbreekt, niet alleen dat er iets ontbreekt", /Middel nog kiezen: \S+/.test(why), why);
  // Uitgegeven werk van een latere dag heeft de meeste knoppen; op laptopbreedte mag er geen buiten de tabel vallen.
  const [issued] = (await db.query("SELECT j.code, o.code AS order_code FROM job_order j JOIN production_order o ON o.id=j.production_order_id WHERE j.status='dispatched' AND o.external_reference='SCN-WERKVRIJGAVE' ORDER BY j.code LIMIT 1")).rows;
  await page.locator("#order-search").fill(issued.order_code);
  const issuedCard = page.locator(".order-card:visible");
  const issuedRow = issuedCard.locator("tr", { hasText: issued.code });
  await issuedRow.locator(".more-menu > summary").click();
  await issuedRow.getByRole("button", { name: "Batch annuleren" }).waitFor();
  const outside = await issuedRow.evaluate((tr) => { const edge = tr.closest(".tabel-kader").getBoundingClientRect().right; return [...tr.querySelectorAll(".knop")].filter((b) => b.getBoundingClientRect().right > edge).map((b) => b.textContent); });
  await issuedRow.locator(".more-menu > summary").click();
  check("69 alle knoppen bij uitgegeven werk vallen binnen de tabel", outside.length === 0, outside.join());
  const crowded = await issuedCard.locator(".job-table").first().evaluate((table) => [...table.querySelectorAll("th, td")].filter((c) => c.scrollWidth > c.clientWidth + 1).map((c) => c.textContent));
  check("69 tekst en koppen lopen niet in de volgende kolom", crowded.length === 0, crowded.join(" | "));
  await issuedCard.screenshot({ path: `${process.env.SHOTS ?? "/tmp"}/uitgegeven-werk.png` });
  await signIn("mes.planner");
  await page.goto(`${BASIS}/portaal/#/planning/batch/${other.id}`); await page.getByRole("heading", { name: /^Bezetting / }).waitFor();
  const options = await page.locator("main select").first().locator("option").allInnerTexts();
  check("20 bezet middel is te herkennen in de keuzelijst", options.some((o) => o.startsWith(`${job.equipment} `) && /\(bezet: (B|JO)-/.test(o)), options.slice(0, 4).join(" | "));
  check("81 vrije middelen staan vóór de bezette", (await page.locator("main select").first().locator("optgroup").evaluateAll((g) => g.map((x) => x.label))).join() === "Vrij in deze tijd,Bezet in deze tijd" || !options.some((o) => o.includes("(bezet:")), options.join(" | "));
  await open("#/planning/producten", "Producten");
  check("114 route in de echte volgorde", (await text(page.locator("tr", { hasText: "REF-PRD" }).locator(".product-route"))) === "5 stappen: PS1 → PS3 → PS9 → PS16 → PS18", await text(page.locator("tr", { hasText: "REF-PRD" }).locator(".product-route")));

  console.log("\nRecepten, materialen en middelen");
  await signIn("mes.engineer");
  await open("#/engineering/recepten", "Master Recipes");
  // 125/131 (D202): getallen met een komma, en een fout bij het veld in gewoon Nederlands (de proefbrowser zelf staat in het Engels).
  const openRecipe = async (code, revision, part) => {
    await open("#/engineering/recepten", "Master Recipes");
    await page.getByRole("link", { name: `${code} revisie ${revision}`, exact: true }).click();
    await page.locator(".recipe-nav [data-part='moc']").waitFor();
    await page.locator(`.recipe-nav [data-part='${part}']`).click();
    return page.locator(`[data-part-view='${part}']`);
  };
  const formula = await openRecipe("MR-PRD-B", 2, "formule");
  await formula.getByText("Referentiehoeveelheid wijzigen").click();
  const amount = formula.getByLabel("Referentiehoeveelheid", { exact: true }).first(), message = () => amount.evaluate((e) => e.validationMessage);
  const saveFormula = formula.getByRole("button", { name: "Opslaan", exact: true }).first();
  await amount.fill("vierhonderd"); await saveFormula.click();
  check("131 geen getal: melding bij het veld, in het Nederlands", (await message()) === "Vul een getal in, bijvoorbeeld 82,5", await message());
  await amount.fill(""); await saveFormula.click();
  check("131 leeg: melding bij het veld, in het Nederlands", (await message()) === "Vul dit veld in", await message());
  await amount.pressSequentially("1.500"); await saveFormula.click();
  check("125 1.500 kan twee dingen betekenen en wordt geweigerd, met uitleg", (await message()).startsWith("Gebruik geen punt voor duizendtallen"), await message());
  const material = formula.locator("details", { has: page.locator("summary", { hasText: /^GS-A wijzigen$/ }) }).last();
  const setMaterial = async (value, shown) => {
    if (!(await material.evaluate((d) => d.open))) await material.locator("summary").first().click();
    const edit = material.locator("summary", { hasText: /^Gegevens wijzigen$/ }).first();
    if (!(await edit.evaluate((e) => e.parentElement.open))) await edit.click();
    const quantity = material.getByLabel(/^Hoeveelheid/).first();
    const before = await quantity.evaluate((e) => Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").get.call(e));
    await quantity.fill(""); await quantity.pressSequentially(value);
    await material.getByRole("button", { name: "Opslaan", exact: true }).first().click();
    await formula.locator("tbody tr", { hasText: "GS-A" }).getByText(`${shown} kg`, { exact: true }).waitFor();
    return before;
  };
  await setMaterial("120,5", "120,5");
  check("125 een concept neemt 120,5 met een komma aan en toont het zo", true);
  const shownBefore = await setMaterial("120", "120");
  check("125 het invoerveld toont de komma", shownBefore === "120,5", shownBefore);
  check("76 liter staat als L in het recept", /HS-C\s+Gaat erin\s+2 L/.test(await text(formula)), (await text(formula)).slice(0, 400));
  await page.getByRole("button", { name: "Uitleg", exact: true }).click();
  const explanation = page.locator("#explain-panel");
  check("120 uitleg van de begrippen op deze pagina", await explanation.isVisible() && (await explanation.innerText()).includes("Control Recipe"));
  await page.getByRole("button", { name: "Uitleg", exact: true }).click();
  check("120 uitleg gaat ook weer dicht", !(await explanation.isVisible()));
  const released = await openRecipe("REF-RECEPT", 1, "parameters");
  check("124 alleen lezen: alles staat meteen open in een tabel", await released.locator("tbody tr").count() > 0 && await released.locator("details").count() === 0);
  check("124 geen uitnodiging om te wijzigen bij alleen lezen", !(await released.innerText()).includes("om haar te wijzigen"));
  // 131: een weigering staat bij het formulier waar je opslaat. Het concept blijft ongewijzigd.
  const draft = await openRecipe("MR-PRD-B", 2, "lot");
  const basis = draft.locator("form.lot-scale").first();
  await basis.locator("select").first().selectOption("measured_mass");
  await basis.evaluate((f) => { f.noValidate = true; });
  await basis.getByRole("button", { name: "Opslaan" }).click();
  await basis.locator(".foutmelding", { hasText: /\S/ }).waitFor();
  check("131 foutmelding staat in het formulier zelf, zonder kale technische code", !/^Ongeldige invoer \(/.test(await basis.locator(".foutmelding").innerText()), await basis.locator(".foutmelding").innerText());
  await open("#/engineering/materialen", "Materialen");
  await page.locator("#material-search").fill("Grondstof A");
  check("117 materialen zijn te doorzoeken", (await page.locator("main").innerText()).includes("MAT-GS-A") && !(await page.getByText("MAT-HS-C", { exact: false }).first().isVisible().catch(() => false)));
  await signIn("mes.maintenance");
  await open("#/maintenance/middelen/locaties", "Middelen beheren"); await page.locator(".tree-node").first().waitFor();
  check("119 locaties als boom, met Nederlandse niveaus", await page.locator('.tree-node[data-depth="2"]').count() > 0 && /Gebied/.test(await page.locator("main").innerText()));

  // 82 en 166 (D209): een weigering blijft in het venster staan, en na opslaan staat de lijst nog op dezelfde plek.
  await page.setViewportSize({ width: 1400, height: 700 });
  await open("#/maintenance/middelen", "Middelen beheren");
  const lastRow = page.locator("tr", { hasText: "V-03" }), listTop = () => page.locator(".long-list .tabel-kader").evaluate((el) => el.scrollTop);
  await lastRow.scrollIntoViewIfNeeded();
  const topBefore = await listTop();
  await lastRow.locator(".more-menu > summary").click(); await lastRow.getByRole("button", { name: "Naam wijzigen" }).click();
  await page.locator("dialog[open]").getByLabel("Naam").fill("Verpakkingslijn drie"); await page.locator("dialog[open]").getByRole("button", { name: "Opslaan" }).click();
  await page.getByText("Verpakkingslijn drie").waitFor(); await page.waitForFunction((top) => document.querySelector(".long-list .tabel-kader")?.scrollTop === top, topBefore).catch(() => {});
  check("82 na opslaan staat de lijst nog op dezelfde plek", topBefore > 0 && (await listTop()) === topBefore, `${topBefore} / ${await listTop()}`);
  await page.getByRole("button", { name: "Middel toevoegen" }).click();
  const addDialog = page.locator("dialog[open]");
  await addDialog.getByLabel("Code").fill("V-03"); await addDialog.getByLabel("Naam").fill("Dubbel"); await addDialog.getByLabel("Locatie").selectOption({ index: 1 });
  await addDialog.getByRole("button", { name: "Opslaan" }).click(); await addDialog.getByText("Dit bestaat al.", { exact: false }).waitFor();
  check("Weigering staat in het venster en de invoer blijft staan", (await addDialog.getByLabel("Naam").inputValue()) === "Dubbel");
  await addDialog.getByRole("button", { name: "Terug" }).click();
  await open("#/maintenance/capaciteiten", "Eigenschappen en capaciteit");
  const capacityRow = page.locator("tr", { hasText: "V-01" });
  await capacityRow.getByRole("button", { name: "Toevoegen" }).click();
  await addDialog.getByLabel("Eigenschap").selectOption({ index: 1 }); await addDialog.getByLabel("Waarde").fill("250,5"); await addDialog.getByLabel("Reden").fill("Fictief"); await addDialog.getByLabel("Is dit de capaciteit").selectOption("yes");
  await addDialog.getByRole("button", { name: "Opslaan" }).click(); await capacityRow.getByText("250,5").waitFor();
  check("166 de waarde is meteen als capaciteit aangewezen", (await db.query("SELECT count(*)::int AS n FROM equipment_capacity x JOIN equipment_capability c ON c.id=x.capability_id JOIN equipment e ON e.id=c.equipment_id WHERE e.code='V-01'")).rows[0].n === 1);
  await page.setViewportSize({ width: 1280, height: 900 });

  // H5: onbekende status (6, D196), berekende hoeveelheid (5), uitvoeringskeuze (34) en uitleg voor autorisatiebeheer (36).
  await open("#/maintenance/status", "Middelen en status");
  check("6 geen waarschuwing als elk middel een status heeft", !(await page.locator("main").innerText()).includes("nog geen technische status"));
  await db.query("INSERT INTO equipment(code,name,hierarchy_id) SELECT 'E2E-NIEUW','Fictief nieuw middel',hierarchy_id FROM equipment WHERE code='REF-MIX-1'");
  await page.getByRole("button", { name: "Vernieuwen", exact: true }).click();
  await page.getByText("1 middel heeft nog geen technische status", { exact: false }).waitFor();
  await shot("status-onbekend");
  check("6 het onbekende middel staat bovenaan", (await page.locator("main table tbody tr").first().innerText()).startsWith("E2E-NIEUW"));
  const [choice] = (await db.query(`SELECT j.id, (SELECT count(*)::int FROM recipe_execution_option x JOIN recipe_release r ON r.recipe_version_id=x.recipe_version_id WHERE r.id=j.recipe_release_id) AS options
    FROM job_order j JOIN production_order o ON o.id=j.production_order_id WHERE o.external_reference='SCN-KEUZE' AND j.status='dispatched' ORDER BY j.code LIMIT 1`)).rows;
  check("34 uitgegeven batch met een recept met twee uitvoeringskeuzes", choice?.options === 2, JSON.stringify(choice));
  await signIn("mes.planner");
  await page.goto(`${BASIS}/portaal/#/planning/batch/${choice.id}`); await page.locator(".staffing-recipe > summary").click(); await page.getByRole("heading", { name: "Berekeningen" }).waitFor();
  const calculation = await text(page.locator("section", { has: page.getByRole("heading", { name: "Berekeningen" }) }).last());
  check("5 berekende hoeveelheid met herleiding", calculation.includes("DOSERING") && calculation.includes("120 kg"), calculation.slice(0, 400));
  await signIn("mes.security.b");
  check("36 autorisatiebeheer krijgt uitleg over het aparte beheerkanaal", await page.getByRole("heading", { name: "Rechten geef je niet in dit scherm" }).isVisible());

  console.log("\nKwaliteit en invoerscherm");
  const [batch] = (await db.query(`SELECT b.batchnummer FROM batch b JOIN keuring k ON k.stapregistratie_id IN (SELECT id FROM stapregistratie WHERE batch_id=b.id) JOIN job_order j ON j.batch_id=b.id ORDER BY b.batchnummer DESC LIMIT 1`)).rows;
  await signIn("mes.quality.approver");
  await page.goto(`${BASIS}/portaal/#/kwaliteit/batch/${batch.batchnummer}`); await page.getByText(/PO-\d{4}/).first().waitFor({ timeout: 8000 }).catch(() => {});
  const batchText = await page.locator("main").innerText();
  check("96 batchpagina noemt recept en order", /MR-|Recept/.test(batchText) && /PO-/.test(batchText));
  const [step] = (await db.query(`SELECT r.id, b.batchnummer FROM stapregistratie r JOIN batch b ON b.id=r.batch_id JOIN processtap p ON p.id=r.processtap_id JOIN waarde w ON w.stapregistratie_id=r.id
    WHERE r.status='afgerond' AND p.code='PS9' AND w.setting IS NOT NULL ORDER BY r.gestart_op DESC LIMIT 1`)).rows;
  await page.evaluate(() => { localStorage.clear(); sessionStorage.clear(); });
  await page.goto(`${BASIS}/invoer/`); await page.getByText("PC-01").first().click();
  await page.getByLabel("Gebruikersnaam").fill("mes.operator"); await page.getByLabel("Wachtwoord").fill("demo"); await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.locator(".tegel-werk", { hasText: "beschikbaar" }).first().waitFor();
  const tiles = (await page.locator(".tegel-werk").allInnerTexts()).join(" | ");
  check("129 tegels zeggen 'beschikbaar', niet 'klaar'", /beschikbaar/.test(tiles) && !/klaar/.test(tiles), tiles);
  await page.goto(`${BASIS}/invoer/#/reg/${step.id}`); await page.getByRole("heading", { name: step.batchnummer }).waitFor();
  const columns = await page.locator(".veld-waarde").first().locator("small").allInnerTexts();
  check("55 instelling en gemeten staan in kolommen", columns.join() === "Instelling,Gemeten", columns.join());
  check("55 de kop zegt wie heeft afgerond", /afgerond door \S+ /.test(await text(page.locator(".registration-head"))));
  const height = await page.evaluate(() => [document.documentElement.scrollHeight, window.innerHeight]);
  check("46 een eenvoudige stap past op één scherm", height[0] <= height[1], height.join());
  await page.screenshot({ path: "/tmp/c46.png" });
  await shot("invoer-afgerond");
} catch (e) {
  console.log("  AFGEBROKEN", e.message.split("\n")[0]);
  await page.screenshot({ path: `${SHOTS}/fout.png` }).catch(() => {});
  failures++;
} finally {
  if (failures > 0) await page.screenshot({ path: `${SHOTS}/fout-eind.png` }).catch(() => {});
  await browser.close();
  await db.end();
  await stopApi();
}
console.log(failures ? `\n${failures} fout(en)` : "\nAlles geslaagd");
process.exit(failures ? 1 : 0);

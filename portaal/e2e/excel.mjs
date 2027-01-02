import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van de export naar Excel in Chrome, op de vaste testdata (tools/pakket/testdata.sql, #151).
// Gebruik: node e2e/excel.mjs   (start zelf de API op poort 3468)
import { execFileSync, spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-excel";
const BASIS = "http://localhost:3468";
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
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3468", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`)).ok) break; } catch {}
  await new Promise((r) => setTimeout(r, 250));
}

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam", acceptDownloads: true });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); fouten++; });
const shot = (naam) => (naam === "fout" || process.env.MES_SCREENSHOTS === "review") ? page.screenshot({ path: `${SHOTS}/${naam}.png` }) : Promise.resolve();
const inloggen = async (naam, portaal) => {
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill(naam);
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.locator(".starttegel-"+portaal).click();
};

const leesXlsx = (pad) => JSON.parse(execFileSync("python3", ["-c", `
import sys, json, openpyxl
wb = openpyxl.load_workbook(sys.argv[1])
ws = wb.active
print(json.dumps({"blad": ws.title, "rijen": [[c for c in r] for r in ws.iter_rows(values_only=True)], "types": [[c.data_type for c in r] for r in ws.iter_rows()], "bladen": {s.title: [[c for c in r] for r in s.iter_rows(values_only=True)] for s in wb}}, default=str))`, pad]).toString());
const libre = (pad) => execFileSync("soffice", ["--headless", "--convert-to", "csv", "--outdir", SHOTS, pad], { timeout: 120000 }).toString();
try {
  console.log("\nProductie: stilstand per stap");
  await inloggen("ploegleider1","productie");
  await page.goto(`${BASIS}/portaal/#/productie/stilstand`);
  await page.getByRole("heading", { name: "Hoe lang stond een stap stil?" }).waitFor();
  const blok = page.locator("details", { hasText: "Per stap in cijfers" });
  await blok.locator("summary").click();
  const [dl] = await Promise.all([page.waitForEvent("download"), blok.getByRole("button", { name: "Naar Excel" }).click()]);
  const pad = `${SHOTS}/${dl.suggestedFilename()}`;
  await dl.saveAs(pad);
  check("Bestandsnaam met de kop en de datum", /^Stilstand per stap in cijfers \d{4}-\d{2}-\d{2}\.xlsx$/.test(dl.suggestedFilename()), dl.suggestedFilename());
  const x = leesXlsx(pad);
  check("Blad heet zoals de tabel", x.blad === "Stilstand per stap in cijfers", x.blad);
  check("Koppen en 21 stappen (met keuringen)", x.rijen[0][0] === "Stap" && x.rijen.length === 22, JSON.stringify(x.rijen[0]));
  check("Aantallen zijn getallen in Excel", typeof x.rijen[1][1] === "number", JSON.stringify(x.rijen[1]));
  let heeftLibre = true;
  try { execFileSync("soffice", ["--version"], { timeout: 30000 }); } catch { heeftLibre = false; }
  if (heeftLibre) {
    const csv = libre(pad);
    check("LibreOffice opent het bestand", /convert/.test(csv), csv.trim());
  } else console.log("  (LibreOffice niet geïnstalleerd: die controle is overgeslagen)");

  console.log("\nKwaliteit: afwijkingen");
  await page.evaluate(() => localStorage.clear());
  await inloggen("kwaliteit1","kwaliteit");
  await page.getByRole("heading", { name: "Kwaliteit", exact: true }).waitFor();
  await page.getByRole("link", { name: "Afwijkingen" }).click();
  await page.getByRole("heading", { name: "Afwijkingen", exact: true }).waitFor();
  await page.locator("tbody tr").first().waitFor();
  await page.waitForTimeout(300);
  const zichtbaar = await page.locator("tbody tr").count();
  const [dl2] = await Promise.all([page.waitForEvent("download"), page.getByRole("button", { name: "Naar Excel" }).first().click()]);
  const pad2 = `${SHOTS}/${dl2.suggestedFilename()}`;
  await dl2.saveAs(pad2);
  const y = leesXlsx(pad2);
  check("Alle zichtbare regels in Excel", y.rijen.length - 1 === zichtbaar, `${y.rijen.length - 1} / ${zichtbaar}`);
  check("Geen knoppen in de export", !JSON.stringify(y.rijen).includes("Naar Excel"));
  check("Getypeerde export heeft bronkolommen en selectieblad", y.blad === "Metingen" && !!y.bladen.Selectie
    && ["Gemeten","Eenheid","Ondergrens","Bovengrens","Oorspronkelijk ingevoerd door","Oorspronkelijk invoermoment"].every(k => y.rijen[0].includes(k)));
  const get = k => y.rijen[0].indexOf(k);
  check("Alle meetwaarden numeriek", y.rijen.slice(1).every(row => typeof row[get("Gemeten")] === "number"));
  check("141 de lange code staat achteraan", y.rijen[0].at(-1) === "Registratie-ID");
  check("Geen HTML-resultaatknoppen of regelkaartlink", !y.rijen[0].includes("Regelkaart"));

  // Explicit fictional browser fixture: preservation of typed cells, filter and row order.
  const path = url => url.pathname === "/analyse/afwijkingen";
  const fixtures = Array.from({length:6}, (_, i) => ({
    batch_of_lot: "B-FICTIEF-"+i, lotnummer: null, product: "00123", stap: "PS1", poging: 1,
    veld: "S1.1", veldnaam: "Fictieve meting", eenheid: "%", setting: 0, gemeten: 3.2+i,
    grens_min: null, grens_max: 3, tolerantie: 0, tolerantie_soort: "absoluut",
    markering: "buiten_grens", operator: "Andere starter", pc: "TEST-PC", gecorrigeerd: i===0, nageleverd: false,
    original_recorded_by: i===0 ? "00123" : "=1+1", original_recorded_at: "2026-01-02T03:04:05.123Z",
    effective_recorded_by: i===0 ? "Fictieve corrector" : "=1+1", effective_recorded_at: i===0 ? "2026-01-02T04:05:06.789Z" : "2026-01-02T03:04:05.123Z",
    ingevoerd_op: "2026-01-02T04:05:06.789Z"
  }));
  await page.route(path, route => route.fulfill({ json: fixtures }));
  try {
    await page.reload();
    await page.locator("tbody tr").first().waitFor();
    await page.getByRole("button", {name: "Filteren", exact:true}).click();
    await page.locator(".tabel-filtervak").getByLabel(/^Batch of lot/).selectOption("B-FICTIEF-0"); // #161: keuzelijst in een <label>: naam bevat de opties (valkuil CLAUDE.md)
    const [download] = await Promise.all([page.waitForEvent("download"),page.getByRole("button",{name:"Naar Excel",exact:true}).click()]);
    const target = SHOTS+"/typed-fixture.xlsx";
    await download.saveAs(target);
    const typed = leesXlsx(target);
    const index = k => typed.rijen[0].indexOf(k);
    const row = typed.rijen[1], types = typed.types[1];
    check("H6-105: alleen geselecteerde bronrij", typed.rijen.length === 2 && row[index("Batch of lot")] === "B-FICTIEF-0");
    check("H6-105: waarde, nul en lege grens", row[index("Gemeten")]===3.2 && row[index("Instelling")]===0 && row[index("Ondergrens")]===null);
    check("H6-105: eenheid los en nul behouden", row[index("Eenheid")]==="%" && row[index("Tolerantie")]===0);
    check("H6-105: identificatie blijft tekst", row[index("Oorspronkelijk ingevoerd door")]==="00123" && types[index("Oorspronkelijk ingevoerd door")]==="s" && row[index("Product")]==="00123");
    check("140 tijd als Excel-datum, zoals op het scherm", types[index("Oorspronkelijk invoermoment")] === "d" && row[index("Oorspronkelijk invoermoment")] === "2026-01-02 04:04:05.123000");
    check("H6-105: correctie afzonderlijk", row[index("Correctie door")] === "Fictieve corrector" && row[index("Correctiemoment")] === "2026-01-02 05:05:06.789000");
    check("H6-105: filter vastgelegd", typed.bladen.Selectie.some(r => r[0]==="Kolomfilter: Batch of lot" && r[1]==="B-FICTIEF-0"));
    await page.getByRole("button",{name:"Filters wissen"}).click();
    // #161: after the first click the sort arrow (CSS ::after) becomes part of the accessible name ("Gemeten ▲").
    const sortMeasured = page.getByRole("button",{name:/^Gemeten( [▲▼])?$/});
    await sortMeasured.click();
    await sortMeasured.click();
    const [all]=await Promise.all([page.waitForEvent("download"),page.getByRole("button",{name:"Naar Excel",exact:true}).click()]);
    const allTarget=SHOTS+"/typed-all.xlsx"; await all.saveAs(allTarget);
    const sorted=leesXlsx(allTarget);
    check("H6-105: sortering van de zichtbare bronrijen", sorted.rijen.length===7 && sorted.rijen[1][index("Gemeten")]===8.2);
    check("H6-105: formuleachtige actor blijft tekst", sorted.rijen[1][index("Oorspronkelijk ingevoerd door")]==="=1+1" && sorted.types[1][index("Oorspronkelijk ingevoerd door")]==="s");
  } finally { await page.unroute(path); }

  // H6-100: reloading a table replaces only its own relocated controls, including empty results.
  const listPath = url => url.pathname === "/lots";
  const listRows = query => query === "leeg" ? [] : Array.from({length:6}, (_, i) => ({
    lotnummer: `L-2026-99${10+i}`, product: query || "Fictief", status: "gereed",
    aangemaakt_op: "2026-01-02T03:04:05Z", batches: ["B-2026-9998"], afwijkingen: i, herbewerkingen: 0
  }));
  await page.route(listPath, route => route.fulfill({ json: listRows(new URL(route.request().url()).searchParams.get("zoek") || "") }));
  try {
    await page.goto(`${BASIS}/portaal/#/kwaliteit/lotpaspoort`);
    const search = page.getByLabel("Zoeken op lot of batch", {exact:true});
    const head = page.locator("#scherm > .kop");
    for (const term of ["eerste", "tweede", "derde", "leeg", "laatste"]) {
      await search.fill(term);
      if (term === "leeg") {
        await page.getByText("Geen lots gevonden.", {exact:true}).waitFor();
        check("H6-100: lege resultaten verwijderen oude acties", await head.getByRole("button", {name:"Naar Excel",exact:true}).count() === 0 && await head.getByRole("button", {name:"Filteren",exact:true}).count() === 0);
      } else {
        await page.locator("tbody tr").first().getByText(term,{exact:true}).waitFor();
        check("H6-100: één actuele actie per tabel na zoeken "+term, await head.getByRole("button",{name:"Naar Excel",exact:true}).count() === 1 && await head.getByRole("button",{name:"Filteren",exact:true}).count() === 1);
      }
    }
    const [download] = await Promise.all([page.waitForEvent("download"),head.getByRole("button",{name:"Naar Excel",exact:true}).click()]);
    const target = SHOTS+"/lot-search-current.xlsx"; await download.saveAs(target);
    const latest = leesXlsx(target);
    check("H6-100: export hoort bij laatste zoekresultaat", latest.rijen.length === 7 && latest.rijen.slice(1).every(row=>row[1]==="laatste"));
  } finally { await page.unroute(listPath); }

  // H6-082/098/101: fictional projection to exercise the DOM and exported evidence,
  // not a substitute for the API formation/authorization regression.
  const lotNumber="L-2026-9998", batchNumber="B-2026-9998";
  const lotPath=url=>url.pathname==="/lots/"+lotNumber;
  const passportPath=url=>url.pathname==="/lots/"+lotNumber+"/paspoort";
  const formationPath=url=>url.pathname==="/lots/"+lotNumber+"/genealogy";
  const reworkPath=url=>url.pathname==="/herbewerkingen"&&url.searchParams.get("nummer")===lotNumber;
  await page.route(lotPath,route=>route.fulfill({json:{lotnummer:lotNumber,status:"gereed",aangemaakt_op:"2026-01-02T03:04:05Z",batches:[batchNumber],registraties:[]}}));
  await page.route(passportPath,route=>route.fulfill({json:{lotnummer:lotNumber,batches:[batchNumber],aantal_afwijkingen:0,regels:[],grondstoffen:[]}}));
  await page.route(reworkPath,route=>route.fulfill({json:[]}));
  let hasFormation=true;
  const recorded=data=>({status:"recorded",data});
  const missing={status:"unavailable",data:null};
  const sourceId="12345678-1234-4234-8234-123456789012";
  const actor=identifier=>({id:sourceId,identifier,label_kind:"current_identifier"});
  await page.route(formationPath,route=>hasFormation?route.fulfill({json:{
    schema_version:1,lot:{id:sourceId,number:lotNumber},read_at:"2026-01-02T03:04:06Z",
    sections:{
      current_members:recorded([{batch_id:sourceId,batch_number:batchNumber,production_order_code:"PO-FICTIEF"}]),
      formation:recorded({
        lot_id:sourceId,work_request_id:sourceId,work_request_code:"WR-FICTIEF",production_order_id:sourceId,
        production_order_code:"PO-FICTIEF",nominal_batch_count:2,actual_batch_count:1,
        deviation_reason:{status:"recorded",value:"Fictieve normafwijking"},approval_required:true,
        approved_by:actor("Fictieve goedkeurder"),formed_by:actor("Fictieve vormer"),
        approval_at:{status:"unknown",value:null},formed_at:"2026-01-02T03:04:05.123456Z",lot_route:["PS16","PS17"],
      }),
      frozen_members:recorded([{batch_id:sourceId,batch_number:batchNumber,job_order_id:sourceId,job_order_code:"JO-FICTIEF",
        control_recipe_id:sourceId,control_recipe_code:"CR-FICTIEF",revision_id:sourceId,revision:2,
        recipe_version_id:sourceId,recipe_release_id:sourceId}]),
      legacy_membership_reconciliation:recorded({result:"proven_exclusions"}),
      original_norm_release:missing,contract:missing,registrations:recorded([]),rework_orders:recorded([]),batch_decisions:recorded([]),
    }
  }}):route.fulfill({status:404,json:{fout:"Lot niet gevonden"}}));
  try{
    await page.goto(BASIS+"/portaal/#/kwaliteit/lotpaspoort/"+lotNumber);
    const section=page.locator(".formation-evidence");await section.waitFor({state:"attached"});await page.getByText("Technische gegevens",{exact:true}).click();await section.waitFor();
    await section.getByText("Samenstelling — Vastgelegd",{exact:true}).click();
    const text=await section.innerText();
    check("H6-101: normafwijking en afzonderlijke vormer/goedkeurder",text.includes("Fictieve normafwijking")&&text.includes("Fictieve goedkeurder")&&text.includes("Fictieve vormer"));
    check("H6-098: bevroren batchrevisie en geen afgeleid goedkeuringsmoment",text.includes("CR-FICTIEF")&&text.includes("niet automatisch het moment van goedkeuring"));
    const [download]=await Promise.all([page.waitForEvent("download"),section.getByRole("button",{name:"Naar Excel"}).click()]);
    const target=SHOTS+"/formation-fixture.xlsx";await download.saveAs(target);
    const {bladen}=leesXlsx(target);
    const value=(sheet,column)=>bladen[sheet][1][bladen[sheet][0].indexOf(column)];
    check("H6-101: Excel vormingsbewijs met norm, actor en datum",value("Samenstelling","Revisie")===2
      &&value("Lotvorming","Lotnorm (batches)")===2
      &&value("Lotvorming","Vormingsmoment (exacte tijd, UTC)")==="2026-01-02T03:04:05.123456Z"
      &&value("Lotvorming","Vormingsmoment")==="2026-01-02 04:04:05.123000"
      &&value("Lotvorming","Vastgelegde goedkeurder · Huidige identificatie")==="Fictieve goedkeurder");
    hasFormation=false;await page.reload();
    await page.getByText("Lot niet beschikbaar",{exact:true}).waitFor({state:"attached"});
    check("H6-082: geen verzonnen historische vormingsgegevens",await page.locator(".formation-evidence").count()===0);
  }finally{
    await page.unroute(lotPath);await page.unroute(passportPath);await page.unroute(reworkPath);await page.unroute(formationPath);
  }
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/01-afwijkingen.png` });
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

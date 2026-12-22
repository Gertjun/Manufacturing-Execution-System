import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van het certificaat per lot in Chrome, op de vaste testdata (tools/pakket/testdata.sql, #151).
// Gebruik: node e2e/certificaat.mjs   (start zelf de API op poort 3466)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-certificaat";
const BASIS = "http://localhost:3466";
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
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3466", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname },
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

};

try {
  console.log("\nKwaliteit raadpleegt een certificaatconcept");
  // Een lot dat gereed is en waarvan alle kenmerken binnen de specificatie vallen.
  const goedLot = `SELECT l.lotnummer FROM fabriek.lot l WHERE l.status = 'gereed'
      AND NOT EXISTS (SELECT 1 FROM fabriek.batch b WHERE b.lot_id = l.id AND b.status = 'afgekeurd')
      AND NOT EXISTS (SELECT 1 FROM fabriek.waarde_actueel w JOIN fabriek.stapregistratie r ON r.id = w.stapregistratie_id
                        JOIN fabriek.veld v ON v.id = w.veld_id LEFT JOIN fabriek.batch b ON b.id = r.batch_id
                       WHERE v.op_certificaat AND w.markering = 'buiten_grens' AND (r.lot_id = l.id OR b.lot_id = l.id))
        AND (SELECT p.code FROM fabriek.product p WHERE p.id = fabriek.lot_product(l.id)) = $1
      ORDER BY l.lotnummer DESC LIMIT 1`;
  const [lot] = await q(goedLot, ["PRD-A"]);
  await inloggen("kwaliteit1");
  await page.locator(".starttegel-kwaliteit").click();
  await page.goto(`${BASIS}/portaal/#/kwaliteit/lotpaspoort/${lot.lotnummer}`);
  await page.getByRole("link", { name: "Certificaat" }).click();
  await page.getByRole("heading", { name: `Certificaat ${lot.lotnummer} (concept)` }).waitFor();
  check("Concept met 5 kenmerken", (await page.locator(".cert-tabel tbody tr").count()) === 5);
  check("Alle kenmerken voldoen", (await page.locator(".cert-tabel td", { hasText: "✓ Ja" }).count()) === 5);
  check("H6-102: concept herkenbaar zonder watermerk over resultaten", await page.locator(".certificaat.concept .cert-nummer").innerText() === "CONCEPT" && await page.locator(".certificaat.concept").evaluate(el => getComputedStyle(el, "::before").content === "none"));
  check("H6-102: verklaring vóór kenmerken; grens en opgeslagen beoordeling onderscheiden", await page.locator(".certificaat.concept").evaluate(el => Boolean(el.querySelector(".cert-verklaring")?.compareDocumentPosition(el.querySelector(".cert-tabel")) & Node.DOCUMENT_POSITION_FOLLOWING)) && (await page.locator(".cert-tabel thead").innerText()).includes("Opgeslagen beoordeling") && (await page.locator(".certificaat").innerText()).includes("Een productspecificatie is niet hetzelfde als een procesgrens"));
  await page.emulateMedia({ media: "print" });
  check("H6-102: conceptaanduiding blijft bij afdrukken zichtbaar", await page.locator(".certificaat.concept .cert-nummer").isVisible());
  await page.emulateMedia({ media: "screen" });
  check("Geen uitgifteknop in fase 1", await page.getByRole("button", { name: "Uitgeven", exact: true }).count() === 0);
  await page.getByText("Nieuwe certificaatuitgifte wacht op de MES-kwaliteitsvrijgave in fase 7.", { exact: false }).waitFor();
  const token = await page.evaluate(() => localStorage.getItem("portaal.token"));
  const headers = { authorization: "Bearer "+token };
  const pad = "/certificaten/lots/"+lot.lotnummer;
  const response = await fetch(BASIS+pad,{headers});
  if (!response.ok) throw new Error("Concept ophalen mislukt: "+response.status);
  const concept = (await response.json()).concept;
  // Synthetic presentation-only response: equal source numbers vs. distinct numbers with equal rounded text.
  const conceptRoute = `**${pad}`;
  await page.route(conceptRoute, async route => {
    const real = await route.fetch();
    const body = await real.json();
    const first = body.concept.kenmerken[0];
    Object.assign(first, { decimalen: 2, min: 5.1, max: 5.1, gemiddelde: 5.1, resultaten: [{ nummer: "B-TEST-1", waarde: 5.1 }, { nummer: "B-TEST-2", waarde: 5.1 }] });
    const second = body.concept.kenmerken[1];
    Object.assign(second, { decimalen: 2, min: 5.101, max: 5.102, gemiddelde: 5.102, resultaten: [{ nummer: "B-TEST-1", waarde: 5.101 }, { nummer: "B-TEST-2", waarde: 5.102 }] });
    await route.fulfill({ response: real, json: body });
  });
  try {
    await page.reload();
    await page.getByRole("heading", { name: `Certificaat ${lot.lotnummer} (concept)` }).waitFor();
    check("H6-102: exact gelijke waarden één keer, aantal behouden", (await page.locator(".cert-tabel tbody tr").nth(0).locator("td").nth(2).innerText()).includes("2 metingen, alle gelijk"));
    check("H6-102: alleen afgerond gelijke waarden niet samengevoegd", !(await page.locator(".cert-tabel tbody tr").nth(1).locator("td").nth(2).innerText()).includes("alle gelijk"));
  } finally { await page.unroute(conceptRoute); }
  await page.reload();
  await page.getByRole("heading", { name: `Certificaat ${lot.lotnummer} (concept)` }).waitFor();
  const [voor] = await q("SELECT count(*)::int AS n FROM fabriek.certificaat");
  check("Nieuwe uitgifte via API geweigerd", (await fetch(BASIS+pad,{method:"POST",headers})).status === 403);
  check("Geen certificaat toegevoegd", (await q("SELECT count(*)::int AS n FROM fabriek.certificaat"))[0].n === voor.n);
  // Historische fictieve fixture via database-eigenaar, geen nieuwe applicatie-uitgifte.
  const [c] = await q(`INSERT INTO fabriek.certificaat(lot_id,inhoud,uitgegeven_door)
    SELECT l.id,$2::jsonb,g.id FROM fabriek.lot l CROSS JOIN fabriek.gebruiker g
    WHERE l.lotnummer=$1 AND g.gebruikersnaam='kwaliteit1' RETURNING nummer`,[lot.lotnummer,JSON.stringify(concept)]);
  await page.goto(BASIS+"/portaal/#/kwaliteit/certificaat/"+lot.lotnummer+"/"+c.nummer);
  await page.getByRole("heading", { name: "Certificaat nr. "+c.nummer }).waitFor();
  check("Historische herdruk met oorspronkelijk nummer en zonder conceptwatermerk", await page.locator(".certificaat.concept").count() === 0 && await page.locator(".cert-nummer").innerText() === "Nr. "+c.nummer);
  const herdruk = await fetch(BASIS+"/certificaten/"+c.nummer,{headers});
  check("Historische inhoud ongewijzigd", herdruk.ok && (await q("SELECT $1::jsonb = $2::jsonb AS gelijk",[JSON.stringify((await herdruk.json()).inhoud),JSON.stringify(concept)]))[0].gelijk === true);
  await page.emulateMedia({ media: "print" });
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/01-certificaat-print.png`, fullPage: true });
  check("Bij afdrukken alleen het certificaat (geen menu of knoppen)", !(await page.locator("#menu").isVisible()) && !(await page.getByRole("button", { name: "Afdrukken of pdf" }).isVisible()));
  check("Historische afdruk behoudt tabel, nummer en printstijl", await page.locator(".certificaat").evaluate(el=>getComputedStyle(el).boxShadow==="none" && getComputedStyle(el).borderTopWidth==="0px" && el.querySelectorAll(".cert-tabel tbody tr").length===5 && !!el.querySelector(".cert-nummer")?.textContent?.trim()));
  const pdf = await page.pdf({path:`${SHOTS}/01-certificaat.pdf`,preferCSSPageSize:true,printBackground:true});
  check("Chromium genereert historische PDF", pdf.subarray(0,5).toString()==="%PDF-" && pdf.length>1000);
  await page.emulateMedia({ media: "screen" });

  console.log("\nLot van een product met een andere route (D55)");
  // PRD-C slaat PS17 over: het kenmerk uit PS17 hoort dan niet op het certificaat.
  const [lotC] = await q(goedLot, ["PRD-C"]);
  const [{ n: nC }] = await q(`SELECT count(*)::int AS n FROM fabriek.veld v WHERE v.op_certificaat AND v.actief
      AND fabriek.in_route((SELECT id FROM fabriek.product WHERE code = 'PRD-C'), v.processtap_id)`);
  await page.goto(`${BASIS}/portaal/#/kwaliteit/certificaat/${lotC.lotnummer}`);
  await page.getByRole("heading", { name: `Certificaat ${lotC.lotnummer} (concept)` }).waitFor();
  // 4 kenmerken uit de processtappen plus de 3 van de eindkeuring (#80).
  check(`PRD-C: alleen de ${nC} kenmerken uit zijn route, en ze voldoen allemaal`, nC === 7 && (await page.locator(".cert-tabel tbody tr").count()) === nC
    && (await page.locator(".cert-tabel td", { hasText: "✓ Ja" }).count()) === nC);
  check("PRD-C: getoetst aan de specificaties, met versie", (await page.locator(".certificaat").innerText()).includes("specificatie Eindkeuring versie 1"));
  check("PRD-C: geen PS17 op het certificaat", !(await page.locator(".cert-tabel").innerText()).includes("PS17"));

  console.log("\nLot dat niet gereed is");
  const [open] = await q("SELECT lotnummer FROM fabriek.lot WHERE status = 'in_productie' LIMIT 1");
  if (open) {
    await page.goto(`${BASIS}/portaal/#/kwaliteit/certificaat/${open.lotnummer}`);
    await page.getByRole("heading", { name: `Certificaat ${open.lotnummer} (concept)` }).waitFor();
    check("Uitgeven kan niet als het lot niet gereed is", await page.getByRole("button", { name: "Uitgeven", exact: true }).count() === 0);
  }

  console.log("\nCertificaatinstellingen en historische bescherming");
  const instellingen = { bedrijfsnaam:"Testfabriek (fictief)", bedrijfsadres:"Testweg 1", certificaat_verklaring:"Test." };
  check("Kwaliteit kan bedrijfsgegevens niet wijzigen", (await fetch(BASIS+"/certificaten/instellingen",{method:"PUT",headers:{...headers,"content-type":"application/json"},body:JSON.stringify(instellingen)})).status === 403);
  await page.evaluate(() => localStorage.clear());
  await inloggen("beheerder1");
  await page.locator(".starttegel-beheer").click();
  await page.getByRole("heading",{name:"Accounts",exact:true}).waitFor();
  check("Technisch beheer heeft geen bedrijfsgegevensmenu", await page.getByRole("link",{name:"Bedrijfsgegevens"}).count() === 0);
  const beheerToken = await page.evaluate(() => localStorage.getItem("portaal.token"));
  const beheerHeaders = {...headers,authorization:"Bearer "+beheerToken};
  check("Technisch beheer mag certificaatinstellingen niet wijzigen", (await fetch(BASIS+"/certificaten/instellingen",{method:"PUT",headers:{...beheerHeaders,"content-type":"application/json"},body:JSON.stringify(instellingen)})).status === 403);
  check("Technisch beheer heeft geen historische lotscope", (await fetch(BASIS+"/certificaten/"+c.nummer,{headers:beheerHeaders})).status === 404);
  const [historie] = await q("SELECT inhoud = $2::jsonb AS gelijk FROM fabriek.certificaat WHERE nummer=$1",[c.nummer,JSON.stringify(concept)]);
  check("Historische inhoud ongewijzigd na geweigerde handelingen", historie.gelijk === true);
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

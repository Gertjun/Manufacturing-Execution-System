import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van het Portaal Planning in Chrome.
// Zet de database opnieuw klaar (schema.sql + seed_config.sql + seed_accounts_demo.sql) met fictieve gegevens.
// Gebruik: node e2e/planning.mjs (API op poort 3462).
import { execFileSync, spawn } from "node:child_process";
import { mkdirSync, readFileSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";
import { FORMATEN, BASISFORMATEN } from "../../tests/screen-formats.mjs";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-planning";
const BASIS = "http://localhost:3462";
mkdirSync(SHOTS, { recursive: true });

let fouten = 0;
const check = (naam, ok, extra = "") => {
  console.log(`${ok ? "  OK  " : "  FOUT"} ${naam}${!ok && extra ? `  [${extra}]` : ""}`);
  if (!ok) fouten++;
};

const db = new pg.Client({ connectionString: DB });
await db.connect();
const q = async (sql, p = []) => (await db.query(sql, p)).rows;
await db.query("DROP SCHEMA IF EXISTS fabriek CASCADE");
for (const f of ["schema.sql", "rechten.sql", "seed_config.sql", "seed_accounts_demo.sql"]) execFileSync("psql",["-q","-v","ON_ERROR_STOP=1","-d",DB,"-f",new URL(`../../db/${f}`,import.meta.url).pathname],{stdio:"inherit"});

await db.query(readFileSync(new URL("../../tests/fixtures/scherm_grants.sql", import.meta.url), "utf8"));

const api = spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url).pathname,
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3462",
    PORTAAL_MAP: new URL("../dist", import.meta.url).pathname, INVOER_MAP: new URL("../../invoer/dist", import.meta.url).pathname },
  stdio: ["ignore", "ignore", "inherit"],
  detached: true,
});
const stopApi = () => stopTestApi(api);
for (let i = 0; i < 40; i++) {
  try { if ((await fetch(`${BASIS}/gezondheid`)).ok) break; } catch {}
  await new Promise((r) => setTimeout(r, 250));
}

const browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
const page = await context.newPage();
page.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); fouten++; });
const shot = (naam, fullPage = true) => (naam === "fout" || process.env.MES_SCREENSHOTS === "review") ? page.screenshot({ path: `${SHOTS}/${naam}.png`, fullPage }) : Promise.resolve();
const dialoog = () => page.getByRole("dialog");
const inloggen = async (naam) => {
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill(naam);
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.locator(".starttegel-planning").click();
};

// D130/L4 (#147): plannerbatches en lotvoorstellen ontstaan niet meer via de app. Bestaande dagplanning als
// eigenaarfixture (fictief); de app krijgt per pad een weigering.
const planFixture = async (aantal, product) => (await q(
  `SELECT fabriek.plan_batches($1, current_date, (SELECT id FROM fabriek.product WHERE code = $2), NULL,
     (SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam = 'planner1')) AS nr`, [aantal, product])).map((r) => r.nr);
const tokenVan = () => page.evaluate(() => localStorage.getItem("portaal.token"));
const write = (method,pad,token,body) => fetch(BASIS+pad,{method,headers:{authorization:"Bearer "+token,"content-type":"application/json"},body:JSON.stringify(body)});

try {
  console.log("\nWeekplanning (bestaande batches, D130/L4, #154)");
  const nummers = await planFixture(6, "PRD-A");
  await inloggen("planner1");
  await page.getByRole("heading", { name: /^Week van/ }).waitFor();
  check("Planner komt in het Portaal Planning", page.url().includes("#/planning"));
  await page.locator(".dagkaart.vandaag .planrij").nth(5).waitFor();
  const getoond = await page.locator(".dagkaart.vandaag .planrij .sterk").allInnerTexts();
  check("Zes bestaande batches vandaag, doorlopend genummerd", getoond.join() === nummers.join() && /^B-\d{4}-0001$/.test(nummers[0]) && nummers[5].endsWith("0006"), getoond.join(" "));
  check("Geen knop meer om batches te plannen; wel naar de werkvrijgave",
    (await page.getByRole("button", { name: "Batches plannen" }).count()) === 0 && (await page.locator(".kop").getByRole("link", { name: "Naar werkuitgifte" }).count()) === 1);
  check("Uitleg: nieuwe batches ontstaan bij de werkvrijgave", (await page.locator(".kop").first().innerText()).includes("Nieuwe batches ontstaan bij de werkuitgifte"));
  const batchesVoor = (await q("SELECT count(*)::int AS n FROM fabriek.batch"))[0].n;
  const geweigerd = await write("POST", "/planning/batches", await tokenVan(), { dag: new Date().toLocaleDateString("sv-SE", { timeZone: "Europe/Amsterdam" }), aantal: 1 });
  const gw = await geweigerd.json();
  check("Planner kan via de API geen batch meer plannen (409 met uitleg)", geweigerd.status === 409 && /alleen bij de werkvrijgave/.test(gw.fout), JSON.stringify(gw));
  check("Geweigerd verzoek maakt geen batch", (await q("SELECT count(*)::int AS n FROM fabriek.batch"))[0].n === batchesVoor);

  await page.getByRole("button", { name: `${nummers[1]} eerder` }).click();
  await page.locator("#melding", { hasText: "eerder" }).waitFor();
  await page.waitForFunction((n) => document.querySelector(".dagkaart.vandaag .planrij .sterk")?.textContent === n, nummers[1]);
  check("Volgorde verschoven", true);

  await page.locator(".planrij", { hasText: nummers[5] }).getByRole("button", { name: "Vervallen" }).click();
  await dialoog().getByLabel("Reden").fill("Order geannuleerd");
  await dialoog().getByRole("button", { name: "Laten vervallen" }).click();
  await page.locator(".planrij.vervallen", { hasText: nummers[5] }).waitFor();
  check("Batch vervallen, met reden zichtbaar", (await page.locator(".planrij.vervallen").innerText()).includes("Order geannuleerd"));
  await shot("01-week");

  console.log("\nEtiketten");
  await page.locator(".dagkaart.vandaag").getByRole("link", { name: "Etiketten" }).click();
  await page.getByRole("heading", { name: "5 etiketten" }).waitFor();
  const eerste = page.locator(".etiket").first();
  await eerste.screenshot({ path: `${SHOTS}/04-etiket.png`, scale: "device" });
  const gelezen = execFileSync("python3", ["-c", `
import sys
from PIL import Image
from pyzbar.pyzbar import decode
img = Image.open(sys.argv[1]).convert("L")
img = img.resize((img.width * 3, img.height * 3))
print(",".join(d.data.decode() for d in decode(img)))`, `${SHOTS}/04-etiket.png`]).toString().trim();
  check("Barcode op het etiket is leesbaar en klopt", gelezen === nummers[1], `${gelezen} / ${nummers[1]}`);
  await page.getByLabel("Formaat").selectOption("a4");
  await page.locator(".etiket-a4").first().waitFor();
  await page.evaluate(() => { window.print = () => { window.__geprint = document.querySelectorAll("#print-etiketten .etiketten-vel-a4 .etiket").length; }; });
  await page.getByRole("button", { name: "Afdrukken" }).click();
  check("Afdrukken op A4: 5 etiketten op één vel", (await page.evaluate(() => window.__geprint)) === 5);
  await page.emulateMedia({ media: "print" });
  await shot("05-etiketten-print", false);
  await page.emulateMedia({ media: "screen" });
  await page.evaluate(() => window.dispatchEvent(new Event("afterprint")));
  await page.goto(`${BASIS}/portaal/#/planning/week`);
  await page.getByRole("heading", { name: /^Week van/ }).waitFor();

  console.log("\nCapaciteit per product (D69)");
  // PS1 (eerste stap van de route) kan 8 batches per dag aan voor alle producten zonder eigen regel.
  const prdA = () => page.locator(".dagkaart.vandaag .startrij", { hasText: "PRD-A" });
  check("Vandaag PRD-A 5 van de 8 (vervallen telt niet)", (await prdA().locator(".bezetting").innerText()) === "5 / 8");
  check("Kop van de dag: 5 batches", (await page.locator(".dagkaart.vandaag .dagkaart-kop .bezetting").innerText()) === "5 batches");
  // Vier bestaande batches erbij (fixture): boven de capaciteit van de eerste stap.
  await planFixture(4, "PRD-A");
  await page.reload();
  await page.locator(".dagkaart.vandaag.te-vol").waitFor();
  check("PRD-A staat als te vol", (await prdA().locator(".bezetting").innerText()) === "⚠ 9 / 8");
  await shot("05b-te-vol");

  console.log("\nAfwijkende dagen (D69)");
  await page.getByRole("link", { name: "Capaciteit" }).click();
  const capKeuze=page.getByLabel("Product",{exact:true});
  await capKeuze.waitFor();
  check("Capaciteit: eerst product kiezen",await page.locator(".cap-product").count()===0);
  await page.getByRole("searchbox",{name:"Zoek product"}).fill("PRD-A");
  check("Zoekfilter beperkt producten",await capKeuze.locator("option").count()===2);
  await capKeuze.selectOption("PRD-A");
  await page.getByRole("heading", { name: "Afwijkende dagen" }).waitFor();
  check("Alleen gekozen product zichtbaar",await page.locator(".cap-product").count()===1);
  check("Geen blok per weekdag meer", (await page.getByRole("heading", { name: "Per weekdag" }).count()) === 0);
  await page.getByRole("button", { name: "Afwijking toevoegen" }).click();
  await dialoog().locator("#v-product").selectOption("PRD-A");
  await dialoog().getByLabel("Reden").fill("onderhoud lijn 1");
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  await page.locator("tr", { hasText: "onderhoud lijn 1" }).waitFor();
  const [af] = await q("SELECT a.procent, a.van = current_date AND a.tot = current_date AS vandaag, a.processtap_id, p.code FROM fabriek.capaciteit_afwijking a JOIN fabriek.product p ON p.id = a.product_id WHERE a.actief");
  check("Afwijking opgeslagen: PRD-A, alle stappen, vandaag, 0 %", af?.procent === 0 && af.vandaag && af.processtap_id === null && af.code === "PRD-A", JSON.stringify(af));
  check("In de tabel: Geen productie", (await page.locator("tr", { hasText: "onderhoud lijn 1" }).innerText()).includes("Geen productie"));
  await shot("05d-afwijkende-dagen");
  await page.getByRole("link", { name: "Weekplanning" }).click();
  await page.getByRole("heading", { name: /^Week van/ }).waitFor();
  check("Weekplanning: PRD-A vandaag dicht", (await prdA().locator(".bezetting").innerText()) === "⚠ 9 / dicht");
  check("Weekplanning: reden van de afwijking", (await page.locator(".dagkaart.vandaag .afwijking-tekst").innerText()).includes("PRD-A, alle stappen: geen productie (onderhoud lijn 1)"));
  check("Weekplanning: PS1 dicht", (await page.locator(".dagkaart.vandaag .stap-vol").innerText()).includes("PS1 dicht"));
  await page.getByRole("link", { name: "Capaciteit" }).click();
  await capKeuze.selectOption("PRD-B");
  await page.getByRole("heading",{name:"Afwijkende dagen"}).waitFor();
  check("PRD-A afwijking niet zichtbaar bij PRD-B",await page.locator("tr",{hasText:"onderhoud lijn 1"}).count()===0);
  await capKeuze.selectOption("PRD-A");
  await page.getByRole("button", { name: /onderhoud lijn 1 weghalen/ }).click();
  await page.locator("#melding", { hasText: "Weggehaald" }).waitFor();
  check("Afwijking weggehaald", (await q("SELECT count(*)::int AS n FROM fabriek.capaciteit_afwijking WHERE actief"))[0].n === 0);

  console.log("\nCapaciteit per stap en product (D55, D71)");
  await capKeuze.selectOption("PRD-B");
  const blokB = page.locator(".cap-product", { has: page.getByRole("heading", { name: /^PRD-B / }) });
  const ps1B = await blokB.locator("tr", { hasText: /^PS1 Process/ }).innerText();
  // #90: in kilogram per uur, dag en maand, en hoeveel batches dat zijn bij 410 kg per batch.
  check("Regels uit de instellingen in kg, met batches per dag", ps1B.includes("51,3 kg") && ps1B.includes("1.230 kg") && ps1B.includes("37.413 kg") && ps1B.includes("3 batches"), ps1B);
  check("Gewicht per batch bij het product", (await blokB.innerText()).includes("Gewicht per batch 410 kg, een lot van 4 batches 1.640 kg (schatting)"));
  check("Stap uit de route zonder capaciteit: nog invullen (#81)", (await blokB.locator("tr", { hasText: /^PS2 Process/ }).innerText()).includes("Nog invullen"));
  check("Stap buiten de route van PRD-B staat er niet bij", (await blokB.locator("tr", { hasText: /^PS12 Process/ }).count()) === 0);
  check("Melding: stappen zonder capaciteit", (await page.locator(".let-op-blok", { hasText: "nog geen capaciteit" }).count()) === 1);
  const capTeller = () => page.evaluate(() => Number(document.querySelector('a[href="#/planning/capaciteit"] .teller')?.textContent || 0));
  await page.waitForFunction(() => !!document.querySelector('a[href="#/planning/capaciteit"] .teller')?.textContent);
  const voor = await capTeller();
  check("Menu telt de stappen zonder capaciteit", voor > 0, String(voor));
  await capKeuze.selectOption("PRD-A");
  await page.getByRole("button", { name: "Capaciteit PS1 PRD-A wijzigen" }).click();
  // 85,5 kg per uur × 24 uur = 2052 kg per dag = 5 batches van 410 kg.
  await dialoog().getByLabel("Capaciteit (kg)").fill("85,5");
  await dialoog().locator("#v-per").selectOption("uur");
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Capaciteit opgeslagen" }).waitFor();
  const [cs] = await q(`SELECT c.kg_per_dag::float AS kg, fabriek.capaciteit_stap_voor(s.id, p.id) AS max FROM fabriek.capaciteit_stap c JOIN fabriek.processtap s ON s.id = c.processtap_id
                         JOIN fabriek.product p ON p.id = c.product_id WHERE s.code = 'PS1' AND p.code = 'PRD-A'`);
  check("Capaciteit PS1 voor PRD-A: 85,5 kg per uur = 2052 kg per dag = 5 batches", cs?.kg === 2052 && cs?.max === 5, JSON.stringify(cs));
  await page.locator(".cap-product").waitFor();
  check("Productkeuze blijft behouden na opslaan",await capKeuze.inputValue()==="PRD-A");
  // Alle open stappen van één product in één venster; leeg blijft nog invullen.
  await capKeuze.selectOption("PRD-C");
  await page.getByRole("button", { name: "Invullen voor PRD-C" }).click();
  await dialoog().locator("#v-PS2").fill("1640");
  await dialoog().locator("#v-PS3").fill("2460");
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "2 stappen opgeslagen" }).waitFor();
  const [c2] = await q(`SELECT count(*)::int AS n FROM fabriek.capaciteit_stap c JOIN fabriek.processtap s ON s.id = c.processtap_id
                         JOIN fabriek.product p ON p.id = c.product_id WHERE p.code = 'PRD-C' AND s.code IN ('PS2', 'PS3')`);
  check("Invullen voor PRD-C: twee stappen opgeslagen", c2.n === 2);
  await page.reload();
  await page.waitForFunction((n) => document.querySelector('a[href="#/planning/capaciteit"] .teller')?.textContent === String(n), voor - 2, { timeout: 10000 })
    .then(() => check("Teller twee lager", true), () => check("Teller twee lager", false));
  await capKeuze.selectOption("PRD-C");
  await shot("05c-capaciteit-per-stap");
  // Wat de database als belasting van PS1 vandaag geeft (elk product naar rato van zijn capaciteit).
  const belastingPS1 = async () => (await q(`SELECT round(100 * sum(aantal::numeric / max_per_dag))::int AS p
      FROM fabriek.stap_belasting((SELECT id FROM fabriek.processtap WHERE code = 'PS1'), current_date) WHERE max_per_dag IS NOT NULL`))[0].p;
  let verwacht = await belastingPS1();
  await page.goto(`${BASIS}/portaal/#/planning/week`);
  await page.getByRole("heading", { name: /^Week van/ }).waitFor();
  const vol = (await page.locator(".dagkaart.vandaag .stap-vol").count()) ? await page.locator(".dagkaart.vandaag .stap-vol").innerText() : "";
  check("Weekplanning: vandaag PS1 te vol", verwacht > 100 && vol.includes(`PS1 ${verwacht} %`), `${verwacht}: ${vol}`);

  console.log("\nStappen plannen");
  await page.locator(".dagkaart.vandaag").getByRole("link", { name: "Stappen plannen" }).click();
  await page.locator(".stappenlijst a").filter({ has: page.locator(".code", { hasText: /^PS1$/ }) }).click();
  await page.getByRole("heading", { name: /^PS1 / }).waitFor();
  await page.getByRole("button", { name: "Toevoegen" }).click();
  await dialoog().getByLabel(new RegExp(nummers[0])).check();
  await dialoog().getByLabel(new RegExp(nummers[2])).check();
  await dialoog().getByRole("button", { name: "Kiezen" }).click();
  await page.locator("tr", { hasText: nummers[2] }).waitFor();
  await page.getByRole("button", { name: `${nummers[0]} later` }).click();
  await page.locator("#melding", { hasText: "Volgorde" }).waitFor();
  await page.waitForFunction((n) => document.querySelector("tbody tr strong")?.textContent === n, nummers[2]);
  const rijen = await page.locator("tbody tr strong").allInnerTexts();
  check("PS1 heeft 2 batches in de gekozen volgorde", rijen.join() === [nummers[2], nummers[0]].join(), rijen.join());
  check("Teller in de stappenlijst", (await page.locator(".stappenlijst a").filter({ has: page.locator(".code", { hasText: /^PS1$/ }) }).innerText()).includes("2"));
  verwacht = await belastingPS1();
  check("Stappen plannen: capaciteit van PS1 met waarschuwing", (await page.locator(".capaciteit-stap").innerText()).includes(`${verwacht} % van de capaciteit: te vol`),
    await page.locator(".capaciteit-stap").innerText());
  await shot("02-per-stap");

  console.log("\nWaarschuwing: vorige stap niet op tijd (D52)");
  await page.locator(".stappenlijst a").filter({ has: page.locator(".code", { hasText: /^PS3$/ }) }).click();
  await page.getByRole("heading", { name: /^PS3 / }).waitFor();
  await page.getByRole("button", { name: "Toevoegen" }).click();
  await dialoog().locator(".keuzegroep-let-op").waitFor();
  check("Keuzevenster: groep 'Vorige stap niet op tijd'", (await dialoog().locator(".keuzegroep-let-op").innerText()).includes("Vorige stap niet op tijd"));
  await shot("02b-toevoegen-groepen", false);
  await dialoog().getByLabel(new RegExp(nummers[1])).check();
  await dialoog().getByRole("button", { name: "Kiezen" }).click();
  await page.locator("#melding", { hasText: "let op" }).waitFor();
  check("Plannen vóór de vorige stap mag, met waarschuwing", (await page.locator("tr", { hasText: nummers[1] }).innerText()).includes("PS2 is nog niet gepland"));
  check("⚠ bij PS3 in de stappenlijst", (await page.locator(".stappenlijst a").filter({ has: page.locator(".code", { hasText: /^PS3$/ }) }).innerText()).includes("⚠"));
  await shot("02c-per-stap-waarschuwing");

  console.log("\nDagoverzicht en Batchroute (#48: allebei, zonder proef)");
  await page.getByRole("link", { name: "Dagoverzicht", exact: true }).click();
  await page.locator(".dagoverzicht").waitFor();
  check("Dagoverzicht toont alle 21 stappen", (await page.locator(".dagoverzicht tbody tr").count()) === 21);
  check("Geen proefmelding meer (#48)", (await page.locator(".proef-melding").count()) === 0);
  // #97: naar een dag springen met de kalender.
  const verder = new Date(Date.now() + 9 * 864e5).toLocaleDateString("sv-SE", { timeZone: "Europe/Amsterdam" });
  await page.locator(".dag-kiezer input").fill(verder);
  await page.waitForFunction((d) => location.hash === `#/planning/overzicht/${d}`, verder);
  await page.locator(".dagoverzicht").waitFor();
  check("Kalender: naar een dag springen", (await page.locator(".dag-kiezer input").inputValue()) === verder);
  await page.getByRole("link", { name: "Vandaag" }).click();
  await page.waitForFunction((d) => document.querySelector(".dag-kiezer input")?.value !== d && !!document.querySelector(".dagoverzicht"), verder);
  await page.locator("main p", { hasText: "niet op tijd" }).first().waitFor({ timeout: 5000 }).catch(() => {});
  check("Dagoverzicht telt de waarschuwing", (await page.locator("main p", { hasText: "niet op tijd" }).count()) >= 1);
  await shot("06-dagoverzicht");
  await page.getByRole("link", { name: "Batchroute", exact: true }).click();
  await page.locator(".route-tabel").waitFor();
  const letOpCel = page.locator(".route-tabel tr", { hasText: nummers[1] }).locator("td.route-let-op");
  check("Batchroute: geplande PS3 met ⚠", (await letOpCel.count()) === 1 && (await letOpCel.getAttribute("title")).includes("PS2 is nog niet gepland"));
  await shot("07-batchroute");
  const metWaarschuwing = Number((await page.getByRole("link", { name: /^Met waarschuwing/ }).innerText()).match(/\((\d+)\)/)[1]);
  await page.getByRole("link", { name: /^Met waarschuwing/ }).click();
  await page.waitForFunction(() => location.hash.endsWith("/let-op"));
  // Wacht tot het gefilterde overzicht er staat (de oude tabel heeft dezelfde opmaak).
  await page.waitForFunction((n) => document.querySelectorAll(".route-tabel tbody tr").length === n, metWaarschuwing);
  check("Batchroute: filter alleen met waarschuwing", (await page.locator(".route-tabel tbody tr").count()) >= 1 && (await page.locator(".route-tabel tbody tr", { hasText: nummers[1] }).count()) === 1);
  // Weer weghalen, zodat de rest van de test niet verandert.
  await letOpCel.locator("a").click();
  await page.getByRole("heading", { name: /^PS3 / }).waitFor();
  await page.locator("tr", { hasText: nummers[1] }).getByRole("button", { name: "Weghalen" }).click();
  await page.locator("#melding", { hasText: "uit de planning gehaald" }).waitFor();

  console.log("\nLotvoorstellen (bestaande voorstellen, D130/L4)");
  const voorstelIds = (await q("SELECT id FROM fabriek.batch WHERE batchnummer = ANY($1) ORDER BY batchnummer", [nummers.slice(0, 4)])).map((r) => r.id);
  await q("SELECT fabriek.bewaar_lot_voorstel(NULL, $1::uuid[], 'Fictief', (SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam = 'planner1'))", [voorstelIds]);
  await page.getByRole("link", { name: "Lotvoorstellen" }).click();
  await page.getByRole("heading", { name: "Lotvoorstel 1" }).waitFor();
  check("Bestaand voorstel 1 met 4 batches zichtbaar", (await page.locator(".voorstel-batches li").count()) === 4);
  check("Geen knoppen meer voor een nieuw voorstel of andere batches; laten vervallen blijft",
    (await page.getByRole("button", { name: "Nieuw lotvoorstel" }).count()) === 0 && (await page.getByRole("button", { name: "Batches wijzigen" }).count()) === 0
      && (await page.getByRole("button", { name: "Laten vervallen" }).count()) === 1);
  const vg = await write("POST", "/planning/lotvoorstellen", await tokenVan(), { batchnummers: nummers.slice(1, 5) });
  check("Planner kan via de API geen lotvoorstel meer maken (409)", vg.status === 409 && /Lotvoorstellen maken of wijzigen kan niet meer/.test((await vg.json()).fout));
  const vw = await write("PUT", "/planning/lotvoorstellen/1", await tokenVan(), { batchnummers: [...nummers.slice(0, 4)].reverse() });
  check("Planner kan een open lotvoorstel niet meer wijzigen (409)", vw.status === 409);
  check("Voorstel ongewijzigd", (await q("SELECT count(*)::int AS n FROM fabriek.lot_voorstel_batch WHERE batch_id = ANY($1::uuid[])", [voorstelIds]))[0].n === 4
    && (await q("SELECT count(*)::int AS n FROM fabriek.lot_voorstel"))[0].n === 1);
  await shot("03-lotvoorstellen");

  console.log("\nProducten: planner leest, engineer beheert");
  await page.getByRole("link", { name: "Producten" }).click();
  await page.getByRole("heading", { name: "Producten", exact: true }).waitFor();
  await page.locator("tr", { hasText: "PRD-A" }).waitFor();
  check("Planner heeft geen productbeheerknoppen", await page.getByRole("button", { name: "Product toevoegen" }).count() === 0 && await page.getByRole("button", { name: "Naam wijzigen" }).count() === 0);
  const plannerToken = await tokenVan();
  const [prodA] = await q("SELECT id FROM fabriek.product WHERE code = 'PRD-A'");
  check("Planner mag geen product toevoegen via API",(await write("POST","/planning/producten",plannerToken,{code:"PRD-D",naam:"Niet toegestaan"})).status===403);
  check("Planner mag geen route wijzigen via API",(await write("PUT","/planning/producten/"+prodA.id+"/route",plannerToken,{stappen:null})).status===403);
  await page.locator("tr",{hasText:"PRD-A"}).getByRole("link",{name:"Route bekijken"}).click();
  await page.getByRole("heading",{name:"Route van PRD-A"}).waitFor();
  await page.locator(".route-stap").first().waitFor();
  check("Planner ziet route zonder wijzigingsknoppen",await page.getByRole("button",{name:/Route opslaan|weghalen uit de route|eerder|later/}).count()===0);
  await page.getByRole("button",{name:"Afmelden"}).click();
  await inloggen("mes.engineer");
  await page.getByRole("heading",{name:/^Week van/}).waitFor();
  await page.locator(".dagkaart").first().waitFor();
  check("Engineer ziet planning zonder planningsknop",await page.getByRole("button",{name:"Batches plannen"}).count()===0);
  const engineerToken = await page.evaluate(()=>localStorage.getItem("portaal.token"));
  const [dag] = await q("SELECT current_date::text AS vandaag");
  check("Engineer mag geen batches plannen via API",(await write("POST","/planning/batches",engineerToken,{dag:dag.vandaag,aantal:1})).status===403);
  await page.getByRole("link", { name: "Producten" }).click();
  await page.getByRole("button", { name: "Product toevoegen" }).click();
  await dialoog().getByLabel("Code").fill("PRD-D");
  await dialoog().getByLabel("Naam").fill("Product D proef");
  await dialoog().getByRole("button", { name: "Toevoegen" }).click();
  await page.locator("tr", { hasText: "PRD-D" }).waitFor();
  check("Product toegevoegd", (await q("SELECT count(*)::int AS n FROM fabriek.product"))[0].n === 4);

  console.log("\nRoute per product (D55)");
  const routeTekst = async (code) => (await page.locator("tr", { hasText: code }).locator(".product-route").innerText()).trim();
  check("Producten: route als samenvatting",
    (await routeTekst("PRD-A")) === "Alle stappen" && (await routeTekst("PRD-C")) === "15 stappen, zonder PS6, PS14 en PS17, eigen volgorde, met keuringen TK1, TK2 en EK",
    `${await routeTekst("PRD-A")} | ${await routeTekst("PRD-C")}`);
  await page.locator("tr", { hasText: "PRD-D" }).getByRole("link", { name: "Route wijzigen" }).click();
  await page.getByRole("heading", { name: "Route van PRD-D" }).waitFor();
  await page.locator(".routelijst-buiten").waitFor();
  check("Nieuw product: alle processtappen; alleen de keuringen staan erbuiten (#80)",
    (await page.locator(".routelijst-buiten .route-stap strong").allInnerTexts()).join(",") === "TK1,TK2,EK" && (await page.getByRole("button", { name: "Route opslaan" }).isDisabled()),
    (await page.locator(".routelijst-buiten .route-stap strong").allInnerTexts()).join(","));
  await page.getByRole("button", { name: "PS6 weghalen uit de route" }).click();
  check("Na weghalen staat de focus op Toevoegen van die stap",
    await page.evaluate(() => document.activeElement?.getAttribute("aria-label")) === "PS6 toevoegen aan de route");
  await page.getByRole("button", { name: "PS7 weghalen uit de route" }).click();
  await page.getByRole("button", { name: "PS11 eerder" }).click();
  check("Na Eerder blijft de focus op die knop", await page.evaluate(() => document.activeElement?.getAttribute("aria-label")) === "PS11 eerder");
  check("PS15 kan niet later dan de lotstap", await page.getByRole("button", { name: "PS15 later" }).isDisabled());
  check("De lotstap kun je niet weghalen", (await page.getByRole("button", { name: "PS16 weghalen uit de route" }).count()) === 0);
  await page.getByRole("button", { name: "PS7 toevoegen aan de route" }).click();
  await shot("08-route");
  const volgorde = await page.locator(".routelijst").first().locator(".route-stap strong").allInnerTexts();
  check("Toevoegen zet de stap op zijn eigen plek", volgorde.slice(4, 10).join(",") === "PS5,PS7,PS8,PS9,PS11,PS10", volgorde.join(","));
  await page.getByRole("button", { name: "Route opslaan" }).click();
  await page.getByRole("heading", { name: "Producten" }).waitFor();
  await page.locator("tr", { hasText: "PRD-D" }).locator(".product-route", { hasText: "17 stappen" }).waitFor();
  const [rd] = await q(`SELECT array_agg(s.code ORDER BY ps.plek) AS r FROM fabriek.product_stap ps JOIN fabriek.processtap s ON s.id = ps.processtap_id
                         JOIN fabriek.product p ON p.id = ps.product_id WHERE p.code = 'PRD-D'`);
  check("Route opgeslagen in de database", rd.r.join(",") === "PS1,PS2,PS3,PS4,PS5,PS7,PS8,PS9,PS11,PS10,PS12,PS13,PS14,PS15,PS16,PS17,PS18", rd.r.join(","));

  console.log("\nPloegleider kijkt mee");
  await page.evaluate(() => localStorage.clear());
  await inloggen("ploegleider1");
  await page.goto(`${BASIS}/portaal/#/planning/week`);
  await page.getByRole("heading", { name: /^Week van/ }).waitFor();
  check("Ploegleider ziet de planning zonder knoppen om te plannen",
    (await page.getByRole("button", { name: "Batches plannen" }).count()) === 0 && (await page.locator(".planrij").count()) === 10, "10 batches: 6 + 4 van PRD-A");

  console.log("\nProductieorders en werkuitgifte (fase 5, D120–D122)");
  // Eigenaarfixture: gebied met scopemapping, eenheid en een vrijgegeven fictieve receptrevisie.
  const [{ id: wpPlanner }] = await q("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='planner1'");
  const [{ id: wpProduct }] = await q("SELECT id FROM fabriek.product WHERE code='PRD-A'");
  await db.query("BEGIN");
  const [{ id: wpEnt }] = await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level) VALUES ('WV-ENT','Fictief bedrijf','enterprise') RETURNING id");
  const [{ id: wpSite }] = await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('WV-SITE','Fictieve site','site',$1) RETURNING id", [wpEnt]);
  const [{ id: wpHal }] = await q("INSERT INTO fabriek.equipment_hierarchy(code,name,level,parent_id) VALUES ('WV-HAL','Fictieve hal','area',$1) RETURNING id", [wpSite]);
  await q("INSERT INTO fabriek.resource_area_scope(area_code,hierarchy_id) VALUES ('WV-HAL',$1)", [wpHal]);
  const [dimRow] = await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,1,0,0,0,0,0)");
  const wpDim = dimRow?.id ?? (await q("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,1,0,0,0,0,0) RETURNING id"))[0].id;
  const [{ id: wpKind }] = await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'WV-MASS','Massa','ratio') RETURNING id", [wpDim]);
  const [{ id: wpKg }] = await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'WV-KG','kg','Kilogram') RETURNING id", [wpKind]);
  await db.query("SET LOCAL session_replication_role = replica");
  const [{ id: wpRec }] = await q("INSERT INTO fabriek.master_recipe(product_id,code,created_by) VALUES ($1,'WV-RECEPT',$2) RETURNING id", [wpProduct, wpPlanner]);
  const [{ id: wpVer }] = await q("INSERT INTO fabriek.master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES ($1,1,'Fictief',$2,'released') RETURNING id", [wpRec, wpPlanner]);
  // WP5.2b: een vrijgegeven recept heeft minstens één receptfase met batchtoepassing; anders weigert het
  // invoerscherm de start terecht (offline-rechten "ontbrekende toepassing in bekende revisie weigeren").
  const [wpStap] = await q("SELECT s.id,s.code,s.naam FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1", [wpProduct]);
  const wvEl = async (parent, kind, code, pk) => (await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,$3,$4,$5,$5,1) RETURNING id", [wpVer, parent, pk, kind, code]))[0].id;
  const wvPh = await wvEl(await wvEl(await wvEl(await wvEl(null, "procedure", "P", null), "unit_procedure", "UP", "procedure"), "operation", "OP", "unit_procedure"), "phase", "PH1", "operation");
  await q("INSERT INTO fabriek.recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) VALUES ($1,$2,$3,$4,$5,'batch')", [wpVer, wvPh, wpStap.id, wpStap.code, wpStap.naam]);
  await q("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2)", [wpVer, wpKg]);
  await q("INSERT INTO fabriek.recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES ($1,4,false)", [wpVer]);
  await q("INSERT INTO fabriek.recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES ($1,$2,gen_random_uuid(),'2026-01-01T00:00:00Z','2026-01-01T00:00:00Z',$3,'Fictief')", [wpRec, wpVer, wpPlanner]);
  await db.query("COMMIT");

  await page.evaluate(() => localStorage.clear());
  await inloggen("planner1");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByRole("heading", { name: "Productieorders en werkuitgifte" }).waitFor();
  await page.getByRole("button", { name: "Gekozen batches controleren" }).waitFor();
  check("Menu toont Productieorders en werkuitgifte naast de Weekplanning (#154), niet meer Batches plannen",
    (await page.locator("nav").getByText("Productieorders en werkuitgifte").count()) > 0 && (await page.locator("nav").getByText("Weekplanning").count()) > 0
      && (await page.locator("nav").getByText("Batches plannen").count()) === 0);
  const nieuw = page.locator("details", { hasText: "Nieuwe productieorder" });
  await nieuw.locator("summary").click();
  await nieuw.getByLabel("Product").selectOption({ label: "PRD-A — Product A standaard" });
  await nieuw.getByLabel("Eenheid").locator("option", { hasText: "kg" }).waitFor({ state: "attached" });
  await nieuw.getByLabel("Gevraagde hoeveelheid").fill("2000.5");
  await nieuw.getByLabel("Eenheid").selectOption({ label: "kg" });
  await nieuw.getByLabel(/^Gereed op/).fill("2027-05-31T06:00");
  await nieuw.getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Productieorder aangemaakt" }).waitFor();
  const kaart = page.locator(".engineering-kaart", { hasText: "PRD-A" }).filter({ has: page.locator("h2", { hasText: /^PO-\d{4}-\d{4}/ }) }).first();
  await kaart.waitFor();
  check("Order met exacte hoeveelheid als tekst", (await kaart.locator(".sub").first().innerText()).startsWith("2000.5 kg"));
  await kaart.getByRole("button", { name: "Vrijgeven voor planning" }).click();
  await page.locator("#melding", { hasText: "Order vrij voor planning" }).waitFor();
  const kaart2 = page.locator(".engineering-kaart").filter({ has: page.locator(".label", { hasText: "Vrij voor planning" }) }).first();
  const lot = kaart2.locator("details:not(.order-lots)", { hasText: "Lot toevoegen" });
  await lot.locator("summary").click();
  await lot.getByLabel("Gebied").locator("option", { hasText: "WV-HAL" }).waitFor({ state: "attached" });
  await lot.getByLabel("Gebied").selectOption({ label: "WV-HAL — Fictieve hal" });
  await lot.getByLabel(/^Lotnorm/).selectOption({ label: "WV-RECEPT revisie 1: 4 batches" });
  await lot.getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Lot aangemaakt" }).waitFor();
  const lotBlok = page.locator(".mes-kaart-uitvoering", { hasText: /^Lot WR-/ }).first();
  await lotBlok.waitFor();
  check("Lot toont norm en afwijking zonder reden", (await lotBlok.innerText()).includes("Lotnorm 4 batches · gepland 0"));
  // D184 (H2, bevinding 17): een per ongeluk toegevoegd leeg lot annuleren; het andere lot en de order blijven.
  const firstLot = (await lotBlok.locator("h3").innerText()).match(/WR-\d{4}-\d{4,}/)[0];
  await lot.locator("summary").click();
  await lot.getByLabel("Gebied").locator("option", { hasText: "WV-HAL" }).waitFor({ state: "attached" });
  await lot.getByLabel("Gebied").selectOption({ label: "WV-HAL — Fictieve hal" });
  await lot.getByLabel(/^Lotnorm/).selectOption({ label: "WV-RECEPT revisie 1: 4 batches" });
  await lot.getByRole("button", { name: "Opslaan" }).click();
  const extraLot = kaart2.locator(".mes-kaart-uitvoering").filter({ hasNotText: firstLot }).filter({ hasText: /Lot WR-/ });
  await extraLot.getByRole("button", { name: "Lot annuleren" }).click();
  await page.locator("dialog[open] #v-reden").fill("Fictief: per ongeluk toegevoegd");
  await page.locator("dialog[open]").getByRole("button", { name: "Lot annuleren" }).click();
  await page.locator("#melding", { hasText: /Lot WR-\S+ geannuleerd/ }).waitFor();
  await extraLot.locator(".label", { hasText: "Geannuleerd" }).waitFor();
  check("D184 leeg lot geannuleerd; het andere lot en de order blijven open", (await extraLot.getByRole("button").count()) === 0
    && (await kaart2.locator(".order-lots > summary").innerText()).includes("(1 lot, 0 batches)")
    && (await lotBlok.locator("details", { hasText: "Batch toevoegen" }).count()) === 1, await kaart2.locator(".order-lots").innerText());
  const batchForm = lotBlok.locator("details", { hasText: "Batch toevoegen" });
  await batchForm.locator("summary").click();
  await batchForm.getByLabel("Receptrevisie").locator("option", { hasText: "WV-RECEPT" }).waitFor({ state: "attached" });
  await batchForm.getByLabel("Receptrevisie").selectOption({ index: 1 });
  await batchForm.getByText("Nog geen gemeten duur met dit recept.").waitFor();
  check("D187 onbekende duur blijft onbekend; er wordt niets ingevuld", (await batchForm.getByLabel(/^Begin/).inputValue()) === "" && (await batchForm.getByLabel(/^Eind/).inputValue()) === "");
  await batchForm.getByLabel("Hoeveelheid").fill("1000");
  await batchForm.getByLabel(/^Begin/).fill("2027-05-03T06:00");
  await batchForm.getByLabel(/^Eind/).fill("2027-05-03T14:00");
  await batchForm.getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Batch gepland" }).waitFor();
  const rij = page.locator("tr", { hasText: /^JO-|JO-\d{4}-\d{4}/ }).first();
  await rij.waitFor();
  check("D184 een lot met een open batch heeft geen knop Lot annuleren", (await lotBlok.getByRole("button", { name: "Lot annuleren" }).count()) === 0);
  // D184 (H2, bevinding 27): nog niet uitgegeven werk in tijd verplaatsen, zonder annuleren en opnieuw aanmaken.
  const jobBefore = (await rij.innerText()).match(/JO-\d{4}-\d{4,}/)[0];
  await rij.getByRole("button", { name: "Tijd wijzigen" }).click();
  check("D184 het venster toont de geplande tijd", (await page.locator("dialog[open] #v-begin").inputValue()) === "2027-05-03T06:00" && (await page.locator("dialog[open] #v-eind").inputValue()) === "2027-05-03T14:00");
  await page.locator("dialog[open] #v-begin").fill("2027-05-04T07:00"); await page.locator("dialog[open] #v-eind").fill("2027-05-04T15:00");
  await page.locator("dialog[open]").getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Tijd gewijzigd" }).waitFor();
  const movedRow = page.locator("tr", { hasText: jobBefore }); await movedRow.filter({ hasText: "04-05-2027" }).waitFor();
  check("D184 dezelfde opdracht staat op de nieuwe tijd, met hetzelfde recept en dezelfde hoeveelheid", /04-05-2027.{0,3}07:00.*04-05-2027.{0,3}15:00/s.test(await movedRow.innerText()) && /WV-RECEPT r1/.test(await movedRow.innerText()) && (await movedRow.innerText()).includes("1.000 kg"), await movedRow.innerText());
  await rij.getByRole("button", { name: "Tijd wijzigen" }).click();
  await page.locator("dialog[open] #v-begin").fill("2027-05-03T06:00"); await page.locator("dialog[open] #v-eind").fill("2027-05-03T14:00");
  await page.locator("dialog[open]").getByRole("button", { name: "Opslaan" }).click();
  await movedRow.filter({ hasText: "03-05-2027" }).waitFor();
  check("Geplande batch zichtbaar zonder batchnummer", (await rij.innerText()).includes("Nog geen nummer") && (await rij.innerText()).includes("Gepland"));
  await rij.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Gekozen batches controleren" }).click();
  // D155: de planner controleert, maar geeft niet vrij (geen bevestigknop; de server weigert vrijgeven, F5-119-N07).
  await page.locator(".werkvrijgave-controle table").waitFor();
  const plannerCheck = await page.locator(".werkvrijgave-controle").innerText();
  check("D155 planner controleert de werkvrijgave zonder vrij te geven",
    (await page.getByRole("button", { name: /^Bevestig uitgifte/ }).count()) === 0
      && (plannerCheck.includes("Klaar voor uitgifte door de ploegleider") || plannerCheck.includes("Niet uitgiftegereed")), plannerCheck);
  await shot("09-werkvrijgave-planner");

  await page.evaluate(() => localStorage.clear());
  await inloggen("ploegleider1");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByRole("heading", { name: "Productieorders en werkuitgifte" }).waitFor();
  const rij2 = page.locator("tr", { hasText: "Nog geen nummer" }).first();
  await rij2.waitFor();
  check("Ploegleider ziet geen orderbeheer", (await page.locator("details", { hasText: "Nieuwe productieorder" }).count()) === 0);
  await rij2.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Gekozen batches controleren" }).click();
  await page.locator(".werkvrijgave-controle", { hasText: "Klaar voor uitgifte – bevestiging nodig" }).waitFor();
  // H4-T07: a changed selection invalidates the displayed preview; a second check is required.
  await rij2.getByRole("checkbox").uncheck();
  await page.locator(".werkvrijgave-controle", { hasText: "Selectie gewijzigd" }).waitFor();
  check("K1/H4: selectie wijzigen verwijdert oude uitgiftebevestiging",
    (await page.getByRole("button", { name: /^Bevestig uitgifte/ }).count()) === 0);
  await rij2.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Naar controle gekozen batches" }).click();
  check("H4-T07: vanaf geselecteerde batches direct naar controle",
    await page.getByRole("button", { name: "Gekozen batches controleren" }).evaluate(el => document.activeElement === el));
  await page.getByRole("button", { name: "Gekozen batches controleren" }).click();
  await page.locator(".werkvrijgave-controle", { hasText: "Klaar voor uitgifte – bevestiging nodig" }).waitFor();
  await page.getByRole("button", { name: /^Bevestig uitgifte van 1/ }).click();
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("fout");
  await dialoog().getByRole("button", { name: "Werk uitgeven" }).click();
  await page.locator("#melding", { hasText: "Wachtwoordbevestiging geweigerd" }).waitFor();
  const [{ n: geenBatch }] = await q("SELECT count(*)::int AS n FROM fabriek.job_order WHERE batch_id IS NOT NULL");
  check("Verkeerd wachtwoord geeft geen batchnummer", geenBatch === 0);
  await page.getByRole("button", { name: /^Bevestig uitgifte van 1/ }).click();
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Werk uitgeven" }).click();
  await page.locator("#melding", { hasText: /Uitgegeven: B-\d{4}-\d{4}/ }).waitFor();
  const [vrij] = await q(`SELECT b.batchnummer,b.status,b.bron,j.status AS job,g.gebruikersnaam AS door FROM fabriek.job_order j JOIN fabriek.batch b ON b.id=j.batch_id
                           JOIN fabriek.job_dispatch d ON d.job_order_id=j.id JOIN fabriek.gebruiker g ON g.id=d.released_by`);
  check("Vrijgave kent batchnummer toe; batch gepland, niet gestart", vrij && vrij.status === "gepland" && vrij.bron === "planner" && vrij.job === "dispatched" && vrij.door === "ploegleider1", JSON.stringify(vrij));
  const rij3 = page.locator("tr", { hasText: vrij.batchnummer }).first();
  await rij3.waitFor();
  check("Batchnummer en status zichtbaar in de planning", (await rij3.innerText()).includes("Uitgegeven"));
  // D186 (K2): werk van een latere dag naar voren halen; het plan blijft staan.
  const firstStep = (await q(`SELECT s.code FROM fabriek.batch b JOIN fabriek.route(b.product_id) r ON true JOIN fabriek.processtap s ON s.id=r.processtap_id AND s.niveau='batch'
      WHERE b.batchnummer=$1 AND fabriek.batch_in_route(b.id,s.id) ORDER BY r.plek LIMIT 1`, [vrij.batchnummer]))[0].code;
  const waits = async () => (await q("SELECT count(*)::int AS n FROM fabriek.werkvoorraad($1) WHERE nummer=$2", [firstStep, vrij.batchnummer]))[0].n;
  const planned = async () => JSON.stringify(await q("SELECT j.planned_start,j.planned_end,j.change_no,b.geplande_dag::text FROM fabriek.job_order j JOIN fabriek.batch b ON b.id=j.batch_id WHERE b.batchnummer=$1", [vrij.batchnummer]));
  const planBefore = await planned();
  check("D186 werk van een latere dag staat nog niet klaar op de vloer", (await waits()) === 0);
  await rij3.getByRole("button", { name: "Naar voren halen" }).click();
  check("D186 het venster zegt wat er gebeurt", /Gepland op .*alleen met verbinding.*planning verandert niet/s.test(await dialoog().innerText()));
  await dialoog().getByLabel("Reden").fill("Fictief: lijn staat leeg");
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Naar voren halen" }).click();
  await page.locator("#melding", { hasText: `${vrij.batchnummer} kan nu starten` }).waitFor();
  await rij3.getByText(/Naar voren gehaald door ploegleider1/).waitFor();
  check("D186 de batch staat klaar, het plan is niet veranderd en de knop is weg", (await waits()) === 1 && (await planned()) === planBefore
    && (await rij3.getByRole("button", { name: "Naar voren halen" }).count()) === 0);
  const [notice] = await q("SELECT m.voor_rollen FROM fabriek.melding m WHERE m.soort='vervroegd' AND m.batchnummer=$1", [vrij.batchnummer]);
  check("D186 planner en productieleiding krijgen een melding", JSON.stringify(notice?.voor_rollen) === JSON.stringify(["planner", "productiemanager"]), JSON.stringify(notice));
  await shot("09-naar-voren-gehaald");
  await rij3.getByRole("button", { name: "Intrekken" }).click();
  await dialoog().getByLabel("Reden").fill("Fictief herplannen");
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Intrekken" }).click();
  await page.locator("#melding", { hasText: "batchnummer blijft" }).waitFor();
  const rij4 = page.locator("tr", { hasText: vrij.batchnummer }).first();
  await rij4.locator(".label", { hasText: "Gepland" }).waitFor();
  check("Intrekking behoudt het batchnummer", (await rij4.innerText()).includes(vrij.batchnummer));
  await rij4.getByRole("link", { name: "Bezetting" }).click();
  await page.getByRole("heading", { name: /^Bezetting JO-/ }).waitFor();
  await page.locator("td", { hasText: "Fictief herplannen" }).first().waitFor();
  check("Batchdetail toont historie met intrekking", (await page.locator("section", { hasText: "Historie" }).innerText()).includes("ploegleider1"));
  const crBlok = page.locator("section", { has: page.getByRole("heading", { name: "Control Recipe CR-" + vrij.batchnummer }) });
  await crBlok.waitFor();
  check("Batchdetail toont de Control Recipe met vrijgavebaseline (D124/C1)", (await crBlok.innerText()).includes("Revisie 1 · Vrijgavebaseline · 1.000 kg"));
  await shot("10-werkvrijgave-detail");
  await page.goto(`${BASIS}/portaal/#/planning/week/2027-05-03`);
  await page.getByRole("heading", { name: /^Week van/ }).waitFor();
  check("Bestaande dagplanning blijft werken naast de werkvrijgave", true);

  console.log("\nOrders per product, status en zoeken (W46-01-A)");
  // Fictieve tweede order van een ander product, als eigenaar (alleen voor de filtertest).
  await db.query("BEGIN");
  await db.query("SET LOCAL session_replication_role = replica");
  await q(`INSERT INTO fabriek.production_order(code,product_id,requested_quantity,measurement_unit_id,due_at,priority,external_reference,created_by)
           VALUES ('PO-2027-9901',(SELECT id FROM fabriek.product WHERE code='PRD-B'),500,$1,'2027-06-30T06:00:00Z',5,'KLANT-B-77',$2)`, [wpKg, wpPlanner]);
  await db.query("COMMIT");
  await page.evaluate(() => localStorage.clear());
  await inloggen("planner1");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByRole("heading", { name: "Productieorders en werkuitgifte" }).waitFor();
  const orderHeading = (code) => page.locator(".order-card:visible h2", { hasText: code });
  const orderCounter = page.locator(".mes-kaart-structuur p.sub[aria-live]");
  await orderHeading("PO-2027-9901").waitFor();
  check("W46-01-A alle producten: beide orders zichtbaar", (await page.locator(".order-card:visible").count()) === 2 && (await orderCounter.innerText()).startsWith("2 van 2 orders"), await orderCounter.innerText());
  check("W46-01-A lots en batches van een nog niet geopende order zijn ingeklapt", (await page.locator(".order-card", { hasText: "PO-2027-9901" }).locator("details.order-lots[open]").count()) === 0);
  await page.locator("#product-keuze option[value='PRD-B']").waitFor({ state: "attached" });
  await page.selectOption("#product-keuze", "PRD-B");
  await orderHeading("PO-2027-9901").waitFor();
  await shot("09b-orders-per-product", false);
  check("W46-01-A productkeuze PRD-B toont alleen de order van PRD-B", (await page.locator(".order-card:visible").count()) === 1 && (await orderCounter.innerText()).includes("van PRD-B"), await orderCounter.innerText());
  const newOrderForm = page.locator("details", { hasText: "Nieuwe productieorder" });
  await newOrderForm.locator("summary").click();
  check("W46-01-A productkeuze geldt ook voor een nieuwe order", (await newOrderForm.getByLabel("Product").locator("option:checked").innerText()).startsWith("PRD-B"));
  await newOrderForm.locator("summary").click();
  await page.reload();
  await page.getByRole("heading", { name: "Productieorders en werkuitgifte" }).waitFor();
  await orderHeading("PO-2027-9901").waitFor();
  check("W46-01-A productkeuze onthouden na herladen", (await page.locator("#product-keuze").inputValue()) === "PRD-B" && (await page.locator(".order-card:visible").count()) === 1);
  await page.selectOption("#product-keuze", "");
  await page.getByLabel("Zoeken").fill(vrij.batchnummer.toLowerCase());
  const found = page.locator(".order-card:visible");
  await found.locator("tr", { hasText: vrij.batchnummer }).waitFor();
  check("W46-01-A zoeken op batchnummer toont de order en klapt lots open", (await found.count()) === 1 && (await found.locator("h2").innerText()).includes("PRD-A"));
  await page.getByLabel("Zoeken").fill("klant-b-77");
  await orderHeading("PO-2027-9901").waitFor();
  check("W46-01-A zoeken op externe referentie", (await page.locator(".order-card:visible").count()) === 1);
  await page.getByLabel("Zoeken").fill("");
  await page.getByLabel("Status").selectOption({ label: "Concept" });
  await orderHeading("PO-2027-9901").waitFor();
  check("W46-01-A status Concept verbergt de order die vrij is voor planning", (await page.locator(".order-card:visible").count()) === 1);
  await page.getByLabel("Status").selectOption({ label: "Vrij voor planning" });
  await orderHeading("PRD-A").waitFor();
  check("W46-01-A status Vrij voor planning", (await page.locator(".order-card:visible").count()) === 1 && (await orderHeading("PO-2027-9901").count()) === 0);
  // Een gekozen batch blijft gekozen als de filter hem verbergt.
  await page.getByLabel("Status").selectOption({ label: "Open (concept en vrij voor planning)" });
  const lotsA = page.locator(".order-card:visible", { hasText: "PRD-A" }).locator("details.order-lots");
  if (await lotsA.evaluate((d) => !d.open)) await lotsA.locator("> summary").click();
  await page.locator("tr", { hasText: vrij.batchnummer }).getByRole("checkbox").check();
  await page.selectOption("#product-keuze", "PRD-B");
  await orderHeading("PO-2027-9901").waitFor();
  check("W46-01-A gekozen batch blijft gekozen als het filter hem verbergt", (await orderCounter.innerText()).includes("1 batch gekozen voor uitgifte"), await orderCounter.innerText());
  await page.selectOption("#product-keuze", "");
  check("W46-01-A vinkje staat er nog na terugwisselen", await page.locator("tr", { hasText: vrij.batchnummer }).getByRole("checkbox").isChecked());
  await page.locator("tr", { hasText: vrij.batchnummer }).getByRole("checkbox").uncheck();
  await page.evaluate(() => localStorage.removeItem("portaal.product"));
  await db.query("BEGIN");
  await db.query("SET LOCAL session_replication_role = replica");
  await q("DELETE FROM fabriek.production_order WHERE code='PO-2027-9901'");
  await db.query("COMMIT");

  console.log("\nVan planning via collectieve hervrijgave naar batchstart in het invoerscherm (F5-119-I)");
  // Lokale tijd in de fabriek; begin een uur terug, zodat de batch vandaag (of rond middernacht gisteren) klaarstaat.
  const lokaal = (d) => new Intl.DateTimeFormat("sv-SE", { timeZone: "Europe/Amsterdam", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" }).format(d).replace(" ", "T");
  await page.evaluate(() => localStorage.clear());
  await inloggen("planner1");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByRole("heading", { name: "Productieorders en werkuitgifte" }).waitFor();
  const lotBlok2 = page.locator(".mes-kaart-uitvoering", { hasText: /^Lot WR-/ }).first();
  await lotBlok2.locator("tr", { hasText: vrij.batchnummer }).waitFor();
  const batchForm2 = lotBlok2.locator("details", { hasText: "Batch toevoegen" });
  await batchForm2.locator("summary").click();
  await batchForm2.getByLabel("Receptrevisie").locator("option", { hasText: "WV-RECEPT" }).waitFor({ state: "attached" });
  await batchForm2.getByLabel("Receptrevisie").selectOption({ index: 1 });
  await batchForm2.getByLabel("Hoeveelheid").fill("1000");
  await batchForm2.getByLabel(/^Begin/).fill(lokaal(new Date(Date.now() - 3600e3)));
  await batchForm2.getByLabel(/^Eind/).fill(lokaal(new Date(Date.now() + 7 * 3600e3)));
  await batchForm2.getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Batch gepland" }).waitFor();
  await page.locator("tr", { hasText: "Nog geen nummer" }).first().waitFor();

  await page.evaluate(() => localStorage.clear());
  await inloggen("ploegleider1");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByRole("heading", { name: "Productieorders en werkuitgifte" }).waitFor();
  await page.locator("tr", { hasText: "Nog geen nummer" }).first().getByRole("checkbox").check();
  await page.locator("tr", { hasText: vrij.batchnummer }).first().getByRole("checkbox").check();
  await page.getByRole("button", { name: "Gekozen batches controleren" }).click();
  await page.locator(".werkvrijgave-controle", { hasText: "Klaar voor uitgifte – bevestiging nodig" }).waitFor();
  await page.getByRole("button", { name: /^Bevestig uitgifte van 2/ }).click();
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Werk uitgeven" }).click();
  await page.locator("#melding", { hasText: /Uitgegeven: B-\d{4}-\d{4}/ }).waitFor();
  const vrij2 = await q(`SELECT j.code,b.batchnummer,b.geplande_dag::text AS dag,j.status,
                                (SELECT count(*)::int FROM fabriek.job_dispatch d WHERE d.job_order_id=j.id) AS vrijgaven
                           FROM fabriek.job_order j JOIN fabriek.batch b ON b.id=j.batch_id ORDER BY j.planned_start`);
  const vandaag = vrij2.find((r) => r.batchnummer !== vrij.batchnummer);
  const later = vrij2.find((r) => r.batchnummer === vrij.batchnummer);
  check("Collectieve vrijgave: twee batches, beide vrijgegeven", vrij2.length === 2 && vrij2.every((r) => r.status === "dispatched"), JSON.stringify(vrij2));
  check("Hervrijgave behoudt het batchnummer (tweede vrijgave op dezelfde batch)", later?.vrijgaven === 2, JSON.stringify(later));
  check("Nieuwe batch krijgt een eigen, ander batchnummer", vandaag && /^B-\d{4}-\d{4}$/.test(vandaag.batchnummer) && vandaag.vrijgaven === 1, JSON.stringify(vandaag));
  const [{ n: eenVerzoek }] = await q("SELECT count(*)::int AS n FROM fabriek.work_release_request_item i JOIN fabriek.work_release_request r ON r.id=i.request_id WHERE cardinality(r.job_order_ids)=2 AND i.outcome='released'");
  check("Eén bevestiging, uitkomst per batch vastgelegd", eenVerzoek === 2);

  await page.evaluate(() => localStorage.clear());
  await page.goto(`${BASIS}/invoer/`);
  await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
  await page.getByRole("button", { name: /^PC-01/ }).click();
  await page.getByLabel("Gebruikersnaam").fill("operator.a");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.locator(".tegel", { hasText: "Process Step 1" }).first().click();
  await page.getByRole("heading", { name: "Process Step 1" }).waitFor();
  const klaarRij = page.locator(".rij", { hasText: vandaag.batchnummer });
  await klaarRij.waitFor();

  // #157: zonder eenduidige receptfase per batch geen Start, wel "Blokkade melden". Fictief en tijdelijk: het
  // uitvoeringsniveau van de receptstap van deze batch wordt als eigenaar leeggemaakt en daarna hersteld.
  const setBlockLevel = async (level) => {
    await db.query("BEGIN"); await db.query("SET LOCAL session_replication_role = replica");
    await q(`UPDATE fabriek.control_recipe_step s SET execution_level=$2 FROM fabriek.batch b
              WHERE b.batchnummer=$1 AND s.revision_id=fabriek.control_recipe_current_revision(b.id) AND s.processtap_id IS NOT NULL`, [vandaag.batchnummer, level]);
    await db.query("COMMIT");
  };
  await setBlockLevel(null);
  await page.reload();
  const blockRow = page.locator(".rij", { hasText: vandaag.batchnummer });
  await blockRow.getByRole("button", { name: "Blokkade melden" }).waitFor();
  check("#157 invoerscherm: geen Start bij een blokkade door de receptinstellingen, wel Blokkade melden",
    (await blockRow.getByRole("button", { name: "Start" }).count()) === 0 && (await blockRow.innerText()).includes("Geen eenduidige batchtoepassing"));
  await blockRow.getByRole("button", { name: "Blokkade melden" }).click();
  const reportDialog = page.locator("dialog[open]");
  await reportDialog.getByRole("heading", { name: "Blokkade melden" }).waitFor();
  await reportDialog.getByLabel(/^Toelichting/).fill("Fictief: geen Start op PC-01");
  const reportResponse = page.waitForResponse((r) => r.url().endsWith("/start-blocks") && r.request().method() === "POST");
  await reportDialog.getByRole("button", { name: "Melden" }).click();
  const reportBody = await (await reportResponse).json();
  check("#157 operator meldt de blokkade; database herkent een blokkade door instellingen zonder uitwijk voor de operator",
    reportBody.configuration_block === true && reportBody.paper_fallback_allowed === false, JSON.stringify(reportBody));
  await page.getByText(/Blokkade gemeld\. Dit komt door de receptinstellingen/).waitFor();
  const [reported] = await q(`SELECT r.reason_code, g.gebruikersnaam AS door, r.detail FROM fabriek.start_block_report r
                                JOIN fabriek.batch b ON b.id=r.batch_id JOIN fabriek.gebruiker g ON g.id=r.reported_by WHERE b.batchnummer=$1`, [vandaag.batchnummer]);
  check("#157 melding persoonlijk vastgelegd", reported?.reason_code === "application_ambiguous" && reported?.door === "operator.a" && reported?.detail === "Fictief: geen Start op PC-01", JSON.stringify(reported));
  await setBlockLevel("batch");
  await page.reload();
  await page.locator(".rij", { hasText: vandaag.batchnummer }).getByRole("button", { name: "Start" }).waitFor();
  check("Invoerscherm: vrijgegeven batch van vandaag staat klaar met het toegekende nummer", (await klaarRij.getByRole("button", { name: "Start" }).count()) === 1);
  check("Invoerscherm: vrijgegeven batch voor een latere dag staat nog niet klaar", (await page.locator(".rij", { hasText: vrij.batchnummer }).count()) === 0);
  await shot("11-invoer-vrijgegeven-batch");
  const startAntwoord = page.waitForResponse((r) => r.url().endsWith("/registraties") && r.request().method() === "POST");
  await klaarRij.getByRole("button", { name: "Start" }).click();
  check("Operator start de vrijgegeven batch (API 201)", (await startAntwoord).status() === 201);
  await page.getByRole("heading", { name: vandaag.batchnummer }).waitFor();
  const [start] = await q(`SELECT b.status AS batch,j.status AS job,g.gebruikersnaam AS door FROM fabriek.job_order j JOIN fabriek.batch b ON b.id=j.batch_id
                             JOIN fabriek.job_order_status_history h ON h.job_order_id=j.id AND h.to_status='in_execution'
                             JOIN fabriek.gebruiker g ON g.id=h.changed_by WHERE b.batchnummer=$1`, [vandaag.batchnummer]);
  check("Start: batch in productie, job in uitvoering, persoonlijk vastgelegd op de operator", start && start.batch === "in_productie" && start.job === "in_execution" && start.door === "operator.a", JSON.stringify(start));
  const [crStart] = await q(`SELECT array_agg(r.baseline ORDER BY r.revision) AS baselines,
                               (SELECT r2.baseline FROM fabriek.control_recipe_execution_link l JOIN fabriek.control_recipe_revision r2 ON r2.id=l.revision_id
                                  JOIN fabriek.stapregistratie s ON s.id=l.stapregistratie_id WHERE s.batch_id=c.batch_id LIMIT 1) AS gekoppeld
                               FROM fabriek.control_recipe c JOIN fabriek.control_recipe_revision r ON r.control_recipe_id=c.id
                               JOIN fabriek.batch b ON b.id=c.batch_id WHERE b.batchnummer=$1 GROUP BY c.batch_id`, [vandaag.batchnummer]);
  check("Start via het invoerscherm legt de startbaseline vast en koppelt de registratie (D124/C1)",
    crStart && crStart.baselines.join(",") === "release,start" && crStart.gekoppeld === "start", JSON.stringify(crStart));

  await page.evaluate(() => localStorage.clear());
  await inloggen("ploegleider1");
  await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
  await page.getByRole("heading", { name: "Productieorders en werkuitgifte" }).waitFor();
  const lopendRij = page.locator("tr", { hasText: vandaag.batchnummer }).first();
  await lopendRij.locator(".label", { hasText: "In uitvoering" }).waitFor();
  check("Gestart werk: geen intrekken of annuleren meer in de planning",
    (await lopendRij.getByRole("button", { name: "Intrekken" }).count()) === 0 && (await lopendRij.getByRole("button", { name: /^Annuleren/ }).count()) === 0);

  console.log("\nWijziging van een gestarte Control Recipe (#120.6, D124/C7)");
  // Eigenaarfixture: vrijgegeven recept met receptfasen in PS1 en PS2 en een procesgrens in PS2.
  const [s1, s2] = await q("SELECT s.id,s.code,s.naam FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 2", [wpProduct]);
  await db.query("BEGIN");
  const [{ id: crVeld }] = await q("INSERT INTO fabriek.veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen) VALUES ($1,'WZ-DRUK','Druk','procesparameter','bar',(SELECT coalesce(max(volgnummer),0)+1 FROM fabriek.veld WHERE processtap_id=$1),1) RETURNING id", [s2.id]);
  await db.query("SET LOCAL session_replication_role = replica");
  const [{ id: wzRec }] = await q("INSERT INTO fabriek.master_recipe(product_id,code,created_by) VALUES ($1,'WZ-RECEPT',$2) RETURNING id", [wpProduct, wpPlanner]);
  const [{ id: wzVer }] = await q("INSERT INTO fabriek.master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES ($1,1,'Fictief',$2,'released') RETURNING id", [wzRec, wpPlanner]);
  const el = async (parent, kind, code, pos, pk) => (await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,$3,$4,$5,$5,$6) RETURNING id", [wzVer, parent, pk, kind, code, pos]))[0].id;
  const wzRoot = await el(null, "procedure", "P", 1, null), wzUp = await el(wzRoot, "unit_procedure", "UP", 1, "procedure"), wzOp = await el(wzUp, "operation", "OP", 1, "unit_procedure");
  const wzPh = [await el(wzOp, "phase", "PH1", 1, "operation"), await el(wzOp, "phase", "PH2", 2, "operation")];
  // Zoals de persoonlijke API (0195): het uitvoeringsniveau komt uit de processtap.
  for (const [i, st] of [s1, s2].entries()) await q("INSERT INTO fabriek.recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) VALUES ($1,$2,$3,$4,$5,(SELECT niveau FROM fabriek.processtap WHERE id=$3))", [wzVer, wzPh[i], st.id, st.code, st.naam]);
  await q("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2)", [wzVer, wpKg]);
  await q("INSERT INTO fabriek.recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES ($1,4,false)", [wzVer]);
  const [{ id: wzPar }] = await q("INSERT INTO fabriek.recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES ($1,$2,'DRUK','Druk','decimal','bar','per batch',true,'productie',false) RETURNING id", [wzVer, wzPh[1]]);
  await q("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES ($1,$2,'decimal','process_limit',70,90,'fixed')", [wzVer, wzPar]);
  await q(`INSERT INTO fabriek.recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
           SELECT $1,$2,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM fabriek.veld f WHERE f.id=$3`, [wzVer, wzPar, crVeld]);
  // #120.7: optionele parameter in PS1 met doelwaarde en procesgrens, voor het invoerscherm.
  const [{ id: wzVeld1 }] = await q("INSERT INTO fabriek.veld(processtap_id,code,naam,soort,eenheid,volgnummer,decimalen,verplicht) VALUES ($1,'WZ-TEMP','Temperatuur','procesparameter','°C',(SELECT coalesce(max(volgnummer),0)+1 FROM fabriek.veld WHERE processtap_id=$1),1,false) RETURNING id", [s1.id]);
  const [{ id: wzPar1 }] = await q("INSERT INTO fabriek.recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical) VALUES ($1,$2,'TEMP','Temperatuur','decimal','°C','per batch',false,'productie',false) RETURNING id", [wzVer, wzPh[0]]);
  await q("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES ($1,$2,'decimal','target',65,'fixed')", [wzVer, wzPar1]);
  await q("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES ($1,$2,'decimal','process_limit',60,70,'fixed')", [wzVer, wzPar1]);
  await q(`INSERT INTO fabriek.recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort,veld_eenheid,veld_decimalen)
           SELECT $1,$2,f.id,f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen FROM fabriek.veld f WHERE f.id=$3`, [wzVer, wzPar1, wzVeld1]);
  // #149: vooraf goedgekeurde keuze voor TEMP (PS1) en een aanpasbare instructie in PH2.
  await q("INSERT INTO fabriek.recipe_execution_option(recipe_version_id,parameter_id,code,name,target_value,process_lower,process_upper) VALUES ($1,$2,'WARM','Warm mengen',68,63,72)", [wzVer, wzPar1]);
  const [{ id: wzIns }] = await q("INSERT INTO fabriek.recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES ($1,$2,'I2',1,'Fictief: matrijs voorverwarmen',false) RETURNING id", [wzVer, wzPh[1]]);
  await q("INSERT INTO fabriek.recipe_instruction_adjustment(recipe_version_id,instruction_id) VALUES ($1,$2)", [wzVer, wzIns]);
  // #121: bevestigingsplichtige instructie in PH1 (invoerscherm).
  await q("INSERT INTO fabriek.recipe_instruction(recipe_version_id,procedural_element_id,code,position,instruction_text,confirmation_required) VALUES ($1,$2,'I1',1,'Fictief: weegschaal nulstellen',true)", [wzVer, wzPh[0]]);
  const [{ id: wzRel }] = await q("INSERT INTO fabriek.recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES ($1,$2,gen_random_uuid(),'2026-01-01T00:00:00Z','2026-01-01T00:00:00Z',$3,'Fictief') RETURNING id", [wzRec, wzVer, wpPlanner]);
  await db.query("COMMIT");
  // Planning, vrijgave en start via de echte API (persoonlijke transacties).
  const apiToken = async (naam, pc) => (await (await fetch(BASIS + "/auth/login", { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ gebruikersnaam: naam, wachtwoord: "demo", ...(pc ? { pc } : {}) }) })).json()).token;
  const apiCall = async (token, method, pad, body) => {
    const r = await fetch(BASIS + pad, { method, headers: { authorization: "Bearer " + token, ...(body ? { "content-type": "application/json" } : {}) }, body: body ? JSON.stringify(body) : undefined });
    const data = await r.json().catch(() => null);
    if (!r.ok) throw new Error(`${method} ${pad} ${r.status} ${JSON.stringify(data)}`);
    return data;
  };
  const tPl = await apiToken("planner1"), tSv = await apiToken("ploegleider1"), tOp = await apiToken("operator.a", "PC-01");
  const wzOrder = await apiCall(tPl, "POST", "/work-planning/orders", { product_id: wpProduct, requested_quantity: "1000", measurement_unit_id: wpKg, due_at: "2027-06-30T04:00:00Z", priority: 5, external_reference: null, description: "" });
  await apiCall(tPl, "POST", `/work-planning/orders/${wzOrder.id}/release`, { expected_change_no: 0 });
  const wzLot = await apiCall(tPl, "POST", "/work-planning/requests", { production_order_id: wzOrder.id, hierarchy_id: wpHal, norm_recipe_release_id: wzRel, nominal_batch_count: 4, description: "Lot" });
  const wzJob = await apiCall(tPl, "POST", "/work-planning/jobs", { work_request_id: wzLot.id, recipe_release_id: wzRel, planned_quantity: "1000", measurement_unit_id: wpKg,
    planned_start: new Date(Date.now() - 3600e3).toISOString(), planned_end: new Date(Date.now() + 7 * 3600e3).toISOString(), sequence: 1 });
  const wzVrij = await apiCall(tSv, "POST", "/work-planning/releases", { request_id: crypto.randomUUID(), job_order_ids: [wzJob.id], expected_released_ids: [wzJob.id], rush: false, reason: null, valid_until: null, password: "demo" });
  const wzNr = wzVrij.items[0].batchnummer;
  const wzReg = await apiCall(tOp, "POST", "/registraties", { stapcode: s1.code, batchnummer: wzNr });

  await page.evaluate(() => localStorage.clear());
  await inloggen("ploegleider1");
  await page.goto(`${BASIS}/portaal/#/productie/receptwijzigingen`);
  await page.getByRole("heading", { name: "Wijzigingen Control Recipe" }).waitFor();
  const batchKnop = page.getByRole("button", { name: new RegExp("^" + wzNr) });
  await batchKnop.waitFor();
  check("Ploegleider ziet de gestarte batch met revisie 2 (startbaseline)", (await batchKnop.innerText()).includes("revisie 2"));
  await batchKnop.click();
  const ctxBlok = page.locator("#wijziging-context");
  await ctxBlok.getByRole("heading", { name: `CR-${wzNr} · actuele revisie 2` }).waitFor();
  const drukRij = ctxBlok.locator("tr", { hasText: "DRUK · Procesgrens" });
  check("Context toont huidige grens, klasse 3 en goedkeuring door Process Engineering",
    (await drukRij.innerText()).includes("70 tot 90 bar") && (await drukRij.innerText()).includes("Process Engineering"));
  await drukRij.getByRole("button", { name: "Wijzigen" }).click();
  await dialoog().getByLabel(/^Nieuwe ondergrens/).fill("72");
  await dialoog().getByLabel(/^Nieuwe bovengrens/).fill("88,5");
  await dialoog().getByLabel("Klasse van de wijziging").selectOption("4");
  await dialoog().getByLabel("Reden").fill("Fictief: te hoge druk bij nieuwe matrijs");
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Aanvragen" }).click();
  await page.locator("#melding", { hasText: "Classificatie wijkt af" }).waitFor();
  check("Verkeerde klasse geweigerd door de database; niets aangevraagd",
    (await q("SELECT count(*)::int AS n FROM fabriek.control_recipe_change"))[0].n === 0);
  await drukRij.getByRole("button", { name: "Wijzigen" }).click();
  await dialoog().getByLabel(/^Nieuwe ondergrens/).fill("72");
  await dialoog().getByLabel(/^Nieuwe bovengrens/).fill("88,5");
  await dialoog().getByLabel("Reden").fill("Fictief: te hoge druk bij nieuwe matrijs");
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Aanvragen" }).click();
  await page.locator("#melding", { hasText: "Wijziging aangevraagd" }).waitFor();
  const aanvraagKaart = page.locator(".receptwijziging", { hasText: wzNr });
  await aanvraagKaart.waitFor();
  check("Aanvraag toont oude en nieuwe waarde met eenheid, klasse en processtap",
    /Van 70 tot 90 bar naar 72 tot 88.5 bar/.test((await aanvraagKaart.innerText()).replace(/\s+/g, " ")) && (await aanvraagKaart.innerText()).includes("klasse 3")
    && (await aanvraagKaart.innerText()).includes("processtap " + s2.code));
  check("Aanvrager ziet geen goedkeurknop op de eigen aanvraag", (await aanvraagKaart.getByRole("button", { name: /^Goedkeuren/ }).count()) === 0);
  await shot("12-receptwijziging-aanvraag");

  await page.evaluate(() => localStorage.clear());
  await page.goto(`${BASIS}/portaal/#/login`);
  await page.getByLabel("Gebruikersnaam").fill("mes.eng.approver");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.locator(".starttegel").first().waitFor();
  await page.goto(`${BASIS}/portaal/#/engineering/receptwijzigingen`);
  await page.getByRole("heading", { name: "Wijzigingen Control Recipe" }).waitFor();
  const teBeoordelen = page.locator(".receptwijziging", { hasText: wzNr });
  await teBeoordelen.waitFor();
  check("Engineering Approver ziet geen aanvraagbare batches", (await page.getByRole("heading", { name: "Gestarte batches" }).count()) === 0);
  await teBeoordelen.getByRole("button", { name: "Goedkeuren (Process Engineering)" }).click();
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Goedkeuren" }).click();
  await page.locator("#melding", { hasText: "Geactiveerd: nieuwe revisie 3" }).waitFor();
  const [wz] = await q(`SELECT array_agg(r.baseline ORDER BY r.revision) AS baselines,
      (SELECT l.lower_value::text||'-'||l.upper_value::text FROM fabriek.control_recipe_parameter_limit l JOIN fabriek.control_recipe_parameter p ON p.id=l.parameter_id
        JOIN fabriek.control_recipe_revision r3 ON r3.id=p.revision_id WHERE r3.control_recipe_id=c.id AND r3.baseline='change' AND p.code='DRUK') AS grens,
      (SELECT lower_value::text FROM fabriek.recipe_parameter_limit WHERE parameter_id=$2) AS mbr
    FROM fabriek.control_recipe c JOIN fabriek.control_recipe_revision r ON r.control_recipe_id=c.id JOIN fabriek.batch b ON b.id=c.batch_id
    WHERE b.batchnummer=$1 GROUP BY c.id`, [wzNr, wzPar]);
  check("Goedkeuring activeert een nieuwe revisie; baselines blijven, Master Recipe ongewijzigd",
    wz && wz.baselines.join(",") === "release,start,change" && wz.grens === "72-88.5" && wz.mbr === "70", JSON.stringify(wz));
  await page.getByRole("button", { name: "Ook gesloten tonen" }).click();
  await page.locator(".receptwijziging", { hasText: "Geactiveerd" }).waitFor();
  check("Historie toont de geactiveerde aanvraag met besluit en nieuwe revisie",
    (await page.locator(".receptwijziging", { hasText: wzNr }).innerText()).includes("nieuwe revisie 3"));

  console.log("\nInvoerscherm met Control Recipe-waarden (#120.7, D124/C2)");
  await page.evaluate(() => localStorage.clear());
  await page.goto(`${BASIS}/invoer/`);
  await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
  await page.getByRole("button", { name: /^PC-01/ }).click();
  await page.getByLabel("Gebruikersnaam").fill("operator.a");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.goto(`${BASIS}/invoer/#/reg/${wzReg.id}`);
  const crKop = page.locator(".control-recipe");
  await crKop.waitFor();
  check("Invoerscherm toont de geldende en de actuele Control Recipe-revisie",
    (await crKop.innerText()) === `Control Recipe CR-${wzNr} · revisie 2 · actuele revisie 3`, await crKop.innerText());
  const tempRij = page.locator(".veld", { hasText: "WZ-TEMP" });
  check("Veld toont receptwaarden apart: doelwaarde en procesgrens uit de Control Recipe",
    (await tempRij.locator(".veld-grens").first().innerText()).includes("Recept: doel 65,0 °C, procesgrens 60,0 tot 70,0 °C"), await tempRij.locator(".veld-grens").first().innerText());
  await tempRij.getByLabel(/^Instelling/).fill("65");
  await tempRij.getByLabel(/^Gemeten/).fill("75");
  await tempRij.locator(".label", { hasText: "Buiten grens" }).waitFor();
  check("Markering tijdens het typen volgt de receptgrens", true);
  const opslaanAntwoord = page.waitForResponse((r) => r.url().includes(`/registraties/${wzReg.id}/waarden`) && r.request().method() === "POST");
  await page.getByRole("button", { name: "Opslaan", exact: true }).click();
  await dialoog().getByRole("heading", { name: "Klopt dit?" }).waitFor();
  check("Bevestiging toont de afwijking tegen de receptgrens", (await dialoog().innerText()).includes("Buiten grens"));
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  check("Meting opgeslagen (API)", (await opslaanAntwoord).status() < 300);
  const [meting] = await q(`SELECT w.setting::text,w.gemeten::text,w.markering,w.grens_max::text,m.target_value::text AS doel,r.revision
      FROM fabriek.waarde w JOIN fabriek.control_recipe_measurement m ON m.waarde_id=w.id JOIN fabriek.control_recipe_revision r ON r.id=m.revision_id
      JOIN fabriek.veld v ON v.id=w.veld_id WHERE w.stapregistratie_id=$1 AND v.code='WZ-TEMP'`, [wzReg.id]);
  check("Database: meting met receptgrens en vastgelegde receptwaarden van de geldende revisie",
    meting && meting.setting === "65" && meting.gemeten === "75" && meting.markering === "buiten_grens" && meting.grens_max === "70" && meting.doel === "65" && meting.revision === 2, JSON.stringify(meting));
  await shot("13-invoer-control-recipe");

  console.log("\nUitvoeringskeuze en aanpasbare instructie (#149, C7 klasse 1 en 2)");
  const wzJob2 = await apiCall(tPl, "POST", "/work-planning/jobs", { work_request_id: wzLot.id, recipe_release_id: wzRel, planned_quantity: "1000", measurement_unit_id: wpKg,
    planned_start: new Date(Date.now() - 3600e3).toISOString(), planned_end: new Date(Date.now() + 7 * 3600e3).toISOString(), sequence: 2 });
  const wzVrij2 = await apiCall(tSv, "POST", "/work-planning/releases", { request_id: crypto.randomUUID(), job_order_ids: [wzJob2.id], expected_released_ids: [wzJob2.id], rush: false, reason: null, valid_until: null, password: "demo" });
  const wzNr2 = wzVrij2.items[0].batchnummer;
  await page.goto(`${BASIS}/invoer/#/stap/${encodeURIComponent(s1.code)}`);
  const keuzeRij = page.locator("li.rij", { hasText: wzNr2 });
  await keuzeRij.getByRole("button", { name: "Uitvoeringskeuze" }).waitFor();
  check("Batch die nog moet starten toont de knop Uitvoeringskeuze", (await page.locator("li.rij", { hasText: wzNr }).getByRole("button", { name: "Uitvoeringskeuze" }).count()) === 0);
  await keuzeRij.getByRole("button", { name: "Uitvoeringskeuze" }).click();
  check("Keuze toont alleen vooraf goedgekeurde opties met waarden",
    (await dialoog().getByLabel(/^Temperatuur \(TEMP\)/).innerText()).includes("Warm mengen: doel 68 · procesgrens 63 tot 72 °C"), await dialoog().getByLabel(/^Temperatuur \(TEMP\)/).innerText());
  await dialoog().getByLabel(/^Temperatuur \(TEMP\)/).selectOption("WARM");
  await dialoog().getByLabel(/^Opmerking/).fill("Fictief: koude grondstof");
  await dialoog().getByRole("button", { name: "Keuze vastleggen" }).click();
  await page.locator("#melding", { hasText: "Keuze vastgelegd" }).waitFor();
  await page.locator("li.rij", { hasText: wzNr2 }).locator(".label", { hasText: "Keuze TEMP: Warm mengen" }).waitFor();
  const [k1] = await q(`SELECT c.change_class,c.status,c.reason,g.gebruikersnaam,
      (SELECT l.target_value::text FROM fabriek.control_recipe_parameter_limit l JOIN fabriek.control_recipe_parameter p ON p.id=l.parameter_id
        WHERE p.revision_id=fabriek.control_recipe_current_revision(c.batch_id) AND p.code='TEMP' AND l.category='target') AS doel
    FROM fabriek.control_recipe_change c JOIN fabriek.batch b ON b.id=c.batch_id JOIN fabriek.gebruiker g ON g.id=c.requested_by WHERE b.batchnummer=$1`, [wzNr2]);
  check("Database: klasse 1 direct actief op naam van de operator, doelwaarde uit de keuze",
    k1 && k1.change_class === 1 && k1.status === "activated" && k1.gebruikersnaam === "operator.a" && k1.doel === "68" && k1.reason.includes("koude grondstof"), JSON.stringify(k1));
  await shot("14-invoer-uitvoeringskeuze");

  await page.evaluate(() => localStorage.clear());
  await inloggen("ploegleider1");
  await page.goto(`${BASIS}/portaal/#/productie/receptwijzigingen`);
  await page.getByRole("heading", { name: "Wijzigingen Control Recipe" }).waitFor();
  await page.getByRole("button", { name: new RegExp("^" + wzNr) }).click();
  await ctxBlok.getByRole("heading", { name: `CR-${wzNr} · actuele revisie 3` }).waitFor();
  const insRij = ctxBlok.locator("tr", { hasText: "I2 · instructietekst" });
  check("Aanpasbare instructie als klasse 2 zonder goedkeuring", (await insRij.innerText()).includes("Geen (recept staat het toe)") && (await insRij.innerText()).includes("Fictief: matrijs voorverwarmen"));
  await insRij.getByRole("button", { name: "Wijzigen" }).click();
  check("Dialoog toont de huidige instructietekst", (await dialoog().getByLabel("Nieuwe instructietekst").inputValue()) === "Fictief: matrijs voorverwarmen");
  await dialoog().getByLabel("Nieuwe instructietekst").fill("Fictief: matrijs 10 minuten voorverwarmen");
  await dialoog().getByLabel("Reden").fill("Fictief: verduidelijking na overdracht");
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Aanvragen" }).click();
  await page.locator("#melding", { hasText: "Aangepast: nieuwe revisie 4" }).waitFor();
  const [k2] = await q(`SELECT (SELECT i->>'text' FROM jsonb_array_elements(r.instructions) i WHERE i->>'code'='I2') AS tekst, r.baseline,
      (SELECT instruction_text FROM fabriek.recipe_instruction WHERE id=$2) AS mbr
    FROM fabriek.control_recipe_revision r JOIN fabriek.control_recipe c ON c.id=r.control_recipe_id JOIN fabriek.batch b ON b.id=c.batch_id
    WHERE b.batchnummer=$1 AND r.revision=4`, [wzNr, wzIns]);
  check("Database: nieuwe revisie met aangepaste instructie; Master Recipe ongewijzigd",
    k2 && k2.tekst === "Fictief: matrijs 10 minuten voorverwarmen" && k2.baseline === "change" && k2.mbr === "Fictief: matrijs voorverwarmen", JSON.stringify(k2));

  console.log("\nInstructies bevestigen en batch vasthouden (#121, D128)");
  await page.evaluate(() => localStorage.clear());
  await page.goto(`${BASIS}/invoer/`);
  await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
  await page.getByRole("button", { name: /^PC-01/ }).click();
  await page.getByLabel("Gebruikersnaam").fill("operator.a");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.goto(`${BASIS}/invoer/#/reg/${wzReg.id}`);
  const instr = page.locator(".instructie", { hasText: "Fictief: weegschaal nulstellen" });
  await instr.waitFor();
  check("Invoerscherm toont de instructie van de receptfase met bevestigingsknop", (await instr.getByRole("button", { name: "Gelezen en uitgevoerd" }).count()) === 1);
  const bevAntwoord = page.waitForResponse((r) => r.url().includes(`/registraties/${wzReg.id}/instructies`) && r.request().method() === "POST");
  await instr.getByRole("button", { name: "Gelezen en uitgevoerd" }).click();
  await page.locator("#melding", { hasText: "Instructie I1 bevestigd" }).waitFor();
  check("Bevestiging verstuurd (API)", (await bevAntwoord).status() === 200);
  await page.locator(".instructie", { hasText: "bevestigd door Operator A" }).waitFor();
  const [bv] = await q(`SELECT k.instruction_code,k.shown_text,g.gebruikersnaam FROM fabriek.control_recipe_instruction_confirmation k
      JOIN fabriek.gebruiker g ON g.id=k.confirmed_by WHERE k.stapregistratie_id=$1`, [wzReg.id]);
  check("Database: bevestiging met getoonde tekst op naam van de operator",
    bv && bv.instruction_code === "I1" && bv.shown_text === "Fictief: weegschaal nulstellen" && bv.gebruikersnaam === "operator.a", JSON.stringify(bv));
  await shot("15-invoer-instructie");

  await page.evaluate(() => localStorage.clear());
  await inloggen("ploegleider1");
  await page.goto(`${BASIS}/portaal/#/productie/uitvoering`);
  await page.getByRole("heading", { name: "Batchuitvoering" }).waitFor();
  const uitKaart = page.locator(`section[data-batch="${wzNr}"]`);
  await uitKaart.locator(".label", { hasText: "Actief" }).waitFor();
  check("Batchuitvoering toont de lopende batch met receptfasen", (await uitKaart.locator("tbody tr").count()) === 2);
  await uitKaart.getByRole("button", { name: "Vasthouden" }).click();
  await dialoog().getByLabel("Reden").fill("Fictief: lekkage controleren");
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Vasthouden" }).click();
  await page.locator("#melding", { hasText: `${wzNr} wordt vastgehouden` }).waitFor();
  await page.locator(`section[data-batch="${wzNr}"]`).locator(".label", { hasText: "Vastgehouden" }).waitFor();
  const [hold] = await q(`SELECT h.reason,g.gebruikersnaam,h.released_at FROM fabriek.batch_execution_hold h JOIN fabriek.batch b ON b.id=h.batch_id
      JOIN fabriek.gebruiker g ON g.id=h.held_by WHERE b.batchnummer=$1`, [wzNr]);
  check("Database: batch vastgehouden met reden op naam van de ploegleider",
    hold && hold.reason === "Fictief: lekkage controleren" && hold.gebruikersnaam === "ploegleider1" && hold.released_at === null, JSON.stringify(hold));
  await shot("16-batch-vastgehouden");
  await page.locator(`section[data-batch="${wzNr}"]`).getByRole("button", { name: "Vrijgeven" }).click();
  await dialoog().getByLabel("Reden").fill("Fictief: geen lekkage");
  await dialoog().getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await dialoog().getByRole("button", { name: "Vrijgeven", exact: true }).click();
  await page.locator("#melding", { hasText: `${wzNr} vrijgegeven` }).waitFor();
  await page.locator(`section[data-batch="${wzNr}"]`).locator(".label", { hasText: "Actief" }).waitFor();
  const [vrijH] = await q(`SELECT h.release_reason FROM fabriek.batch_execution_hold h JOIN fabriek.batch b ON b.id=h.batch_id WHERE b.batchnummer=$1`, [wzNr]);
  check("Database: vrijgegeven met reden", vrijH && vrijH.release_reason === "Fictief: geen lekkage", JSON.stringify(vrijH));

  console.log("\nOffline werkpakket: herladen zonder verbinding en toch starten (#122, D129)");
  await page.evaluate(() => localStorage.clear());
  await page.goto(`${BASIS}/invoer/`);
  await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
  await page.getByRole("button", { name: /^PC-01/ }).click();
  await page.getByLabel("Gebruikersnaam").fill("operator.a");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button", { name: "Inloggen" }).click();
  await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
  await page.goto(`${BASIS}/invoer/#/stap/${encodeURIComponent(s1.code)}`);
  await page.locator("li.rij", { hasText: wzNr2 }).waitFor();
  await page.locator(".werkpakket-geldig").waitFor();
  check("Stapscherm toont tot wanneer offline werken geldig is", /^Offline geldig tot /.test(await page.locator(".werkpakket-geldig").innerText()));
  await context.setOffline(true);
  await page.reload();
  await page.locator(".verbinding.uit").waitFor({ timeout: 8000 });
  await page.goto(`${BASIS}/invoer/#/stap/${encodeURIComponent(s1.code)}`);
  const offRij = page.locator("li.rij", { hasText: wzNr2 });
  await offRij.waitFor();
  check("Na herladen zonder verbinding staat de vrijgegeven batch uit het werkpakket klaar", (await offRij.getByRole("button", { name: "Start" }).count()) === 1);
  await offRij.getByRole("button", { name: "Start" }).click();
  await page.getByRole("heading", { name: wzNr2 }).waitFor();
  const offTemp = page.locator(".veld", { hasText: "WZ-TEMP" });
  check("Offline gestarte stap toont de receptwaarden uit het werkpakket (gekozen uitvoeringskeuze)",
    (await offTemp.locator(".veld-grens").first().innerText()).includes("Recept: doel 68,0 °C, procesgrens 63,0 tot 72,0 °C"), await offTemp.locator(".veld-grens").first().innerText());
  const offInstr = page.locator(".instructie", { hasText: "Fictief: weegschaal nulstellen" });
  await offInstr.getByRole("button", { name: "Gelezen en uitgevoerd" }).click();
  await page.locator(".instructie", { hasText: "nog niet verstuurd" }).waitFor();
  await shot("17-offline-werkpakket");
  await context.setOffline(false);
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 15000 });
  let offDb;
  for (let i = 0; i < 30 && !offDb?.n; i++) {
    [offDb] = await q(`SELECT count(k.id)::int AS n, max(r.status) AS status FROM fabriek.stapregistratie r JOIN fabriek.batch b ON b.id=r.batch_id
        LEFT JOIN fabriek.control_recipe_instruction_confirmation k ON k.stapregistratie_id=r.id WHERE b.batchnummer=$1 AND r.processtap_id=$2`, [wzNr2, s1.id]);
    if (!offDb?.n) await page.waitForTimeout(500);
  }
  check("Database: offline start en bevestiging na synchronisatie verwerkt", offDb && offDb.n === 1 && offDb.status === "open", JSON.stringify(offDb));

  console.log("\nKetenregressie: Bezetting batch met complexe regel en lot uit een work request (#148)");
  // Eigenaarfixture (fictieve stamgegevens en een vrijgegeven recept): lotnorm 3 met goedkeuring bij afwijking, één receptfase
  // in de eerste stap en een middelafhankelijke doelwaarde DOSIS = capaciteit van het enige toegewezen middel × 0,5 (#142).
  await db.query("BEGIN");
  const [{ id: kcDim0 }] = (await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,0,0,0,0,0,0)")).length
    ? await q("SELECT id FROM fabriek.quantity_dimension WHERE (length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp)=(0,0,0,0,0,0,0)")
    : await q("INSERT INTO fabriek.quantity_dimension(length_exp,mass_exp,time_exp,current_exp,temperature_exp,amount_exp,luminous_exp) VALUES (0,0,0,0,0,0,0) RETURNING id");
  const [{ id: kcKind1 }] = await q("INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics) VALUES ($1,'KC-EEN','Verhouding','ratio') RETURNING id", [kcDim0]);
  const [{ id: kcEen }] = await q("INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) VALUES ($1,'KC-1','1','Een') RETURNING id", [kcKind1]);
  for (const u of [wpKg, kcEen]) await q("INSERT INTO fabriek.measurement_unit_coherent_factor(unit_id,revision,factor_numerator,factor_denominator,source_reference,created_by) VALUES ($1,1,1,1,'Fictief',$2) ON CONFLICT DO NOTHING", [u, wpPlanner]);
  const [{ id: kcCls }] = await q("INSERT INTO fabriek.equipment_class(code,name) VALUES ('KC-PERS','Fictieve pers') RETURNING id");
  const [{ id: kcCap }] = await q("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('KC-CAP','Capaciteit',$1,$2) RETURNING id", [wpKind, wpKg]);
  for (const [code, cap] of [["KC-E1", 1600], ["KC-E2", 1200]]) {
    const [{ id: e }] = await q("INSERT INTO fabriek.equipment(code,name,hierarchy_id) VALUES ($1,'Fictieve pers',$2) RETURNING id", [code, wpHal]);
    await q("INSERT INTO fabriek.equipment_class_assignment(equipment_id,equipment_class_id) VALUES ($1,$2)", [e, kcCls]);
    const [{ id: c }] = await q("INSERT INTO fabriek.equipment_capability(equipment_id,property_definition_id) VALUES ($1,$2) RETURNING id", [e, kcCap]);
    await q("INSERT INTO fabriek.equipment_capability_revision(capability_id,revision,value,created_by,reason) VALUES ($1,1,$2,$3,'Fictief')", [c, cap, wpPlanner]);
  }
  await db.query("SET LOCAL session_replication_role = replica");
  const [{ id: kcRec }] = await q("INSERT INTO fabriek.master_recipe(product_id,code,created_by) VALUES ($1,'KC-RECEPT',$2) RETURNING id", [wpProduct, wpPlanner]);
  const [{ id: kcVer }] = await q("INSERT INTO fabriek.master_recipe_version(master_recipe_id,revision,name,created_by,lifecycle_status) VALUES ($1,1,'Fictief',$2,'released') RETURNING id", [kcRec, wpPlanner]);
  const kel = async (parent, kind, code, pk) => (await q("INSERT INTO fabriek.recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position) VALUES ($1,$2,$3,$4,$5,$5,1) RETURNING id", [kcVer, parent, pk, kind, code]))[0].id;
  const kcPh = await kel(await kel(await kel(await kel(null, "procedure", "P", null), "unit_procedure", "UP", "procedure"), "operation", "OP", "unit_procedure"), "phase", "PERSEN", "operation");
  await q("INSERT INTO fabriek.recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level) VALUES ($1,$2,$3,$4,$5,(SELECT niveau FROM fabriek.processtap WHERE id=$3))", [kcVer, kcPh, s1.id, s1.code, s1.naam]);
  await q("INSERT INTO fabriek.recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id) VALUES ($1,1000,'kg',$2)", [kcVer, wpKg]);
  await q("INSERT INTO fabriek.recipe_lot_rule(recipe_version_id,nominal_batch_count,deviation_approval_required) VALUES ($1,3,true)", [kcVer]);
  const [{ id: kcPar }] = await q("INSERT INTO fabriek.recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id) VALUES ($1,$2,'DOSIS','Dosis','decimal','kg','per batch',false,'productie',false,$3) RETURNING id", [kcVer, kcPh, wpKg]);
  const [{ id: kcDoel }] = await q("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,scaling) VALUES ($1,$2,'decimal','target',500,'fixed') RETURNING id", [kcVer, kcPar]);
  await q("INSERT INTO fabriek.recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,lower_value,upper_value,scaling) VALUES ($1,$2,'decimal','process_limit',0,900,'fixed')", [kcVer, kcPar]);
  await q("INSERT INTO fabriek.recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,description,required_count,equipment_class_id) VALUES ($1,$2,'PERS','KC-PERS','Pers',1,$3)", [kcVer, kcPh, kcCls]);
  const [{ id: kcRule }] = await q("INSERT INTO fabriek.recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability) VALUES ($1,'R-DOSIS','Fictief','equipment_dependent',$2,'Fictief','Fictief') RETURNING id", [kcVer, wpKg]);
  const [{ id: kcIn1 }] = await q("INSERT INTO fabriek.recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,unit_id,equipment_property,equipment_property_definition_id) VALUES ($1,$2,'CAP','equipment_property',$3,'KC-CAP',$4) RETURNING id", [kcVer, kcRule, wpKg, kcCap]);
  const [{ id: kcIn2 }] = await q("INSERT INTO fabriek.recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,unit_id,constant_value) VALUES ($1,$2,'HELFT','constant',$3,0.5) RETURNING id", [kcVer, kcRule, kcEen]);
  await q("INSERT INTO fabriek.recipe_scaling_expression(recipe_version_id,rule_id,tokens) VALUES ($1,$2,$3)", [kcVer, kcRule, JSON.stringify([{ op: "input", id: kcIn1 }, { op: "input", id: kcIn2 }, { op: "multiply" }])]);
  await q("INSERT INTO fabriek.recipe_scaling_binding(recipe_version_id,rule_id,parameter_limit_id) VALUES ($1,$2,$3)", [kcVer, kcRule, kcDoel]);
  const [{ id: kcRel }] = await q("INSERT INTO fabriek.recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason) VALUES ($1,$2,gen_random_uuid(),'2026-01-01T00:00:00Z','2026-01-01T00:00:00Z',$3,'Fictief') RETURNING id", [kcRec, kcVer, wpPlanner]);
  await db.query("COMMIT");
  const kcOrder = await apiCall(tPl, "POST", "/work-planning/orders", { product_id: wpProduct, requested_quantity: "3000", measurement_unit_id: wpKg, due_at: "2027-06-30T04:00:00Z", priority: 5, external_reference: null, description: "Keten" });
  await apiCall(tPl, "POST", `/work-planning/orders/${kcOrder.id}/release`, { expected_change_no: 0 });
  const kcWr = await apiCall(tPl, "POST", "/work-planning/requests", { production_order_id: kcOrder.id, hierarchy_id: wpHal, norm_recipe_release_id: kcRel, nominal_batch_count: 3, description: "Lot keten" });
  const kcJobs = [];
  for (let i = 1; i <= 2; i++) kcJobs.push(await apiCall(tPl, "POST", "/work-planning/jobs", { work_request_id: kcWr.id, recipe_release_id: kcRel, planned_quantity: "1000", measurement_unit_id: wpKg,
    planned_start: new Date(Date.now() - 3600e3).toISOString(), planned_end: new Date(Date.now() + 7 * 3600e3).toISOString(), sequence: i }));

  // #152: Bezetting batch en de lotstapkaart in de formaatmatrix (D64), op de eigen database van deze test.
  const formaatMatrix = (process.env.MES_SCREEN_FORMATS ?? "uitgebreid") === "basis" ? BASISFORMATEN : FORMATEN;
  const teBreed = (p, w) => p.evaluate((w) => {
    if (document.documentElement.scrollWidth <= w + 1) return null;
    const e = [...document.querySelectorAll("body *")].find((x) => x.getBoundingClientRect().right > w + 1 && ![...x.children].some((c) => c.getBoundingClientRect().right > w + 1));
    return `${document.documentElement.scrollWidth} px: ${e ? `${e.tagName.toLowerCase()}.${[...e.classList].join(".")} "${(e.textContent ?? "").trim().slice(0, 30)}"` : "?"}`;
  }, w);
  const inFormaten = async (label, url, wachtOp) => {
    const staat = await context.storageState();
    const fout = [];
    for (const f of formaatMatrix) {
      const ctx = await browser.newContext({ storageState: staat, viewport: { width: f.width, height: f.height }, isMobile: f.mobiel, hasTouch: f.mobiel, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
      const p = await ctx.newPage();
      const scriptfouten = [];
      p.on("pageerror", (e) => scriptfouten.push(e.message));
      try {
        await p.goto(url);
        await wachtOp(p);
        const b = await teBreed(p, f.width);
        if (b) fout.push(`${f.naam}: ${b}`);
        if (scriptfouten.length) fout.push(`${f.naam}: ${scriptfouten[0]}`);
      } catch (e) { fout.push(`${f.naam}: ${e.message.split("\n")[0]}`); }
      await ctx.close();
    }
    check(`F6-152 ${label} past in ${formaatMatrix.length} formaten, zonder scriptfouten`, fout.length === 0, fout.slice(0, 3).join(" ; "));
  };

  // C2: Bezetting batch — proefberekening vóór de vrijgave, met en zonder middel; herleiding na de vrijgave.
  await page.evaluate(() => localStorage.clear());
  await inloggen("planner1");
  await page.goto(`${BASIS}/portaal/#/planning/batch/${kcJobs[0].id}`);
  await page.getByRole("heading", { name: `Bezetting ${kcJobs[0].code}` }).waitFor();
  const berekening = page.locator("section", { has: page.getByRole("heading", { name: "Berekeningen" }) });
  await berekening.waitFor();
  check("F6-148-C2 zonder middel: proefberekening noemt de reden", (await berekening.innerText()).includes("Proefberekening lukt niet") && (await berekening.innerText()).includes("precies één"),
    await berekening.innerText());
  await page.getByLabel("Kies voor PERS").selectOption({ label: "KC-E1 — Fictieve pers" });
  await page.locator("section", { has: page.getByRole("heading", { name: "Middelen" }) }).getByRole("button", { name: "Toevoegen" }).click();
  await page.locator("#melding", { hasText: "Opgeslagen" }).waitFor();
  await page.locator("section", { has: page.getByRole("heading", { name: "Middelen" }) }).locator(".label", { hasText: "KC-E1" }).waitFor();
  const proef = (await page.locator("section", { has: page.getByRole("heading", { name: "Berekeningen" }) }).innerText()).replace(/\s+/g, " ");
  check("F6-148-C2 met één middel: proefuitkomst 1600 kg × 0,5 met herleiding van de invoer",
    proef.includes("R-DOSIS") && proef.includes("Doelwaarde DOSIS") && proef.includes("CAP: Middel (KC-E1 r1) 1.600 kg") && proef.includes(" 800 kg"), proef);
  await apiCall(tPl, "POST", `/work-planning/jobs/${kcJobs[1].id}/equipment`, { expected_change_no: kcJobs[1].change_no, requirement_id: (await q("SELECT id FROM fabriek.recipe_equipment_requirement WHERE recipe_version_id=$1", [kcVer]))[0].id, equipment_id: (await q("SELECT id FROM fabriek.equipment WHERE code='KC-E2'"))[0].id });
  const kcVrij = await apiCall(tSv, "POST", "/work-planning/releases", { request_id: crypto.randomUUID(), job_order_ids: kcJobs.map((j) => j.id), expected_released_ids: kcJobs.map((j) => j.id), rush: false, reason: null, valid_until: null, password: "demo" });
  check("F6-148-C2 vrijgave van beide batches", kcVrij.status === "completed", JSON.stringify(kcVrij));
  await page.reload();
  await page.getByRole("heading", { name: `Bezetting ${kcJobs[0].code}` }).waitFor();
  const herleiding = page.locator("section", { has: page.getByRole("heading", { name: "Berekeningen" }) });
  await herleiding.locator("tr", { hasText: "R-DOSIS" }).waitFor();
  const hl = (await herleiding.innerText()).replace(/\s+/g, " ");
  check("F6-148-C2 na de vrijgave: vastgelegde herleiding per revisie, niet opnieuw berekend", hl.includes("Uitkomst") && hl.includes(" 800 kg") && !hl.includes("Proefuitkomst"), hl);
  const [kcCr] = await q(`SELECT l.target_value::text AS doel, l.scaling FROM fabriek.control_recipe_parameter_limit l JOIN fabriek.control_recipe_parameter p ON p.id=l.parameter_id
      JOIN fabriek.control_recipe_revision r ON r.id=p.revision_id JOIN fabriek.control_recipe c ON c.id=r.control_recipe_id JOIN fabriek.job_order j ON j.batch_id=c.batch_id
      WHERE j.id=$1 AND p.code='DOSIS' AND l.category='target'`, [kcJobs[0].id]);
  check("F6-148-C2 Control Recipe: berekende doelwaarde 800", kcCr && kcCr.doel === "800.000000" && kcCr.scaling === "rule", JSON.stringify(kcCr));
  await shot("18-bezetting-berekening");
  await inFormaten("Bezetting batch met Control Recipe en herleiding", `${BASIS}/portaal/#/planning/batch/${kcJobs[0].id}`, async (p) => {
    await p.getByRole("heading", { name: `Bezetting ${kcJobs[0].code}` }).waitFor();
    await p.locator("section", { has: p.getByRole("heading", { name: "Berekeningen" }) }).locator("tr", { hasText: "R-DOSIS" }).waitFor();
  });

  // C1: lot uit een work request in het invoerscherm, met afwijking van de norm, reden en goedkeuring door de ploegleider.
  const waarden = (reg) => reg.velden.map((v) => ({ id: crypto.randomUUID(), veldcode: v.code,
    ...(v.soort === "procesparameter" ? { setting: v.code.endsWith(".1") ? 80 : 800, gemeten: v.code.endsWith(".1") ? 81 : 805 }
      : { setting: null, gemeten: v.soort === "gewicht" ? 410 : 3.1 }) }));
  const kcNrs = kcVrij.items.map((i) => i.batchnummer);
  for (const nr of kcNrs) {
    const reg = await apiCall(tOp, "POST", "/registraties", { stapcode: s1.code, batchnummer: nr });
    await apiCall(tOp, "POST", `/registraties/${reg.id}/waarden`, { waarden: waarden(reg) });
    const gs = reg.grondstoffen.filter((g) => g.verplicht && !g.gebruik);
    if (gs.length) await apiCall(tOp, "POST", `/registraties/${reg.id}/grondstoffen`, { grondstoffen: gs.map((g) => ({ id: crypto.randomUUID(), code: g.code, partij: `LEV-${g.code}-KC`, hoeveelheid: 120 })) });
    await apiCall(tOp, "POST", `/registraties/${reg.id}/afronden`);
  }
  const lotstap = (await q("SELECT code,naam FROM fabriek.processtap WHERE is_lot_stap"))[0];
  const naarLotstap = async (naam) => {
    await page.evaluate(() => localStorage.clear());
    await page.goto(`${BASIS}/invoer/`);
    await page.getByRole("heading", { name: "Welke pc is dit?" }).waitFor();
    await page.getByRole("button", { name: /^PC-01/ }).click();
    await page.getByLabel("Gebruikersnaam").fill(naam);
    await page.getByLabel("Wachtwoord").fill("demo");
    await page.getByRole("button", { name: "Inloggen" }).click();
    await page.getByRole("heading", { name: "Kies een stap" }).waitFor();
    await page.goto(`${BASIS}/invoer/#/stap/${encodeURIComponent(lotstap.code)}`);
    await page.getByRole("heading", { name: "Lots uit een work request" }).waitFor();
  };
  const vormLot = async (wachtwoord) => {
    const kaart = page.locator("li.rij", { hasText: kcWr.code });
    await kaart.filter({ hasText: number189 }).waitFor(); // D189: het nummer hoort al bij het lot; de operator typt niets
    await kaart.getByRole("button", { name: "Lot vormen" }).click();
    await dialoog().getByLabel(/^Reden: 2 in plaats van 3 batches/).fill("Fictief: derde batch niet gepland");
    await dialoog().getByLabel("Goedkeuren: je eigen wachtwoord").fill(wachtwoord);
    await dialoog().getByRole("button", { name: "Lot vormen" }).click();
  };
  // D188: de ploegleider haalt een voltooide batch uit het lot, de operator ziet hem wachten, de planner deelt hem weer in.
  const toOrder = async (naam) => {
    await page.goto(`${BASIS}/portaal/`);
    await page.evaluate(() => localStorage.clear());
    await inloggen(naam);
    await page.goto(`${BASIS}/portaal/#/planning/werkvrijgave`);
    const card = page.locator(".order-card", { hasText: kcOrder.code });
    await card.waitFor();
    if (!(await card.locator(".order-lots").evaluate((e) => e.open))) await card.locator(".order-lots > summary").click();
    return card;
  };
  let card188 = await toOrder("ploegleider1");
  check("D188 de ploegleider deelt in, maar plant geen batch", (await card188.getByRole("button", { name: "Ander lot" }).count()) === 2
    && (await card188.locator("details", { hasText: "Batch toevoegen" }).count()) === (await card188.locator("details.order-lots", { hasText: "Batch toevoegen" }).count()));
  await card188.locator("tr", { hasText: kcNrs[1] }).getByRole("button", { name: "Ander lot" }).click();
  await dialoog().locator("select").selectOption("none");
  await dialoog().getByLabel("Reden").fill("Fictief: lot nog niet bekend");
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: `${kcNrs[1]} uit het lot gehaald` }).waitFor();
  const loose188 = page.locator(".order-card", { hasText: kcOrder.code }).locator(".order-loose");
  await loose188.locator("tr", { hasText: kcNrs[1] }).waitFor();
  check("D188 de batch staat bij zijn order, klaar en zonder lot", (await loose188.innerText()).includes("1 batch is klaar en wacht op een lot"), await loose188.innerText());
  await shot("18b-batch-zonder-lot");
  await inFormaten("Order met een batch zonder lot", page.url(), async (p) => {
    const c = p.locator(".order-card", { hasText: kcOrder.code }); await c.waitFor();
    if (!(await c.locator(".order-lots").evaluate((e) => e.open))) await c.locator(".order-lots > summary").click();
    await c.locator(".order-loose tr", { hasText: kcNrs[1] }).waitFor();
  });
  await naarLotstap("operator.a");
  const waiting188 = page.locator("li.rij", { hasText: kcNrs[1] });
  await waiting188.waitFor();
  check("D188 de operator ziet de wachtende batch, zonder zelf te kiezen", (await waiting188.innerText()).includes(kcOrder.code) && (await waiting188.getByRole("button").count()) === 0
    && (await page.getByText("De planner of de ploegleider kiest in welk lot deze batches gaan.").count()) === 1);
  card188 = await toOrder("planner1");
  const add188 = card188.locator("details:not(.order-lots)", { hasText: "Batch toevoegen zonder lot" });
  await add188.locator("summary").click();
  await add188.getByLabel("Receptrevisie").locator("option").nth(1).waitFor({ state: "attached" });
  await add188.getByLabel("Gebied").selectOption(wpHal);
  await add188.getByLabel("Receptrevisie").selectOption(kcRel);
  await add188.getByLabel("Hoeveelheid").fill("1000");
  await add188.getByLabel("Begin (lokale tijd)").fill("2027-01-04T06:00");
  await add188.getByLabel("Eind (lokale tijd)").fill("2027-01-04T14:00");
  await add188.getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Batch gepland" }).waitFor();
  const [new188] = await q("SELECT code,work_request_id,production_order_id FROM fabriek.job_order WHERE production_order_id=$1 ORDER BY created_at DESC LIMIT 1", [kcOrder.id]);
  check("D188 de planner plant een batch zonder lot", new188.work_request_id === null && ![kcJobs[0].code, kcJobs[1].code].includes(new188.code), JSON.stringify(new188));
  await page.locator(".order-loose tr", { hasText: kcNrs[1] }).getByRole("button", { name: "Lot kiezen" }).click();
  await dialoog().locator("select").selectOption(kcWr.id);
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: `${kcNrs[1]} ingedeeld in lot ${kcWr.code}` }).waitFor();
  await page.goto(`${BASIS}/portaal/#/planning/batch/${kcJobs[1].id}`);
  const moves188 = page.locator("section", { has: page.getByRole("heading", { name: "Wissels van lot" }) });
  await moves188.waitFor();
  check("D188 wissels van lot met persoon en reden", (await moves188.locator("tbody tr").count()) === 2 && (await moves188.innerText()).includes("Fictief: lot nog niet bekend")
    && (await moves188.innerText()).includes("ploegleider1") && (await moves188.innerText()).includes("planner1"), await moves188.innerText());
  // D189: Process Engineering stelt de lotnummers van het product in; open lots krijgen er meteen een.
  await page.goto(`${BASIS}/portaal/`);
  await page.evaluate(() => localStorage.clear());
  await inloggen("mes.engineer");
  await page.goto(`${BASIS}/portaal/#/planning/producten`);
  const [{ code: code189 }] = await q("SELECT code FROM fabriek.product WHERE id=$1", [wpProduct]);
  const row189 = page.locator("tr", { has: page.getByText(code189, { exact: true }) });
  await row189.getByRole("button", { name: "Lotnummers" }).click();
  await dialoog().getByLabel("Beginletters").fill("XT9");
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  check("D189 vorm die niet kan, wordt uitgelegd", (await dialoog().getByLabel("Beginletters").evaluate((e) => e.validationMessage)).includes("eindig niet op een cijfer"));
  await dialoog().getByLabel("Beginletters").fill("XTZ");
  // Andere open lots van dit product krijgen ook een nummer; kcWr is de oudste niet, dus het begin volgt uit de volgorde.
  const earlier189 = (await q(`SELECT count(*)::int AS n FROM fabriek.work_request w JOIN fabriek.production_order o ON o.id=w.production_order_id
      WHERE o.product_id=$1 AND w.status='planned' AND w.created_at<(SELECT created_at FROM fabriek.work_request WHERE id=$2)`, [wpProduct, kcWr.id]))[0].n;
  await dialoog().getByRole("button", { name: "Opslaan" }).click();
  await page.locator("#melding", { hasText: "Lotnummers opgeslagen" }).waitFor();
  const number189 = `XTZ${String(earlier189 + 1).padStart(6, "0")}`;
  check("D189 het product toont het volgende lotnummer", /XTZ\d{6}/.test(await row189.innerText()), await row189.innerText());
  await shot("18c-lotnummers-product");
  await naarLotstap("operator.a");
  const wrKaart = page.locator("li.rij", { hasText: kcWr.code });
  await wrKaart.waitFor();
  const wrTekst = await wrKaart.innerText();
  await inFormaten("Lotstap met de kaart Lots uit een work request", page.url(), async (p) => {
    await p.locator("li.rij", { hasText: kcWr.code }).getByRole("button", { name: "Lot vormen" }).waitFor();
  });
  check("F6-148-C1 lotstap toont het work request met norm en de klaarstaande batches",
    wrTekst.includes("norm 3 batches") && kcNrs.every((n) => wrTekst.includes(n)), wrTekst);
  await page.locator("li.rij", { hasText: kcWr.code }).getByRole("button", { name: "Lot vormen" }).click();
  await page.locator("#melding", { hasText: "Vraag de ploegleider om op deze pc in te loggen" }).waitFor(); // bevinding 88
  check("H2-88 operator hoort vooraf wie het lot moet vormen, zonder invulvenster", (await dialoog().count()) === 0);
  check("F6-148-C1 operator kan de afwijking niet goedkeuren; geen lot", (await q(`SELECT count(*)::int AS n FROM fabriek.lot WHERE lotnummer='${number189}'`))[0].n === 0);
  await naarLotstap("ploegleider1");
  await vormLot("fout");
  await page.locator("#melding", { hasText: "Wachtwoordbevestiging geweigerd" }).waitFor();
  check("F6-148-C1 verkeerd wachtwoord: geen lot", (await q(`SELECT count(*)::int AS n FROM fabriek.lot WHERE lotnummer='${number189}'`))[0].n === 0);
  await vormLot("demo");
  await page.locator("#melding", { hasText: `Lot ${number189} gevormd` }).waitFor();
  const [kcLot] = await q(`SELECT c.nominal_batch_count,c.actual_batch_count,c.deviation_reason,g.gebruikersnaam AS door,w.status
      FROM fabriek.lot_control_recipe c JOIN fabriek.lot l ON l.id=c.lot_id JOIN fabriek.gebruiker g ON g.id=c.approved_by JOIN fabriek.work_request w ON w.id=c.work_request_id
      WHERE l.lotnummer='${number189}'`);
  check("F6-148-C1 lot gevormd met reden en goedkeuring van de ploegleider, work request gevormd",
    kcLot && kcLot.nominal_batch_count === 3 && kcLot.actual_batch_count === 2 && kcLot.deviation_reason === "Fictief: derde batch niet gepland" && kcLot.door === "ploegleider1" && kcLot.status === "lot_formed", JSON.stringify(kcLot));
  await page.locator(".control-recipe, h1, h2", { hasText: number189 }).first().waitFor();
  check("F6-148-C1 de registratie van de lotstap is geopend", page.url().includes("#/reg/"));
  await shot("19-lot-uit-work-request");
} catch (e) {
  console.log("  AFGEBROKEN", e.message.split("\n").slice(0, 8).join(" | "));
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

import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// Test van de regelkaarten in Chrome, op de vaste testdata (tools/pakket/testdata.sql, #151).
// Gebruik: node e2e/regelkaarten.mjs   (start zelf de API op poort 3467)
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { chromium } from "playwright-core";
import pg from "pg";

const DB = process.env.DATABASE_URL ?? "postgres://postgres@localhost/batchgui?host=/tmp&port=5433";
const APP_DB = process.env.TEST_APP_DATABASE_URL;
if (!APP_DB || APP_DB === DB) throw new Error("TEST_APP_DATABASE_URL moet een afzonderlijke beperkte MES-testverbinding zijn");
const SHOTS = process.env.SHOTS ?? "/tmp/shots-regelkaarten";
const BASIS = "http://localhost:3467";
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
  env: { ...process.env, DATABASE_URL: APP_DB, JWT_GEHEIM: "e2e-".repeat(10), POORT: "3467", PORTAAL_MAP: new URL("../dist", import.meta.url).pathname },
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
  await page.locator(".starttegel-kwaliteit").click();
};

try {
  console.log("\nOverzicht");
  await inloggen("kwaliteit1");
  await page.getByRole("heading", { name: "Kwaliteit", exact: true }).waitFor();
  // W46-12-A (D147): in Kwaliteit staan de productregelkaarten; de procesregelkaarten via Soort.
  await page.getByRole("link", { name: "Productregelkaarten" }).click();
  await page.getByRole("heading", { name: "Productregelkaarten" }).waitFor();
  await page.locator("tbody tr").first().waitFor();
  const [{ n: nProduct }] = await q("SELECT count(*)::int AS n FROM fabriek.veld WHERE actief AND measurement_purpose='product'");
  const [{ n: nProces }] = await q("SELECT count(*)::int AS n FROM fabriek.veld WHERE actief AND measurement_purpose='process'");
  check("W46-12-A Kwaliteit: één regel per actieve productmeting", (await page.locator("tbody tr").count()) === nProduct, String(nProduct));
  check("W46-12-A Kwaliteit: geen menupunt Regelkaarten meer met alle velden", (await page.getByRole("link", { name: "Regelkaarten", exact: true }).count()) === 0);
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/01a-productregelkaarten.png`, fullPage: true });
  // D154 (voorstel 8): geen keuze Soort meer; de procesregelkaarten staan in Process Engineering.
  check("W46-12-A Kwaliteit: geen keuze Soort", (await page.getByLabel("Soort").count()) === 0);
  await page.locator("main").getByRole("link", { name: "Procesregelkaarten" }).click();
  await page.getByRole("heading", { name: "Procesregelkaarten" }).waitFor();
  await page.waitForFunction((n) => document.querySelectorAll("tbody tr").length === n, nProces).catch(() => {});
  check("W46-12-A Kwaliteit kan de procesregelkaarten lezen", (await page.locator("tbody tr").count()) === nProces, String(nProces));
  check("W46-12-A procesregelkaarten openen in Process Engineering", page.url().includes("#/engineering/regelkaarten")
    && (await page.locator("tbody tr a").first().getAttribute("href")).startsWith("#/engineering/regelkaarten/"));
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/01-overzicht.png`, fullPage: true });
  // #57: uitleg bij de regelkaarten op het scherm.
  const explain = page.locator("details", { hasText: "Wat is een meting" });
  await explain.locator("summary").click();
  check("Uitleg bij de regelkaarten: wat een signaal is en de vier regels (#57)",
    (await explain.innerText()).includes("Signaal") && (await explain.locator(".uitleg-regels li").count()) === 4);
  await explain.locator("summary").click();
  const eerste = page.locator("tbody tr").first();
  const signalen = Number(await eerste.locator("td").nth(2).innerText());
  check("Velden met signalen staan bovenaan", signalen > 0, String(signalen));

  console.log("\nEén regelkaart");
  await eerste.locator("a").click();
  await page.locator(".kop[data-field]").waitFor();
  await page.locator("svg.regelkaart").waitFor();
  const ruitjes = await page.locator("svg.regelkaart").first().locator(".rk-signaal").count();
  check("Signalen op de kaart als ruitjes", ruitjes === signalen, `${ruitjes} / ${signalen}`);
  // 127, D203: grijs vlak zonder gekleurde zones; één teken per punt; rood is precies wat buiten de grens ligt; labels nooit over elkaar.
  const field = await page.locator(".kop[data-field]").getAttribute("data-field");
  const drawn = await page.locator("svg.regelkaart").first().evaluate((svg) => {
    const labels = [...svg.querySelectorAll(".rk-label")].map((t) => t.getBBox()).sort((a, b) => a.y - b.y), view = svg.viewBox.baseVal;
    return { zones: svg.querySelectorAll("[class^=rk-zone]").length, band: getComputedStyle(svg.querySelector(".rk-band")).fill, points: svg.querySelectorAll(".rk-punt, .rk-signaal").length,
      out: svg.querySelectorAll(".rk-out").length, red: [...svg.querySelectorAll(".rk-punt, .rk-signaal")].filter((x) => getComputedStyle(x).fill === "rgb(179, 38, 30)").length,
      targets: svg.querySelectorAll(".raakvlak").length, overlap: labels.some((l, i) => i > 0 && labels[i - 1].y + labels[i - 1].height > l.y + 1), fits: labels.every((l) => l.x + l.width <= view.width && l.y >= 0) };
  });
  const [{ n: outInDb }] = await q(`SELECT count(*)::int AS n FROM fabriek.waarde_actueel w JOIN fabriek.veld v ON v.id=w.veld_id JOIN fabriek.stapregistratie r ON r.id=w.stapregistratie_id
    WHERE v.code=$1 AND r.status='afgerond' AND w.markering='buiten_grens' AND w.ingevoerd_op >= (now() AT TIME ZONE 'Europe/Amsterdam')::date - 29`, [field]);
  check("127 grijs vlak, geen gekleurde zones", drawn.zones === 0 && drawn.band === "rgb(243, 245, 247)", JSON.stringify(drawn));
  check("127 één teken per meting", drawn.points === drawn.targets);
  check("127 rood is precies wat buiten de grens ligt", drawn.out === outInDb && drawn.red === outInDb, `${drawn.out} / ${outInDb}`);
  check("127 labels staan niet over elkaar en passen in de tekening", !drawn.overlap && drawn.fits);
  // 128: eerst de cijfers en de kaart, dan pas de lijst; de lijst toont er acht.
  const order = await page.evaluate(() => ["figure-strip", "regelkaart", "chart-list"].map((c) => document.querySelector("." + c).getBoundingClientRect()));
  check("128 cijfers boven de kaart, lijst ernaast", order[0].bottom <= order[1].top && order[2].left >= order[1].right - 1, JSON.stringify(order.map((r) => [r.left, r.top])));
  if (outInDb > 8) {
    const shown = () => page.locator(".chart-list > .tabel-met-acties tbody tr").evaluateAll((rows) => rows.filter((r) => r.getClientRects().length).length);
    const before = await shown(); await page.getByRole("button", { name: `Alle ${outInDb} tonen` }).click();
    check("128 lijst toont acht regels en daarna alles", before === 8 && (await shown()) === outInDb, `${before} / ${await shown()}`);
  }
  check("Tabel met signalen", (await page.locator(".chart-list details", { hasText: "Signalen (" }).locator("tbody tr").count()) === signalen);
  // Punten liggen soms dicht op elkaar; het raakvlak van de buurman mag erover liggen.
  await page.locator("svg.regelkaart .raakvlak").nth(0).hover({ force: true });
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/02-regelkaart.png`, fullPage: true });
  await page.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten/S18.3`);
  await page.locator('.kop[data-field="S18.3"]').waitFor();
  await page.locator("svg.regelkaart").waitFor();
  // S18.3 heeft eigen grenzen voor PRD-B (D55): met alle producten geen eenduidige specificatie, dus geen Cpk.
  check("Vochtgehalte, alle producten: geen Cpk, wel uitleg", (await page.locator(".tegel", { hasText: "Cpk" }).count()) === 0
    && (await page.locator("main p", { hasText: "De grenzen verschillen per product. Kies rechtsboven een product om de grens en de Cpk te zien." }).count()) === 1);
  let oud = await page.$(".filter-product");
  await page.selectOption("#product-keuze", "PRD-A");
  await page.waitForFunction((el) => !el.isConnected, oud);
  await page.selectOption("#periode", "90");  // één product heeft minder metingen: langere periode voor een Cpk
  await page.locator(".tegel", { hasText: "Cpk" }).waitFor({ timeout: 10000 }).catch(() => {});
  check("Vochtgehalte, PRD-A: specificatie en Cpk", (await page.locator(".tegel", { hasText: "Cpk" }).count()) === 1);
  oud = await page.$(".filter-product");
  await page.selectOption("#product-keuze", "");
  await page.waitForFunction((el) => !el.isConnected, oud);
  await page.selectOption("#periode", "30");
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/03-vocht.png`, fullPage: true });
  // 103: gewone woorden bij de grenslijnen en uitleg bij volgorde en achtergrondkleur.
  const chartText = await page.locator(".grafiek").first().innerText();
  const chartLabels = await page.locator("svg.regelkaart .rk-label").allTextContents();
  check("103 grenslijnen in gewone woorden, geen BRG/ORG", chartLabels.filter((t) => t.startsWith("Regelgrens")).length === 2 && chartLabels.some((t) => t.startsWith("Gemiddeld"))
    && !chartLabels.some((t) => /BRG|ORG/.test(t)), chartLabels.join("|"));
  check("103 grenslijnlabels passen in de tekening", await page.locator("svg.regelkaart").evaluate((svg) => [...svg.querySelectorAll(".rk-label")].every((t) => { const b = t.getBBox(); return b.x + b.width <= svg.viewBox.baseVal.width; })));
  check("103 uitleg: volgorde van meten, en wat het grijze vlak is", chartText.includes("volgorde van meten") && chartText.includes("Grijs vlak: normale spreiding"));
  check("127 alle producten: geen losse streepjes voor de wisselende grens", (await page.locator("svg.regelkaart .rk-spec").count()) === 0 && chartText.includes("De grens verschilt per meting"));
  await page.getByLabel("Periode").selectOption("7");
  await page.getByText(/^Voorlopig: nog maar \d+ metingen/).waitFor();
  check("Weinig metingen (7 dagen): kaart is voorlopig en zonder Cpk", (await page.locator(".tegel", { hasText: "Cpk" }).count()) === 0);
  if (process.env.MES_SCREENSHOTS === "review") await page.screenshot({ path: `${SHOTS}/04-voorlopig.png`, fullPage: true });
  await page.getByLabel("Periode").selectOption("30");

  // 103: één meting, en een lange onderbreking tussen twee metingen (fictieve gegevens, los van de database).
  const productPath = (url) => url.pathname === "/analyse/regelkaart" && url.searchParams.get("veld") === "S18.3";
  let points = [];
  await page.route(productPath, (route) => route.fulfill({ json: {
    veld: { code: "S18.3", naam: "Fictief vocht", stap: "PS18", soort: "overig", eenheid: "%", purpose: "product", grens_min: null, grens_max: 4, decimalen: 2, grenzen_per_product: false },
    getekend: "gemeten", punten: points, gemiddelde: points.length > 1 ? 3 : null, sigma: points.length > 1 ? 0.2 : null, bovengrens: points.length > 1 ? 3.6 : null,
    ondergrens: points.length > 1 ? 2.4 : null, mr_gemiddeld: null, mr_bovengrens: null, cpk: null, voorlopig: true, min_metingen: 20, regels: {} } }));
  const point = (day, value) => ({ tijd: `2026-01-${day}T10:00:00Z`, nummer: "FICTIEF-" + day, waarde: value, gemeten: value, setting: null, markering: "ok", signaal: null });
  try {
    points = [point("02", 3.1)];
    await page.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten`); await page.locator("tbody tr").first().waitFor();
    await page.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten/S18.3`);
    await page.locator("svg[aria-label='Meting S18.3']").waitFor();
    check("103 één meting: het punt staat er, zonder regelgrenzen", (await page.locator("svg.regelkaart .rk-punt").count()) === 1 && (await page.locator("svg.regelkaart .rk-grens").count()) === 0);
    points = [point("02", 3.1), point("03", 2.9), point("20", 3.0)];
    await page.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten`); await page.locator("tbody tr").first().waitFor();
    await page.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten/S18.3`);
    await page.locator("svg[aria-label='Regelkaart S18.3']").waitFor();
    check("103 een lange onderbreking krijgt één streep, met het aantal dagen", (await page.locator("svg.regelkaart .rk-gap title").allTextContents()).join() === "17 dagen zonder meting");
  } finally { await page.unroute(productPath); }

  // 103: bij een gekozen product alleen velden met metingen, met melding hoeveel er ontbreken. 43: het product blijft gekozen.
  await page.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten`); await page.locator("tbody tr").first().waitFor();
  const before = await page.$(".filter-product");
  await page.selectOption("#product-keuze", "PRD-A");
  await page.waitForFunction((el) => !el.isConnected, before);
  await page.locator("tbody tr").first().waitFor();
  const rows = await page.locator("tbody tr").evaluateAll((trs) => trs.map((tr) => Number(tr.children[1].textContent)));
  check("103 gekozen product: geen velden zonder metingen", rows.length > 0 && rows.length < nProduct && rows.every((n) => n > 0), rows.join());
  check("103 gekozen product: het aantal weggelaten velden klopt", (await page.locator("main").innerText()).includes(`${nProduct - rows.length} ${nProduct - rows.length === 1 ? "veld" : "velden"} zonder meting voor dit product`));
  await page.locator("tbody tr a").first().click();
  await page.locator(".kop[data-field]").waitFor();
  check("43 het gekozen product blijft gekozen op de regelkaart", (await page.locator("#product-keuze").inputValue()) === "PRD-A");

  console.log("\nWie ziet welke regelkaarten (W46-12-A)");
  // Elke gebruiker in een eigen browsercontext: geen gedeelde sessie.
  const asUser = async (naam) => {
    const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
    const p = await ctx.newPage();
    p.on("pageerror", (e) => { console.log("  PAGINAFOUT", e.message); fouten++; });
    await p.goto(`${BASIS}/portaal/#/login`);
    await p.getByLabel("Gebruikersnaam").fill(naam);
    await p.getByLabel("Wachtwoord").fill("demo");
    await p.getByRole("button", { name: "Inloggen" }).click();
    await p.waitForURL((u) => u.hash === "#/" || u.pathname.startsWith("/invoer/"));
    if (!new URL(p.url()).pathname.startsWith("/invoer/"))
      await p.waitForFunction(() => !!document.querySelector("main h1")?.textContent?.startsWith("Welkom,"));
    return p;
  };
  const menuLinks = async (p, portal) => {
    if (new URL(p.url()).pathname.startsWith("/invoer/")) return [];
    // De tegels verschijnen pas na het laden van de rechten; wacht er even op.
    await p.locator(".starttegel").first().waitFor();
    if (!(await p.locator(`.starttegel-${portal}`).waitFor({ timeout: 5000 }).then(() => true, () => false))) return [];
    await p.locator(`.starttegel-${portal}`).click();
    // Wacht tot het portaal echt getekend is (niet meer de startpagina) en het menu er staat.
    await p.waitForFunction(() => !document.querySelector("main h1")?.textContent?.startsWith("Welkom,"));
    await p.locator("#menu a").first().waitFor({ state: "attached" });
    return p.locator("#menu a").evaluateAll((els) => els.map((e) => e.textContent ?? ""));
  };
  const eng = await asUser("mes.engineer");
  const engineer = await menuLinks(eng, "engineering");
  check("Process Engineering: menupunt Procesregelkaarten voor de engineer", engineer.some((t) => t.includes("Procesregelkaarten")), engineer.join("|"));
  await eng.locator("#menu").getByRole("link", { name: "Procesregelkaarten" }).click();
  await eng.getByRole("heading", { name: "Procesregelkaarten" }).waitFor();
  await eng.locator("tbody tr").first().waitFor();
  check("Engineer ziet de procesmetingen", (await eng.locator("tbody tr").count()) === nProces);
  check("Engineer: geen keuze Soort, wel een link naar de productregelkaarten in Kwaliteit", (await eng.getByLabel("Soort").count()) === 0
    && (await eng.locator('main a[href="#/kwaliteit/regelkaarten"]').count()) === 1);
  await eng.locator("tbody tr a").first().click();
  await eng.locator("svg.regelkaart").waitFor();
  check("Regelkaart opent binnen Process Engineering", eng.url().includes("#/engineering/regelkaarten/")
    && (await eng.getByRole("link", { name: "Alle procesregelkaarten" }).count()) === 1);
  if (process.env.MES_SCREENSHOTS === "review") await eng.screenshot({ path: `${SHOTS}/05-engineering.png`, fullPage: true });
  // H6-104/H6-041: fictitious presentation case, independent of the real DB/SPC check above.
  const spcPath=url=>url.pathname==="/analyse/regelkaart" && url.searchParams.get("veld")==="S9.1";
  await eng.route(spcPath,route=>route.fulfill({json:{
    veld:{code:"S9.1",naam:"Fictieve temperatuur",stap:"PS9",soort:"procesparameter",eenheid:"°C",purpose:"process",grens_min:380,grens_max:440,decimalen:1,grenzen_per_product:false},
    getekend:"afwijking_van_setting",punten:[
      {tijd:"2026-01-01T10:00:00Z",nummer:"FICTIEF-A",waarde:0,gemeten:80,setting:80,markering:"ok",signaal:null,limit_min:75,limit_max:85},
      {tijd:"2026-01-01T11:00:00Z",nummer:"FICTIEF-B",waarde:10,gemeten:90,setting:80,markering:"buiten_grens",signaal:null,limit_min:75,limit_max:85},
      {tijd:"2026-01-01T12:00:00Z",nummer:"FICTIEF-C",waarde:2,gemeten:82,setting:80,markering:"buiten_tolerantie",signaal:1,limit_min:78,limit_max:88}
    ],limits:"different",gemiddelde:4,sigma:5,bovengrens:19,ondergrens:-11,mr_gemiddeld:9,mr_bovengrens:29.4,cpk:null,voorlopig:true,min_metingen:20,regels:{"1":"Fictief statistisch signaal"}
  }}));
  try {
    await eng.goto(BASIS+"/portaal/#/engineering/regelkaarten/S9.1");
    await eng.locator(".chart-list").waitFor();
    const chart = eng.locator(".chart-plot svg.regelkaart");
    check("H6-104: meting buiten de grens in de lijst zonder signaal", await eng.locator(".chart-list > .tabel-met-acties tbody tr").count()===1
      && !(await eng.locator(".chart-list > .tabel-met-acties tbody tr").innerText()).includes("Ja") && (await eng.locator(".chart-list > .tabel-met-acties tbody tr").innerText()).includes("FICTIEF-B"));
    check("H6-104: kleur zegt de beoordeling, vorm het signaal", await chart.locator("circle.rk-out").count()===1
      && await chart.locator("path.rk-signaal.rk-tol").count()===1 && await chart.locator(".rk-signaal").count()===1);
    // D194: de grens die bij de meting is vastgelegd, in "verschil" min de instelling; nooit de veldgrens van nu (380 tot 440).
    const steps = () => eng.locator("svg.regelkaart .rk-spec").evaluateAll((els) => els.map((e) => [Math.round(e.x1.baseVal.value), Math.round(e.y1.baseVal.value), Math.round(e.x2.baseVal.value)]));
    const difference = await steps();
    check("D194 vastgelegde grens per meting als trap: 2 stukken boven en 2 onder", difference.length === 4 && new Set(difference.map((x) => x[1])).size === 4, JSON.stringify(difference));
    check("D194 uitleg dat de grenzen verschillen", (await eng.locator("main").innerText()).includes("De grenzen verschillen per product. Kies rechtsboven een product om de grens te zien."));
    await eng.getByLabel("Weergave").selectOption("gemeten");
    await eng.locator("svg[aria-label='Gemeten waarde S9.1']").waitFor();
    check("H6-041: gemeten weergave behoudt beoordeling, geen statistische ruit; wel de vastgelegde grens", await chart.locator(".rk-out").count()===1
      && await chart.locator(".rk-tol").count()===1 && await chart.locator(".rk-signaal").count()===0 && (await steps()).length===4 && !(await chart.innerHTML()).includes("440"));
  } finally { await eng.unroute(spcPath); }
  // 126: vanuit een afwijking opent de kaart op dat product en die meting, ook als zij ouder is dan de gekozen periode.
  const [old] = await q(`SELECT coalesce(b.batchnummer,l.lotnummer) AS number, p.code AS product, r.id, v.code AS field FROM fabriek.waarde_actueel w JOIN fabriek.veld v ON v.id=w.veld_id
    JOIN fabriek.stapregistratie r ON r.id=w.stapregistratie_id JOIN fabriek.product p ON p.id=r.product_id LEFT JOIN fabriek.batch b ON b.id=r.batch_id LEFT JOIN fabriek.lot l ON l.id=r.lot_id
    WHERE v.code='S5.1' AND w.markering='buiten_grens' AND r.status='afgerond' AND w.ingevoerd_op BETWEEN now()-interval '25 days' AND now()-interval '10 days' ORDER BY w.ingevoerd_op LIMIT 1`);
  await eng.locator("#periode").selectOption("7").catch(() => {});
  await eng.goto(`${BASIS}/portaal/#/kwaliteit/regelkaarten/${old.field}/${old.product}/${old.id}`);
  await eng.locator(".rk-origin").waitFor();
  check("126 kaart opent in Process Engineering op het product en de meting", eng.url().includes("#/engineering/regelkaarten/") && (await eng.locator("#product-keuze").inputValue()) === old.product
    && (await eng.locator("main").innerText()).includes(`De blauwe cirkel is de meting waar je vandaan kwam: ${old.number}.`) && (await eng.locator("#periode").inputValue()) !== "7");
  check("126 de regel in de lijst is gemarkeerd, met een weg terug naar Afwijkingen", (await eng.locator(".chart-list .chosen-row").count()) === 1 && (await eng.locator(".terug a").innerText()).includes("Afwijkingen"));
  await eng.locator("#product-keuze").selectOption("");
  await eng.locator("h1", { hasText: "alle producten" }).waitFor();
  check("126 daarna kiest de gebruiker zelf een ander product", (await eng.locator("#product-keuze").inputValue()) === "");
  await eng.context().close();
  const mt = await asUser("mes.maintenance");
  const maintenance = await menuLinks(mt, "engineering");
  if (maintenance.some((t) => t.includes("Procesregelkaarten"))) {
    await mt.locator("#menu").getByRole("link", { name: "Procesregelkaarten" }).click();
    await mt.getByRole("heading", { name: "Procesregelkaarten" }).waitFor();
    await mt.locator("tbody tr").first().waitFor();
    check("Onderhoud: procesregelkaarten zonder keuze voor productmetingen", (await mt.getByLabel("Soort").count()) === 0);
  } else check("Onderhoud: Process Engineering met procesregelkaarten", false, maintenance.join("|") || mt.url());
  await mt.context().close();
  for (const naam of ["mes.operator", "mes.planner"]) {
    const p = await asUser(naam);
    const links = [...await menuLinks(p, "kwaliteit")];
    await p.goto(`${BASIS}/portaal/#/`).catch(() => {});
    links.push(...await menuLinks(p, "engineering"));
    check(`${naam} ziet geen regelkaarten`, !links.some((t) => /regelkaarten/i.test(t)), links.join("|"));
    await p.context().close();
  }
} catch (e) {
  console.log("  AFGEBROKEN", e.message.split("\n")[0], (e.stack ?? "").split("\n").find((l) => l.includes("regelkaarten.mjs")) ?? "");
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

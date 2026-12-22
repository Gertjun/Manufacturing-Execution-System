// #160 H1, #165, #166, #168 (D175): het hele invoerscherm in Chrome met een nagebootste server (alleen fictieve gegevens).
// Wordt aangeroepen vanuit offline-rechten.mjs, dat ook de vaste telling bewaakt.
import assert from "node:assert/strict";

const REG = "aaaaaaaa-1750-4175-8175-000000000001", REVISION = "bbbbbbbb-1750-4175-8175-000000000001";
const EXPIRES = Math.floor(Date.now() / 1000) + 7200;
const token = (sub = "a", mark = 0) => "test." + Buffer.from(JSON.stringify({ sub, operatorId: "persoon-" + sub, naam: "Operator " + sub.toUpperCase(),
  rol: "operator", mark, exp: EXPIRES })).toString("base64") + ".sig" + mark;
const field = (code) => ({ code, naam: "Temperatuur " + code, soort: "meting", eenheid: "°C", grens_min: 0, grens_max: 100, tolerantie: null, tolerantie_soort: "absoluut",
  verplicht: true, decimalen: 1, gemeten_door: "productie", actief: true, waarde: null });
const step = (code, volgorde, niveau, extra = {}) => ({ code, naam: "Process Step " + code.slice(2), volgorde, niveau, is_lot_stap: false, soort: "proces", velden: [field("T" + code.slice(2))], grondstoffen: [], ...extra });
const STEPS = [step("PS1", 1, "batch"), step("PS2", 2, "batch"), step("PS16", 16, "lot", { is_lot_stap: true, velden: [] }), step("PS18", 18, "lot")];
const hours = (n) => new Date(Date.now() + n * 3600e3).toISOString();
const packageStep = (code, id = "cccccccc-1750-4175-8175-00000000000" + code.slice(2)) => ({ processtap_code: code, control_recipe_stap_id: id, element_code: "PH" + code.slice(2),
  element_name: "Fase " + code.slice(2), fields: [], instructions: [], equipment: [], materials: [] });
const batch = (n, extra = {}) => ({ batch_id: "dddddddd-1750-4175-8175-00000000000" + n, batchnummer: "B-2026-175" + n, batch_status: "in_productie", product: "P1", job_order_code: "JO" + n,
  job_status: "in_execution", state: "running", held: false, valid_until: hours(8), ready_steps: ["PS2"], control_recipe: { code: "CR-B-2026-175" + n, revision: 1, revision_id: REVISION },
  steps: [packageStep("PS1"), packageStep("PS2")], materials_governed: false, rework: null, ...extra });
const registration = (extra = {}) => ({ id: REG, stapcode: "PS2", stapnaam: "Process Step 2", niveau: "batch", batchnummer: "B-2026-1751", lotnummer: null, poging: 1, herbewerking_start: false,
  reden: null, status: "open", operator: "Operator A", pc: "PC-01", gestart_op: hours(-1), afgerond_op: null, product: "P1", velden: [field("T2")], grondstoffen: [], keuring: null, conflicten: [],
  control_recipe: null, ...extra });

/** Een tabblad met het echte invoerscherm; `server` bepaalt de antwoorden en is tussentijds te wijzigen. */
export function mockServer() {
  const server = { mode: "online", hang: new Set(), requests: [], posts: [], startDelay: 0, missingDelay: 0,
    permissions: { personal: true, linkedPerson: true, global: ["execution.read", "execution.start", "execution.record", "execution.complete", "execution.lot.create", "downtime.record"], products: [] },
    package: () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [] }), overview: [], work: () => ({ open: [], wachtend: [] }), workRequests: [], cases: [],
    registrations: new Map(), history: null, refuseToken: null, onPost: null };
  server.answer = async (url, request) => {
    const path = url.pathname;
    if (path === "/gezondheid") return { ok: true };
    if (path === "/auth/permissions") return server.permissions;
    if (path === "/config/stappen") return STEPS;
    if (path === "/werkvoorraad/werkpakket") return server.package();
    if (path === "/werkvoorraad") return server.overview;
    if (path.startsWith("/werkvoorraad/")) return server.work(path.split("/")[2]);
    if (path === "/lots/work-requests") return server.workRequests;
    if (path === "/conflicten/offline-invoer/mijn") return server.cases;
    if (path === "/conflicten/offline-invoer/status") return [];
    if (path.startsWith("/registraties/") && request.method() === "GET") {
      const found = server.registrations.get(path.split("/")[2]);
      if (!found && server.missingDelay) await new Promise((r) => setTimeout(r, server.missingDelay));
      return found ?? null;
    }
    if (path.startsWith("/batches/")) return server.history;
    if (request.method() === "POST") {
      server.posts.push({ path, body: request.postDataJSON(), authorization: request.headers().authorization });
      if (server.startDelay) await new Promise((r) => setTimeout(r, server.startDelay));
      return server.onPost ? server.onPost(path, request.postDataJSON()) : { ok: true };
    }
    return [];
  };
  return server;
}

export async function executionContextTests({ browser, origin, check }) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 860 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
  const server = mockServer();
  const API = /^\/(auth|config|batches|registraties|lots|werkvoorraad|planning|overdracht|meldingen|stilstand|keuringen|conflicten|gezondheid|control-recipe-changes)(\/|$)/;
  await context.route((url) => url.origin === origin && API.test(url.pathname), async (route) => {
    const request = route.request(), url = new URL(request.url());
    server.requests.push(request.method() + " " + url.pathname);
    if (server.mode === "offline") return route.abort();
    if (server.hang.has(url.pathname)) return; // nooit een antwoord
    if (server.refuseToken && request.headers().authorization === "Bearer " + server.refuseToken && url.pathname !== "/gezondheid")
      return route.fulfill({ status: request.method() === "POST" ? 401 : 200, contentType: "application/json",
        body: JSON.stringify(request.method() === "POST" ? { fout: "Sessie verlopen" } : await server.answer(url, request)) });
    const answer = await server.answer(url, request);
    return answer === null ? route.fulfill({ status: 404, contentType: "application/json", body: JSON.stringify({ fout: "Niet gevonden" }) })
      : answer?.__status ? route.fulfill({ status: answer.__status, contentType: "application/json", body: JSON.stringify(answer.body) })
      : route.fulfill({ status: 200, contentType: "application/json", body: JSON.stringify(answer) });
  });
  const errors = [];
  const open = async () => { const p = await context.newPage(); p.on("pageerror", (e) => errors.push(e.message)); return p; };
  const page = await open();
  const app = origin + "/invoer/index.html";
  await page.goto(app);
  await page.evaluate((t) => { localStorage.setItem("invoer.pc", "PC-01"); localStorage.setItem("invoer.token", t); localStorage.setItem("invoer.operatornaam", "Operator A"); }, token());
  const go = async (p, hash) => { await p.evaluate((h) => { location.hash = "#/hulp"; setTimeout(() => { location.hash = h; }, 30); }, hash); };
  const tile = (p, name) => p.locator(".tegel", { has: p.locator(".tegel-naam", { hasText: new RegExp("^" + name + "$") }) }).locator(".tegel-werk");
  const text = (l) => l.innerText().then((t) => t.replace(/\s+/g, " ").trim());
  const clearQueue = (p) => p.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr); });

  // ---------- 122: wat niet kan starten, staat apart; de tegel telt hetzelfde ----------
  const waiting = [1, 2, 3].map((n) => ({ soort: "batch", nummer: "B-2026-175" + n, sinds: hours(-1), product: "P1", recipe_application_required: true }));
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1), batch(2, { held: true }),
    batch(3, { steps: [packageStep("PS1"), packageStep("PS2", null)] })] });
  server.overview = [{ stapcode: "PS2", open: 0, wachtend: 3 }];
  server.work = (code) => ({ open: [], wachtend: code === "PS2" ? waiting : [] });
  // 80: lotvorming op de tegel van PS16.
  const wr = (code, blockers) => ({ work_request_id: "eeeeeeee-1750-4175-8175-0000000000" + code, code: "WR-" + code, product: "P1", nominal_batch_count: 4, approval_required: false,
    batches: [{ batchnummer: "B-2026-1701", job_order_code: "JO", job_status: "completed", ready: !blockers.length }], blockers });
  server.workRequests = [wr("11", []), wr("12", ["job_orders_open"])];
  await page.goto(app + "#/stappen"); await page.reload();
  await tile(page, "Process Step 2").waitFor();
  check("122 tegel telt alleen wat kan starten en noemt de rest apart", (await text(tile(page, "Process Step 2"))) === "1 klaar 2 kan nu niet starten");
  check("80 tegel PS16: te vormen lot telt, incompleet apart", (await text(tile(page, "Process Step 16"))) === "1 klaar 1 nog niet compleet");
  await page.locator(".tegel", { hasText: "Process Step 2" }).click();
  await page.getByRole("heading", { name: "Kan nu niet starten (2)" }).waitFor();
  const lists = await page.evaluate(() => { const out = {}; for (const h of document.querySelectorAll("#scherm h2")) { const ul = h.nextElementSibling; out[h.textContent] = ul?.tagName === "UL"
    ? [...ul.querySelectorAll(".rij")].map((r) => r.querySelector(".rij-hoofd").firstChild.textContent + (([...r.querySelectorAll("button")].some((b) => b.textContent === "Start")) ? "+" : "-")) : []; } return out; });
  check("122 vastgehouden en onuitvoerbare batch niet onder Klaar om te starten",
    JSON.stringify(lists["Klaar om te starten"]) === '["B-2026-1751+"]' && JSON.stringify(lists["Kan nu niet starten (2)"]) === '["B-2026-1752-","B-2026-1753-"]');

  // ---------- 59 en 70: herladen zonder verbinding ----------
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1), batch(4, { rework: { processtap_code: "PS2", reason: "Fictief: opnieuw drogen" } })] });
  server.work = () => ({ open: [], wachtend: [] }); server.overview = [];
  await go(page, "#/stappen"); await tile(page, "Process Step 2").waitFor();
  await page.waitForFunction(async () => { const { leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); return (await leesWerkpakket())?.batches.length === 2; });
  server.mode = "offline";
  await page.reload();
  await tile(page, "Process Step 2").waitFor({ timeout: 15000 });
  check("59 stappenoverzicht na herladen zonder verbinding uit het werkpakket", (await text(tile(page, "Process Step 2"))) === "2 klaar" && (await page.getByText("Laatst bekende stand").count()) === 1);
  await page.locator(".tegel", { hasText: "Process Step 2" }).click();
  const rework = page.locator(".rij", { hasText: "B-2026-1754" });
  await rework.waitFor();
  check("70 herbewerking blijft zonder verbinding herkenbaar, met reden", (await rework.innerText()).includes("Herbewerking") && (await rework.innerText()).includes("Terug naar deze stap: Fictief: opnieuw drogen")
    && !(await page.locator(".rij", { hasText: "B-2026-1751" }).innerText()).includes("Herbewerking"));
  // Een andere persoon op deze pc krijgt niets uit dat pakket.
  await page.evaluate((t) => localStorage.setItem("invoer.token", t), token("b"));
  await page.goto(app + "#/stappen"); await page.reload();
  await page.getByText("Geen actuele invoerbevoegdheid").waitFor({ timeout: 15000 });
  check("59 werkpakket van een ander wordt niet getoond", (await page.locator(".tegel").count()) === 0);
  await page.evaluate((t) => localStorage.setItem("invoer.token", t), token());

  // ---------- #168: server hangt op de rechtenvraag ----------
  server.mode = "online"; server.hang.add("/auth/permissions");
  const started = Date.now();
  await page.reload();
  await page.getByRole("heading", { name: "Even geduld" }).waitFor({ timeout: 4000 });
  check("#168 melding in plaats van een leeg scherm", Date.now() - started < 4000 && (await page.locator("#scherm").innerText()).includes("De server reageert nog niet"));
  await tile(page, "Process Step 2").waitFor({ timeout: 12000 });
  check("#168 na de tijdslimiet verder op de laatst bekende stand", true);
  // Het werkpakket is intussen opgehaald zonder antwoord op de rechtenvraag: de bewaarde bevoegdheden blijven dan staan.
  await page.waitForTimeout(500); server.mode = "offline"; await page.reload();
  await tile(page, "Process Step 2").waitFor({ timeout: 15000 });
  check("#168 bewaarde bevoegdheden overleven een uitblijvend antwoord", true);
  server.mode = "online";
  server.hang.clear();
  // Een vraag zonder antwoord valt terug; de volgende heeft een korte limiet, en een antwoord zet de gewone limiet terug.
  server.hang.add("/keuringen");
  const waits = await page.evaluate(async () => {
    const { stuur, setReadTimeouts, GeenVerbinding } = await import("/invoer/src/api.ts");
    setReadTimeouts(600, 150);
    const measure = async (path) => { const t = performance.now(); let kind = "ok"; try { await stuur("GET", path); } catch (e) { kind = e instanceof GeenVerbinding ? "geen verbinding" : "anders"; } return [kind, performance.now() - t]; };
    const out = [await measure("/keuringen"), await measure("/keuringen"), await measure("/gezondheid"), await measure("/keuringen")];
    setReadTimeouts(); return out;
  });
  check("#168 hangende vraag telt als geen verbinding; daarna korte limiet, na een antwoord weer de gewone",
    waits[0][0] === "geen verbinding" && waits[0][1] >= 550 && waits[1][0] === "geen verbinding" && waits[1][1] < 450 && waits[2][0] === "ok" && waits[3][1] >= 550);
  server.hang.clear();

  // ---------- 77/84/47: na verzending de stand van de server, ook voor een operator zonder kwaliteitsrecht ----------
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1)] });
  server.work = (code) => ({ open: [], wachtend: code === "PS2" ? [waiting[0]] : [] });
  server.registrations.clear();
  server.onPost = (path, body) => {
    if (path === "/registraties") {
      const r = body.lotnummer
        ? registration({ id: body.id, stapcode: "PS18", stapnaam: "Process Step 18", niveau: "lot", batchnummer: null, lotnummer: body.lotnummer, velden: [{ ...field("T18"), grens_min: 40, grens_max: 60 }],
          control_recipe: { code: "LCR-" + body.lotnummer, revisie: 1, baseline: "start", actuele_revisie: 1, receptfase: { element_code: "PH18", element_name: "Afvullen" }, instructies: [], middelen: [], vastgehouden: false } })
        : registration({ id: body.id, control_recipe: { code: "CR-B-2026-1751", revisie: 2, baseline: "change", actuele_revisie: 2, receptfase: { element_code: "PH2", element_name: "Drogen (revisie 2)" }, instructies: [], middelen: [], vastgehouden: false } });
      server.registrations.set(body.id, r); return r;
    }
    const m = /^\/registraties\/([^/]+)\/waarden$/.exec(path);
    if (m) {
      const r = structuredClone(server.registrations.get(m[1]));
      for (const w of body.waarden) { const v = r.velden.find((x) => x.code === w.veldcode); v.waarde = { id: w.id, setting: w.setting, gemeten: w.gemeten, markering: "ok", gecorrigeerd: false, ingevoerd_op: hours(0) }; }
      server.registrations.set(m[1], r); return r;
    }
    const c = /^\/registraties\/([^/]+)\/waarden\/[^/]+\/correctie$/.exec(path);
    if (c) return server.registrations.get(c[1]);
    return { ok: true };
  };
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
  await page.locator(".control-recipe", { hasText: "revisie 2" }).waitFor({ timeout: 5000 });
  check("47/77 na de start vanzelf revisie en status van de server", (await page.locator(".kop-rechts").innerText()).includes("Open") && !(await page.locator("#scherm").innerText()).includes("Nog niet verstuurd")
    && (await page.locator("#scherm").innerText()).includes("Drogen (revisie 2)"));
  // De vraag naar de registratie gaat vóór de start uit en krijgt pas daarna "niet gevonden".
  server.startDelay = 300; server.missingDelay = 1000;
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
  await page.locator(".control-recipe", { hasText: "revisie 2" }).waitFor({ timeout: 6000 });
  check("77 achterhaald antwoord niet gevonden verbergt een bevestigde start niet", (await page.getByText("Registratie niet gevonden").count()) === 0);
  server.startDelay = 0; server.missingDelay = 0;
  // Getypte, nog niet opgeslagen invoer blijft staan als de server intussen antwoordt.
  server.startDelay = 500;
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
  await page.locator("#g-T2").fill("42");
  await page.waitForTimeout(1200);
  check("77 verversing wist geen getypte invoer", (await page.locator("#g-T2").inputValue()) === "42");
  server.startDelay = 0;
  // Lijst die openstaat: het label Nog niet verstuurd verdwijnt na verzending.
  await clearQueue(page);
  server.mode = "offline";
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
  await page.locator(".kop-rechts", { hasText: "Nog niet verstuurd" }).waitFor();
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "Nog niet verstuurd" }).waitFor();
  server.work = (code) => ({ open: code === "PS2" ? [...server.registrations.values()].slice(-1) : [], wachtend: [] });
  server.mode = "online";
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".rij", { hasText: "Verder invullen" }).waitFor({ timeout: 8000 });
  check("77 open lijst toont na verzending de stand van de server", (await page.locator(".rij", { hasText: "Nog niet verstuurd" }).count()) === 0);

  // Zonder onderbreking van de verbinding: alleen het verzenden duurt even.
  await clearQueue(page); server.registrations.clear(); server.startDelay = 1500;
  server.work = (code) => ({ open: code === "PS2" ? [...server.registrations.values()] : [], wachtend: code === "PS2" && !server.registrations.size ? [waiting[0]] : [] });
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
  await page.locator(".kop-rechts", { hasText: "Nog niet verstuurd" }).waitFor();
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "Nog niet verstuurd" }).waitFor();
  await page.locator(".rij", { hasText: "Verder invullen" }).waitFor({ timeout: 6000 });
  check("77 open lijst ververst ook als de verbinding niet weg was", (await page.locator(".rij", { hasText: "Nog niet verstuurd" }).count()) === 0);

  // ---------- 128/84: lotstap met lotcontract: geen invoer vóór de receptgegevens ----------
  server.work = (code) => ({ open: [], wachtend: code === "PS18" ? [{ soort: "lot", nummer: "L-2026-1750", sinds: hours(-1), product: "P1", lot_contract_required: true }] : [] });
  server.startDelay = 1500;
  await go(page, "#/stap/PS18");
  await page.locator(".rij", { hasText: "L-2026-1750" }).getByRole("button", { name: "Start" }).click();
  await page.getByText("De receptgegevens van deze lotstap komen van de server").waitFor();
  check("128 geen invoervelden zolang het lotcontract ontbreekt", (await page.locator("#scherm input, #scherm select, .balk-onder").count()) === 0);
  const refused = await page.evaluate(async () => {
    const { slaWaardenOp } = await import("/invoer/src/registraties.ts"), { leesEigenRegistratie, registratieIdentiteit } = await import("/invoer/src/registratieopslag.ts");
    const id = location.hash.split("/")[2], copy = await leesEigenRegistratie(id, registratieIdentiteit());
    try { await slaWaardenOp(copy, [{ code: "T18", setting: null, gemeten: 50 }]); return ""; } catch (e) { return e.message; }
  });
  check("128 ook buiten het scherm om geen invoer", refused.includes("nog niet opgehaald"));
  await page.locator("#g-T18").waitFor({ timeout: 6000 });
  check("84/128 na bevestiging vanzelf lotcontract, fase en receptgrens", (await page.locator("#scherm").innerText()).includes("Lot-Control Recipe van lot L-2026-1750")
    && (await page.locator("#scherm").innerText()).includes("Receptfase PH18 — Afvullen") && (await page.locator(".veld-grens").first().innerText()).includes("40"));
  server.startDelay = 0;
  // Zonder verbinding: de start blijft bewaard, ook na herladen geen invoer; daarna met verbinding gewoon verder.
  await clearQueue(page); server.mode = "offline";
  await go(page, "#/stap/PS18");
  await page.locator(".rij", { hasText: "L-2026-1750" }).getByRole("button", { name: "Start" }).click();
  await page.getByText("Je start is bewaard op deze pc").waitFor();
  await page.reload();
  await page.getByText("Je start is bewaard op deze pc").waitFor({ timeout: 15000 });
  check("128 zonder verbinding na herladen: start bewaard, nog geen invoer", (await page.locator("#scherm input").count()) === 0);
  server.mode = "online";
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator("#g-T18").waitFor({ timeout: 8000 });
  check("128 met verbinding vanzelf verder", true);

  // ---------- #182: receptgegevens van de lotstap uit het werkpakket, ook zonder verbinding ----------
  await clearQueue(page);
  const APPLICATION = "ffffffff-1820-4182-8182-000000000001";
  const lotPackage = (extra = {}) => ({ lot_id: "ffffffff-1820-4182-8182-000000000002", lotnummer: "L-2026-1820", product: "P1", step_code: "PS18", application_id: APPLICATION, valid_until: hours(8), rework: null,
    context: { code: "LCR-L-2026-1820", revision: 1, occurrence: { element_code: "PH18", element_name: "Afvullen", repeat_no: 2, repeat_count: 2 },
      fields: [{ veld_code: "T18", parameter_code: "TEMP", target_value: 50, operating_lower: null, operating_upper: null, process_lower: 40, process_upper: 60, specification_lower: null, specification_upper: null, statistical_lower: null, statistical_upper: null }],
      instructions: [{ code: "I1", element_code: "PH18", phase: true, text: "Controleer de vulling", confirmation_required: true }], materials: [], materials_governed: false,
      equipment_options: [{ requirement_code: "LIJN", description: "Verpakkingslijn", required_count: 1, candidates: [{ equipment_code: "V-01", equipment_name: "Lijn 1", problem: null }] }] }, ...extra });
  let lots = [lotPackage()];
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [], lots });
  server.work = () => ({ open: [], wachtend: [] }); server.overview = [];
  const refreshPackage = async (n) => { await go(page, "#/stappen"); await tile(page, "Process Step 18").waitFor();
    await page.waitForFunction(async (v) => { const { leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); return (await leesWerkpakket())?.lots?.[0]?.valid_until === v; }, n); };
  await refreshPackage(lots[0].valid_until);
  server.mode = "offline"; await page.reload();
  await tile(page, "Process Step 18").waitFor({ timeout: 15000 });
  check("#182 tegel telt het lot uit het werkpakket", (await text(tile(page, "Process Step 18"))) === "1 klaar");
  await go(page, "#/stap/PS18");
  await page.locator(".rij", { hasText: "L-2026-1820" }).getByRole("button", { name: "Start" }).click();
  await page.locator("#g-T18").waitFor();
  const lotText = await page.locator("#scherm").innerText();
  check("#182 zonder verbinding meteen lotcontract, fase, grens, instructie en middel", lotText.includes("Lot-Control Recipe van lot L-2026-1820") && lotText.includes("(2e)")
    && lotText.includes("40,0 tot 60,0") && lotText.includes("Controleer de vulling") && lotText.includes("LIJN Verpakkingslijn"));
  await page.locator("#g-T18").fill("70"); await page.locator("#g-T18").blur();
  check("#182 markering volgt de receptgrens, niet de algemene grens", (await page.locator(".veld", { has: page.locator("#g-T18") }).getAttribute("data-markering")) === "buiten_grens");
  await page.locator("#g-T18").fill("51"); await page.getByRole("button", { name: "Opslaan" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await page.locator(".veld-waarde", { hasText: "51" }).waitFor();
  await page.reload(); await page.locator(".veld-waarde", { hasText: "51" }).waitFor({ timeout: 15000 });
  const postsBefore = server.posts.length;
  server.mode = "online"; await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".kop-rechts", { hasText: "Open" }).waitFor({ timeout: 8000 });
  const lotPosts = server.posts.slice(postsBefore).filter((p) => p.path.startsWith("/registraties"));
  check("#182 start noemt de receptfase waarvoor de gegevens golden; daarna de meting", lotPosts[0]?.body.lot_application_id === APPLICATION && lotPosts[0].body.lotnummer === "L-2026-1820"
    && lotPosts[1]?.body.waarden?.[0]?.gemeten === 51);
  // Verlopen pakket of niet-aantoonbare gegevens: starten kan, invoeren wacht op de server.
  for (const [name, extra] of [["verlopen", { valid_until: hours(-1) }], ["zonder gegevens", { valid_until: hours(7), context: null }]]) {
    lots = [lotPackage(extra)];
    await refreshPackage(lots[0].valid_until); server.mode = "offline"; await page.reload();
    await go(page, "#/stap/PS18");
    await page.locator(".rij", { hasText: "L-2026-1820" }).getByRole("button", { name: "Start" }).click();
    await page.getByText("Je start is bewaard op deze pc").waitFor();
    check(`#182 pakket ${name}: geen invoer op algemene grenzen`, (await page.locator("#scherm input").count()) === 0
      && await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return (await opslag.alle("wachtrij")).every((a) => a.body.lot_application_id === undefined); }));
    await clearQueue(page); server.mode = "online"; await page.reload();
  }

  // ---------- #165: invoer die binnenkomt tijdens het verwerken van een antwoord ----------
  const race = await page.evaluate(async (reg) => {
    const { opslag } = await import("/invoer/src/opslag.ts"), { registratieSleutel, registratieIdentiteit, bewaarEigenRegistratie, leesEigenRegistratie } = await import("/invoer/src/registratieopslag.ts");
    const { slaWaardenOp, registratie, corrigeer } = await import("/invoer/src/registraties.ts"), { queueIdle, verwerk } = await import("/invoer/src/wachtrij.ts");
    const identity = registratieIdentiteit(), original = opslag.putRegistrationCopy, out = {};
    const value = async () => (await leesEigenRegistratie(reg.id, identity)).velden.map((v) => [v.code, v.waarde?.gemeten ?? null, !!v.waarde?.wacht]);
    const rows = async () => (await opslag.alle("wachtrij")).filter((a) => a.registratieId === reg.id).length;
    // Vlak vóór het schrijven van het serverantwoord komt er een nieuwe meting bij.
    const during = (extra) => { let done = false; opslag.putRegistrationCopy = async (...args) => { if (!done) { done = true; await extra(); } return original.apply(opslag, args); }; };
    const save = async (code, gemeten) => slaWaardenOp(await leesEigenRegistratie(reg.id, identity), [{ code, setting: null, gemeten }]);
    try {
      await bewaarEigenRegistratie({ ...reg, lokaal: false }, identity, undefined);
      let seen;
      during(async () => { window.__pauseSend = true; await save("P2", 5); });
      const observe = opslag.updateQueueEntry;
      opslag.updateQueueEntry = async (...args) => { const r = await observe.apply(opslag, args); if (!seen) seen = [await value(), await rows()]; return r; };
      await save("P1", 4); await queueIdle(); await verwerk();
      opslag.updateQueueEntry = observe;
      out.answer = seen; out.after = [await value(), await rows()];
      // Openen (GET) terwijl er net invoer bijkomt.
      opslag.putRegistrationCopy = original;
      await bewaarEigenRegistratie({ ...reg, lokaal: false }, identity, undefined);
      during(() => save("P1", 7));
      const opened = await registratie(reg.id);
      out.open = opened.velden.find((v) => v.code === "P1").waarde?.gemeten ?? null;
      await queueIdle(); await verwerk();
      // Rechtstreeks antwoord (correctie) terwijl er net invoer bijkomt.
      opslag.putRegistrationCopy = original;
      await bewaarEigenRegistratie({ ...reg, lokaal: false }, identity, undefined);
      during(() => save("P2", 9));
      const corrected = await corrigeer(await leesEigenRegistratie(reg.id, identity), "P1", 3, undefined, "Fictief");
      out.direct = corrected.velden.find((v) => v.code === "P2").waarde?.gemeten ?? null;
    } finally { opslag.putRegistrationCopy = original; }
    await queueIdle(); await verwerk();
    out.rest = await rows();
    return out;
  }, (() => { const r = registration({ velden: [field("P1"), field("P2")] }); server.registrations.set(REG, r); return r; })());
  check("#165 nieuwere meting blijft staan bij een laat antwoord", JSON.stringify(race.answer[0]) === '[["P1",4,true],["P2",5,true]]' && race.answer[1] === 1);
  check("#165 na alle antwoorden geldt de stand van de server", JSON.stringify(race.after[0]) === '[["P1",4,false],["P2",5,false]]' && race.after[1] === 0);
  check("#165 openen overschrijft intussen ingevoerde waarde niet", race.open === 7);
  check("#165 ook een rechtstreeks antwoord laat nieuwere invoer staan, en alles is verstuurd", race.direct === 9 && race.rest === 0);
  // Twee tabbladen: invoer uit het andere tabblad, daarna zonder verbinding opnieuw openen.
  const second = await open();
  await second.goto(app + "#/hulp");
  const saveIn = (p, code, gemeten) => p.evaluate(async ({ id, code, gemeten }) => {
    const { slaWaardenOp } = await import("/invoer/src/registraties.ts"), { leesEigenRegistratie, registratieIdentiteit } = await import("/invoer/src/registratieopslag.ts"), { vernieuwRechten } = await import("/invoer/src/rechten.ts");
    await vernieuwRechten(); await slaWaardenOp(await leesEigenRegistratie(id, registratieIdentiteit()), [{ code, setting: null, gemeten }]);
  }, { id: REG, code, gemeten });
  server.registrations.set(REG, registration({ velden: [field("P1"), field("P2")] }));
  await page.evaluate(async (r) => { const { bewaarEigenRegistratie, registratieIdentiteit } = await import("/invoer/src/registratieopslag.ts"); await bewaarEigenRegistratie({ ...r, lokaal: false }, registratieIdentiteit(), undefined); }, server.registrations.get(REG));
  server.startDelay = 700;
  await saveIn(page, "P1", 4);
  await page.waitForTimeout(200);
  await saveIn(second, "P2", 5);
  await page.waitForTimeout(300); server.mode = "offline"; await page.waitForTimeout(600);
  await go(page, "#/reg/" + REG);
  await page.locator(".veld-waarde", { hasText: "5" }).waitFor({ timeout: 15000 });
  check("#165 tweede tabblad en opnieuw openen zonder verbinding: de meting staat er nog", (await page.locator("#scherm").innerText()).includes("Nog niet verstuurd"));
  server.mode = "online"; server.startDelay = 0;

  // ---------- #166: opnieuw ingelogd in een ander tabblad ----------
  await clearQueue(page);
  await go(page, "#/stappen"); await tile(page, "Process Step 2").waitFor();
  server.refuseToken = token();
  await page.evaluate(async () => { const { voegToe } = await import("/invoer/src/wachtrij.ts"); await voegToe({ omschrijving: "Fictieve stilstand", methode: "POST", pad: "/stilstand", body: { id: crypto.randomUUID(), stapcode: "PS1" } }); });
  await page.locator(".verbinding", { hasText: "Opnieuw inloggen nodig" }).waitFor({ timeout: 8000 });
  const before = server.posts.length;
  await second.evaluate((t) => localStorage.setItem("invoer.token", t), token("a", 1));
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 5000 });
  await page.waitForFunction(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return (await opslag.alle("wachtrij")).length === 0; });
  const sent = server.posts.slice(before).filter((p) => p.path === "/stilstand");
  check("#166 melding weg en invoer verstuurd na inloggen in een ander tabblad", sent.length === 1 && sent[0].authorization === "Bearer " + token("a", 1));
  server.refuseToken = null;
  // Een ander persoon in het andere tabblad: hier niets op diens naam versturen, en getypte tekst blijft staan.
  await go(page, "#/zoek"); await page.locator("#zoek").fill("B-2026-0001");
  await second.evaluate((t) => localStorage.setItem("invoer.token", t), token("b", 2));
  await page.getByText("In een ander tabblad van deze pc is opnieuw ingelogd").waitFor({ timeout: 5000 });
  check("#166 getypte tekst blijft staan bij een nieuwe aanmelding elders", (await page.locator("#zoek").inputValue()) === "B-2026-0001");
  await second.evaluate((t) => localStorage.setItem("invoer.token", t), token("a", 3));
  await second.close();

  // ---------- 54: zaak in gewone woorden ----------
  const zaak = (extra) => ({ id: crypto.randomUUID(), batchnummer: null, stapcode: null, registered_at: hours(-1), received_at: hours(-1), reason: "Fictief: geweigerd", status: "open", resolved_at: null, resolution_note: null, request_key: "x", ...extra });
  server.cases = [zaak({ source_path: `/registraties/${REG}/waarden`, context: { kind: "lot", number: "L-2026-1750", step_code: "PS18", step_name: "Process Step 18", recipe_phase: { element_code: "PH18", element_name: "Afvullen", repeat_no: 2, repeat_count: 2 } } }),
    zaak({ source_path: "/overdracht" }), zaak({ source_path: "/registraties", batchnummer: "B-2026-1751", stapcode: "PS2" })];
  await go(page, "#/wachtrij");
  await page.locator(".zaken li").nth(2).waitFor();
  const zaken = await page.locator(".zaken li").allInnerTexts();
  check("54 zaak noemt lot, stap, receptfase en handeling", zaken[0].includes("Lot L-2026-1750 · PS18 Process Step 18 · Receptfase PH18 — Afvullen (2e van 2)") && zaken[0].includes("Metingen"));
  check("54 geen technisch pad, ook niet zonder context of bij een oudere server", !zaken.join().includes("/registraties") && zaken[1].includes("Overdracht") && zaken[2].includes("Batch B-2026-1751 · PS2") && zaken[2].includes("Stap starten"));

  // ---------- 127: geschiedenis: herhaalde receptfase of nieuwe poging ----------
  const entry = (id, poging, phase) => ({ ...registration({ id, poging, status: "afgerond", afgerond_op: hours(0) }), recipe_phase: phase });
  server.history = { batchnummer: "B-2026-1751", status: "in_productie", lotnummer: null, product: "P1", besluiten: [], registraties: [
    entry("aaaaaaaa-1750-4175-8175-000000000011", 1, { element_code: "PH2", element_name: "Drogen 1", attempt_no: 1 }),
    entry("aaaaaaaa-1750-4175-8175-000000000012", 2, { element_code: "PH4", element_name: "Drogen 2", attempt_no: 1 }),
    entry("aaaaaaaa-1750-4175-8175-000000000013", 3, { element_code: "PH4", element_name: "Drogen 2", attempt_no: 2 })] };
  await go(page, "#/zoek/B-2026-1751");
  await page.getByRole("heading", { name: "Geschiedenis van de batch" }).waitFor();
  const rows = await page.locator("ul.lijst .rij").allInnerTexts();
  check("127 tweede receptfase is geen tweede poging; herbewerking wel", !rows[0].includes("poging") && rows[1].includes("Drogen 2") && !rows[1].includes("poging") && rows[2].includes("Process Step 2, poging 2"));

  // ---------- #181: herbewerking open ----------
  server.history = { ...server.history, rework: { processtap_code: "PS2", processtap_name: "Process Step 2", reason: "Fictief: te vochtig", ordered_at: hours(-1), status: "open" } };
  await go(page, "#/zoek/B-2026-1751");
  await page.getByText("Herbewerking vanaf PS2 Process Step 2: nog te starten. Reden: Fictief: te vochtig").waitFor();
  check("#181 batch toont een open herbewerking met stap en reden", true);

  // ---------- #167: keuzelijst Middelen breed genoeg ----------
  const equipment = { eis: "LIJN", omschrijving: "Verpakkingslijn", aantal: 1, gekozen: [], kandidaten: [{ middel: "V-01", naam: "Verpakkingslijn 1 grote zakken", reden: "in_use" }] };
  server.registrations.set(REG, registration({ stapcode: "PS18", niveau: "lot", batchnummer: null, lotnummer: "L-2026-1750", velden: [field("T18")], control_recipe: { code: "LCR-L-2026-1750", revisie: 1, baseline: "start", actuele_revisie: 1, middelkeuze: [equipment] } }));
  await clearQueue(page);
  for (const [width, height] of [[1280, 860], [800, 1100], [390, 800]]) {
    await page.setViewportSize({ width, height });
    await go(page, "#/reg/" + REG);
    await page.locator("#m-LIJN").waitFor();
    const fit = await page.evaluate(() => { const s = document.getElementById("m-LIJN"), c = document.createElement("canvas").getContext("2d"), style = getComputedStyle(s); c.font = `${style.fontWeight} ${style.fontSize} ${style.fontFamily}`;
      const longest = Math.max(...[...s.options].map((o) => c.measureText(o.text).width)); return { room: s.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight) - 24, longest, overflow: document.documentElement.scrollWidth - innerWidth, first: c.measureText("Maak een keuze").width }; });
    check(`#167 keuzelijst op ${width} px`, fit.overflow <= 0 && fit.room >= (width >= 800 ? fit.longest : fit.first));
    if (process.env.SHOTS) console.log(width, JSON.stringify(fit));
    if (process.env.SHOTS) await page.screenshot({ path: `${process.env.SHOTS}/167-${width}.png` });
  }
  assert.deepEqual(errors, [], "geen fouten in de pagina");
  await context.close();
}

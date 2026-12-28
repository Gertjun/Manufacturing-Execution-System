// #160 H1, #165, #166, #168 (D175): het hele invoerscherm in Chrome met een nagebootste server (alleen fictieve gegevens).
// Wordt aangeroepen vanuit offline-rechten.mjs, dat ook de vaste telling bewaakt.
import assert from "node:assert/strict";

export const REG = "aaaaaaaa-1750-4175-8175-000000000001", REVISION = "bbbbbbbb-1750-4175-8175-000000000001";
const EXPIRES = Math.floor(Date.now() / 1000) + 7200;
export const token = (sub = "a", mark = 0) => "test." + Buffer.from(JSON.stringify({ sub, operatorId: "persoon-" + sub, naam: "Operator " + sub.toUpperCase(),
  rol: "operator", mark, exp: EXPIRES })).toString("base64") + ".sig" + mark;
export const field = (code) => ({ code, naam: "Temperatuur " + code, soort: "meting", eenheid: "°C", grens_min: 0, grens_max: 100, tolerantie: null, tolerantie_soort: "absoluut",
  verplicht: true, decimalen: 1, gemeten_door: "productie", actief: true, waarde: null });
const step = (code, volgorde, niveau, extra = {}) => ({ code, naam: "Process Step " + code.slice(2), volgorde, niveau, is_lot_stap: false, soort: "proces", velden: [field("T" + code.slice(2))], grondstoffen: [], ...extra });
const STEPS = [step("PS1", 1, "batch"), step("PS2", 2, "batch"), step("PS16", 16, "lot", { is_lot_stap: true, velden: [] }), step("PS18", 18, "lot")];
export const hours = (n) => new Date(Date.now() + n * 3600e3).toISOString();
export const packageStep = (code, id = "cccccccc-1750-4175-8175-00000000000" + code.slice(2)) => ({ processtap_code: code, control_recipe_stap_id: id, element_code: "PH" + code.slice(2),
  element_name: "Fase " + code.slice(2), fields: [], instructions: [], equipment: [], materials: [] });
export const batch = (n, extra = {}) => ({ batch_id: "dddddddd-1750-4175-8175-00000000000" + n, batchnummer: "B-2026-175" + n, batch_status: "in_productie", product: "P1", job_order_code: "JO" + n,
  job_status: "in_execution", state: "running", held: false, valid_until: hours(8), ready_steps: ["PS2"], control_recipe: { code: "CR-B-2026-175" + n, revision: 1, revision_id: REVISION },
  steps: [packageStep("PS1"), packageStep("PS2")], materials_governed: false, rework: null, ...extra });
export const registration = (extra = {}) => ({ id: REG, stapcode: "PS2", stapnaam: "Process Step 2", niveau: "batch", batchnummer: "B-2026-1751", lotnummer: null, poging: 1, herbewerking_start: false,
  reden: null, status: "open", operator: "Operator A", pc: "PC-01", gestart_op: hours(-1), afgerond_op: null, product: "P1", velden: [field("T2")], grondstoffen: [], keuring: null, conflicten: [],
  control_recipe: null, ...extra });

export const API = /^\/(auth|config|batches|registraties|lots|werkvoorraad|planning|overdracht|meldingen|stilstand|keuringen|conflicten|gezondheid|control-recipe-changes)(\/|$)/;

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
  // Playwrights waitForFunction wacht niet op de uitkomst van een async functie; dit wel.
  const waitUntil = async (p, fn, arg, options = {}) => {
    for (const end = Date.now() + (options?.timeout ?? 8000); !(await p.evaluate(fn, arg));) { if (Date.now() > end) throw new Error("Niet op tijd: " + String(fn).slice(0, 160)); await p.waitForTimeout(50); }
  };
  const go = async (p, hash) => { await p.evaluate((h) => { location.hash = "#/hulp"; setTimeout(() => { location.hash = h; }, 30); }, hash); };
  const tile = (p, name) => p.locator(".tegel", { has: p.locator(".tegel-naam", { hasText: new RegExp("^" + name + "$") }) }).locator(".tegel-werk");
  const text = (l) => l.innerText().then((t) => t.replace(/\s+/g, " ").trim());
  const clearQueue = (p) => p.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
    await opslag.weg("cache", "confirmed-work:v1"); }); // #184: elke proef begint zonder eerdere bevestigingen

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
  check("122 tegel telt alleen wat kan starten en noemt de rest apart", (await text(tile(page, "Process Step 2"))) === "1 beschikbaar 2 kan nu niet starten");
  check("80 tegel PS16: te vormen lot telt, incompleet apart", (await text(tile(page, "Process Step 16"))) === "1 beschikbaar 1 nog niet compleet");
  await page.locator(".tegel", { hasText: "Process Step 2" }).click();
  await page.getByRole("heading", { name: "Kan nu niet starten (2)" }).waitFor();
  const lists = await page.evaluate(() => { const out = {}; for (const h of document.querySelectorAll("#scherm h2")) { const ul = h.nextElementSibling; out[h.textContent] = ul?.tagName === "UL"
    ? [...ul.querySelectorAll(".rij")].map((r) => r.querySelector(".rij-hoofd").textContent.match(/B-\d{4}-\d{4}/)[0] + (([...r.querySelectorAll("button")].some((b) => b.textContent === "Start")) ? "+" : "-")) : []; } return out; });
  check("122 vastgehouden en onuitvoerbare batch niet onder Klaar om te starten",
    JSON.stringify(lists["Klaar om te starten"]) === '["B-2026-1751+"]' && JSON.stringify(lists["Kan nu niet starten (2)"]) === '["B-2026-1752-","B-2026-1753-"]');

  // ---------- 59 en 70: herladen zonder verbinding ----------
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1), batch(4, { rework: { processtap_code: "PS2", reason: "Fictief: opnieuw drogen" } })] });
  server.work = () => ({ open: [], wachtend: [] }); server.overview = [];
  await go(page, "#/stappen"); await tile(page, "Process Step 2").waitFor();
  await waitUntil(page, async () => { const { leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); return (await leesWerkpakket())?.batches.length === 2; });
  server.mode = "offline";
  await page.reload();
  await tile(page, "Process Step 2").waitFor({ timeout: 15000 });
  check("59 stappenoverzicht na herladen zonder verbinding uit het werkpakket", (await text(tile(page, "Process Step 2"))) === "2 beschikbaar" && (await page.getByText("Laatst bekende stand").count()) === 1);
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
  await page.locator(".control-recipe", { hasText: "revisie 2" }).waitFor({ state: "attached", timeout: 5000 });
  check("47/77 na de start vanzelf revisie en status van de server", !(await page.locator("#scherm").innerText()).includes("Nog niet verstuurd")
    && (await page.locator("#scherm").innerText()).includes("Drogen (revisie 2)"));
  // De vraag naar de registratie gaat vóór de start uit en krijgt pas daarna "niet gevonden".
  server.startDelay = 300; server.missingDelay = 1000;
  await go(page, "#/stap/PS2");
  await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
  await page.locator(".control-recipe", { hasText: "revisie 2" }).waitFor({ state: "attached", timeout: 6000 });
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
  await page.locator(".rij", { hasText: "Nog niet verstuurd" }).waitFor({ state: "detached", timeout: 8000 });
  check("77 open lijst toont na verzending de stand van de server", true);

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
  check("84/128 na bevestiging vanzelf lotcontract, fase en receptgrens", (await page.locator("#scherm").textContent()).includes("Lot-Control Recipe van lot L-2026-1750")
    && (await page.locator("#scherm").textContent()).includes("Receptfase PH18 — Afvullen") && (await page.locator(".veld-grens").first().innerText()).includes("40"));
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
    await waitUntil(page, async (v) => { const { leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); return (await leesWerkpakket())?.lots?.[0]?.valid_until === v; }, n); };
  await refreshPackage(lots[0].valid_until);
  server.mode = "offline"; await page.reload();
  await tile(page, "Process Step 18").waitFor({ timeout: 15000 });
  check("#182 tegel telt het lot uit het werkpakket", (await text(tile(page, "Process Step 18"))) === "1 beschikbaar");
  await go(page, "#/stap/PS18");
  await page.locator(".rij", { hasText: "L-2026-1820" }).getByRole("button", { name: "Start" }).click();
  await page.locator("#g-T18").waitFor();
  const lotText = await page.locator("#scherm").textContent();
  check("#182 zonder verbinding meteen lotcontract, fase, grens, instructie en middel", lotText.includes("Lot-Control Recipe van lot L-2026-1820") && lotText.includes("(2e)")
    && lotText.includes("ussen 40 en 60") && lotText.includes("Eerst doen: controleer de vulling") && lotText.includes("Verpakkingslijn"));
  await page.locator("#g-T18").fill("70"); await page.locator("#g-T18").blur();
  check("#182 markering volgt de receptgrens, niet de algemene grens", (await page.locator(".veld", { has: page.locator("#g-T18") }).getAttribute("data-markering")) === "buiten_grens");
  await page.locator("#g-T18").fill("51"); await page.getByRole("button", { name: "Opslaan" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await page.locator(".veld-waarde", { hasText: "51" }).waitFor();
  await page.reload(); await page.locator(".veld-waarde", { hasText: "51" }).waitFor({ timeout: 15000 });
  const postsBefore = server.posts.length;
  server.mode = "online"; await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".kop-rechts .label-info").waitFor({ state: "detached", timeout: 8000 });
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
  await waitUntil(page, async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return (await opslag.alle("wachtrij")).length === 0; });
  const sent = server.posts.slice(before).filter((p) => p.path === "/stilstand");
  check("#166 melding weg en invoer verstuurd na inloggen in een ander tabblad", sent.length === 1 && sent[0].authorization === "Bearer " + token("a", 1));
  server.refuseToken = null;
  // Een ander persoon in het andere tabblad: hier niets op diens naam versturen, en getypte tekst blijft staan.
  await go(page, "#/zoek"); await page.locator("#zoek").fill("B-2026-0001");
  await second.evaluate((t) => localStorage.setItem("invoer.token", t), token("b", 2));
  await page.getByText("Op deze pc is intussen iemand anders ingelogd").waitFor({ timeout: 5000 });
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

  // ---------- G-H1-B1 (D177): verwachte poging, weging, aanmelding elders, verversen ----------
  const REWORK = "99999999-1770-4177-8177-000000000001", BASIS = "99999999-1770-4177-8177-000000000002";
  const baseWork = (code) => ({ open: [], wachtend: code === "PS2" ? [{ ...waiting[0], start_expectation: { attempt: 2, rework_id: REWORK } }] : [] });
  const resetTo = async (hash) => { server.mode = "online"; server.hang.clear(); server.startDelay = 0; await clearQueue(page); await go(page, hash); };
  const queue = () => page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return opslag.alle("wachtrij"); });
  const toast = (part) => page.getByText(part).first();
  const loginAs = (p, sub, mark) => p.evaluate((t) => localStorage.setItem("invoer.token", t), token(sub, mark));
  const startPosts = (from) => server.posts.slice(from).filter((p) => p.path === "/registraties").map((p) => p.body);
  lots = []; server.registrations.clear();
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1, { attempts: { PS1: 1, PS2: 4 }, rework: { id: REWORK, processtap_code: "PS2", reason: "Fictief: opnieuw" } })], lots });
  server.work = baseWork; server.overview = [];
  await resetTo("#/stap/PS2");
  let mark = server.posts.length;
  await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
  await page.locator("#g-T2").waitFor();
  await page.waitForFunction(() => document.querySelector(".kop-rechts") && !document.querySelector(".kop-rechts").textContent.includes("Nog niet verstuurd"), null, { timeout: 6000 });
  check("02 start noemt de poging en herbewerking uit de lijst", startPosts(mark)[0]?.expected_attempt === 2 && startPosts(mark)[0].expected_rework_id === REWORK);

  // Zonder verbinding uit het werkpakket; een ouder pakket noemt niets, en dan gaat er ook niets mee.
  for (const [name, extra, wanted] of [["met herbewerking", {}, [5, REWORK]], ["zonder herbewerking", { rework: null }, [5, null]], ["ouder pakket", { attempts: undefined }, [undefined, undefined]]]) {
    server.work = () => ({ open: [], wachtend: [] });
    const until = hours(6 + Math.random());
    server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: until, batches: [batch(1, { attempts: { PS1: 1, PS2: 4 }, rework: { id: REWORK, processtap_code: "PS2", reason: "Fictief: opnieuw" }, ...extra })] });
    await resetTo("#/stap/PS2");
    await waitUntil(page, async (u) => { const { leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); return (await leesWerkpakket())?.offline_valid_until === u; }, until);
    await page.waitForFunction(() => document.querySelectorAll("#scherm p.leeg").length === 2);
    server.mode = "offline"; await go(page, "#/stap/PS2");
    await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click();
    await page.locator("#g-T2").waitFor();
    const body = (await queue())[0].body;
    check("02 start uit het werkpakket: " + name, body.expected_attempt === wanted[0] && body.expected_rework_id === wanted[1] && ("expected_attempt" in body) === (wanted[0] !== undefined));
  }

  // 01: de weging gaat mee; wijken de vastgelegde grenzen af, dan blijft de melding tot de medewerker bevestigt.
  lots = [lotPackage({ expectation: { attempt: 3, rework_id: null }, valid_until: hours(7.5) })]; lots[0].context.weighing_basis = [BASIS];
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [], lots });
  server.work = (code) => ({ open: [], wachtend: [], ...(code === "PS18" && [...server.registrations.values()].some((r) => r.start_context_changes) ? { start_notices: [{ id: [...server.registrations.keys()].at(-1), lotnummer: "L-2026-1820" }] } : {}) });
  await resetTo("#/stappen"); await refreshPackage(lots[0].valid_until);
  const plainPost = server.onPost, changes = [{ kind: "field", code: "T18", unit: "kg", shown: { target_value: 1639, process_lower: 1519, process_upper: 1759 }, applied: { target_value: 1475, process_lower: 1367, process_upper: 1583 } },
    { kind: "material", code: "G-01", unit: "kg", shown: { quantity: 10 }, applied: { quantity: 9 } }];
  server.onPost = (path, body) => {
    if (path.endsWith("/startgegevens/bevestigen")) { const r = server.registrations.get(path.split("/")[2]); delete r.start_context_changes; return r; }
    const r = plainPost(path, body); if (path === "/registraties" && body.weighing_basis) r.start_context_changes = changes; return r;
  };
  server.mode = "offline"; await go(page, "#/stap/PS18");
  await page.locator(".rij", { hasText: "L-2026-1820" }).getByRole("button", { name: "Start" }).click();
  await page.locator("#g-T18").fill("51"); await page.getByRole("button", { name: "Opslaan" }).click();
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await page.locator(".veld-waarde", { hasText: "51" }).waitFor();
  mark = server.posts.length; server.mode = "online"; await page.evaluate(() => window.dispatchEvent(new Event("online")));
  const notice = page.locator(".start-context");
  await notice.waitFor({ timeout: 8000 });
  check("01 start noemt de weging en de verwachte poging", JSON.stringify(startPosts(mark)[0].weighing_basis) === JSON.stringify([BASIS]) && startPosts(mark)[0].expected_attempt === 3 && startPosts(mark)[0].expected_rework_id === null);
  const noticeText = await text(notice);
  check("01 melding toont oude en nieuwe grenzen en hoeveelheid", noticeText.includes("T18: op je scherm doel 1.639,0 kg, proces 1.519,0 tot 1.759,0 kg; nu geldt doel 1.475,0 kg, proces 1.367,0 tot 1.583,0 kg") && noticeText.includes("G-01: op je scherm 10 kg; nu geldt 9 kg"));
  if (process.env.SHOTS) for (const [w, h] of [[1280, 860], [390, 800]]) { await page.setViewportSize({ width: w, height: h }); await page.screenshot({ path: `${process.env.SHOTS}/notice-${w}.png` }); }
  await page.setViewportSize({ width: 1280, height: 860 });
  await go(page, "#/stap/PS18"); await page.locator(".start-notices a", { hasText: "L-2026-1820" }).click();
  await notice.waitFor();
  check("01 melding blijft staan en is vanuit de stap te vinden", (await notice.getByRole("button", { name: "Waarden gecontroleerd" }).isEnabled()));
  await notice.getByRole("button", { name: "Waarden gecontroleerd" }).click();
  await notice.waitFor({ state: "detached" });
  await go(page, "#/stap/PS18"); await page.getByRole("heading", { name: "Klaar om te starten" }).waitFor();
  check("01 na bevestigen is de melding overal weg", (await page.locator(".start-notices").count()) === 0 && server.posts.at(-1).path.endsWith("/startgegevens/bevestigen"));
  server.onPost = plainPost; lots = [];
  server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1)] });

  // 03 en 04: aanmelding in een ander tabblad terwijl er iets openstaat.
  const other = await open(); await other.goto(app + "#/hulp");
  const openForm = async () => { server.registrations.set(REG, registration()); await resetTo("#/reg/" + REG); await page.locator("#g-T2").fill("42"); };
  const saveForm = async () => { await page.getByRole("button", { name: "Opslaan" }).click(); await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click(); };
  await loginAs(other, "a", 10); await page.waitForTimeout(300);
  await openForm(); const asked = server.requests.length;
  await loginAs(other, "a", 11);
  await waitUntil(page, async () => { const { rechten } = await import("/invoer/src/rechten.ts"); return !!rechten(); }, null, { timeout: 5000 });
  check("03 zelfde persoon: bevoegdheden opnieuw opgehaald, getypte waarde staat er nog", server.requests.slice(asked).includes("GET /auth/permissions") && (await page.locator("#g-T2").inputValue()) === "42");
  await saveForm(); await page.locator(".veld-waarde", { hasText: "42" }).waitFor({ timeout: 6000 });
  check("03 zelfde persoon: Opslaan werkt", server.posts.at(-1).body.waarden?.[0]?.gemeten === 42 && server.posts.at(-1).authorization === "Bearer " + token("a", 11));
  // Mislukt opslaan is nooit stil.
  await openForm(); const allRights = server.permissions;
  server.permissions = { ...allRights, global: ["execution.read", "execution.start"] };
  await loginAs(other, "a", 12); await page.waitForTimeout(500);
  await saveForm(); await page.locator("#melding, .melding, [role=status], [role=alert]").filter({ hasText: /bevoegd|MES/i }).first().waitFor({ timeout: 4000 });
  check("03 mislukt opslaan geeft een melding en laat de waarde staan", (await page.locator("#g-T2").inputValue()) === "42" && (await queue()).length === 0);
  server.permissions = allRights;
  // Iemand anders: weigeren, ook als het venster al openstond.
  await loginAs(other, "a", 13); await page.waitForTimeout(300);
  await openForm(); await page.getByRole("button", { name: "Opslaan" }).click(); await page.getByRole("dialog").waitFor();
  mark = server.posts.length; await loginAs(other, "b", 14); await page.waitForTimeout(500);
  await page.getByRole("dialog").getByRole("button", { name: "Opslaan" }).click();
  await toast("Op deze pc is intussen iemand anders ingelogd").waitFor(); await page.waitForTimeout(1500);
  check("04 bevestigingsvenster van een ander: niets opgeslagen, waarde blijft staan", (await queue()).length === 0 && server.posts.length === mark && (await page.locator("#g-T2").inputValue()) === "42");
  await page.waitForTimeout(6000);
  // Bevinding 12: de waarschuwing blijft staan en opslaan kan zichtbaar niet, ook niet na opnieuw typen.
  await page.locator("#g-T2").fill("43");
  check("04 opnieuw geopend venster op hetzelfde scherm: nog steeds geweigerd", await page.locator("#other-person").isVisible() && await page.getByRole("button", { name: "Opslaan" }).isDisabled() && (await queue()).length === 0 && server.posts.length === mark);
  const direct = await page.evaluate(async () => { const { stuur } = await import("/invoer/src/api.ts"), { voegToe } = await import("/invoer/src/wachtrij.ts"); const out = [];
    for (const f of [() => stuur("POST", "/meldingen/alles-gelezen"), () => voegToe({ omschrijving: "Fictief", methode: "POST", pad: "/overdracht", body: { id: crypto.randomUUID() } })]) try { await f(); out.push(""); } catch (e) { out.push(e.message); } return out; });
  check("04 ook rechtstreeks opslaan en de wachtrij weigeren", direct.every((m) => m.includes("iemand anders ingelogd")) && server.posts.length === mark);
  // Stilstandvenster op een lijst.
  await loginAs(other, "a", 15); await page.waitForTimeout(300);
  const causes = server.answer; server.answer = async (url, request) => url.pathname === "/stilstand/oorzaken" ? [{ code: "ST1", naam: "Fictieve storing", categorie: "storing" }] : causes(url, request);
  server.work = baseWork; await resetTo("#/stap/PS2");
  await page.getByRole("button", { name: "Stilstand melden" }).click(); await page.getByRole("dialog").waitFor(); await page.locator("#v-oorzaak").selectOption("ST1");
  // Het venster blijft staan terwijl het scherm erachter al van de ander is: dan telt wie het venster opende.
  mark = server.posts.length; await loginAs(other, "b", 16); await page.waitForTimeout(300);
  await page.evaluate(() => { location.hash = "#/stappen"; }); await tile(page, "Process Step 2").waitFor();
  await page.getByRole("dialog").getByRole("button", { name: "Stilstand melden" }).click();
  await toast("Op deze pc is intussen iemand anders ingelogd").waitFor(); await page.waitForTimeout(1500);
  check("04 stilstandvenster van een ander: niets gemeld", (await queue()).length === 0 && server.posts.length === mark);
  await loginAs(other, "a", 17); await other.close(); await page.waitForTimeout(300);

  // 06: een open venster overleeft het terugkomen van de verbinding; daarna ververst de lijst alsnog.
  await resetTo("#/stap/PS2"); await page.locator(".rij", { hasText: "B-2026-1751" }).waitFor();
  server.mode = "offline"; await page.evaluate(() => window.dispatchEvent(new Event("offline")));
  await page.locator(".verbinding", { hasText: /Geen verbinding|Offline/i }).waitFor({ timeout: 12000 });
  await page.evaluate(async () => { const { vraag } = await import("/invoer/src/ui.ts"); void vraag("Fictief venster", [{ naam: "x", label: "X", optioneel: true }], "Klaar"); document.querySelector("#scherm h1").dataset.kept = "1"; });
  server.mode = "online"; await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 12000 }); await page.waitForTimeout(800);
  check("06 terug online met open venster: de lijst wordt niet vervangen", (await page.locator("#scherm h1[data-kept]").count()) === 1);
  await page.getByRole("dialog").getByRole("button", { name: "Terug" }).click();
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator("#scherm h1[data-kept]").waitFor({ state: "detached", timeout: 20000 });
  check("06 na het sluiten ververst de lijst alsnog", true);
  const selects = await page.evaluate(async () => { const { unsavedWork } = await import("/invoer/src/unsaved.ts"); const s = document.createElement("select"); s.innerHTML = "<option>a</option><option selected>b</option><option>c</option>";
    document.getElementById("scherm").append(s); const before = unsavedWork(); s.selectedIndex = 2; const after = unsavedWork(); s.remove(); return [before, after]; });
  check("06 een gewijzigde keuzelijst telt als werk, een beginkeuze niet", selects[0] === false && selects[1] === true);

  // 10: de lijst blijft staan zolang alleen de bevoegdhedenvraag hangt.
  await page.waitForTimeout(500); await page.locator(".rij", { hasText: "B-2026-1751" }).waitFor();
  server.mode = "offline"; await page.evaluate(() => window.dispatchEvent(new Event("offline")));
  await page.locator(".verbinding", { hasText: /Geen verbinding|Offline/i }).waitFor({ timeout: 12000 });
  server.hang.add("/auth/permissions"); server.mode = "online"; await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 12000 });
  let kept = true; for (let i = 0; i < 12; i++) { await page.waitForTimeout(250); kept &&= (await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).count()) === 1; }
  check("10 lijst blijft staan en bruikbaar zolang de bevoegdhedenvraag hangt", kept && (await page.getByRole("heading", { name: "Even geduld" }).count()) === 0);
  server.hang.clear();

  // 09: invoer van een collega voor dezelfde registratie houdt het verversen niet tegen; een gekozen middel wel.
  const pendingReg = async () => { server.registrations.clear(); server.work = baseWork; await resetTo("#/stap/PS2"); server.startDelay = 1500;
    await page.locator(".rij", { hasText: "B-2026-1751" }).getByRole("button", { name: "Start" }).click(); await page.locator("#g-T2").waitFor(); return page.evaluate(() => location.hash.split("/")[2]); };
  const colleagueReg = await pendingReg();
  await page.evaluate(async (id) => { const { opslag } = await import("/invoer/src/opslag.ts"); await opslag.voegActiesToe([{ omschrijving: "Van een collega", methode: "POST", pad: `/registraties/${id}/waarden`, body: { waarden: [] }, registratieId: id,
    status: "wacht", aangemaakt: new Date().toISOString(), userId: "c", operatorId: "persoon-c", requestKey: crypto.randomUUID() }], undefined, () => undefined); }, colleagueReg);
  await page.waitForFunction(() => document.querySelector(".kop-rechts") && !document.querySelector(".kop-rechts").textContent.includes("Nog niet verstuurd"), null, { timeout: 8000 });
  check("09 wachtende invoer van een collega houdt het verversen niet tegen", (await queue()).length === 1);
  for (const [name, act] of [["gekozen middel", () => page.evaluate(() => { const s = document.createElement("select"); s.innerHTML = "<option value=''>-</option><option>V-01</option>"; document.getElementById("scherm").append(s); s.selectedIndex = 1; })],
    ["open venster", () => page.evaluate(async () => { const { bevestig } = await import("/invoer/src/ui.ts"); void bevestig("Fictief", "Venster", "Klaar"); })]]) {
    await pendingReg(); await act(); await page.waitForTimeout(2500);
    check("05 verversen wacht bij " + name, (await page.locator(".kop-rechts").innerText()).includes("Nog niet verstuurd"));
    if (name === "open venster") await page.getByRole("dialog").getByRole("button", { name: "Terug" }).click();
  }

  // 05: verlopen batchpakket, bevoegdheden na afloop van het pakket, weigering wist de bewaarde bevoegdheden.
  const setValidity = async (batchUntil, packageUntil) => { server.work = () => ({ open: [], wachtend: [] });
    server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: packageUntil, batches: [batch(1, { valid_until: batchUntil })] });
    await resetTo("#/stap/PS2"); await waitUntil(page, async ([u, b]) => { const { leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); const p = await leesWerkpakket(); return p?.offline_valid_until === u && p.batches[0]?.valid_until === b; }, [packageUntil, batchUntil]); };
  await setValidity(hours(-0.1), hours(8)); server.mode = "offline"; await go(page, "#/stap/PS2");
  await page.getByRole("heading", { name: "Kan nu niet starten (1)" }).waitFor({ timeout: 10000 });
  const expired = await page.evaluate(async () => { const { startStap } = await import("/invoer/src/registraties.ts"), { leesWerkpakket, toepassingsStart } = await import("/invoer/src/werkpakket.ts"); const p = await leesWerkpakket();
    try { await startStap("PS2", { batchnummer: "B-2026-1751" }, { selection: toepassingsStart(p.batches[0], "PS2", 2), packageRequired: true }, "P1"); return ""; } catch (e) { return e.message; } });
  check("05 verlopen batchpakket: geen startknop en ook buiten het scherm geen start", expired.includes("verlopen") && (await page.getByRole("button", { name: "Start", exact: true }).count()) === 0 && (await queue()).length === 0);
  const storedRights = () => page.evaluate(async () => { const { bewaardeRechten } = await import("/invoer/src/werkpakket.ts"), { sessie } = await import("/invoer/src/sessie.ts"); return !!(await bewaardeRechten(sessie.token)); });
  await setValidity(hours(8), hours(8)); const validRights = await storedRights();
  await setValidity(hours(8), hours(-0.1));
  check("05 bewaarde bevoegdheden gelden niet na afloop van het pakket", validRights && !(await storedRights()));
  await setValidity(hours(8), hours(8)); server.permissions = { __status: 403, body: { fout: "Geen toegang" } };
  await page.evaluate(async () => { const { vernieuwWerkpakket } = await import("/invoer/src/werkpakket.ts"); await vernieuwWerkpakket(); });
  check("05 een weigering wist de bewaarde bevoegdheden", !(await storedRights()));
  server.permissions = allRights; server.answer = causes; server.startDelay = 0; await resetTo("#/stappen");

  // ---------- G-H1-B2 (D178): nieuwste bron, opnieuw inloggen met een open venster, bevestigen na verbinding ----------
  {
    const A = "99999999-1780-4178-8178-00000000000a", B = "99999999-1780-4178-8178-00000000000b";
    const baseAnswer = server.answer, basePost = server.onPost, baseRights = server.permissions;
    const OTHER = "iemand anders ingelogd";
    const step2 = (name, fn) => fn().catch((e) => check(`${name}: ${e.message.split("\n")[0]}`, false));
    const row = (nr) => page.locator(".rij", { hasText: nr });
    const packageHas = (id) => waitUntil(page, async (r) => { const { leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); return JSON.stringify(await leesWerkpakket()).includes(r); }, id);
    const goOffline = async () => { server.mode = "offline"; await page.evaluate(() => window.dispatchEvent(new Event("offline"))); };
    const goOnline = async () => { server.mode = "online"; await page.evaluate(() => window.dispatchEvent(new Event("online"))); };
    const pack = (batches, lotsNow = []) => () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches, lots: lotsNow });
    const lotRow = (attempt, id, reason) => ({ soort: "lot", nummer: "L-2026-1820", sinds: hours(-1), product: "P1", lot_contract_required: true, herbewerking: reason, start_expectation: { attempt, rework_id: id } });
    const lotNow = (attempt, id, reason, basis = B) => { const l = lotPackage({ expectation: { attempt, rework_id: id }, rework: reason, valid_until: hours(7) }); l.context.weighing_basis = [basis]; return l; };
    const batchRow = (attempt, id, reason) => ({ soort: "batch", nummer: "B-2026-1751", sinds: hours(-1), product: "P1", recipe_application_required: true, herbewerking: reason, start_expectation: { attempt, rework_id: id } });
    const batchNow = (count, id, reason, extra = {}) => batch(1, { attempts: { PS2: count }, rework: { id, processtap_code: "PS2", reason }, ...extra });
    const startOffline = async (hash, nr, input) => {
      const shownText = await row(nr).innerText();
      await row(nr).getByRole("button", { name: "Start", exact: true }).click(); await page.waitForFunction(() => location.hash.startsWith("#/reg/"));
      if (input) await page.locator(input).waitFor(); else await page.getByText("Je start is bewaard op deze pc").waitFor();
      return { shownText, body: (await queue())[0].body };
    };

    // B2-01: de lijst is ouder dan het werkpakket (een collega deed opdracht A; daarna kwam opdracht B).
    await step2("B2-01 lot", async () => {
      server.registrations.clear(); server.overview = [];
      server.work = (code) => ({ open: [], wachtend: code === "PS18" ? [lotRow(2, A, "Fictief: opdracht een")] : [] }); server.package = pack([], [lotNow(2, A, "Fictief: opdracht een", A)]);
      await resetTo("#/stap/PS18"); await row("L-2026-1820").waitFor(); await packageHas(A);
      server.package = pack([], [lotNow(3, B, "Fictief: opdracht twee")]); await go(page, "#/stap/PS1"); await packageHas(B);
      await goOffline(); await go(page, "#/stap/PS18"); await page.getByText("Laatst bekende stand").waitFor({ timeout: 12000 });
      const r = await startOffline("#/stap/PS18", "L-2026-1820", "#g-T18");
      check("B2-01 lot: getoonde opdracht, verwachting en weging komen uit het nieuwere werkpakket", r.shownText.includes("opdracht twee") && r.body.expected_attempt === 3 && r.body.expected_rework_id === B && r.body.weighing_basis?.[0] === B);
    });
    await step2("B2-01 batch", async () => {
      server.work = (code) => ({ open: [], wachtend: code === "PS2" ? [batchRow(2, A, "Fictief: opdracht een")] : [] }); server.package = pack([batchNow(1, A, "Fictief: opdracht een")]);
      await resetTo("#/stap/PS2"); await row("B-2026-1751").waitFor(); await packageHas(A);
      server.package = pack([batchNow(2, B, "Fictief: opdracht twee")]); await go(page, "#/stap/PS1"); await packageHas(B);
      await goOffline(); await go(page, "#/stap/PS2"); await page.getByText("Laatst bekende stand").waitFor({ timeout: 12000 });
      const r = await startOffline("#/stap/PS2", "B-2026-1751", "#g-T2");
      check("B2-01 batch: getoonde opdracht en verwachting komen uit het nieuwere werkpakket", r.shownText.includes("opdracht twee") && r.body.expected_attempt === 3 && r.body.expected_rework_id === B);
    });
    await step2("B2-01 verder", async () => {
      // Bezig volgens de oude lijst, volgens het nieuwere pakket opnieuw te starten; en andersom: intussen al verder.
      server.work = (code) => ({ open: code === "PS2" ? [registration()] : [], wachtend: code === "PS2" ? [{ ...batchRow(1, null, null), nummer: "B-2026-1752" }] : [] });
      server.package = pack([batch(1, { attempts: { PS2: 1 }, ready_steps: [] }), batch(2, { attempts: {} })]);
      await resetTo("#/stap/PS2"); await row("B-2026-1752").waitFor(); await packageHas("B-2026-1752");
      server.package = pack([batchNow(1, B, "Fictief: opdracht twee"), batch(2, { attempts: { PS2: 1 }, ready_steps: ["PS16"] })]); await go(page, "#/stap/PS1"); await packageHas(B);
      await goOffline(); await go(page, "#/stap/PS2"); await page.getByText("Laatst bekende stand").waitFor({ timeout: 12000 });
      check("B2-01 stap die intussen klaar was, is opnieuw te starten en staat niet meer als bezig", (await row("B-2026-1751").count()) === 1 && (await row("B-2026-1751").getByRole("button", { name: "Start", exact: true }).count()) === 1);
      check("B2-01 batch die intussen verder is, is hier niet meer te starten", (await row("B-2026-1752").count()) === 0);
    });
    await step2("B2-01 nieuwere lijst", async () => {
      // De lijst is nieuwer (het pakket kon niet worden vernieuwd): dan geen oude grenzen uit het pakket.
      server.work = () => ({ open: [], wachtend: [] }); server.package = pack([batch(1, { attempts: { PS2: 0 } })], [lotNow(2, A, "Fictief: opdracht een", A)]);
      await resetTo("#/stap/PS1"); await packageHas(A);
      server.work = (code) => ({ open: [], wachtend: code === "PS18" ? [lotRow(3, B, "Fictief: opdracht twee")] : [] }); server.package = () => ({ __status: 500, body: { fout: "Fictief" } });
      await go(page, "#/stap/PS18"); await row("L-2026-1820").waitFor(); await go(page, "#/stap/PS2"); await page.getByRole("heading", { name: "Klaar om te starten" }).waitFor();
      await goOffline(); await go(page, "#/stap/PS2"); await page.getByText("Laatst bekende stand").waitFor({ timeout: 12000 });
      check("B2-01 nieuwere lijst: wat het oudere pakket nog noemt, komt er niet bij", (await row("B-2026-1751").count()) === 0);
      await go(page, "#/stap/PS18"); await row("L-2026-1820").waitFor({ timeout: 12000 });
      const r = await startOffline("#/stap/PS18", "L-2026-1820", null);
      check("B2-01 nieuwere lijst: opdracht uit de lijst, geen receptgegevens uit het oudere pakket", r.shownText.includes("opdracht twee") && r.body.expected_attempt === 3 && r.body.expected_rework_id === B && !("lot_application_id" in r.body));
    });
    server.package = pack([batch(1)]); server.work = baseWork; server.registrations.clear();

    // B2-02: opnieuw ingelogd in een ander tabblad terwijl een venster openstaat.
    const other = await open(); await other.goto(app + "#/hulp");
    let sent = 0;
    const login = async (sub, mark, wait = 400) => { await loginAs(other, sub, mark); await page.waitForTimeout(wait); };
    const EQUIPMENT = { id: "77777777-1780-4178-8178-000000000001", code: "M-01", name: "Fictieve menger", open_downtime_id: null };
    let slowRights = 0, choices = [EQUIPMENT];
    server.answer = async (url, request) => {
      if (url.pathname === "/auth/permissions" && slowRights) await new Promise((r) => setTimeout(r, slowRights));
      if (url.pathname === "/stilstand/oorzaken") return [{ code: "ST1", naam: "Fictieve storing", categorie: "storing" }];
      if (url.pathname === "/stilstand/middelen/keuzes") return choices;
      return baseAnswer(url, request);
    };
    server.permissions = { ...baseRights, global: [...baseRights.global, "inspection.read", "inspection.decide", "execution.hold", "execution.correct", "handover.read", "handover.record"] };
    const dialog = page.getByRole("dialog"), posted = (from, path) => server.posts.slice(from).filter((p) => p.path === path);
    const INSPECTION = "88888888-1780-4178-8178-000000000001";
    const openDecision = async (mark) => {
      await login("a", mark); server.registrations.set(REG, registration({ status: "afgerond", afgerond_op: hours(0), keuring: { id: INSPECTION, status: "open", reden: null } }));
      server.onPost = (path) => path.startsWith("/keuringen/") ? registration({ status: "afgerond", afgerond_op: hours(0), keuring: { id: INSPECTION, status: "afgekeurd", reden: "Fictief" } }) : { ok: true };
      await resetTo("#/reg/" + REG); await page.getByRole("button", { name: "Afkeuren" }).click();
      await dialog.locator("input").fill("Fictief: afkeur"); await dialog.getByRole("button", { name: "Afkeuren" }).click();
      await dialog.locator("input[type=password]").waitFor(); sent = server.posts.length;
    };
    await step2("B2-02 keuring", async () => {
      await openDecision(20); await login("a", 21);
      await dialog.locator("input[type=password]").fill("fictief"); await dialog.getByRole("button", { name: "Besluit bevestigen" }).click();
      await toast("B-2026-1751 afgekeurd").waitFor({ timeout: 6000 });
      const p = posted(sent, `/keuringen/${INSPECTION}/besluit`);
      check("B2-02 keuringsbesluit gaat door na opnieuw inloggen, met de nieuwe aanmelding", p.length === 1 && p[0].body.besluit === "afgekeurd" && p[0].authorization === "Bearer " + token("a", 21));
    });
    await step2("B2-02 keuring ander", async () => {
      await openDecision(22); await login("b", 23);
      await dialog.locator("input[type=password]").fill("fictief"); await dialog.getByRole("button", { name: "Besluit bevestigen" }).click();
      await page.waitForTimeout(800);
      check("B2-02 keuringsbesluit van een ander: geweigerd met uitleg", server.posts.length === sent && (await toast(OTHER).isVisible()));
    });
    await step2("B2-02 batchbesluit", async () => {
      await login("a", 24); server.history = { batchnummer: "B-2026-1751", status: "in_productie", lotnummer: null, product: "P1", registraties: [], besluiten: [], rework: null }; server.onPost = () => ({ ok: true });
      await resetTo("#/zoek/B-2026-1751"); await page.getByRole("button", { name: "In beoordeling zetten" }).click(); await dialog.locator("input").fill("Fictief: navraag");
      const asked = server.requests.length; await login("a", 25); await dialog.getByRole("button", { name: "In beoordeling zetten" }).click();
      await toast("Besluit vastgelegd").waitFor({ timeout: 6000 });
      check("B2-02 batchbesluit gaat door na opnieuw inloggen", server.requests.slice(asked).filter((r) => r === "POST /batches/B-2026-1751/besluiten").length === 1);
    });
    const reportEquipment = async () => { await page.getByRole("button", { name: "Stilstand melden" }).click(); await dialog.waitFor({ timeout: 4000 }); await page.locator("#v-oorzaak").selectOption("ST1"); await dialog.getByLabel(/Wat staat stil/).selectOption(EQUIPMENT.id); };
    const openDowntime = async (mark, button) => { await login("a", mark); await resetTo("#/stap/PS2"); await page.waitForTimeout(400);
      if (button === "Beëindigen") await page.locator("section", { hasText: "Machines die stilstaan" }).getByRole("button", { name: button }).last().click(); else await reportEquipment();
      await dialog.waitFor(); sent = server.posts.length; };
    await step2("B2-02 middelstilstand", async () => {
      server.onPost = () => ({ id: EQUIPMENT.id }); choices = [EQUIPMENT];
      await openDowntime(26, "Melden"); await login("a", 27); await dialog.getByRole("button", { name: "Stilstand melden" }).click();
      await toast("Middelstilstand gemeld").waitFor({ timeout: 6000 });
      check("B2-02 middelstilstand melden gaat door na opnieuw inloggen", posted(sent, "/stilstand/middelen").length === 1 && posted(sent, "/stilstand/middelen")[0].authorization === "Bearer " + token("a", 27));
      await page.waitForTimeout(400); await reportEquipment();
      check("B2-02 de knop Stilstand melden werkt daarna nog", true);
      await dialog.getByRole("button", { name: "Terug" }).click();
    });
    await step2("B2-02 middelstilstand einde", async () => {
      choices = [{ ...EQUIPMENT, open_downtime_id: "77777777-1780-4178-8178-000000000002" }];
      await openDowntime(28, "Beëindigen"); await login("a", 29); await dialog.getByRole("button", { name: "Beëindigen" }).click();
      await toast("Middelstilstand beëindigd").waitFor({ timeout: 6000 });
      check("B2-02 middelstilstand beëindigen gaat door na opnieuw inloggen", posted(sent, "/stilstand/middelen/77777777-1780-4178-8178-000000000002/einde").map((p) => p.authorization).join() === "Bearer " + token("a", 29));
      choices = [EQUIPMENT];
    });
    await step2("B2-02 middelstilstand ander", async () => {
      await openDowntime(30, "Melden"); await login("b", 31); await dialog.getByRole("button", { name: "Stilstand melden" }).click(); await page.waitForTimeout(800);
      check("B2-02 middelstilstand van een ander: geweigerd met uitleg", server.posts.length === sent && (await toast(OTHER).isVisible()));
    });
    await step2("B2-02 rechten onderweg", async () => {
      // Meteen bevestigen, terwijl de bevoegdheden van de nieuwe aanmelding nog onderweg zijn.
      server.onPost = () => ({ ok: true }); await login("a", 32); await resetTo("#/stap/PS2"); await page.getByRole("button", { name: "Stilstand melden" }).click(); await dialog.waitFor(); await page.locator("#v-oorzaak").selectOption("ST1");
      sent = server.posts.length; slowRights = 4500; await login("a", 33, 200); await dialog.getByRole("button", { name: "Stilstand melden" }).click();
      await page.getByText("Stilstand gemeld", { exact: true }).first().waitFor({ timeout: 8000 }); await waitUntil(page, async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return !(await opslag.alle("wachtrij")).length; });
      check("B2-02 bevestigen terwijl de bevoegdheden nog onderweg zijn, gaat ook door", posted(sent, "/stilstand").length === 1);
    });
    slowRights = 0;
    await step2("B2-02 opslag", async () => {
      // De aanmelding wisselt tussen het bevestigen en het schrijven naar de wachtrij.
      await waitUntil(page, async () => { const { rechten } = await import("/invoer/src/rechten.ts"); return !!rechten(); });
      const store = (old) => page.evaluate(async (o) => { const { voegToe } = await import("/invoer/src/wachtrij.ts"); try { await voegToe({ omschrijving: "Fictief", methode: "POST", pad: "/overdracht", body: { id: crypto.randomUUID() } }, undefined, o); return "ok"; } catch (e) { return e.message; } }, old);
      check("B2-02 opslaan met de vorige aanmelding van dezelfde persoon gaat door, met die van een ander niet", (await store(token("a", 1))) === "ok" && (await store(token("b", 1))).includes("Sessie gewijzigd"));
    });

    // B2-04: na terugkeer van de verbinding is bevestigen mogelijk zonder het scherm opnieuw te openen.
    await step2("B2-04", async () => {
      await login("a", 34); await go(page, "#/stappen"); await page.waitForTimeout(300);
      server.registrations.set(REG, registration({ velden: [{ ...field("T2"), decimalen: null, eenheid: "kg" }], start_context_changes: [{ kind: "field", code: "T2", unit: "kg", shown: { process_lower: 1519.073171, process_upper: 1759 }, applied: { process_lower: 1367.165854, process_upper: 1583 } }] }));
      server.onPost = (path) => { const r = server.registrations.get(REG); if (path.endsWith("/bevestigen")) delete r.start_context_changes; return r; };
      await resetTo("#/reg/" + REG); const notice = page.locator(".start-context"), confirm = notice.getByRole("button", { name: "Waarden gecontroleerd" }); await notice.waitFor();
      const noticeText = await text(notice);
      check("B2-04 melding rondt af zoals het veld", noticeText.includes("proces 1.519,073 tot 1.759 kg; nu geldt proces 1.367,166 tot 1.583 kg"));
      await go(page, "#/hulp"); await goOffline(); await go(page, "#/reg/" + REG); await notice.waitFor({ timeout: 12000 });
      const before = await confirm.isDisabled(); await page.locator("#g-T2").fill("42"); await page.locator("#g-T2").focus();
      await goOnline(); await page.waitForFunction(() => document.querySelector(".start-context button")?.disabled === false, null, { timeout: 15000 });
      check("B2-04 knop wordt bruikbaar zodra er verbinding is, getypte waarde en cursor blijven staan", before && (await page.locator("#g-T2").inputValue()) === "42" && (await page.evaluate(() => document.activeElement?.id)) === "g-T2" && !(await notice.innerText()).includes("Bevestigen kan zodra"));
      await confirm.click(); await notice.waitFor({ state: "detached" });
      check("B2-04 bevestigen wist de getypte waarde niet", (await page.locator("#g-T2").inputValue()) === "42");
    });

    // B2-05: middel kiezen nadat iemand anders is ingelogd.
    await step2("B2-05", async () => {
      await login("a", 35); await go(page, "#/stappen"); await page.waitForTimeout(300);
      const choice = { eis: "LIJN", omschrijving: "Verpakkingslijn", aantal: 1, gekozen: [], kandidaten: [{ middel: "V-01", naam: "Verpakkingslijn 1", reden: null }] };
      server.registrations.set(REG, registration({ stapcode: "PS18", niveau: "lot", batchnummer: null, lotnummer: "L-2026-1750", velden: [field("T18")], control_recipe: { code: "LCR-L-2026-1750", revisie: 1, baseline: "start", actuele_revisie: 1, middelkeuze: [choice] } }));
      await resetTo("#/reg/" + REG); await page.locator("#m-LIJN").selectOption("V-01"); sent = server.posts.length;
      server.permissions = { ...server.permissions, global: ["execution.read", "execution.start"] };
      await login("b", 36); await page.getByRole("button", { name: "Kiezen" }).click(); await page.waitForTimeout(800);
      const shown = await page.evaluate(() => document.body.innerText);
      check("B2-05 middel kiezen voor een ander: niets vastgelegd, met dezelfde uitleg", server.posts.length === sent && shown.includes(OTHER) && !shown.includes("Geen MES-bevoegdheid"));
      server.permissions = { ...baseRights, global: [...baseRights.global, "execution.correct"] };
      server.onPost = () => registration({ stapcode: "PS18", niveau: "lot", batchnummer: null, lotnummer: "L-2026-1750", velden: [field("T18")], control_recipe: { code: "LCR-L-2026-1750", revisie: 1, baseline: "start", actuele_revisie: 1, middelkeuze: [{ ...choice, gekozen: ["V-01"], kandidaten: [] }] } });
      await login("a", 37); await go(page, "#/stappen"); await page.waitForTimeout(300); await resetTo("#/reg/" + REG); await page.locator("#m-LIJN").selectOption("V-01"); sent = server.posts.length;
      // Opnieuw ingelogd vóór het kiezen, en nog eens terwijl het verzoek loopt.
      server.startDelay = 1200; await login("a", 38); await page.getByRole("button", { name: "Kiezen" }).click();
      for (const end = Date.now() + 5000; server.posts.length === sent && Date.now() < end;) await page.waitForTimeout(50);
      await login("a", 380, 0); await toast("Middel V-01 gekozen").waitFor({ timeout: 8000 }); server.startDelay = 0;
      check("B2-05 zelfde persoon opnieuw ingelogd: middel kiezen gaat door", posted(sent, `/registraties/${REG}/middelen`).length === 1);
    });
    server.registrations.clear(); server.onPost = basePost;

    // B2-06: de vijf beschermingen die nog geen test hadden.
    await step2("B2-06 opnieuw starten", async () => {
      await login("a", 39); server.work = (code) => ({ open: [], wachtend: code === "PS2" ? [batchRow(4, B, "Fictief: opdracht twee")] : [] }); server.package = pack([batchNow(3, B, "Fictief: opdracht twee")]);
      await resetTo("#/stap/PS1");
      await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); const id = "66666666-1780-4178-8178-000000000001"; await opslag.voegActiesToe([{ omschrijving: "PS2 starten", methode: "POST", pad: "/registraties", body: { id, stapcode: "PS2", batchnummer: "B-2026-1751" }, registratieId: id,
        status: "fout", serverRejected: true, fout: "Fictief geweigerd", aangemaakt: new Date().toISOString(), userId: "a", operatorId: "persoon-a", requestKey: crypto.randomUUID() }], undefined, () => undefined); });
      await go(page, "#/stap/PS2"); sent = server.posts.length; await page.getByRole("button", { name: "Opnieuw starten" }).click(); await page.waitForFunction(() => location.hash.startsWith("#/reg/"), null, { timeout: 6000 });
      const p = posted(sent, "/registraties");
      check("B2-06 Opnieuw starten noemt de poging en de herbewerking", p.length === 1 && p[0].body.expected_attempt === 4 && p[0].body.expected_rework_id === B);
    });
    await step2("B2-06 algemene melding", async () => {
      await resetTo("#/stap/PS2"); await page.getByRole("button", { name: "Stilstand melden" }).click(); await dialog.waitFor(); await page.locator("#v-oorzaak").selectOption("ST1");
      server.permissions = { ...baseRights, global: ["execution.read", "execution.start"] }; await login("a", 40, 700); await dialog.getByRole("button", { name: "Stilstand melden" }).click();
      await toast("Geen MES-bevoegdheid voor deze handeling").waitFor({ timeout: 4000 });
      check("B2-06 een mislukte handeling zonder eigen melding is niet stil", (await queue()).length === 0);
    });
    server.permissions = baseRights;
    await step2("B2-06 half opgeslagen", async () => {
      await login("a", 41); await go(page, "#/stappen"); await page.waitForTimeout(300);
      server.registrations.set(REG, registration({ grondstoffen: [{ code: "G1", naam: "Fictieve grondstof", eenheid: "kg", verplicht: true, gebruik: null }] })); await resetTo("#/reg/" + REG);
      await page.locator("#g-T2").fill("42"); await page.locator(".veld-grondstof input").first().fill("P-77");
      await page.evaluate(() => { const add = IDBObjectStore.prototype.add, put = IDBObjectStore.prototype.put; const guard = (f) => function (v, ...r) { if (v?.pad?.endsWith("/grondstoffen")) throw new Error("Fictief: opslag vol"); return f.call(this, v, ...r); };
        IDBObjectStore.prototype.add = guard(add); IDBObjectStore.prototype.put = guard(put); window.__restore = () => { IDBObjectStore.prototype.add = add; IDBObjectStore.prototype.put = put; }; });
      await page.getByRole("button", { name: "Opslaan" }).click(); await dialog.getByRole("button", { name: "Opslaan" }).click();
      await toast("De metingen zijn opgeslagen, de grondstoffen niet").waitFor({ timeout: 4000 }); await page.evaluate(() => window.__restore());
      check("B2-06 half opgeslagen: gemeld, meting staat vast, partijnummer blijft staan", (await page.locator(".veld-waarde", { hasText: "42" }).count()) === 1 && (await page.locator(".veld-grondstof input").first().inputValue()) === "P-77");
    });
    await step2("B2-06 ouder werkpakket", async () => {
      server.registrations.clear(); await resetTo("#/wachtrij"); await page.waitForTimeout(400);
      let n = 0; const inner = server.answer;
      server.answer = async (url, request) => { if (url.pathname !== "/werkvoorraad/werkpakket") return inner(url, request); const mine = ++n; if (mine === 1) await new Promise((r) => setTimeout(r, 900)); return pack([batch(mine)])(); };
      const kept = await page.evaluate(async () => { const { vernieuwWerkpakket, leesWerkpakket } = await import("/invoer/src/werkpakket.ts"); const slow = vernieuwWerkpakket(); await new Promise((r) => setTimeout(r, 150)); await vernieuwWerkpakket(); await slow; return (await leesWerkpakket()).batches[0].batchnummer; });
      server.answer = inner; check("B2-06 een ouder werkpakket dat later binnenkomt, overschrijft het nieuwere niet", kept === "B-2026-1752");
    });
    await step2("B2-06 lijst blijft", async () => {
      server.package = pack([batch(1)]); server.work = baseWork; await resetTo("#/stap/PS2"); await row("B-2026-1751").waitFor(); await page.evaluate(() => { document.querySelector("#scherm h1").dataset.kept = "2"; });
      await goOffline(); await page.locator(".verbinding", { hasText: /Geen verbinding|Offline/i }).waitFor({ timeout: 12000 }); server.hang.add("/auth/permissions"); await goOnline();
      await page.locator(".verbinding", { hasText: "Verbonden" }).waitFor({ timeout: 12000 }); await page.waitForTimeout(7500);
      check("B2-06 de lijst blijft ook staan nadat de bevoegdhedenvraag is verlopen", (await page.locator("#scherm h1[data-kept='2']").count()) === 1); server.hang.clear();
    });

    // ---------- G-H1-B3 (D179): bevoegdheden terug langs een andere weg, en tests voor beschermingen zonder rode test ----------
    server.permissions = { ...baseRights, global: [...baseRights.global, "execution.correct"] };
    const LIMITS = (shown, applied) => registration({ velden: [{ ...field("T2"), decimalen: null, eenheid: "kg" }], start_context_changes: [{ kind: "field", code: "T2", unit: "kg", shown, applied }] });
    const changed = LIMITS({ process_lower: 1519, process_upper: 1759 }, { process_lower: 1367, process_upper: 1583 });
    const limitNotice = page.locator(".start-context"), checked = limitNotice.getByRole("button", { name: "Waarden gecontroleerd" });
    const usable = () => page.waitForFunction(() => document.querySelector(".start-context button")?.disabled === false, null, { timeout: 6000 });
    // Inloggen terwijl het verzoek loopt: de aanmelding wisselt, de persoon niet.
    const loginDuring = async (path, mark, act) => {
      sent = server.posts.length; server.startDelay = 1200; await act();
      for (const end = Date.now() + 6000; !posted(sent, path).length && Date.now() < end;) await page.waitForTimeout(30);
      await login("a", mark, 0);
    };
    const queueRow = (sub, extra) => page.evaluate(async ([who, more]) => { const { opslag } = await import("/invoer/src/opslag.ts"); const reg = "aaaaaaaa-1750-4175-8175-000000000001";
      await opslag.voegActiesToe([{ omschrijving: "Fictieve oude invoer", methode: "POST", pad: `/registraties/${reg}/waarden`, body: { waarden: [{ id: crypto.randomUUID(), veldcode: "T2", gemeten: 1 }] }, registratieId: reg,
        aangemaakt: new Date().toISOString(), userId: who, operatorId: "persoon-" + who, requestKey: crypto.randomUUID(), ...more }], undefined, () => undefined); }, [sub, extra]);
    const UNCONFIRMED = { status: "beoordeling", fout: "Persoonlijke herkomst niet bevestigd" };
    for (const [name, mark, refused] of [["verbinding terug en meteen opnieuw ingelogd", 50, false], ["aanmelding verlopen, daarna opnieuw ingelogd", 53, true]]) await step2("B3-01 " + name, async () => {
      const rights = server.permissions; await login("a", mark); server.registrations.set(REG, structuredClone(changed)); await resetTo("#/reg/" + REG); await limitNotice.waitFor();
      await go(page, "#/hulp"); await goOffline(); await go(page, "#/reg/" + REG); await limitNotice.waitFor({ timeout: 12000 }); await page.locator("#g-T2").fill("42"); const before = await checked.isDisabled();
      if (refused) { server.permissions = { __status: 401, body: { fout: "Fictief: sessie verlopen" } }; await goOnline(); await toast("Fictief: sessie verlopen").waitFor({ timeout: 6000 }); server.permissions = rights; }
      else server.mode = "online"; // nog zonder melding aan het scherm: de nieuwe aanmelding is de eerste die de bevoegdheden ophaalt
      await login("a", mark + 1, 0); await usable();
      check(`B3-01 ${name}: knop bruikbaar, getypte waarde blijft staan`, before && (await page.locator("#g-T2").inputValue()) === "42" && !(await limitNotice.innerText()).includes("Bevestigen kan zodra"));
    });
    await step2("B3-02 waarden bevestigen", async () => {
      server.onPost = (path) => { const r = server.registrations.get(REG); if (path.endsWith("/bevestigen")) delete r.start_context_changes; return r; };
      await login("a", 56); server.registrations.set(REG, structuredClone(changed)); await resetTo("#/reg/" + REG); await limitNotice.waitFor(); await page.locator("#g-T2").fill("42");
      await loginDuring(`/registraties/${REG}/startgegevens/bevestigen`, 57, () => checked.click()); await toast("Bevestigd").waitFor({ timeout: 6000 });
      check("B3-02 waarden bevestigen terwijl de aanmelding wisselt, gaat door", (await limitNotice.count()) === 0 && (await page.locator("#g-T2").inputValue()) === "42");
    });
    await step2("B3-02 bijna gelijke grenzen", async () => {
      server.registrations.set(REG, LIMITS({ process_lower: 1519.0001, process_upper: 1759 }, { process_lower: 1519.0002, process_upper: 1583 })); await resetTo("#/stappen"); await page.waitForTimeout(300); await go(page, "#/reg/" + REG); await limitNotice.waitFor();
      check("B3-02 grenzen die afgerond gelijk lijken, staan voluit", (await text(limitNotice)).includes("proces 1.519,0001 tot 1.759 kg; nu geldt proces 1.519,0002 tot 1.583 kg"));
    });
    await step2("B3-02 lot verder", async () => {
      server.registrations.clear(); server.work = (code) => ({ open: [], wachtend: code === "PS18" ? [lotRow(2, A, "Fictief: opdracht een"), { ...lotRow(1, null, undefined), nummer: "L-2026-1821" }] : [] });
      server.package = pack([], [lotNow(2, A, "Fictief: opdracht een", A)]); await resetTo("#/stap/PS18"); await row("L-2026-1820").waitFor(); await packageHas(A);
      server.package = pack([], [{ ...lotNow(1, B, "Fictief: opdracht twee"), step_code: "PS17" }]); await go(page, "#/stap/PS1"); await packageHas(B);
      await goOffline(); await go(page, "#/stap/PS18"); await page.getByText("Laatst bekende stand").waitFor({ timeout: 12000 }); await row("L-2026-1821").waitFor();
      check("B3-02 lot dat volgens het nieuwere pakket in een andere stap klaarstaat, is hier niet te starten", (await row("L-2026-1820").count()) === 0);
    });
    await step2("B3-02 volgorde van vragen", async () => {
      // Het pakket is eerder gevraagd dan de lijst, maar het antwoord komt later: dan is de lijst de nieuwste.
      server.work = (code) => ({ open: [], wachtend: code === "PS2" ? [batchRow(3, B, "Fictief: opdracht twee")] : [] }); server.package = pack([batchNow(1, A, "Fictief: opdracht een")]); await resetTo("#/wachtrij"); await page.waitForTimeout(400);
      const inner = server.answer; server.answer = async (url, request) => { if (url.pathname === "/werkvoorraad/werkpakket") await new Promise((r) => setTimeout(r, 800)); return inner(url, request); };
      const chosen = await page.evaluate(async () => { const { vernieuwWerkpakket, leesWerkpakket, currentWork } = await import("/invoer/src/werkpakket.ts"), { haal } = await import("/invoer/src/api.ts");
        const slow = vernieuwWerkpakket(); await new Promise((r) => setTimeout(r, 100)); const list = await haal("/werkvoorraad/PS2"); await slow;
        return currentWork(list.data, list.requestedAt, await leesWerkpakket(), { code: "PS2", niveau: "batch", is_lot_stap: false }).wachtend[0].herbewerking; });
      server.answer = inner; check("B3-02 een pakket dat eerder is gevraagd maar later binnenkomt, geldt niet als nieuwer", chosen === "Fictief: opdracht twee");
    });
    await step2("B3-02 eigen invoer", async () => {
      server.onPost = () => ({ ok: true }); await login("a", 60); server.registrations.set(REG, registration()); await resetTo("#/hulp"); await queueRow("a", UNCONFIRMED); await go(page, "#/wachtrij");
      await page.getByRole("button", { name: "Bevestigen en versturen" }).click(); await dialog.locator("input[type=password]").fill("fictief");
      await loginDuring("/conflicten/offline-invoer/eigen-bevestigen", 61, () => dialog.getByRole("button", { name: "Bevestigen en versturen" }).click()); await toast("1 regel bevestigd").waitFor({ timeout: 6000 });
      check("B3-02 eigen invoer bevestigen terwijl de aanmelding wisselt: regel wordt verstuurd", !(await queue()).some((a) => a.status === "beoordeling"));
    });
    await step2("B3-02 collega", async () => {
      const CASE = "66666666-1790-4179-8179-000000000001"; await login("a", 62); await resetTo("#/hulp"); await queueRow("c", UNCONFIRMED);
      server.onPost = (path, body) => path.endsWith("/achtergebleven") ? { status: "recorded", cases: body.regels.map((r) => ({ path: r.path, request_key: r.request_key, case_id: CASE })) } : { ok: true };
      await go(page, "#/wachtrij"); await page.getByRole("button", { name: /^Invoer van .* doorsturen$/ }).click(); await dialog.locator("textarea").fill("Fictief: collega afwezig"); await dialog.locator("input[type=password]").fill("fictief");
      await loginDuring("/conflicten/offline-invoer/achtergebleven", 63, () => dialog.getByRole("button", { name: "Doorsturen" }).click()); await toast("1 regel naar Invoer ter beoordeling gestuurd").waitFor({ timeout: 6000 });
      check("B3-02 invoer van een collega doorsturen terwijl de aanmelding wisselt: regel hoort bij de zaak", (await queue()).some((a) => a.caseId === CASE));
    });
    await step2("B3-02 uitzondering", async () => {
      await login("a", 64); server.startDelay = 0; await resetTo("#/hulp"); await queueRow("c", UNCONFIRMED); await go(page, "#/wachtrij"); await waitUntil(page, async () => { const { rechten } = await import("/invoer/src/rechten.ts"); return !!rechten(); }); sent = server.posts.length;
      server.onPost = (path, body) => ({ status: "recorded", id: body?.id });
      // De aanmelding wisselt terwijl de pc zijn eigen opslag leest, dus vóór het versturen.
      const problem = await page.evaluate(async ([id, next]) => { const { makeEquipmentException } = await import("/invoer/src/registraties.ts"); const run = makeEquipmentException({ id, product: "P1" }, "Fictief: collega afwezig", "fictief").then(() => "", (e) => e.message);
        for (let i = 0; i < 50; i++) await Promise.resolve(); localStorage.setItem("invoer.token", next); return run; }, [REG, token("a", 65)]);
      const p = posted(sent, `/registraties/${REG}/middelen/uitzondering`);
      check("B3-02 uitzondering voor een middel gaat door, met de nieuwe aanmelding", !problem.includes("Sessie gewijzigd") && p.length === 1 && p[0].authorization === "Bearer " + token("a", 65));
    });
    await step2("B3 verzenden verlaten", async () => {
      // Tijdens het laden van Verzenden is nog een keer verversen gevraagd; daarna gaat de medewerker naar een andere stap.
      server.work = baseWork; server.package = pack([batch(1)]); await login("a", 65); await resetTo("#/stap/PS2"); const inner = server.answer;
      server.answer = async (url, request) => { if (url.pathname === "/conflicten/offline-invoer/mijn") await new Promise((r) => setTimeout(r, 900)); return inner(url, request); };
      await go(page, "#/wachtrij"); await page.waitForTimeout(400); await page.evaluate(async () => { const { wachtrijScherm } = await import("/invoer/src/schermen/zoek.ts"); void wachtrijScherm(); location.hash = "#/stap/PS2"; });
      await row("B-2026-1751").waitFor(); await page.waitForTimeout(2500); server.answer = inner;
      check("B3 Verzenden verschijnt niet over het scherm dat daarna is geopend", (await row("B-2026-1751").count()) === 1 && (await page.locator("#scherm h1").innerText()) !== "Verzenden");
    });
    // Opnieuw starten terwijl de aanmelding wisselt: de start staat op de pc, en ook een weigering komt altijd aan.
    for (const [name, mark, refused] of [["aangenomen", 66, false], ["geweigerd", 69, true]]) await step2("B3-02 opnieuw starten " + name, async () => {
      const id = `66666666-1790-4179-8179-0000000000${mark}`; server.startDelay = 0; await login("a", mark); server.registrations.clear();
      server.work = (code) => ({ open: [], wachtend: code === "PS2" ? [batchRow(4, B, "Fictief: opdracht twee")] : [] }); server.package = pack([batchNow(3, B, "Fictief: opdracht twee")]);
      server.onPost = (path, body) => { if (path !== "/registraties") return { ok: true }; if (refused) return { __status: 409, body: { fout: "Fictief: nog niet toegestaan" } }; const r = registration({ id: body.id }); server.registrations.set(body.id, r); return r; };
      await resetTo("#/hulp"); await queueRow("a", { omschrijving: "PS2 starten", pad: "/registraties", body: { id, stapcode: "PS2", batchnummer: "B-2026-1751" }, registratieId: id, status: "fout", serverRejected: true, fout: "Fictief geweigerd" });
      await go(page, "#/stap/PS2"); await loginDuring("/registraties", mark + 1, () => page.getByRole("button", { name: "Opnieuw starten" }).click());
      if (refused) { await toast("Fictief: nog niet toegestaan").waitFor({ timeout: 6000 }); return check("B3-02 opnieuw starten geweigerd terwijl de aanmelding wisselt: gemeld", true); }
      await toast("PS2 opnieuw gestart voor B-2026-1751").waitFor({ timeout: 6000 }); const started = posted(sent, "/registraties")[0].body.id;
      check("B3-02 opnieuw starten terwijl de aanmelding wisselt: de nieuwe registratie staat op de pc", await page.evaluate(async (r) => { const { leesEigenRegistratie, registratieIdentiteit } = await import("/invoer/src/registratieopslag.ts"); return !!(await leesEigenRegistratie(r, registratieIdentiteit())); }, started));
    });
    // ---------- G-H1-B4 (D180): de uitkomst van een handeling tekent nooit over een ander scherm ----------
    const handover = server.permissions, title = () => page.locator("#scherm h1").innerText(), setHash = (hash) => page.evaluate((h) => { location.hash = h; }, hash);
    const settled = async (from, path, ms = 1500) => { for (const end = Date.now() + 8000; !posted(from, path).length && Date.now() < end;) await page.waitForTimeout(30); await page.waitForTimeout(server.startDelay + ms); };
    server.permissions = { ...handover, global: [...handover.global, "handover.read", "handover.record", "execution.hold"] };
    for (const [name, hash] of [["registratie", "#/reg/" + REG], ["stap", "#/stap/PS2"]]) await step2("B4-04 nu versturen " + name, async () => {
      await login("a", 71); server.onPost = () => ({ ok: true }); server.work = baseWork; server.package = pack([batch(1)]); server.registrations.set(REG, registration()); await resetTo("#/hulp"); await goOffline();
      await page.evaluate(async () => { const { voegToe } = await import("/invoer/src/wachtrij.ts"); await voegToe({ omschrijving: "Fictieve overdracht", methode: "POST", pad: "/overdracht", body: { id: crypto.randomUUID() } }); });
      await go(page, "#/wachtrij"); await page.getByRole("heading", { name: "Verzenden" }).waitFor({ timeout: 12000 }); sent = server.posts.length; server.startDelay = 2500; server.mode = "online";
      await page.getByRole("button", { name: "Nu versturen" }).click(); await page.waitForTimeout(300); await setHash(hash);
      if (name === "stap") await row("B-2026-1751").waitFor(); else await page.locator("#g-T2").fill("42"); await settled(sent, "/overdracht");
      check(`B4-04 Nu versturen en dan naar een ${name}: dat scherm blijft staan${name === "stap" ? "" : ", met de getypte waarde"}`, (await title()) !== "Verzenden" && (name === "stap" ? await row("B-2026-1751").count() : (await page.locator("#g-T2").inputValue()) === "42"));
    });
    await step2("B4-04 bevestigen verlaten", async () => {
      server.onPost = (path) => { const r = server.registrations.get(REG); if (path.endsWith("/bevestigen")) delete r.start_context_changes; return r; };
      server.registrations.set(REG, structuredClone(changed)); await resetTo("#/reg/" + REG); await limitNotice.waitFor(); sent = server.posts.length; server.startDelay = 1500; await checked.click(); await setHash("#/stap/PS2"); await row("B-2026-1751").waitFor();
      await settled(sent, `/registraties/${REG}/startgegevens/bevestigen`);
      const shown = { rows: await row("B-2026-1751").count(), title: await title(), hash: await page.evaluate(() => location.hash) };
      check("B4-04 waarden bevestigen en dan naar een stap: de registratie verschijnt daar niet overheen " + (shown.rows === 1 && shown.title === "Process Step 2" ? "" : JSON.stringify(shown)), shown.rows === 1 && shown.title === "Process Step 2");
    });
    // #190 (D201): bij verversen blijft de lijst staan tot de nieuwe er is; vroeger was het scherm dan even leeg.
    await step2("190 verversen van een stap", async () => {
      server.startDelay = 0; await resetTo("#/stap/PS2"); await row("B-2026-1751").waitFor(); const inner = server.answer;
      server.answer = async (url, request) => { if (url.pathname === "/werkvoorraad/PS2") await new Promise((r) => setTimeout(r, 1500)); return inner(url, request); };
      await page.evaluate(async () => { const { stapScherm } = await import("/invoer/src/schermen/werk.ts"); void stapScherm("PS2"); }); await page.waitForTimeout(500);
      const during = { rows: await row("B-2026-1751").count(), title: await title() }; await page.waitForTimeout(2000); server.answer = inner;
      check("190 de lijst van de stap blijft staan tijdens het verversen", during.rows === 1 && during.title === "Process Step 2" && (await row("B-2026-1751").count()) === 1);
    });
    await step2("B4-04 batchbesluit verlaten", async () => {
      server.history = { batchnummer: "B-2026-1751", status: "in_productie", lotnummer: null, product: "P1", registraties: [], besluiten: [], rework: null }; server.registrations.set(REG, registration());
      const inner = server.answer, decision = "POST /batches/B-2026-1751/besluiten"; let answered = 0;
      await resetTo("#/zoek/B-2026-1751"); await page.getByRole("button", { name: "In beoordeling zetten" }).click(); await dialog.locator("input").fill("Fictief: navraag");
      server.answer = async (url, request) => { if (request.method() + " " + url.pathname !== decision) return inner(url, request); await new Promise((r) => setTimeout(r, 2000)); answered++; return { ok: true }; };
      const asked = server.requests.length; await dialog.getByRole("button", { name: "In beoordeling zetten" }).click(); for (const end = Date.now() + 6000; !server.requests.slice(asked).includes(decision) && Date.now() < end;) await page.waitForTimeout(30);
      await setHash("#/reg/" + REG); await page.locator("#g-T2").fill("42"); const early = answered; await toast("Besluit vastgelegd").waitFor({ timeout: 8000 }); await page.waitForTimeout(1000); server.answer = inner;
      check("B4-04 batchbesluit en dan naar een registratie: de getypte waarde blijft staan", early === 0 && answered === 1 && (await page.locator("#g-T2").count()) === 1 && (await page.locator("#g-T2").inputValue()) === "42");
    });
    // B4-01: eerder opgeslagen invoer is verstuurd terwijl er nog iets getypt staat.
    for (const relogin of [false, true]) await step2("B4-01 opnieuw ingelogd " + relogin, async () => {
      await login("a", relogin ? 73 : 72); const reg = structuredClone(changed); reg.velden.push(field("T3")); server.registrations.set(REG, reg);
      server.onPost = (path, body) => { const r = server.registrations.get(REG); if (path.endsWith("/bevestigen")) delete r.start_context_changes;
        for (const w of body?.waarden ?? []) r.velden.find((v) => v.code === w.veldcode).waarde = { id: w.id, gemeten: w.gemeten, setting: null, markering: "ok", ingevoerd_op: hours(0) }; return r; };
      await resetTo("#/reg/" + REG); await limitNotice.waitFor(); await go(page, "#/hulp"); await goOffline(); await go(page, "#/reg/" + REG); await limitNotice.waitFor({ timeout: 12000 });
      await page.locator("#g-T2").fill("42"); await page.getByRole("button", { name: "Opslaan" }).click(); await dialog.getByRole("button", { name: "Opslaan" }).click(); await page.locator(".veld-waarde", { hasText: "42" }).waitFor(); await page.locator("#g-T3").fill("33");
      const before = await checked.isDisabled(); await goOnline(); if (relogin) await login("a", 74, 0);
      await page.waitForFunction(() => document.querySelector(".start-context button")?.disabled === false, null, { timeout: 25000 }); const kept = (await page.locator("#g-T3").inputValue()) === "33", asked = server.requests.length;
      await page.waitForTimeout(11000); const calm = !server.requests.slice(asked).includes("GET /registraties/" + REG); // één keer, niet bij elke status
      await checked.click(); await limitNotice.waitFor({ state: "detached", timeout: 6000 });
      check(`B4-01 alles verstuurd terwijl er iets getypt staat${relogin ? ", na opnieuw inloggen" : ""}: knop bruikbaar, getypte waarde blijft`, before && kept && calm && (await page.locator("#g-T3").inputValue()) === "33");
    });
    // B4-02: de uitkomst van Opnieuw starten hoort bij wie erop drukte.
    for (const [name, mark, refused] of [["aangenomen", 75, false], ["geweigerd", 77, true]]) await step2("B4-02 " + name, async () => {
      const id = `66666666-1800-4180-8180-0000000000${mark}`, nr = "B-2026-1751"; await login("a", mark); server.registrations.clear(); server.package = pack([batchNow(3, B, "Fictief: opdracht twee")]);
      server.work = (code) => { const open = [...server.registrations.values()]; return code !== "PS2" ? { open: [], wachtend: [] } : { open, wachtend: open.length ? [] : [batchRow(4, B, "Fictief: opdracht twee")] }; };
      server.onPost = (path, body) => { if (path !== "/registraties") return { ok: true }; if (refused) return { __status: 409, body: { fout: "Fictief: alleen voor A" } }; const r = registration({ id: body.id }); server.registrations.set(body.id, r); return r; };
      await resetTo("#/hulp"); await queueRow("a", { omschrijving: "PS2 starten", pad: "/registraties", body: { id, stapcode: "PS2", batchnummer: nr }, registratieId: id, status: "fout", serverRejected: true, fout: "Fictief geweigerd" });
      await go(page, "#/stap/PS2"); await page.getByRole("button", { name: "Opnieuw starten" }).waitFor(); sent = server.posts.length; server.startDelay = 2500; await page.getByRole("button", { name: "Opnieuw starten" }).click();
      for (const end = Date.now() + 6000; !posted(sent, "/registraties").length && Date.now() < end;) await page.waitForTimeout(30);
      await login("b", mark + 1, 0); await toast(`Opnieuw starten van PS2 voor ${nr} hoorde bij wie hiervoor was ingelogd`).waitFor({ timeout: 8000 }); await page.waitForTimeout(1000);
      check(`B4-02 ${name} terwijl een ander inlogt: uitleg zonder de uitkomst van de eerste, en de lijst is bijgewerkt`, (await page.getByText(/Sessie gewijzigd|Fictief: alleen voor A/).count()) === 0 && posted(sent, "/registraties").length === 1
        && (await row(nr).getByRole("button", { name: "Start", exact: true }).count()) === (refused ? 1 : 0) && (await row(nr).count()) === 1);
    });
    await step2("B4-03", async () => {
      // Verzenden laadt, de wachtrij verandert, de medewerker gaat weg en komt meteen terug.
      server.startDelay = 0; server.onPost = () => ({ ok: true }); server.registrations.clear(); server.work = baseWork; server.package = pack([batch(1)]); await login("a", 79); await resetTo("#/stap/PS2"); await row("B-2026-1751").waitFor(); const inner = server.answer;
      server.answer = async (url, request) => { if (url.pathname === "/conflicten/offline-invoer/mijn") await new Promise((r) => setTimeout(r, 1200)); return inner(url, request); };
      await setHash("#/wachtrij"); await page.waitForTimeout(300); await queueRow("a", { status: "fout", omschrijving: "Fictieve nieuwe regel" }); await page.evaluate(async () => { const { wachtrijScherm } = await import("/invoer/src/schermen/zoek.ts"); void wachtrijScherm(); });
      await setHash("#/stap/PS2"); await page.waitForTimeout(150); await setHash("#/wachtrij"); await page.waitForTimeout(4500); server.answer = inner;
      check("B4-03 Verzenden na weggaan en meteen terugkomen: bijgewerkt en op het scherm", (await title()) === "Verzenden" && (await page.locator("#scherm", { hasText: "Fictieve nieuwe regel" }).count()) === 1);
    });
    server.permissions = handover;
    server.startDelay = 0; server.registrations.clear();
    await other.close(); server.answer = baseAnswer; server.onPost = basePost; server.permissions = baseRights; server.mode = "online"; server.hang.clear(); await resetTo("#/stappen");
  }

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
  // ---------- D185: een grens geldt alleen als hij in het recept of de productspecificatie staat ----------
  await page.setViewportSize({ width: 1280, height: 860 });
  const limits = await page.evaluate(async ({ reg, pack }) => {
    const { metWerkpakket } = await import("/invoer/src/werkpakket.ts");
    return metWerkpakket(reg, pack).velden.map((v) => [v.code, v.grens_min, v.grens_max, v.tolerantie]);
  }, { reg: registration({ velden: [{ ...field("T2"), tolerantie: 5 }, { ...field("T3"), specification: { grens_min: 10, grens_max: 20 } }] }), pack: batch(1) });
  check("D185 zonder verbinding geen stille stapgrens; de productspecificatie blijft gelden", JSON.stringify(limits) === JSON.stringify([["T2", null, null, null], ["T3", 10, 20, null]]));
  server.registrations.set(REG, registration({ velden: [{ ...field("T2"), grens_min: null, grens_max: null }], control_recipe: { code: "CR-1", revisie: 1, baseline: "start", actuele_revisie: 1 } }));
  await clearQueue(page);
  await go(page, "#/reg/" + REG);
  await page.locator("#g-T2").fill("500");
  const shownLimit = await page.locator("#scherm").innerText();
  check("D185 het scherm zegt dat er geen grens is en noemt de waarde niet binnen grenzen",
    shownLimit.includes("Geen grens in het recept") && !shownLimit.includes("Binnen grenzen") && (await page.locator("#scherm .label", { hasText: /^Geen grens$/ }).count()) === 1);
  assert.deepEqual(errors, [], "geen fouten in de pagina");
  await context.close();
}

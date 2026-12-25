// G-H1-B5 t/m B7 (D181 t/m D183): weggaan, blijven typen of opnieuw inloggen terwijl een handeling nog loopt. Alleen fictieve gegevens.
// Handelingen die eerst op de pc worden bewaard, worden vertraagd in de opslag (`holdStorage`), niet op de server.
import { API, batch, field, hours, mockServer, packageStep, REG, registration, token } from "./execution-context.mjs";

const OTHER_REG = "aaaaaaaa-1750-4175-8175-0000000000b5", OTHER_NR = "B-2026-1759", NR = "B-2026-1751";
const CR = { code: "CR-1", revisie: 1, baseline: "start", actuele_revisie: 1 };
const filled = (code, value) => ({ ...field(code), waarde: { id: `w-${code}-${value}`, gemeten: value, setting: null, markering: "ok", gecorrigeerd: false, ingevoerd_op: hours(-1) } });
const waitingRow = (n = 1) => ({ soort: "batch", nummer: "B-2026-175" + n, sinds: hours(-1), product: "P1", recipe_application_required: true, start_expectation: { attempt: 1, rework_id: null } });
const CAUSES = [{ code: "ST1", naam: "Fictieve storing", categorie: "storing" }];

export async function leaveScreenTests({ browser, origin, check }) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 }, locale: "nl-NL", timezoneId: "Europe/Amsterdam" });
  const server = mockServer(), errors = [];
  let routes = [], asked = [], sentBy = [], mark = 500;
  await context.route((url) => url.origin === origin && (API.test(url.pathname) || url.pathname.startsWith("/start-blocks")), async (route) => {
    const request = route.request(), url = new URL(request.url()), key = request.method() + " " + url.pathname; asked.push(key);
    // Op wiens naam ging dit verzoek naar de server?
    if (request.method() === "POST") sentBy.push([url.pathname, JSON.parse(Buffer.from((request.headers().authorization ?? ".e30").split(".")[1], "base64").toString()).sub]);
    const own = routes.find((r) => r.match.test(key));
    if (own?.delay) await new Promise((r) => setTimeout(r, own.delay));
    const answer = own ? await own.reply(request) : await server.answer(url, request);
    if (answer?.__abort) return route.abort().catch(() => undefined); // geen verbinding
    const [status, body] = answer === null ? [404, { fout: "Niet gevonden" }] : answer?.__status ? [answer.__status, answer.body] : [200, answer];
    await route.fulfill({ status, contentType: "application/json", body: JSON.stringify(body) }).catch(() => undefined);
  });
  const reply = (match, delay, answer) => routes.unshift({ match, delay, reply: answer });
  server.permissions = { personal: true, linkedPerson: true, products: [], global: ["execution.read", "execution.start", "execution.record", "execution.complete", "execution.lot.create", "execution.correct",
    "execution.hold", "downtime.record", "inspection.read", "inspection.decide", "handover.read", "handover.record"] };
  const page = await context.newPage(); page.on("pageerror", (e) => errors.push(e.message));
  await page.goto(origin + "/invoer/index.html");
  await page.evaluate((t) => { localStorage.setItem("invoer.pc", "PC-01"); localStorage.setItem("invoer.token", t); localStorage.setItem("invoer.operatornaam", "Operator A"); }, token("a", mark));
  await page.reload();
  const other = await context.newPage(); await other.goto(origin + "/invoer/index.html#/hulp"); await page.bringToFront();

  const dialog = page.getByRole("dialog"), screen = page.locator("#scherm");
  const button = (name) => screen.getByRole("button", { name, exact: true }).first();
  const confirm = (name) => dialog.getByRole("button", { name, exact: true }).click();
  const login = async (sub) => { mark++; const next = token(sub, mark); await other.evaluate((t) => localStorage.setItem("invoer.token", t), next); return next; };
  const setHash = (hash) => page.evaluate((h) => { location.hash = h; }, hash);
  const title = () => screen.locator("h1").first().innerText();
  const typed = async (code = "T2") => (await page.locator("#g-" + code).count()) ? page.locator("#g-" + code).inputValue() : null;
  const sent = async (match) => { for (const end = Date.now() + 6000; Date.now() < end;) { if (asked.some((k) => match.test(k))) return; await page.waitForTimeout(20); } throw new Error("niet verstuurd: " + match); };
  const message = (part) => page.waitForFunction((t) => window.__messages.some((m) => m.includes(t)), part, { timeout: 8000 });
  const holdStorage = (ms, failure) => page.evaluate(([wait, text]) => { window.__storage = { wait, text, busy: false }; }, [ms, failure]);
  const storing = () => page.waitForFunction(() => window.__storage.busy, null, { timeout: 6000 });
  // Eén keer traag lezen van de opslag op de pc, alleen vanuit de genoemde functie.
  const holdRead = (caller, ms = 1500) => page.evaluate(([name, wait]) => { window.__read = { name, wait, busy: false }; }, [caller, ms]);
  const reading = () => page.waitForFunction(() => window.__read?.busy, null, { timeout: 6000 });
  const reset = async () => {
    routes = []; server.onPost = null; server.workRequests = []; server.history = null; server.registrations.clear();
    server.registrations.set(OTHER_REG, registration({ id: OTHER_REG, batchnummer: OTHER_NR }));
    server.work = (code) => ({ open: [], wachtend: code === "PS2" ? [waitingRow()] : [] }); server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1)], lots: [] });
    await page.evaluate(() => { for (const d of document.querySelectorAll("dialog[open]")) d.close("nee"); }); await login("a"); await setHash("#/hulp");
    await page.evaluate(async () => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      await opslag.weg("cache", "confirmed-work:v1");
      for (const store of ["wachtrij", "registraties"]) for (const a of await opslag.alle(store)) await opslag.weg(store, a.volgnr ?? a.id);
      // Ook de bewaarde kopieën van registraties: elke proef begint zonder resten van de vorige.
      const db = await new Promise((ok) => { const r = indexedDB.open("batch-invoer"); r.onsuccess = () => ok(r.result); });
      await new Promise((ok) => { const tx = db.transaction("cache", "readwrite"), cache = tx.objectStore("cache"); tx.oncomplete = ok;
        cache.getAllKeys().onsuccess = (e) => { for (const key of e.target.result) if (/aaaaaaaa-1750-4175-8175-[0-9a-f]{12}$/.test(String(key))) cache.delete(key); }; });
      db.close();
      if (!window.__messages) {
        window.__messages = [];
        new MutationObserver((changes) => { if (!changes.some((c) => c.target.closest?.("#melding") || [...c.addedNodes].some((n) => n.id === "melding"))) return;
          const text = document.getElementById("melding")?.textContent; if (text) window.__messages.push(text); }).observe(document.body, { childList: true, subtree: true });
        for (const name of ["voegActiesToe", "updateQueueEntry"]) { const original = opslag[name];
          opslag[name] = async function (...args) { const s = window.__storage; s.busy = true; if (s.wait) await new Promise((r) => setTimeout(r, s.wait)); if (s.text) throw new Error(s.text); return original.apply(this, args); }; }
      }
      if (!window.__reads) { window.__reads = true;
        for (const name of ["alle", "haal", "registrationSnapshot"]) { const original = opslag[name];
          opslag[name] = async function (...args) { const r = window.__read;
            if (r?.name && new Error().stack.includes(r.name)) { r.name = null; r.busy = true; await new Promise((ok) => setTimeout(ok, r.wait)); } return original.apply(this, args); }; } }
      window.__read = null;
      window.__storage = { wait: 0, text: null, busy: false };
    });
    await page.waitForTimeout(350);
  };
  const open = async (hash) => { await setHash(hash); await page.waitForTimeout(700); asked = []; sentBy = []; await page.evaluate(() => { window.__messages.length = 0; }); };
  const leave = async () => { await setHash("#/reg/" + OTHER_REG); await screen.locator("h1", { hasText: OTHER_NR }).waitFor({ timeout: 5000 }); await page.locator("#g-T2").fill("42"); };
  const stayed = async () => (await page.evaluate(() => location.hash)) === "#/reg/" + OTHER_REG && (await title()) === OTHER_NR && (await typed()) === "42";
  const test = async (name, fn) => { try { await reset(); check(name, await fn()); } catch (e) { check(`${name}: ${e.message.split("\n")[0]}`, false); } };

  // ---------- Elke handeling: weg terwijl zij loopt ----------
  const put = (r) => { server.registrations.set(REG, r); return r; };
  const conflict = { id: "99999999-1810-4181-8181-000000000001", soort: "waarde", code: "T2", bestaand: "40 °C", bestaand_door: "Operator A", bestaand_op: hours(-1), nieuw: "50 °C", nieuw_door: "Operator B", nieuw_op: hours(0), wie_kiest: "ploegleider" };
  const material = (lot) => registration({ grondstoffen: [{ code: "G1", naam: "Fictieve grondstof", eenheid: "kg", verplicht: true, gebruik: { id: "g-" + lot, partij: lot, hoeveelheid: null, gecorrigeerd: false, ingevoerd_op: hours(-1) } }] });
  const inspection = (status) => registration({ status: "afgerond", afgerond_op: hours(0), velden: [filled("T2", 40)], keuring: { id: "88888888-1810-4181-8181-000000000001", status, reden: null } });
  const instruction = (extra = {}) => registration({ control_recipe: { ...CR, instructies: [{ code: "I1", element: "E1", receptfase: true, tekst: "Fictief: lees dit", bevestigen: true, bevestigd_op: null, bevestigd_door: null }] }, ...extra });
  const downtime = () => [{ id: "77777777-1810-4181-8181-000000000001", stap: "PS2", oorzaaknaam: "Fictieve storing", categorie: "storing", toelichting: null, begin_op: hours(-1) }];
  const equipment = (chosen) => registration({ control_recipe: { ...CR, middelkeuze: [{ eis: "LIJN", omschrijving: "Lijn", aantal: 1, gekozen: chosen, kandidaten: [{ middel: "V-01", naam: "Lijn 1", reden: null }] }] } });
  const correct = async () => { await button("Corrigeer").click(); await dialog.locator("#v-gemeten").fill("55"); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Correctie opslaan"); await sent(/correctie$/); };
  const approve = async () => { await dialog.locator("#v-wachtwoord").fill("fictief"); await confirm("Besluit bevestigen"); await sent(/besluit$/); };
  const choose = async () => { await page.locator("#m-LIJN").selectOption("V-01"); await button("Kiezen").click(); await sent(/middelen$/); };
  const formRequest = () => { server.workRequests = [{ work_request_id: "w1", code: "WR-11", product: "P1", nominal_batch_count: 1, approval_required: false, batches: [{ batchnummer: "B-2026-1701", job_order_code: "JO", job_status: "completed", ready: true }], blockers: [] }];
    reply(/^POST \/lots\/work-requests/, 2000, () => ({ ok: true })); };
  const password = async () => { await page.locator("#ww-huidig").fill("fictief-1"); await page.locator("#ww-nieuw").fill("fictief-22"); await page.locator("#ww-nogmaals").fill("fictief-22"); await page.locator(".wachtwoord-kiezen button").click(); await sent(/wachtwoord$/); };
  // [naam, beginscherm, voorbereiding, handeling tot en met het wachten, melding over de uitkomst]
  const ACTIONS = [
    ["B5-01 lot vormen uit een work request", "#/stap/PS16", formRequest, async () => { await button("Lot vormen").click(); await dialog.locator("#v-lotnummer").fill("L-2026-0009"); await confirm("Lot vormen"); await sent(/^POST \/lots\/work-requests/); }, "Lot L-2026-0009 gevormd"],
    ["B5-05 correctie van een meting", "#/reg/" + REG, () => { put(registration({ velden: [filled("T2", 40)] })); reply(/correctie$/, 2000, () => put(registration({ velden: [filled("T2", 55)] }))); }, correct, "T2 gecorrigeerd"],
    ["B5-05 correctie van een grondstof", "#/reg/" + REG, () => { put(material("P-1")); reply(/correctie$/, 2000, () => put(material("P-2"))); }, async () => { await button("Corrigeer").click(); await dialog.locator("#v-partij").fill("P-2"); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Correctie opslaan"); await sent(/correctie$/); }, "G1 gecorrigeerd"],
    ["B5-05 kiezen bij dubbele invoer", "#/reg/" + REG, () => { put(registration({ velden: [filled("T2", 40)], conflicten: [conflict] })); reply(/oplossen$/, 2000, () => put(registration({ velden: [filled("T2", 50)] }))); }, async () => { await button("50 °C nemen").click(); await dialog.locator("#v-reden").fill("Fictief"); await confirm("50 °C nemen"); await sent(/oplossen$/); }, "T2: 50 °C nemen"],
    ["B5-05 keuringsbesluit", "#/reg/" + REG, () => { put(inspection("open")); reply(/besluit$/, 2000, () => put(inspection("afgekeurd"))); }, async () => { await button("Afkeuren").click(); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Afkeuren"); await approve(); }, NR + " afgekeurd"],
    ["B6 vrijgeven bij een keuring", "#/reg/" + REG, () => { put(inspection("open")); reply(/besluit$/, 2000, () => put(inspection("vrijgegeven"))); }, async () => { await button("Vrijgeven").click(); await confirm("Vrijgeven"); await approve(); }, NR + " vrijgegeven"],
    ["B6 herbewerken bij een keuring", "#/reg/" + REG, () => { put(inspection("open")); reply(/besluit$/, 2000, () => put(inspection("herbewerken"))); }, async () => { await button("Herbewerken").click(); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Herbewerken"); await approve(); }, NR + ": herbewerking aangemaakt"],
    ["B5-05 instructie bevestigen", "#/reg/" + REG, () => put(instruction()), async () => { await holdStorage(2000); await button("Gelezen en uitgevoerd").click(); await storing(); }, "Instructie I1 bevestigd"],
    ["B5-05 waarden opslaan", "#/reg/" + REG, () => put(registration()), async () => { await page.locator("#g-T2").fill("61"); await holdStorage(2000); await button("Opslaan").click(); await confirm("Opslaan"); await storing(); }, "Opgeslagen"],
    ["B5-05 stap afronden", "#/reg/" + REG, () => put(registration({ velden: [filled("T2", 40)] })), async () => { await holdStorage(2000); await button("Stap afronden").click(); await confirm("Afronden"); await storing(); }, "Process Step 2 afgerond voor " + NR],
    ["B5-05 stilstand melden", "#/stap/PS2", () => reply(/^GET \/stilstand\/oorzaken/, 0, () => CAUSES), async () => { await holdStorage(2000); await button("Stilstand melden").click(); await confirm("Stilstand melden"); await storing(); }, "Stilstand gemeld"],
    ["B5-05 stilstand beëindigen", "#/stap/PS2", () => reply(/^GET \/stilstand$/, 0, downtime), async () => { await holdStorage(2000); await button("Stilstand beëindigen").click(); await confirm("Beëindigen"); await storing(); }, "Stilstand beëindigd"],
    ["B5-05 uitvoeringskeuze", "#/stap/PS2", () => { reply(/^GET \/control-recipe-changes\/options/, 0, () => [{ batch_id: batch(1).batch_id, batchnummer: NR, open_change: false, parameters: [{ code: "PAR1", name: "Fictief", unit: null, chosen: null, options: [{ code: "O1", name: "Optie een", limits: [] }] }] }]);
      reply(/^POST \/control-recipe-changes\/options/, 2000, () => ({ ok: true })); }, async () => { await button("Uitvoeringskeuze").click(); await dialog.locator("#v-PAR1").selectOption("O1"); await confirm("Keuze vastleggen"); await sent(/^POST \/control-recipe-changes/); }, "Keuze vastgelegd"],
    ["B5-05 overdracht opslaan", "#/overdracht", () => reply(/^GET \/overdracht/, 0, () => ({ dag: "2026-12-23", ploeg: "M", ploegnaam: "Middag", begin_op: hours(-2), eind_op: hours(2), notities: [], per_stap: [], afwijkingen: [], nog_open: [], cijfers: { stappen_afgerond: 0, batches_gestart: 0, lots_gemaakt: 0, afwijkingen: 0, correcties: 0, in_beoordeling_gezet: 0 } })),
      async () => { await page.locator("#bijzonderheden").fill("Fictieve bijzonderheid"); await holdStorage(2000); await page.locator(".overdracht-vorm button").first().click(); await confirm("Opslaan"); await storing(); }, "Overdracht opgeslagen"],
    ["B5-05 regel verwijderen in Verzenden", "#/wachtrij", () => page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); await opslag.voegActiesToe([{ omschrijving: "Fictieve regel", methode: "POST", pad: "/overdracht", body: { id: "o1" }, status: "fout", fout: "Fictief geweigerd",
      aangemaakt: new Date().toISOString(), userId: "a", operatorId: "persoon-a", requestKey: crypto.randomUUID() }], undefined, () => undefined); }), async () => { await holdStorage(2000); await button("Verwijderen").click(); await storing(); }, null],
    ["B5-05 melding als gelezen markeren", "#/meldingen", () => { reply(/^GET \/meldingen/, 0, () => ({ ongelezen: 1, meldingen: [{ id: "m1", ernst: "info", tekst: "Fictieve melding", batchnummer: null, lotnummer: null, aangemaakt_op: hours(0), gelezen: false }] }));
      reply(/^POST \/meldingen\/m1/, 2000, () => ({ ok: true })); }, async () => { await screen.locator(".lijst button").first().click(); await sent(/^POST \/meldingen\/m1/); }, null],
    ["B5-08 stap starten", "#/stap/PS2", () => undefined, async () => { await holdStorage(2000); await button("Start").click(); await storing(); }, "PS2 gestart voor " + NR],
    ["B5-08 stap starten mislukt", "#/stap/PS2", () => undefined, async () => { await holdStorage(2000, "Fictief: opslag vol"); await button("Start").click(); await storing(); }, "Fictief: opslag vol"],
    ["B5-08 middel kiezen", "#/reg/" + REG, () => { put(equipment([])); reply(/middelen$/, 2000, () => put(equipment(["V-01"]))); }, choose, "Middel V-01 gekozen"],
    ["B5-08 middel kiezen geweigerd", "#/reg/" + REG, () => { put(equipment([])); reply(/middelen$/, 2000, () => ({ __status: 409, body: { fout: "Fictief: lijn is bezet" } })); }, choose, "Fictief: lijn is bezet"],
    ["B5-09 wachtwoord wijzigen", "#/wachtwoord", () => reply(/wachtwoord$/, 2000, () => ({ token: token("a", ++mark) })), password, "Je wachtwoord is opgeslagen"],
    ["B5-09 wachtwoord wijzigen geweigerd", "#/wachtwoord", () => reply(/wachtwoord$/, 2000, () => ({ __status: 403, body: { fout: "Fictief: huidig wachtwoord klopt niet" } })), password, "Fictief: huidig wachtwoord klopt niet"],
  ];
  for (const [name, hash, prepare, act, outcome] of ACTIONS) await test(`${name} en dan weg: het andere scherm blijft, met de getypte waarde${outcome ? ", en de uitkomst wordt gemeld" : ""}`, async () => {
    await prepare(); await open(hash); await act(); await leave(); if (outcome) await message(outcome); await page.waitForTimeout(outcome ? 700 : 2700); return stayed();
  });

  // ---------- Het venster komt pas na een vraag aan de server ----------
  await test("B5-02 stilstand melden, weg voordat de oorzaken er zijn: geen venster over het andere scherm", async () => {
    reply(/^GET \/stilstand\/oorzaken/, 1800, () => CAUSES); await open("#/stap/PS2"); await button("Stilstand melden").click(); await sent(/oorzaken/); await leave(); await page.waitForTimeout(2500);
    return (await dialog.count()) === 0 && await stayed();
  });
  await test("B5-02 doorgaan op papier na weggaan: vastgelegd, en de getypte waarde blijft", async () => {
    server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1, { steps: [packageStep("PS1"), packageStep("PS2", null)] })], lots: [] });
    reply(/^POST \/start-blocks\/x1/, 0, () => ({ ok: true })); reply(/^POST \/start-blocks$/, 1800, () => ({ id: "x1", configuration_block: true, paper_fallback_allowed: true }));
    await open("#/stap/PS2"); await button("Blokkade melden").click(); await dialog.locator("#v-detail").fill("Fictief"); await confirm("Melden"); await sent(/^POST \/start-blocks$/); await leave();
    await dialog.locator("#v-reason").fill("Fictief"); await confirm("Vastleggen"); await message("Doorgaan op papier vastgelegd"); await page.waitForTimeout(800); return stayed();
  });

  // ---------- Weg en terug, en opnieuw inloggen ----------
  await test("B5-03 batchbesluit, weg en meteen terug: het scherm toont de nieuwe stand", async () => {
    server.history = { batchnummer: NR, status: "in_productie", lotnummer: null, product: "P1", registraties: [], besluiten: [], rework: null };
    reply(/besluiten$/, 2000, () => { server.history = { ...server.history, status: "in_beoordeling" }; return { ok: true }; });
    await open("#/zoek/" + NR); await button("In beoordeling zetten").click(); await dialog.locator("#v-reden").fill("Fictief"); await confirm("In beoordeling zetten"); await sent(/besluiten$/);
    await leave(); await setHash("#/zoek/" + NR); await button("In beoordeling zetten").waitFor(); await message("Besluit vastgelegd"); await page.waitForTimeout(900);
    return (await button("In beoordeling zetten").count()) === 0 && (await title()).includes(NR);
  });
  await test("B5-05 overdracht opslaan, weg en terug, en een nieuwe tekst typen: die blijft staan", async () => {
    const [, hash, prepare, act, outcome] = ACTIONS.find(([name]) => name === "B5-05 overdracht opslaan"); await prepare(); await open(hash); await act(); await leave();
    await setHash(hash); await page.locator("#bijzonderheden").fill("Fictief: tweede tekst"); await message(outcome); await page.waitForTimeout(900); return (await page.locator("#bijzonderheden").inputValue()) === "Fictief: tweede tekst";
  });
  await test("B5-08 starten en meteen opnieuw inloggen: de gestarte stap gaat open", async () => {
    await open("#/stap/PS2"); await holdStorage(2000); await button("Start").click(); await storing(); await login("a"); await page.locator("#g-T2").waitFor({ timeout: 8000 });
    return (await title()) === NR;
  });
  await test("B5-09 een ander logt in tijdens het wijzigen van een wachtwoord: die blijft ingelogd en krijgt uitleg", async () => {
    reply(/wachtwoord$/, 2000, () => ({ token: token("a", ++mark) })); await open("#/wachtwoord"); await password(); const next = await login("b"); await message("Jouw wachtwoord is niet gewijzigd"); await page.waitForTimeout(500);
    return (await page.evaluate(() => localStorage.getItem("invoer.token"))) === next;
  });

  // ---------- Lijst van een stap ----------
  await test("B5-04 mislukt de nieuwste opvraag van de lijst, dan uitleg en Opnieuw proberen", async () => {
    await open("#/stap/PS2"); let n = 0; reply(/^GET \/werkvoorraad\/PS2$/, 0, async () => { if (++n === 1) await new Promise((r) => setTimeout(r, 2000)); return server.work("PS2"); });
    await page.evaluate(async () => { const { stapScherm } = await import("/invoer/src/schermen/werk.ts"), { opslag } = await import("/invoer/src/opslag.ts"), original = opslag.alle; void stapScherm("PS2"); await new Promise((r) => setTimeout(r, 300));
      opslag.alle = async function (store) { if (store === "wachtrij") throw new Error("Fictief: opslag niet leesbaar"); return original.call(this, store); }; await stapScherm("PS2").catch(() => undefined); opslag.alle = original; });
    await page.waitForTimeout(2500); const explained = (await screen.innerText()).includes("Fictief: opslag niet leesbaar"); await button("Opnieuw proberen").click({ timeout: 3000 }); await button("Start").waitFor({ timeout: 5000 }); return explained;
  });
  await test("B5-05 een oudere lijst die later binnenkomt, vervangt de nieuwere niet", async () => {
    await open("#/stap/PS2"); let n = 0; reply(/^GET \/werkvoorraad\/PS2$/, 0, async () => { if (++n > 1) return { open: [], wachtend: [] }; await new Promise((r) => setTimeout(r, 2000)); return { open: [], wachtend: [waitingRow()] }; });
    await page.evaluate(async () => { const { stapScherm } = await import("/invoer/src/schermen/werk.ts"); void stapScherm("PS2"); setTimeout(() => void stapScherm("PS2"), 300); });
    await page.getByText("Nog niets klaar voor deze stap").waitFor({ timeout: 4000 }); await page.waitForTimeout(2800); return (await page.getByText("Nog niets klaar voor deze stap").count()) === 1;
  });

  // ---------- H4: losse punten #183 t/m #185 ----------
  await test("#185 batch in beoordeling: uitleg op de registratie, afronden kan niet; na vrijgave weer wel", async () => {
    put(registration({ subject_status: "in_beoordeling", velden: [filled("T2", 40)] })); await open("#/reg/" + REG);
    const blocked = (await screen.innerText()).includes("in beoordeling bij Kwaliteit") && await button("Stap afronden").isDisabled();
    put(registration({ subject_status: "in_productie", velden: [filled("T2", 40)] })); await open("#/hulp"); await open("#/reg/" + REG);
    return blocked && !(await screen.innerText()).includes("in beoordeling bij Kwaliteit") && await button("Stap afronden").isEnabled();
  });
  await test("#185 batch in beoordeling: ook in de lijst van de stap staat waarom", async () => {
    server.work = (code) => ({ open: code === "PS2" ? [registration({ subject_status: "in_beoordeling" })] : [], wachtend: [] }); await open("#/stap/PS2");
    return (await screen.locator(".rij", { hasText: NR }).innerText()).includes("Afronden kan pas als Kwaliteit");
  });
  await test("#183 lot met een bestelde herbewerking heet niet Gereed", async () => {
    let rework = { processtap_code: "PS17", processtap_name: "Fictieve lotstap", reason: "fictieve controle", ordered_at: hours(-1), status: "open" };
    reply(/^GET \/lots\/L-2026-0099$/, 0, () => ({ lotnummer: "L-2026-0099", status: "gereed", batches: [NR], registraties: [], rework })); await open("#/zoek/L-2026-0099");
    const first = await screen.innerText(), label = await screen.locator(".kop .label").innerText(); rework = null; await open("#/hulp"); await open("#/zoek/L-2026-0099");
    return label === "Herbewerking open" && first.includes("Herbewerking vanaf PS17") && (await screen.locator(".kop .label").innerText()) === "Gereed";
  });
  await test("#184 gestart met verbinding en dan zonder: de batch staat bij Bezig, niet bij Klaar om te starten", async () => {
    const started = [], id = /^POST \/registraties$/;
    reply(id, 0, (request) => { const body = JSON.parse(request.postData()); started.push(body.id); const r = registration({ id: body.id, batchnummer: body.batchnummer, stapcode: "PS2", gestart_op: new Date().toISOString() }); server.registrations.set(body.id, r);
      reply(/^GET \/werkvoorraad/, 0, () => ({ __abort: true })); return r; }); // direct na de start valt de verbinding weg
    await open("#/stap/PS2"); await button("Start").click(); await sent(id); await page.waitForTimeout(800);
    await context.setOffline(true);
    try {
      await setHash("#/hulp"); await page.waitForTimeout(300); await setHash("#/stap/PS2"); await page.waitForTimeout(900);
      const text = await screen.innerText(), row = screen.locator(`a.rij[href="#/reg/${started[0]}"]`);
      return started.length === 1 && (await row.count()) === 1 && (await button("Start").count()) === 0 && !text.includes("Er staat niets open");
    } finally { await context.setOffline(false); }
  });
  await test("#184 een nieuwere lijst van de server neemt het over", async () => {
    await page.evaluate(async (r) => { const { rememberConfirmedWork } = await import("/invoer/src/werkpakket.ts"); await rememberConfirmedWork(r); }, registration());
    const before = await page.evaluate(async () => (await (await import("/invoer/src/werkpakket.ts")).confirmedSince(0)).length);
    const after = await page.evaluate(async () => (await (await import("/invoer/src/werkpakket.ts")).confirmedSince(Date.now() + 1)).length);
    await login("b"); const other = await page.evaluate(async () => (await (await import("/invoer/src/werkpakket.ts")).confirmedSince(0)).length);
    return before >= 1 && after === 0 && other === 0;
  });

  // ---------- Blijven en doortypen ----------
  await test("B5-07 eerst een waarde typen en dan een instructie bevestigen: de waarde blijft", async () => {
    put(instruction()); server.onPost = () => ({ ok: true }); await open("#/reg/" + REG); await page.locator("#g-T2").fill("42"); await button("Gelezen en uitgevoerd").click(); await message("Instructie I1 bevestigd"); await page.waitForTimeout(500);
    return (await typed()) === "42";
  });
  await test("B5-07 een ander veld invullen terwijl een correctie loopt: de waarde blijft en je typt door", async () => {
    put(registration({ velden: [filled("T3", 40), field("T2")] })); reply(/correctie$/, 1500, () => put(registration({ velden: [filled("T3", 55), field("T2")] })));
    await open("#/reg/" + REG); await correct(); await page.locator("#g-T2").click(); await page.keyboard.type("4"); await message("T3 gecorrigeerd"); await page.waitForTimeout(400); await page.keyboard.type("2");
    return (await typed()) === "42" && (await screen.locator(".veld-waarde", { hasText: "55" }).count()) === 1;
  });
  await test("B5-07 een ander logt in tijdens een correctie: wat was getypt, blijft staan om op te schrijven", async () => {
    put(registration({ velden: [filled("T3", 40), field("T2")] })); reply(/correctie$/, 2000, () => put(registration({ velden: [filled("T3", 55), field("T2")] })));
    await open("#/reg/" + REG); await page.locator("#g-T2").fill("42"); await correct(); await login("b"); await page.waitForTimeout(3500); return (await typed()) === "42";
  });

  // ---------- G-H1-B6 (D182) ----------
  await test("B6-01 een lotstap die laat laadt, komt niet over een ander scherm", async () => {
    server.work = (code) => ({ open: [], wachtend: code === "PS16" ? [1, 2, 3, 4].map(waitingRow) : [] }); reply(/^GET \/lots\/work-requests/, 2000, () => []);
    asked = []; await setHash("#/stap/PS16"); await sent(/^GET \/lots\/work-requests/); await leave(); await page.waitForTimeout(2800); return stayed();
  });
  await test("B6-02 twee uitvoeringskeuzes en een ander logt in: niets op naam van de ander, wel uitleg", async () => {
    const parameter = (code) => ({ code, name: "Fictief " + code, unit: null, chosen: null, options: [{ code: "O1", name: "Optie een", limits: [] }] });
    reply(/^GET \/control-recipe-changes\/options/, 0, () => [{ batch_id: batch(1).batch_id, batchnummer: NR, open_change: false, parameters: [parameter("PAR1"), parameter("PAR2")] }]);
    reply(/^POST \/control-recipe-changes\/options/, 1500, () => ({ ok: true })); await open("#/stap/PS2"); await button("Uitvoeringskeuze").click();
    await dialog.locator("#v-PAR1").selectOption("O1"); await dialog.locator("#v-PAR2").selectOption("O1"); await confirm("Keuze vastleggen"); await sent(/^POST \/control-recipe-changes/); await login("b");
    await message("1 van 2 keuzes zijn vastgelegd"); await page.waitForTimeout(500); return JSON.stringify(sentBy.map(([, who]) => who)) === '["a"]';
  });
  await test("B6-02 blokkade gemeld en een ander logt in: geen papiervenster voor de ander, wel uitleg", async () => {
    server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1, { steps: [packageStep("PS1"), packageStep("PS2", null)] })], lots: [] });
    reply(/^POST \/start-blocks$/, 1800, () => ({ id: "x1", configuration_block: true, paper_fallback_allowed: true })); await open("#/stap/PS2"); await button("Blokkade melden").click();
    await dialog.locator("#v-detail").fill("Fictief"); await confirm("Melden"); await sent(/^POST \/start-blocks$/); await login("b"); await message("Doorgaan op papier is niet vastgelegd"); await page.waitForTimeout(500); return (await dialog.count()) === 0;
  });

  // B6-03: traag lezen van de opslag tussen bevestigen en vastleggen, en een ander logt in. [naam, voorbereiding, functie, handeling, eerst weggaan]
  const materialEntry = () => registration({ velden: [field("T2")], grondstoffen: [{ code: "G1", naam: "Fictieve grondstof", eenheid: "kg", verplicht: true, gebruik: null }] });
  const start = (extra) => ({ omschrijving: "PS2 starten", methode: "POST", pad: "/registraties", status: "fout", serverRejected: true, fout: "Fictief geweigerd", userId: "a", operatorId: "persoon-a", ...extra });
  const addRows = (rows) => page.evaluate(async (list) => { const { opslag } = await import("/invoer/src/opslag.ts");
    await opslag.voegActiesToe(list.map((r) => ({ aangemaakt: new Date().toISOString(), requestKey: crypto.randomUUID(), ...r })), undefined, () => undefined); }, rows);
  const NAMES = [
    ["correctie van een meting", () => put(registration({ velden: [filled("T2", 40)] })), "corrigeer ", async () => { await button("Corrigeer").click(); await dialog.locator("#v-gemeten").fill("55"); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Correctie opslaan"); }],
    ["correctie van een grondstof", () => put(material("P-1")), "corrigeerGrondstof", async () => { await button("Corrigeer").click(); await dialog.locator("#v-partij").fill("P-2"); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Correctie opslaan"); }],
    ["keuze bij dubbele invoer", () => put(registration({ velden: [filled("T2", 40)], conflicten: [conflict] })), "losConflictOp", async () => { await button("50 °C nemen").click(); await dialog.locator("#v-reden").fill("Fictief"); await confirm("50 °C nemen"); }],
    ["keuringsbesluit", () => put(inspection("open")), "beslisKeuring", async () => { await button("Vrijgeven").click(); await confirm("Vrijgeven"); await dialog.locator("#v-wachtwoord").fill("fictief"); await confirm("Besluit bevestigen"); }],
    ["instructie bevestigen", () => put(instruction()), "bevestigInstructie", async () => { await button("Gelezen en uitgevoerd").click(); }],
    ["stap afronden", () => put(registration({ velden: [filled("T2", 40)] })), "rondAf", async () => { await button("Stap afronden").click(); await confirm("Afronden"); }],
    ["waarden opslaan", () => put(registration()), "slaWaardenOp", async () => { await page.locator("#g-T2").fill("61"); await button("Opslaan").click(); await confirm("Opslaan"); }],
    ["grondstof na de metingen", () => put(materialEntry()), "slaGrondstoffenOp", async () => { await page.locator("#g-T2").fill("61"); await screen.locator(".veld", { hasText: "G1" }).locator("input").first().fill("P-1"); await button("Opslaan").click(); await confirm("Opslaan"); }],
    ["opnieuw starten", () => addRows([start({ body: { id: REG, stapcode: "PS2", batchnummer: NR }, registratieId: REG })]), "prepareStart", async () => { await button("Opnieuw starten").click(); }],
  ];
  for (const [name, prepare, caller, act] of NAMES) await test(`B6-03 ${name}, trage opslag en een ander logt in: niets op naam van de ander`, async () => {
    await prepare(); server.onPost = () => server.registrations.get(REG) ?? { ok: true }; await open(name === "opnieuw starten" ? "#/stap/PS2" : "#/reg/" + REG); await holdRead(caller); await act(); await reading();
    await setHash("#/reg/" + OTHER_REG); await screen.locator("h1", { hasText: OTHER_NR }).waitFor({ timeout: 5000 }); await login("b"); await page.waitForTimeout(2600);
    const queued = await page.evaluate(async () => (await (await import("/invoer/src/opslag.ts")).opslag.alle("wachtrij")).map((a) => a.userId));
    const told = await page.evaluate(() => window.__messages.some((m) => m.includes("iemand anders ingelogd") || m.includes("hoorde bij wie hiervoor was ingelogd")));
    return told && !sentBy.some(([, who]) => who === "b") && !queued.includes("b");
  });

  await test("B6-04 een waarde van een geweigerde start houdt label en uitleg na het bevestigen van een instructie", async () => {
    const OLD = "aaaaaaaa-1750-4175-8175-0000000000b6"; put(instruction()); server.onPost = () => ({ ok: true });
    await addRows([start({ body: { id: OLD, stapcode: "PS2", batchnummer: NR }, registratieId: OLD, restartedAs: REG }),
      start({ omschrijving: "waarden", pad: `/registraties/${OLD}/waarden`, body: { waarden: [{ id: "w1", veldcode: "T2", setting: null, gemeten: 37 }] }, registratieId: OLD })]);
    await open("#/reg/" + REG); await screen.locator(".label-earlier").waitFor({ timeout: 4000 }); await button("Gelezen en uitgevoerd").click(); await message("Instructie I1 bevestigd"); await page.waitForTimeout(500);
    return (await typed()) === "37" && (await screen.locator(".field-earlier .label-earlier").count()) === 1 && (await screen.locator(".notice-earlier").count()) === 1;
  });
  for (const temporary of [false, true]) await test(`B6-05 trage aanmelding${temporary ? " met een tijdelijk wachtwoord" : ""} en een ander logt in: die blijft ingelogd, met de getypte waarde`, async () => {
    const answer = () => ({ token: token("a", ++mark), naamKiezen: false, operator: { id: "persoon-a", naam: "Operator A" } });
    reply(/^POST \/auth\/login/, temporary ? 0 : 2500, () => ({ ...answer(), wachtwoordWijzigen: temporary })); reply(/^POST \/auth\/wachtwoord/, 2500, answer);
    await page.evaluate(() => localStorage.removeItem("invoer.token")); await open("#/login"); await page.locator("#gebruikersnaam").fill("a"); await page.locator("#wachtwoord").fill("fictief-1"); await button("Inloggen").click();
    if (temporary) { await page.locator("#ww-nieuw").fill("fictief-22"); await page.locator("#ww-nogmaals").fill("fictief-22"); await page.locator(".wachtwoord-kiezen button").click(); await sent(/^POST \/auth\/wachtwoord/); } else await sent(/^POST \/auth\/login/);
    const next = await login("b"); await page.waitForTimeout(400); await leave(); await message("De latere aanmelding is niet overgenomen"); await page.waitForTimeout(500);
    return (await page.evaluate(() => localStorage.getItem("invoer.token"))) === next && await stayed();
  });
  await test("B6-06 een waarde die tijdens een correctie is opgeslagen, blijft op het scherm staan", async () => {
    put(registration({ velden: [filled("T3", 40), field("T2")] })); reply(/correctie$/, 3000, () => { put(registration({ velden: [filled("T3", 55), filled("T2", 42)] })); return registration({ velden: [filled("T3", 55), field("T2")] }); });
    server.onPost = (path) => path.endsWith("/waarden") ? put(registration({ velden: [filled("T3", 40), filled("T2", 42)] })) : { ok: true };
    await open("#/reg/" + REG); await correct(); await page.locator("#g-T2").fill("42"); await button("Opslaan").click(); await confirm("Opslaan"); await message("Opgeslagen"); await message("T3 gecorrigeerd"); await page.waitForTimeout(900);
    const values = await screen.locator(".veld-waarde").allInnerTexts(); return (await typed()) === null && values.some((v) => v.includes("42")) && values.some((v) => v.includes("55"));
  });
  await test("B6-07 een veld aanpassen tijdens het opslaan: melding dat de aanpassing niet is meegegaan", async () => {
    put(registration()); await open("#/reg/" + REG); await page.locator("#g-T2").fill("61"); await holdStorage(1500); await button("Opslaan").click(); await confirm("Opslaan"); await storing(); await page.locator("#g-T2").fill("62");
    await message("Je aanpassing van T2 tijdens het opslaan is niet meegegaan"); return (await screen.locator(".veld-waarde", { hasText: "61" }).count()) === 1;
  });
  await test("B6-07 een late fout bij het kiezen van de pc komt niet over een ander scherm", async () => {
    reply(/^GET \/config\/pcs/, 2000, () => ({ __status: 500, body: { fout: "Fictief" } })); asked = []; await setHash("#/pc"); await sent(/^GET \/config\/pcs/); await leave(); await page.waitForTimeout(2800); return stayed();
  });
  await test("B6-07 etiket printen en dan weg: geen venster over het andere scherm", async () => {
    put(registration()); reply(/^GET \/planning\/etiketten/, 2000, () => []); await open("#/reg/" + REG); await button("Etiket printen").click(); await sent(/etiketten/); await leave(); await page.waitForTimeout(2600);
    return (await dialog.count()) === 0 && await stayed();
  });

  // ---------- G-H1-B7 (D183) ----------
  const three = (t3, t2, t4) => registration({ velden: [filled("T3", t3), t2 ? filled("T2", t2) : field("T2"), ...(t4 === undefined ? [] : [t4 ? filled("T4", t4) : field("T4")])] });
  const values = async () => (await screen.locator(".veld-waarde").allInnerTexts()).join("|");
  const save = async () => { await button("Opslaan").click(); await confirm("Opslaan"); };
  const told = (pattern) => page.evaluate((p) => window.__messages.some((m) => new RegExp(p).test(m)), pattern);
  const queueRows = () => page.evaluate(async () => (await (await import("/invoer/src/opslag.ts")).opslag.alle("wachtrij")).map((a) => ({ status: a.status, as: a.restartedAs, reserved: a.restartId })));
  const nothingFrom = (who) => !sentBy.some(([, sub]) => sub === who);
  await test("B7-01 twee keer opslaan terwijl een correctie loopt en het ophalen traag is: beide waarden blijven staan", async () => {
    put(three(40, 0, 0)); reply(/correctie$/, 3000, () => { put(three(55, 42, 0)); return three(55, 0, 0); });
    server.onPost = (path, body) => !path.endsWith("/waarden") ? { ok: true } : put(body.waarden[0].veldcode === "T2" ? three(40, 42, 0) : three(55, 42, 43));
    await open("#/reg/" + REG); await correct(); await page.locator("#g-T2").fill("42"); await save(); await message("Opgeslagen"); await page.waitForTimeout(900);
    let n = 0; reply(new RegExp("^GET /registraties/" + REG), 0, async () => { const then = server.registrations.get(REG); if (++n === 1) await new Promise((r) => setTimeout(r, 2500)); return then; });
    await message("T3 gecorrigeerd"); await page.waitForTimeout(300); await page.locator("#g-T4").fill("43"); await save(); await page.waitForTimeout(3700);
    const shown = await values(); return n >= 1 && (await typed("T4")) === null && ["55", "42", "43"].every((v) => shown.includes(v));
  });
  for (const offline of [false, true]) await test(`B7-02 ${offline ? "de verbinding valt weg" : "een storing"} na een correctie: het scherm toont de nieuwe waarde of zegt dat het verouderd is`, async () => {
    const target = (url) => url.pathname === "/registraties/" + REG;
    const failure = () => { if (offline) return context.route(target, (r) => r.request().method() === "GET" ? r.abort() : r.fallback()); reply(/^GET \/registraties/, 0, () => ({ __status: 500, body: { fout: "Fictieve storing" } })); };
    put(three(40, 0)); reply(/correctie$/, 2500, async () => { await failure(); return put(three(55, 42)); }); server.onPost = (path) => path.endsWith("/waarden") ? put(three(40, 42)) : { ok: true };
    try { await open("#/reg/" + REG); await correct(); await page.locator("#g-T2").fill("42"); await save(); await message("Opgeslagen"); await message("T3 gecorrigeerd"); await page.waitForTimeout(1500);
      return (await values()).includes("55") || await told("T3 gecorrigeerd, maar de actuele stand kon niet worden opgehaald");
    } finally { if (offline) await context.unroute(target); }
  });
  await test("B7-03 een veld aangepast tijdens het opslaan en de grondstof mislukt: beide worden gemeld", async () => {
    put(materialEntry()); server.onPost = () => ({ ok: true }); await open("#/reg/" + REG); await page.locator("#g-T2").fill("61"); await page.locator("#p-G1").fill("P-1");
    await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"), original = opslag.voegActiesToe; let n = 0;
      opslag.voegActiesToe = async function (...a) { if (++n < 2) return original.apply(this, a); opslag.voegActiesToe = original; throw new Error("Fictief: opslag vol"); }; });
    await holdStorage(1000); await save(); await storing(); await page.locator("#g-T2").fill("62"); await message("de grondstoffen niet"); await page.waitForTimeout(400);
    return await told("grondstoffen niet.*Fictief: opslag vol.*Je aanpassing van T2") && (await page.locator("#p-G1").inputValue()) === "P-1";
  });
  await test("B7-03 een veld aangepast tijdens het opslaan, terwijl een correctie het scherm ververst: gemeld", async () => {
    put(three(40, 0)); reply(/correctie$/, 1500, () => put(three(55, 0))); await open("#/reg/" + REG); await correct(); await page.locator("#g-T2").fill("61");
    await holdStorage(3500); await save(); await page.locator("#g-T2").fill("62"); await message("T3 gecorrigeerd"); await message("Opgeslagen"); return told("Je aanpassing van T2 tijdens het opslaan is niet meegegaan");
  });
  await test("B7-04 een gekozen middel blijft gekozen na het bevestigen van een instructie", async () => {
    const both = instruction(); both.control_recipe.middelkeuze = equipment([]).control_recipe.middelkeuze; put(both); server.onPost = () => ({ ok: true });
    await open("#/reg/" + REG); await page.locator("#m-LIJN").selectOption("V-01"); await button("Gelezen en uitgevoerd").click(); await message("Instructie I1 bevestigd"); await page.waitForTimeout(500);
    return (await page.locator("#m-LIJN").inputValue()) === "V-01" && !await told("niet opgeslagen");
  });
  await test("B7-04 na Kiezen staat hetzelfde middel niet opnieuw klaar, ook als er nog een middel bij mag", async () => {
    const two = (chosen) => { const r = equipment(chosen); r.control_recipe.middelkeuze[0].aantal = 2; return r; };
    put(two([])); reply(/middelen$/, 300, () => put(two(["V-01"]))); await open("#/reg/" + REG); await choose(); await message("Middel V-01 gekozen"); await page.waitForTimeout(600);
    return (await page.locator("#m-LIJN").inputValue()) === "" && !await told("niet opgeslagen");
  });
  await test("B7-04 een collega vulde hetzelfde veld in: jouw getypte waarde wordt gemeld", async () => {
    put(three(40, 0)); reply(/correctie$/, 800, () => put(three(55, 50))); await open("#/reg/" + REG); await page.locator("#g-T2").fill("42"); await correct(); await message("T3 gecorrigeerd"); await page.waitForTimeout(500);
    return told("T3 gecorrigeerd\\. Wat je had ingevuld bij T2 \\(42\\) is niet opgeslagen");
  });
  await test("B7-04 staat dezelfde waarde er al, dan komt er geen melding over verlies", async () => {
    put(three(40, 0)); reply(/correctie$/, 800, () => put(three(55, 42))); await open("#/reg/" + REG); await page.locator("#g-T2").fill("42"); await correct(); await message("T3 gecorrigeerd"); await page.waitForTimeout(500);
    return !await told("niet opgeslagen") && (await values()).includes("42");
  });

  // [naam, beginscherm, voorbereiding, functie waarin de opslag traag leest, handeling, pad, komt de handeling door bij opnieuw inloggen]
  const leftover = (owner) => ({ omschrijving: "Fictieve overdracht", methode: "POST", pad: "/overdracht", body: { id: "11111111-1830-4183-8183-000000000001" }, status: "beoordeling", fout: "Persoonlijke herkomst niet bevestigd; bewaard", userId: owner, operatorId: "persoon-" + owner });
  const change = { kind: "field", code: "T2", unit: "°C", shown: { process_lower: 0, process_upper: 100 }, applied: { process_lower: 0, process_upper: 90 } };
  const LATE = [
    ["B7-05 eigen achtergebleven invoer bevestigen", "#/wachtrij", () => addRows([leftover("a")]), "ownLeftoverInput", async () => { await button("Bevestigen en versturen").click(); await dialog.locator("#v-wachtwoord").fill("fictief"); await confirm("Bevestigen en versturen"); }, /eigen-bevestigen$/],
    ["B7-07 middel kiezen", "#/reg/" + REG, () => { put(equipment([])); reply(/middelen$/, 0, () => put(equipment(["V-01"]))); }, "uncertainEquipment", async () => { await page.locator("#m-LIJN").selectOption("V-01"); await button("Kiezen").click(); }, /middelen$/],
    ["B7-07 uitzondering voor een middel", "#/reg/" + REG, async () => { put(equipment([])); await addRows([{ ...leftover("c"), pad: `/registraties/${REG}/waarden`, body: { waarden: [] }, registratieId: REG }]); reply(/uitzondering$/, 0, () => ({ status: "recorded", id: "22222222-1830-4183-8183-000000000001" })); },
      "makeEquipmentException", async () => { await button("Uitzondering maken").click(); await dialog.locator("#v-reden").fill("Fictief"); await dialog.locator("#v-wachtwoord").fill("fictief"); await confirm("Uitzondering vastleggen"); }, /uitzondering$/],
    ["B7-08 waarden gecontroleerd", "#/reg/" + REG, () => { put(registration({ start_context_changes: [change] })); reply(/bevestigen$/, 0, () => put(registration())); }, "copyRevision", async () => { await button("Waarden gecontroleerd").click(); }, /startgegevens\/bevestigen$/],
  ];
  for (const [name, hash, prepare, caller, act, path] of LATE) for (const who of ["b", "a"]) await test(`${name}, trage opslag en ${who === "b" ? "een ander logt in: niets op naam van de ander, wel uitleg" : "opnieuw inloggen: de handeling gaat door"}`, async () => {
    await prepare(); server.onPost = () => server.registrations.get(REG) ?? { ok: true }; await open(hash); await holdRead(caller); await act(); await reading(); await login(who); await page.waitForTimeout(3000);
    if (who === "a") return sentBy.some(([p, sub]) => path.test(p) && sub === "a") && !await told("ander ingelogd|gewijzigd|0 regels");
    return nothingFrom("b") && await told("iemand anders ingelogd.*niet vastgelegd") && !await told("0 regels");
  });
  await test("B7-07 waarden opslaan, trage opslag en een ander logt in: uitleg in plaats van Opslaan mislukt", async () => {
    const [, hash, prepare, act] = ACTIONS.find(([name]) => name === "B5-05 waarden opslaan"); await prepare(); await open(hash); await act(); await login("b"); await page.waitForTimeout(2800);
    return nothingFrom("b") && await told("iemand anders ingelogd.*niet (vastgelegd|opgeslagen)") && !await told("^Opslaan mislukt");
  });
  await test("B7-07 uitloggen tijdens een handeling: de uitleg noemt geen ander, en er gaat niets weg", async () => {
    put(registration({ velden: [filled("T2", 40)] })); await open("#/reg/" + REG); await holdRead("corrigeer "); await button("Corrigeer").click(); await dialog.locator("#v-gemeten").fill("55"); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Correctie opslaan");
    await reading(); await other.evaluate(() => localStorage.removeItem("invoer.token")); await page.waitForTimeout(2500); return await told("niet meer ingelogd") && !await told("iemand anders") && !asked.some((k) => /correctie$/.test(k));
  });
  await test("B7-07 metingen opgeslagen en dan logt een ander in: de uitleg spreekt zichzelf niet tegen", async () => {
    put(materialEntry()); server.onPost = () => ({ ok: true }); await open("#/reg/" + REG); await page.locator("#g-T2").fill("61"); await page.locator("#p-G1").fill("P-1"); await holdRead("slaGrondstoffenOp"); await save(); await reading(); await login("b"); await page.waitForTimeout(2500);
    return nothingFrom("b") && await told("De metingen zijn opgeslagen, de grondstoffen niet.*iemand anders ingelogd") && !await told("niets opgeslagen");
  });

  // Opnieuw starten: wissel vóór of na het reserveren van het nieuwe nummer.
  const restart = async (phase, who) => {
    put(registration()); const OLD = "aaaaaaaa-1750-4175-8175-0000000000b7"; await addRows([start({ body: { id: OLD, stapcode: "PS2", batchnummer: NR }, registratieId: OLD })]);
    reply(/^POST \/registraties$/, 0, (r) => put(registration({ id: r.postDataJSON().id }))); await open("#/stap/PS2");
    if (phase === "na") await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"), original = opslag.updateQueueEntry; window.__claimed = false;
      opslag.updateQueueEntry = async function (...a) { opslag.updateQueueEntry = original; const r = await original.apply(this, a); window.__claimed = true; await new Promise((ok) => setTimeout(ok, 1500)); return r; }; });
    else await holdStorage(1500);
    await button("Opnieuw starten").click(); if (phase === "na") await page.waitForFunction(() => window.__claimed, null, { timeout: 6000 }); else await storing();
    await login(who); await page.waitForTimeout(phase === "na" ? 2500 : 3800); await holdStorage(0); return (await queueRows())[0];
  };
  await test("B7-06 opnieuw starten, trage opslag en opnieuw inloggen: de start gaat gewoon door", async () => {
    const row = await restart("voor", "a"); return !!row?.as && sentBy.filter(([p]) => p === "/registraties").length === 1 && !await told("intussen gewijzigd");
  });
  for (const phase of ["voor", "na"]) await test(`B7-08 opnieuw starten en een ander logt in ${phase} het reserveren: geen start, wel uitleg, en het nummer is weer vrij`, async () => {
    const row = await restart(phase, "b"); return !asked.includes("POST /registraties") && !!row && !row.as && !row.reserved && await told("ander ingelogd|hoorde bij wie");
  });
  await test("B7-08 invoer van een collega doorsturen en een ander logt in: niets op naam van de ander", async () => {
    await addRows([{ ...leftover("c"), operatornaam: "Operator C", body: { tekst: "Fictief" } }]); await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts");
      for (const a of await opslag.alle("wachtrij")) await opslag.updateQueueEntry(a.volgnr, ({ requestKey: _key, ...rest }) => rest); });
    await open("#/wachtrij"); await button("Invoer van Operator C doorsturen").click(); await dialog.locator("#v-reden").fill("Fictief"); await dialog.locator("#v-wachtwoord").fill("fictief");
    await page.evaluate(() => { const original = crypto.subtle.digest; window.__digest = false; crypto.subtle.digest = async function (...a) { crypto.subtle.digest = original; window.__digest = true; await new Promise((ok) => setTimeout(ok, 1500)); return original.apply(this, a); }; });
    await confirm("Doorsturen"); await page.waitForFunction(() => window.__digest, null, { timeout: 6000 }); await login("b"); await page.waitForTimeout(2500);
    return nothingFrom("b") && await told("iemand anders ingelogd.*niet vastgelegd");
  });
  check("B5 geen onverwachte fouten op de pagina", errors.length === 0);
  await context.close();
}

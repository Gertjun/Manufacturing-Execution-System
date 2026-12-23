// G-H1-B5 (D181): weggaan, blijven typen of opnieuw inloggen terwijl een handeling nog loopt. Alleen fictieve gegevens.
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
  let routes = [], asked = [], mark = 500;
  await context.route((url) => url.origin === origin && (API.test(url.pathname) || url.pathname.startsWith("/start-blocks")), async (route) => {
    const request = route.request(), url = new URL(request.url()), key = request.method() + " " + url.pathname; asked.push(key);
    const own = routes.find((r) => r.match.test(key));
    if (own?.delay) await new Promise((r) => setTimeout(r, own.delay));
    const answer = own ? await own.reply(request) : await server.answer(url, request);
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
  const reset = async () => {
    routes = []; server.onPost = null; server.workRequests = []; server.history = null; server.registrations.clear();
    server.registrations.set(OTHER_REG, registration({ id: OTHER_REG, batchnummer: OTHER_NR }));
    server.work = (code) => ({ open: [], wachtend: code === "PS2" ? [waitingRow()] : [] }); server.package = () => ({ version: 2, issued_at: hours(0), offline_valid_until: hours(8), batches: [batch(1)], lots: [] });
    await page.evaluate(() => { for (const d of document.querySelectorAll("dialog[open]")) d.close("nee"); }); await login("a"); await setHash("#/hulp");
    await page.evaluate(async () => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      for (const store of ["wachtrij", "registraties"]) for (const a of await opslag.alle(store)) await opslag.weg(store, a.volgnr ?? a.id);
      if (!window.__messages) {
        window.__messages = [];
        new MutationObserver((changes) => { if (!changes.some((c) => c.target.closest?.("#melding") || [...c.addedNodes].some((n) => n.id === "melding"))) return;
          const text = document.getElementById("melding")?.textContent; if (text) window.__messages.push(text); }).observe(document.body, { childList: true, subtree: true });
        for (const name of ["voegActiesToe", "updateQueueEntry"]) { const original = opslag[name];
          opslag[name] = async function (...args) { const s = window.__storage; s.busy = true; if (s.wait) await new Promise((r) => setTimeout(r, s.wait)); if (s.text) throw new Error(s.text); return original.apply(this, args); }; }
      }
      window.__storage = { wait: 0, text: null, busy: false };
    });
    await page.waitForTimeout(350);
  };
  const open = async (hash) => { await setHash(hash); await page.waitForTimeout(700); asked = []; await page.evaluate(() => { window.__messages.length = 0; }); };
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
  const choose = async () => { await page.locator("#m-LIJN").selectOption("V-01"); await button("Kiezen").click(); await sent(/middelen$/); };
  const formRequest = () => { server.workRequests = [{ work_request_id: "w1", code: "WR-11", product: "P1", nominal_batch_count: 1, approval_required: false, batches: [{ batchnummer: "B-2026-1701", job_order_code: "JO", job_status: "completed", ready: true }], blockers: [] }];
    reply(/^POST \/lots\/work-requests/, 2000, () => ({ ok: true })); };
  const password = async () => { await page.locator("#ww-huidig").fill("fictief-1"); await page.locator("#ww-nieuw").fill("fictief-22"); await page.locator("#ww-nogmaals").fill("fictief-22"); await page.locator(".wachtwoord-kiezen button").click(); await sent(/wachtwoord$/); };
  // [naam, beginscherm, voorbereiding, handeling tot en met het wachten, melding over de uitkomst]
  const ACTIONS = [
    ["B5-01 lot vormen uit een work request", "#/stap/PS16", formRequest, async () => { await button("Lot vormen").click(); await dialog.locator("#v-lotnummer").fill("L-2026-0009"); await confirm("Lot vormen"); await sent(/^POST \/lots\/work-requests/); }, "Lot L-2026-0009 gevormd"],
    ["B5-01 lot samenstellen", "#/stap/PS16", () => { server.work = (code) => ({ open: [], wachtend: code === "PS16" ? [1, 2, 3, 4].map(waitingRow) : [] }); reply(/^GET \/lots\/L-/, 0, () => null); }, async () => {
      for (const box of await screen.locator("input[type=checkbox]").all()) await box.check(); await page.locator("#nieuw-lot").fill("L-2026-0008"); await holdStorage(2000); await button("Lot samenstellen").click(); await confirm("Samenstellen"); await storing(); }, "Lot L-2026-0008 samengesteld"],
    ["B5-05 correctie van een meting", "#/reg/" + REG, () => { put(registration({ velden: [filled("T2", 40)] })); reply(/correctie$/, 2000, () => put(registration({ velden: [filled("T2", 55)] }))); }, correct, "T2 gecorrigeerd"],
    ["B5-05 correctie van een grondstof", "#/reg/" + REG, () => { put(material("P-1")); reply(/correctie$/, 2000, () => put(material("P-2"))); }, async () => { await button("Corrigeer").click(); await dialog.locator("#v-partij").fill("P-2"); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Correctie opslaan"); await sent(/correctie$/); }, "G1 gecorrigeerd"],
    ["B5-05 kiezen bij dubbele invoer", "#/reg/" + REG, () => { put(registration({ velden: [filled("T2", 40)], conflicten: [conflict] })); reply(/oplossen$/, 2000, () => put(registration({ velden: [filled("T2", 50)] }))); }, async () => { await button("50 °C nemen").click(); await dialog.locator("#v-reden").fill("Fictief"); await confirm("50 °C nemen"); await sent(/oplossen$/); }, "T2: 50 °C nemen"],
    ["B5-05 keuringsbesluit", "#/reg/" + REG, () => { put(inspection("open")); reply(/besluit$/, 2000, () => put(inspection("afgekeurd"))); }, async () => { await button("Afkeuren").click(); await dialog.locator("#v-reden").fill("Fictief"); await confirm("Afkeuren"); await dialog.locator("#v-wachtwoord").fill("fictief"); await confirm("Besluit bevestigen"); await sent(/besluit$/); }, NR + " afgekeurd"],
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
  check("B5 geen onverwachte fouten op de pagina", errors.length === 0);
  await context.close();
}

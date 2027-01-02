// G-H3a-B5 R05/R06: a real modern contract lot, formed by the real writer in the official fictive dataset
// (tools/pakket/testdata.sql), through API, DOM, typed Excel and print. Run on a database loaded like
// tests/test_schermen.sh testdata(); TEST_APP_DATABASE_URL names it as mes_app. Fictive data only.
import { chromium } from "playwright-core";
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";

const url = "http://127.0.0.1:3481";
const database = process.env.TEST_APP_DATABASE_URL;
assert.ok(database && new URL(database).username === "mes_app");
// The owner connection only selects the lot and applies fictive changes that are always restored.
const owner = process.env.TEST_OWNER_DATABASE_URL;
assert.ok(owner && new URL(owner).username === "postgres", "TEST_OWNER_DATABASE_URL (fictive database owner)");
// Statements go through stdin: a full contract snapshot is too large for a command-line argument.
const sql = query => execFileSync("psql", [owner, "-X", "-q", "-v", "ON_ERROR_STOP=1", "-At"], { input: "SET client_min_messages=warning;\n" + query }).toString().trim();
const asOwner = query => sql(`BEGIN; SET LOCAL session_replication_role=replica; ${query}; COMMIT;`);
const api = spawn(process.execPath, ["--import","tsx","src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url), detached: true, stdio: ["ignore","ignore","inherit"],
  env: { ...process.env, DATABASE_URL: database, JWT_GEHEIM: "fictief-test-".repeat(4), POORT: "3481", ADRES: "127.0.0.1" },
});
let browser;
try {
  for (let i=0; i<60; i++) {
    if ((await fetch(url+"/gezondheid").catch(()=>null))?.ok) break;
    await new Promise(resolve=>setTimeout(resolve,250));
  }
  const login = async name => (await (await fetch(url+"/auth/login",{method:"POST",headers:{"content-type":"application/json"},
    body:JSON.stringify({gebruikersnaam:name,wachtwoord:"demo"})})).json()).token;
  const token = await login("kwaliteit1");
  const get = async path => { const r = await fetch(url+path,{headers:{authorization:`Bearer ${token}`}}); return [r.status, r.ok ? await r.json() : null]; };
  // G-H3a-B6 F03: explicitly a lot with a summed measured limit and distinct real sources per participant.
  const number = sql(`SELECT l.lotnummer FROM fabriek.lot l JOIN fabriek.lot_contract_snapshot s ON s.lot_id=l.id
    CROSS JOIN jsonb_array_elements(s.evidence#>'{candidate,formation_limits}') x
    WHERE x->>'basis'='measured_mass' AND NOT (x->>'deferred')::boolean AND jsonb_array_length(x->'sources')>=2 ORDER BY 1 LIMIT 1`);
  const lotFilter = `lot_id=(SELECT id FROM fabriek.lot WHERE lotnummer='${number}')`;
  const [status, data] = await get(`/lots/${number}/genealogy`);
  assert.equal(status, 200, number);
  const vector = Object.fromEntries(Object.entries(data.sections).map(([key, item]) => [key, item.status]));
  assert.deepEqual(vector, {current_members:"recorded",formation:"recorded",frozen_members:"recorded",original_norm_release:"recorded",
    contract:"recorded",legacy_membership_reconciliation:"not_applicable",registrations:"recorded",rework_orders:"recorded",batch_decisions:"recorded"});
  const contract = data.sections.contract.data;
  const formationRegistration = data.sections.registrations.data.find(item => item.registration_id === contract.formation_registration_id);
  assert.equal(formationRegistration?.application.value.binding_id, contract.formation_binding_id);
  // The legacy GET over HTTP agrees with the projection.
  const [legacyStatus, legacy] = await get(`/lots/${number}/formation-evidence`);
  assert.equal(legacyStatus, 200, "legacy GET");
  assert.ok(JSON.stringify(legacy).includes(data.sections.formation.data.work_request_code));
  // G-H3a-B6 F03: representative new source cases over HTTP, unscoped and product-scoped, legacy GET included.
  const strip = body => JSON.stringify({ ...body, read_at: undefined });
  const contradiction = { ...vector, formation: "inconsistent", frozen_members: "inconsistent", contract: "inconsistent",
    registrations: "inconsistent", rework_orders: "inconsistent", batch_decisions: "inconsistent" };
  const product = sql(`SELECT evidence#>>'{candidate,source_evidence,product_id}' FROM fabriek.lot_contract_snapshot WHERE ${lotFilter}`);
  // The original is kept in the database itself (a fictive scratch table), never rebuilt from a client string.
  sql(`DROP TABLE IF EXISTS public.h3a_contract_backup; CREATE TABLE public.h3a_contract_backup AS
    SELECT lot_id, evidence FROM fabriek.lot_contract_snapshot WHERE ${lotFilter}`);
  const [notFound] = await get("/lots/L-2099-9999/genealogy");
  for (const [label, change, expected] of [
    ["measured limit with another unit", `UPDATE fabriek.lot_contract_snapshot SET evidence=jsonb_set(jsonb_set(evidence,'{candidate,formation_limits}',
       (SELECT jsonb_agg(CASE WHEN x->>'basis'='measured_mass' AND NOT (x->>'deferred')::boolean THEN x||'{"unit_id":"00000000-0000-4000-8000-000000000004"}' ELSE x END ORDER BY o)
        FROM jsonb_array_elements(evidence#>'{candidate,formation_limits}') WITH ORDINALITY e(x,o))),'{candidate,scale_evidence,limits}',
       (SELECT jsonb_agg(CASE WHEN x->>'basis'='measured_mass' AND NOT (x->>'deferred')::boolean THEN x||'{"unit_id":"00000000-0000-4000-8000-000000000004"}' ELSE x END ORDER BY o)
        FROM jsonb_array_elements(evidence#>'{candidate,scale_evidence,limits}') WITH ORDINALITY e(x,o))) WHERE ${lotFilter}`, "contradiction"],
    ["fewer sources than participants", `UPDATE fabriek.lot_contract_snapshot SET evidence=jsonb_set(jsonb_set(evidence,'{candidate,formation_limits}',
       (SELECT jsonb_agg(CASE WHEN x->>'basis'='measured_mass' AND NOT (x->>'deferred')::boolean THEN jsonb_set(x,'{sources}',(x->'sources')-0) ELSE x END ORDER BY o)
        FROM jsonb_array_elements(evidence#>'{candidate,formation_limits}') WITH ORDINALITY e(x,o))),'{candidate,scale_evidence,limits}',
       (SELECT jsonb_agg(CASE WHEN x->>'basis'='measured_mass' AND NOT (x->>'deferred')::boolean THEN jsonb_set(x,'{sources}',(x->'sources')-0) ELSE x END ORDER BY o)
        FROM jsonb_array_elements(evidence#>'{candidate,scale_evidence,limits}') WITH ORDINALITY e(x,o))) WHERE ${lotFilter}`, "missing"],
  ]) {
    asOwner(change);
    try {
      const full = await get(`/lots/${number}/genealogy`), fullLegacy = await get(`/lots/${number}/formation-evidence`);
      asOwner(`UPDATE fabriek.authorization_grant SET product_id='${product}' WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='kwaliteit1')`);
      const scoped = await get(`/lots/${number}/genealogy`), scopedLegacy = await get(`/lots/${number}/formation-evidence`);
      asOwner(`UPDATE fabriek.authorization_grant SET product_id=NULL WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='kwaliteit1')`);
      if (expected === "missing") {
        assert.deepEqual([full[0], scoped[0], fullLegacy[0], scopedLegacy[0]], [404, 404, 404, 404], label);
        assert.equal(notFound, 404);
      } else {
        assert.equal(full[0], 200, label);
        assert.deepEqual(Object.fromEntries(Object.entries(full[1].sections).map(([k, x]) => [k, x.status])), contradiction, label);
        assert.equal(strip(full[1]), strip(scoped[1]), label + ": identical under the product-scoped grant");
        assert.deepEqual([fullLegacy[0], scopedLegacy[0]], [404, 404], label + ": legacy GET over HTTP");
      }
    } finally {
      asOwner(`UPDATE fabriek.lot_contract_snapshot s SET evidence=b.evidence FROM public.h3a_contract_backup b WHERE b.lot_id=s.lot_id`);
      asOwner(`UPDATE fabriek.authorization_grant SET product_id=NULL WHERE user_id=(SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='kwaliteit1')`);
    }
  }
  assert.equal(strip((await get(`/lots/${number}/genealogy`))[1]), strip(data), "restored");
  sql("DROP TABLE public.h3a_contract_backup");

  browser = await chromium.launch({executablePath:process.env.CHROME_BIN || "/usr/bin/google-chrome"});
  const page = await browser.newPage({acceptDownloads:true});
  // G-H3a-B7 F03: the print observer is installed before EVERY document (also after a reload), so a refusal is
  // measured in the very document that refuses. It logs every print frame, print call and beforeprint event.
  await page.addInitScript(()=>{
    window.printObserver={installed:true,log:[]};
    const note=entry=>window.printObserver.log.push(entry);
    const print=window.print;
    window.print=function(){ note("window.print"); return print.apply(this,arguments); };
    window.addEventListener("beforeprint",()=>note("beforeprint"));
    const append=Element.prototype.append;
    Element.prototype.append=function(...nodes){
      append.apply(this,nodes);
      for(const node of nodes) if(node instanceof HTMLIFrameElement && node.contentWindow){
        note("print frame");
        const framePrint=node.contentWindow.print;
        node.contentWindow.print=function(){ note("frame.print"); return framePrint.apply(this,arguments); };
        node.contentWindow.addEventListener("beforeprint",()=>{
          note("frame beforeprint");
          window.printedEvidence=node.contentDocument.body.innerText;
        });
      }
    };
  });
  page.setDefaultTimeout(15000);
  page.on("pageerror",error=>console.error(error.message));
  // D207: het bewijs zit achter "Technische gegevens"; de proef klapt dat onderdeel steeds open.
  await page.addInitScript(() => new MutationObserver(() => document.querySelectorAll("details.mes-disclosure:not([open])").forEach((d) => {
    if (d.textContent.startsWith("Technische gegevens")) d.open = true; })).observe(document, { childList: true, subtree: true }));
  await page.goto(url+"/portaal/#/login");
  await page.getByLabel("Gebruikersnaam").fill("kwaliteit1");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button",{name:"Inloggen"}).click();
  await page.locator(".starttegel-kwaliteit").click();
  await page.getByRole("heading",{name:"Kwaliteit",exact:true}).waitFor();
  await page.goto(url+`/portaal/#/kwaliteit/lotpaspoort/${number}`);
  const section = page.locator(".formation-evidence");
  await section.waitFor();
  const text = await section.innerText();
  assert.ok(text.includes(data.sections.formation.data.work_request_code), "DOM shows the real formation");
  // The section groups are folded (<details>); unfolded, they show the exact contract identities.
  await section.evaluate(node => node.querySelectorAll("details").forEach(group => { group.open = true; }));
  const unfolded = await section.innerText();
  for (const identity of [contract.formation_registration_id, contract.formation_binding_id])
    assert.ok(unfolded.includes(identity), "DOM shows the exact contract identity " + identity);
  assert.equal(await section.getByText("Genealogie afdrukken").count(), 1);
  const [download] = await Promise.all([page.waitForEvent("download"),section.getByText("Naar Excel").click()]);
  // Typed cells in exactly the right sheet and column.
  execFileSync("python3",["-c",`
import openpyxl,sys,datetime
book=openpyxl.load_workbook(open(sys.argv[1],"rb"))
rows=list(book["Gekozen lotcontract"].values)
assert len(rows)==2, rows
contract=dict(zip(rows[0],rows[1]))
assert contract["formation registration id"]==sys.argv[2], contract
assert contract["formation binding id"]==sys.argv[3], contract
assert contract["Vormingspoging"]==1, contract
assert isinstance(contract["Meetgrens"],datetime.datetime), contract
formation=dict(zip(*list(book["Lotvorming"].values)[:2]))
assert formation["Werkopdracht"]==sys.argv[4], formation
`,await download.path(),contract.formation_registration_id,contract.formation_binding_id,data.sections.formation.data.work_request_code]);
  assert.equal(await page.evaluate(()=>window.printObserver?.installed),true,"print observer active in this document");
  await section.getByText("Genealogie afdrukken").click();
  await page.waitForFunction(()=>window.printedEvidence);
  // Positive control: the observer sees the real print chain.
  assert.deepEqual(await page.evaluate(()=>window.printObserver.log),["print frame","frame.print","frame beforeprint"],"observed print chain");
  const printed = await page.evaluate(()=>window.printedEvidence);
  for (const identity of [data.sections.formation.data.work_request_code, contract.formation_registration_id, contract.formation_binding_id])
    assert.ok(printed.includes(identity), "print carries " + identity);
  // The same real projection with only the formation binding changed: no DOM, no print, no export.
  const path = `/lots/${number}/genealogy`;
  await page.route("**"+path,async route=>{
    const body=await (await route.fetch()).json();
    body.sections.contract.data.formation_binding_id="00000000-0000-4000-8000-000000000097";
    await route.fulfill({json:body});
  });
  let downloads = 0;
  page.on("download", () => downloads++);
  await page.reload();
  await page.getByText("Lotgenealogie kan niet worden opgehaald",{exact:true}).waitFor();
  // Measured in the refusing document itself: the observer is installed there and stays silent.
  assert.equal(await page.evaluate(()=>window.printObserver?.installed),true,"print observer active in the refusing document");
  await page.waitForTimeout(1000);
  assert.equal(await section.count(),0);
  assert.equal(await page.getByText("Genealogie afdrukken").count(),0);
  assert.equal(await section.getByText("Naar Excel").count(),0);
  assert.equal(downloads, 0, "no export after the refusal");
  assert.equal(await page.evaluate(()=>window.printedEvidence), undefined, "no print after the refusal");
  assert.deepEqual(await page.evaluate(()=>window.printObserver.log),[],"no print frame, print call or beforeprint after the refusal");
  // Control in the same document: a print chain started here would have been observed.
  await page.evaluate(()=>{ const frame=document.createElement("iframe"); document.body.append(frame); frame.contentWindow.print(); });
  await page.waitForFunction(()=>window.printObserver.log.includes("frame.print"));
  await page.unroute("**"+path);
  console.log(`PASS H3-T03 g real dataset contract lot ${number}: summed measured sources, API vector, legacy GET, exact identities in DOM, typed Excel cells and print, new source contradictions over HTTP (unscoped and product-scoped), no export or print after a refusal`);
} finally {
  await browser?.close();
  await stopTestApi(api);
}

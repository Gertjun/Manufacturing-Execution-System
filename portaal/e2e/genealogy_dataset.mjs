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
  // A lot with a summed measured limit and real, distinct sources per participant.
  let number, data;
  for (let i = 1; i <= 400 && !number; i++) {
    const candidate = `L-2026-${String(i).padStart(4, "0")}`;
    const [status, body] = await get(`/lots/${candidate}/genealogy`);
    if (status === 200 && body.sections.contract.status === "recorded") { number = candidate; data = body; break; }
  }
  assert.ok(number, "the official dataset has a readable contract lot");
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

  browser = await chromium.launch({executablePath:process.env.CHROME_BIN || "/usr/bin/google-chrome"});
  const page = await browser.newPage({acceptDownloads:true});
  page.setDefaultTimeout(15000);
  page.on("pageerror",error=>console.error(error.message));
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
  assert.equal(await section.getByText("Genealogie afdrukken").count(), 1);
  const [download] = await Promise.all([page.waitForEvent("download"),section.getByText("Naar Excel").click()]);
  execFileSync("python3",["-c",`
import openpyxl,sys,json
book=openpyxl.load_workbook(open(sys.argv[1],"rb"))
values=json.dumps([[str(c) for c in row] for name in book.sheetnames for row in book[name].values])
for identity in sys.argv[2:]:
    assert identity in values, identity
`,await download.path(),contract.formation_registration_id,contract.formation_binding_id,data.sections.formation.data.work_request_code]);
  await page.evaluate(()=>{
    const append=Element.prototype.append;
    Element.prototype.append=function(...nodes){
      append.apply(this,nodes);
      for(const node of nodes) if(node instanceof HTMLIFrameElement) node.contentWindow.addEventListener("beforeprint",()=>{
        window.printedEvidence=node.contentDocument.body.innerText;
      });
    };
  });
  await section.getByText("Genealogie afdrukken").click();
  await page.waitForFunction(()=>window.printedEvidence);
  assert.ok((await page.evaluate(()=>window.printedEvidence)).includes(data.sections.formation.data.work_request_code));
  // The same real projection with only the formation binding changed: no DOM, no print, no export.
  const path = `/lots/${number}/genealogy`;
  await page.route("**"+path,async route=>{
    const body=await (await route.fetch()).json();
    body.sections.contract.data.formation_binding_id="00000000-0000-4000-8000-000000000097";
    await route.fulfill({json:body});
  });
  await page.reload();
  await page.getByText("Lotgenealogie kan niet worden opgehaald",{exact:true}).waitFor();
  assert.equal(await section.count(),0);
  assert.equal(await page.getByText("Genealogie afdrukken").count(),0);
  await page.unroute("**"+path);
  console.log(`PASS H3-T03 g real dataset contract lot ${number}: API vector, legacy GET, DOM, typed Excel and print; changed binding fails closed`);
} finally {
  await browser?.close();
  await stopTestApi(api);
}

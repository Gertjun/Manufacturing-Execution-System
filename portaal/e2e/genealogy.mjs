// Run on the isolated API #148 fixture, after api.test.ts.
import { chromium } from "playwright-core";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { spawn } from "node:child_process";
import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";

const url = "http://127.0.0.1:3479";
const database = process.env.TEST_APP_DATABASE_URL;
assert.ok(database && new URL(database).username === "mes_app");
const api = spawn(process.execPath, ["--import","tsx","src/index.ts"], {
  cwd: new URL("../../api/", import.meta.url), detached: true, stdio: ["ignore","ignore","inherit"],
  env: { ...process.env, DATABASE_URL: database, JWT_GEHEIM: "fictief-test-".repeat(4), POORT: "3479", ADRES: "127.0.0.1" },
});
let browser;
try {
  for (let i=0; i<60; i++) {
    if ((await fetch(url+"/gezondheid").catch(()=>null))?.ok) break;
    await new Promise(resolve=>setTimeout(resolve,250));
  }
  browser = await chromium.launch({executablePath:process.env.CHROME_BIN || "/usr/bin/google-chrome"});
  const page = await browser.newPage({acceptDownloads:true});
  page.setDefaultTimeout(9000);
  page.on("pageerror",error=>console.error(error.message));
  const path = "/lots/L-2026-8301/genealogy";
  let reads = 0;
  page.on("response",response=>{ if(response.url().endsWith(path)) reads++; });
  await page.goto(url+"/portaal/#/login");
  await page.getByLabel("Gebruikersnaam").fill("kwaliteit1");
  await page.getByLabel("Wachtwoord").fill("demo");
  await page.getByRole("button",{name:"Inloggen"}).click();
  await page.locator(".starttegel-kwaliteit").click();
  await page.getByRole("heading",{name:"Kwaliteit",exact:true}).waitFor();
  await page.goto(url+"/portaal/#/kwaliteit/lotpaspoort/L-2026-8301");
  const section = page.locator(".formation-evidence");
  await section.waitFor();
  assert.match(await section.innerText(),/Fictief: één batch geannuleerd/);
  const [download] = await Promise.all([page.waitForEvent("download"),section.getByText("Naar Excel").click()]);
  assert.equal(reads,2);
  execFileSync("python3",["-c",`
import openpyxl,sys,datetime
book=openpyxl.load_workbook(open(sys.argv[1],"rb"))
assert len(book.sheetnames)==10
headers,row=list(book["Lotvorming"].values)
data=dict(zip(headers,row))
assert data["Werkelijk bij vorming"]==2 and data["Lotnorm (batches)"]==3
assert isinstance(data["Vormingsmoment (UTC) (Excel UTC)"],datetime.datetime)
assert isinstance(data["Vormingsmoment (UTC)"],str)
assert data["Goedkeuringsmoment · Status"]=="unknown"
assert book["Gekozen lotcontract"]["A2"].value=="unavailable"
`,await download.path()]);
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
  assert.match(await page.evaluate(()=>window.printedEvidence),/Fictief: één batch geannuleerd/);
  assert.equal(reads,3);
  let downloads=0;
  page.on("download",()=>downloads++);
  await page.route("**"+path,async route=>{
    const data=await (await route.fetch()).json();
    data.sections.formation.data.deviation_reason.value="Fictieve wijziging";
    await route.fulfill({json:data});
  });
  await section.getByText("Naar Excel").click();
  await page.getByText("Lotgegevens gewijzigd.",{exact:false}).waitFor();
  assert.equal(downloads,0);
  assert.equal(await section.count(),0);
  await page.unroute("**"+path);
  for (const status of ["unavailable","inconsistent"]) {
    await page.route("**"+path,async route=>{
      const data=await (await route.fetch()).json();
      for (const key of ["formation","frozen_members","registrations","rework_orders","batch_decisions","legacy_membership_reconciliation"])
        data.sections[key]={status,data:null};
      await route.fulfill({json:data});
    });
    await page.reload();
    await section.waitFor();
    assert.doesNotMatch(await section.textContent(),/Fictief: één batch geannuleerd/);
    assert.match(await section.innerText(),status==="inconsistent" ? /Brongegevens niet eenduidig/ : /volledigheid van de historische samenstelling/);
    await page.unroute("**"+path);
  }
  await page.route("**"+path,route=>route.fulfill({status:404,json:{fout:"Lot niet gevonden"}}));
  await section.getByText("Naar Excel").click();
  await page.getByText("Lot niet beschikbaar",{exact:true}).waitFor();
  assert.equal(downloads,0);
  assert.equal(await section.count(),0);
  await page.unroute("**"+path);
  await page.reload();
  await section.waitFor();
  await page.evaluate(()=>window.dispatchEvent(new Event("offline")));
  assert.equal(await section.count(),0);
  console.log("PASS H3-T03 g DOM, typed XLSX, beforeprint, reauthorization and changed selection");
} finally {
  await browser?.close();
  await stopTestApi(api);
}

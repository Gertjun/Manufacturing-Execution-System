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
  // D207: het bewijs zit achter "Technische gegevens"; de proef klapt dat onderdeel steeds open.
  await page.addInitScript(() => new MutationObserver(() => document.querySelectorAll("details.mes-disclosure:not([open])").forEach((d) => {
    if (d.textContent.startsWith("Technische gegevens")) d.open = true; })).observe(document, { childList: true, subtree: true }));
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
  assert.match(await section.innerText(),/PO-\d{4}-\d{4}/); // D188: production order of every batch
  // D188: a batch without a job order (from before the MES planning) keeps the whole overview readable.
  await page.route("**"+path,async route=>{ const data=await (await route.fetch()).json();
    for (const m of data.sections.current_members.data) m.production_order_code=null; await route.fulfill({json:data}); });
  await page.reload(); await section.waitFor(); await page.unroute("**"+path); await page.reload(); await section.waitFor(); reads=1;
  const [download] = await Promise.all([page.waitForEvent("download"),section.getByText("Naar Excel").click()]);
  assert.equal(reads,2);
  execFileSync("python3",["-c",`
import openpyxl,sys,datetime
book=openpyxl.load_workbook(open(sys.argv[1],"rb"))
assert len(book.sheetnames)==10
headers,row=list(book["Lotvorming"].values)
data=dict(zip(headers,row))
assert data["Werkelijk bij vorming"]==2 and data["Lotnorm (batches)"]==3
assert isinstance(data["Vormingsmoment"],datetime.datetime)
assert isinstance(data["Vormingsmoment (exacte tijd, UTC)"],str)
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
  // B1-F05: closed contract plus semantic invariants. Every forbidden payload fails closed: no DOM, no actions.
  const failsClosed = async (label, change) => {
    await page.route("**"+path,async route=>{
      const data=await (await route.fetch()).json(); change(data); await route.fulfill({json:data});
    });
    await page.reload();
    await page.getByText("Lotgenealogie kan niet worden opgehaald",{exact:true}).waitFor();
    assert.equal(await section.count(),0,label);
    assert.equal(await page.getByText("Genealogie afdrukken").count(),0,label);
    // G-H3a-B4 N05: no export either, and printing the page carries no genealogy.
    assert.equal(await page.locator(".formation-evidence").getByText("Naar Excel").count(),0,label);
    assert.equal(await page.evaluate(()=>document.body.innerText.includes("Lotgenealogie kan niet worden opgehaald")),true,label);
    await page.unroute("**"+path);
  };
  const contractWith = (data, transition, selected) => {
    const release = data.sections.original_norm_release.data;
    assert.ok(release, "fixture has a recorded norm release");
    data.sections.contract = { status:"recorded", data:{ snapshot_lot_id:data.lot.id, original_release:release,
      selected_release:selected ?? release, formation_binding_id:data.lot.id, formation_registration_id:data.lot.id,
      formation_application_id:data.lot.id, formation_attempt_no:1, measurement_cutoff:data.read_at, recorded_at:data.read_at,
      transition } };
  };
  await failsClosed("recorded transition", data=>contractWith(data,{status:"recorded",data:{id:data.lot.id}}));
  await failsClosed("different selected release", data=>contractWith(data,{status:"not_applicable",data:null},
    {...data.sections.original_norm_release.data, release_id:"00000000-0000-4000-8000-000000000001"}));
  await failsClosed("extra field", data=>{ data.sections.formation.data.extra=1; });
  await failsClosed("malformed identifier", data=>{ data.lot.id="geen-uuid"; });
  await failsClosed("known actor without label", data=>{ data.sections.formation.data.formed_by.identifier=null; });
  await failsClosed("malformed time", data=>{ data.sections.formation.data.formed_at="2026-13-40T00:00:00Z"; });
  await failsClosed("count differs from frozen members", data=>{ data.sections.formation.data.actual_batch_count+=1; });
  // G-H3a-B2 N07: contract of another lot, contract next to an unproven composition, duplicate source identity.
  await failsClosed("contract of another lot", data=>{ contractWith(data,{status:"not_applicable",data:null});
    data.sections.contract.data.snapshot_lot_id="00000000-0000-4000-8000-000000000003"; });
  await failsClosed("recorded contract with unavailable composition", data=>{ contractWith(data,{status:"not_applicable",data:null});
    data.sections.frozen_members={status:"unavailable",data:null}; });
  await failsClosed("duplicate current member", data=>{ const m=data.sections.current_members.data; m.push({...m[0]}); });
  // G-H3a-B3 F11: links between recorded sections must agree (inspection, rework, subject, application).
  const ids = n => "00000000-0000-4000-8000-0000000001"+String(n).padStart(2,"0");
  const linked = (data, edit) => {
    const batch=data.sections.current_members.data[0].batch_id, at=data.read_at, nobody={id:null,identifier:null,label_kind:"unknown"};
    const registration={registration_id:ids(1),subject_id:batch,subject_kind:"batch",product_id:ids(2),step_id:ids(3),attempt_no:1,
      application:{status:"not_applicable",value:null},status:"afgerond",started_at:at,completed_at:{status:"recorded",value:at},
      inspection:{status:"recorded",data:{inspection_id:ids(4),registration_id:ids(1),status:"herbewerken",created_at:at,decided_by:nobody,
        decided_at:{status:"recorded",value:at},reason:{status:"recorded",value:"Fictieve F11-proef"},rework_id:ids(5)}}};
    const followup={...registration,registration_id:ids(6),attempt_no:2,inspection:{status:"not_applicable",data:null}};
    const order={rework_id:ids(5),subject_id:batch,subject_kind:"batch",target_step_id:ids(3),status:"gestart",reason:"Fictieve F11-proef",
      created_by:nobody,created_at:at,withdrawn_by:nobody,withdrawn_at:{status:"not_applicable",value:null},
      withdrawal_reason:{status:"not_applicable",value:null},origin_inspection:{status:"recorded",value:{inspection_id:ids(4)}},
      followup_registration:{status:"recorded",value:{registration_id:ids(6),attempt_no:2}}};
    edit({registration,followup,order});
    // Added to the real recorded sections, never replacing them.
    const keep = key => data.sections[key].status==="recorded" ? data.sections[key].data : [];
    data.sections.registrations={status:"recorded",data:[...keep("registrations"),registration,followup]};
    data.sections.rework_orders={status:"recorded",data:[...keep("rework_orders"),order,...(data.__second?[data.__second]:[])]};
    delete data.__second;
  };
  // A recorded contract with its own formation registration (attempt 1 of the formation application, on the lot).
  const formationRegistration = data => {
    const at=data.read_at;
    return {registration_id:ids(30),subject_id:data.lot.id,subject_kind:"lot",product_id:ids(2),step_id:ids(31),attempt_no:1,
      application:{status:"recorded",value:{application_id:ids(32),binding_id:ids(33),occurrence_id:ids(34)}},status:"afgerond",
      started_at:at,completed_at:{status:"recorded",value:at},inspection:{status:"not_applicable",data:null}};
  };
  const withContract = (data, edit) => {
    contractWith(data, {status:"not_applicable",data:null});
    Object.assign(data.sections.contract.data,{formation_registration_id:ids(30),formation_application_id:ids(32),formation_binding_id:ids(33)});
    const own=formationRegistration(data); edit(own);
    const keep = data.sections.registrations.status==="recorded" ? data.sections.registrations.data : [];
    data.sections.registrations={status:"recorded",data:[...keep,own]};
  };
  await failsClosed("inspection of another registration", data=>linked(data,x=>{ x.registration.inspection.data.registration_id=ids(6); }));
  await failsClosed("inspection points to another rework order", data=>linked(data,x=>{ x.registration.inspection.data.rework_id=ids(7); }));
  await failsClosed("rework origin is another inspection", data=>linked(data,x=>{ x.order.origin_inspection.value.inspection_id=ids(8); }));
  await failsClosed("follow-up registration of another subject", data=>linked(data,x=>{ x.followup.subject_id=ids(9); }));
  await failsClosed("follow-up attempt differs", data=>linked(data,x=>{ x.order.followup_registration.value.attempt_no=3; }));
  await failsClosed("registration subject outside the lot", data=>linked(data,x=>{ x.registration.subject_id=ids(10);
    x.followup.subject_id=ids(10); x.order.subject_id=ids(10); }));
  await failsClosed("lot application on a batch registration", data=>linked(data,x=>{
    x.followup.application={status:"recorded",value:{application_id:ids(11),binding_id:ids(12),occurrence_id:ids(13)}}; }));
  // G-H3a-B4 N05: contract, application, follow-up step and unique inspection relations.
  await failsClosed("contract without its formation registration", data=>withContract(data,own=>{ own.registration_id=ids(35); }));
  await failsClosed("formation registration on another application", data=>withContract(data,own=>{ own.application.value.application_id=ids(36); }));
  await failsClosed("formation registration as a later attempt", data=>withContract(data,own=>{ own.attempt_no=2; }));
  // G-H3a-B5 R05: the contract's formation binding, one step per application and one follow-up per registration.
  await failsClosed("contract with another formation binding", data=>withContract(data,()=>{ data.sections.contract.data.formation_binding_id=ids(44); }));
  await failsClosed("one application on two steps", data=>linked(data,x=>{
    for (const r of [x.registration,x.followup]) { r.subject_kind="lot"; r.subject_id=data.lot.id; }
    x.order.subject_kind="lot"; x.order.subject_id=data.lot.id;
    x.registration.application={status:"recorded",value:{application_id:ids(40),binding_id:ids(41),occurrence_id:ids(42)}};
    x.followup.application={status:"recorded",value:{application_id:ids(40),binding_id:ids(41),occurrence_id:ids(42)}};
    x.followup.step_id=ids(45); x.order.target_step_id=ids(45); }));
  await failsClosed("one follow-up for two rework orders", data=>linked(data,x=>{
    data.__second={...x.order,rework_id:ids(46),origin_inspection:{status:"unknown",value:null}}; }));
  await failsClosed("one application with two bindings", data=>linked(data,x=>{
    x.registration.subject_kind="lot"; x.registration.subject_id=data.lot.id; x.followup.subject_kind="lot"; x.followup.subject_id=data.lot.id;
    x.order.subject_kind="lot"; x.order.subject_id=data.lot.id;
    x.registration.application={status:"recorded",value:{application_id:ids(40),binding_id:ids(41),occurrence_id:ids(42)}};
    x.followup.application={status:"recorded",value:{application_id:ids(40),binding_id:ids(43),occurrence_id:ids(42)}}; }));
  await failsClosed("follow-up on another step than the rework target", data=>linked(data,x=>{ x.followup.step_id=ids(20); }));
  await failsClosed("one inspection on two registrations", data=>linked(data,x=>{
    x.followup.inspection={status:"recorded",data:{...x.registration.inspection.data,registration_id:ids(6),rework_id:null}}; }));
  await failsClosed("decision of a batch outside the lot", data=>{ data.sections.batch_decisions={status:"recorded",data:[{decision_id:ids(14),
    batch_id:ids(15),decision:"in_beoordeling",reason:"Fictief",decided_by:{id:null,identifier:null,label_kind:"unknown"},decided_at:data.read_at}]}; });
  // The consistent pair is valid and renders; an unavailable section is respected, never reconstructed.
  for (const [label, change] of [["consistent links", data=>linked(data,()=>{})],
    ["recorded contract with its formation registration", data=>withContract(data,()=>{})],
    ["links next to unavailable registrations", data=>{ linked(data,()=>{}); data.sections.registrations={status:"unavailable",data:null}; }]]) {
    await page.route("**"+path,async route=>{ const data=await (await route.fetch()).json(); change(data); await route.fulfill({json:data}); });
    await page.reload();
    await section.waitFor();
    assert.equal(await page.getByText("Genealogie afdrukken").count(),1,label);
    await page.unroute("**"+path);
  }
  // A known actor ID whose account no longer resolves is valid: ID kept, no label.
  await page.route("**"+path,async route=>{
    const data=await (await route.fetch()).json();
    data.sections.formation.data.formed_by={id:data.sections.formation.data.formed_by.id,identifier:null,label_kind:"unknown"};
    await route.fulfill({json:data});
  });
  await page.reload();
  await section.waitFor();
  await page.unroute("**"+path);
  // B1-F06: a standalone batch decision time is typed in Excel; exact ISO text (microseconds) stays next to it.
  await page.route("**"+path,async route=>{
    const data=await (await route.fetch()).json();
    const batch=data.sections.current_members.data[0].batch_id;
    data.sections.batch_decisions={status:"recorded",data:[{decision_id:"00000000-0000-4000-8000-000000000002",batch_id:batch,
      decision:"in_beoordeling",reason:"Fictieve F06-proef",decided_by:{id:null,identifier:null,label_kind:"unknown"},
      decided_at:"2026-12-12T09:15:30.123456Z"}]};
    await route.fulfill({json:data});
  });
  await page.reload();
  await section.waitFor();
  const [typed] = await Promise.all([page.waitForEvent("download"),section.getByText("Naar Excel").click()]);
  execFileSync("python3",["-c",`
import openpyxl,sys,datetime
book=openpyxl.load_workbook(open(sys.argv[1],"rb"))
headers,row=list(book["Batchbesluiten"].values)[:2]
data=dict(zip(headers,row))
assert data["Besluitmoment (exacte tijd, UTC)"]=="2026-12-12T09:15:30.123456Z", data
assert isinstance(data["Besluitmoment"],datetime.datetime) and data["Besluitmoment"].hour==10, data
assert data["Sectiestatus"]=="recorded"
selection=dict(list(book["Selectie"].values)[1:])
assert isinstance(selection["Gelezen op"],datetime.datetime) and isinstance(selection["Gelezen op (exacte tijd, UTC)"],str)
`,await typed.path()]);
  await page.unroute("**"+path);
  // B1-F06: leaving the selection really aborts the pending request; the late answer is never shown.
  const aborted=[];
  page.on("requestfailed",request=>{ if(request.url().endsWith(path)) aborted.push(request.failure()?.errorText); });
  await page.route("**"+path,async route=>{ await new Promise(resolve=>setTimeout(resolve,1500)); await route.continue().catch(()=>{}); });
  await page.reload();
  await page.getByText("Lotgenealogie ophalen…").waitFor();
  await page.evaluate(()=>{ location.hash="#/kwaliteit/lotpaspoort"; });
  await page.waitForFunction(()=>!document.querySelector(".formation-evidence"));
  await new Promise(resolve=>setTimeout(resolve,2000));
  assert.ok(aborted.length>=1, "pending genealogy request aborted");
  assert.equal(await section.count(),0);
  await page.unroute("**"+path);
  await page.goto(url+"/portaal/#/kwaliteit/lotpaspoort/L-2026-8301");
  await section.waitFor();
  await page.evaluate(()=>window.dispatchEvent(new Event("offline")));
  assert.equal(await section.count(),0);
  console.log("PASS H3-T03 g DOM, typed XLSX, beforeprint, reauthorization, changed selection, B1-F05 fail-closed contract, B1-F06 typed decision time and real abort");
} finally {
  await browser?.close();
  await stopTestApi(api);
}

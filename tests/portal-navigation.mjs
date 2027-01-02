// #138: echte gebouwde frontends, geïsoleerde fictieve API. Geen PostgreSQL of echte accounts.
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import { createRequire } from "node:module";
const require = createRequire(new URL("../portaal/package.json", import.meta.url));
const { chromium } = require("playwright-core");
const mime = { html: "text/html", js: "text/javascript", css: "text/css", svg: "image/svg+xml", woff2: "font/woff2", woff: "font/woff" };
const server = createServer(async (req, res) => {
  try {
    const path = new URL(req.url, "http://localhost").pathname;
    const match = /^\/(portaal|invoer)\/([a-zA-Z0-9_./-]*)$/.exec(path);
    if (!match || match[2].split("/").includes("..")) { res.writeHead(404).end(); return; }
    const file = match[2] || "index.html";
    const data = await readFile(new URL("../" + match[1] + "/dist/" + file, import.meta.url));
    res.writeHead(200, { "Content-Type": mime[file.split(".").pop()] || "application/octet-stream" }).end(data);
  } catch { res.writeHead(404).end(); }
});
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
const origin = "http://127.0.0.1:" + server.address().port;
const token = (sub, pc = false) => "test." + Buffer.from(JSON.stringify({ sub, naam: sub, rol: "operator", exp: Math.floor(Date.now()/1000)+3600, ...(pc ? { pcId: "pc1", operatorId: "persoon-"+sub } : {}) })).toString("base64url") + "." + Buffer.from("signature-" + sub + (pc ? "-pc" : "")).toString("base64url");
const A = token("mes.quality"), B = token("ander"), OLD = token("ander", true), BOUND = token("mes.quality", true);
// Fictieve JWT's moeten precies drie base64url-segmenten hebben, ook bij een gebruikersnaam met punt.
for (const t of [A, B, OLD, BOUND]) assert.match(t, /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/);
const personal = (global = [], products = [], linkedPerson = true) => ({ personal: true, linkedPerson, global, products });
const quality = personal(["inspection.read"], [{ product: "P1", permission: "inspection.record" }]);
let projection = quality, binding = "ok", exchanges = 0, pending = null;
const resourceItem = (id,code,name) => ({id,code,name,change_no:0});
const resourceArea = {...resourceItem("area-1","FICT-AREA","Fictief gebied"),level:"area",parent_id:null};
const resourceEquipment = {...resourceItem("equipment-1","FICT-E1","Fictief middel"),hierarchy_id:resourceArea.id};
const resourceClass = resourceItem("class-1","FICT-CLASS","Fictieve klasse");
const resourceAsset = resourceItem("asset-1","FICT-ASSET","Fictieve asset");
let resourceGlobal = false, resourceRequests = 0, scopeRequests = 0, scopeWrites = 0;
const exact="9007199254740993.123456789";
const property={id:"property-1",code:"FICT-VOL",name:"Fictief volume",quantity_kind_id:"kind-1",measurement_unit_id:"unit-1",unit:"L"};
const capability={id:"cap-1",equipment_id:resourceEquipment.id,property_definition_id:property.id,revision:1,value:exact,reason:"Fictief",created_at:"2026-01-01T10:00:00Z",capacity:false};
const technicalStatus={...resourceEquipment,status:"unknown",revision:0,reason:null,created_at:null,created_by_name:null};
let capRequests=0,statusRequests=0,referenceRequests=0,capWrites=0,statusWrites=0;
let statusCanManage=true;
const stationFixture={workstations:[{id:"pc1",name:"PC-01",location:"Hal 1",active:true},{id:"pc2",name:"PC-02",location:null,active:false}],equipment:[resourceEquipment],assignments:[]};
let stationReads=0,stationWrites=0,downtimeReads=0;
let downtimeError=false;
const downtimeFixture=[{id:"stop-1",equipment_id:resourceEquipment.id,equipment_code:resourceEquipment.code,equipment_name:resourceEquipment.name,step_code:"PS1",step_name:"Reactie",reason_code:"STOR-MACH",reason_name:"Machinestoring",category:"storing",note:"Fictieve storing",started_at:"2026-01-01T10:00:00Z",workstation:"PC-01",operator:"Fictieve operator"}];
const scopeFixture = {areas:[resourceArea],equipment:[resourceEquipment],area_scopes:[],equipment_scopes:[]};
const veld = { code:"S3.2", naam:"Fictieve temperatuur", eenheid:"°C", soort:"procesparameter", stap:"PS3", grens_min:60, grens_max:90, tolerantie:5, tolerantie_soort:"absoluut" };
const meting = (dag, extra = {}) => ({ tijd: "2026-11-"+dag+"T10:00:00Z", setting:75, gemeten:75, markering:"ok", batch_of_lot:"FICTIEF-"+dag, operator:"Test", grens_min:60, grens_max:90, tolerantie:5, tolerantie_soort:"absoluut", product:"P1", ...extra });
let trendPunten = [meting("20",{gemeten:59,markering:"buiten_grens"}),meting("21",{setting:78,gemeten:85,markering:"buiten_tolerantie"}),meting("22",{gemeten:91,markering:"buiten_grens"})];
let browser;
try {
  browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
  const context = await browser.newContext({ serviceWorkers: "block" });
  await context.route("**/*", async route => {
    const path = new URL(route.request().url()).pathname;
    if (path.startsWith("/portaal/") || path.startsWith("/invoer/")) return route.continue();
    const json = (value, status = 200) => route.fulfill({ json: value, status });
    if (path === "/auth/permissions") return json(projection);
    if (path === "/resources/") {
      resourceRequests++;
      if (!projection.resourceCatalog && !projection.global.includes("resource.catalog.manage")) return json({fout:"Geweigerd"},403);
      return json({global:resourceGlobal,hierarchy:[resourceArea],equipment:[resourceEquipment],classes:[resourceClass],assets:[resourceAsset],class_assignments:[],asset_assignments:[{id:"assignment-1",equipment_id:resourceEquipment.id,physical_asset_id:resourceAsset.id,valid_from:"2026-01-01T10:00:00Z",valid_until:null}]});
    }
    if (path === "/resources/capabilities") {
      capRequests++;
      if (!projection.resourceCatalog&&!projection.global.includes("resource.catalog.manage")) return json({fout:"Geweigerd"},403);
      return json({global:resourceGlobal,equipment:[resourceEquipment],properties:[property],capabilities:[capability]});
    }
    if (path === "/resources/property-references") {
      referenceRequests++;
      if (!projection.global.includes("resource.catalog.manage")) return json({fout:"Geweigerd"},403);
      return json({quantity_kinds:[{id:"kind-1",code:"VOL",name:"Volume"},{id:"kind-2",code:"MASS",name:"Massa"}],units:[{id:"unit-1",quantity_kind_id:"kind-1",code:"L",symbol:"L",name:"Liter"},{id:"unit-2",quantity_kind_id:"kind-2",code:"KG",symbol:"kg",name:"Kilogram"}]});
    }
    if (path === "/resources/capabilities/cap-1/revisions"&&route.request().method()==="POST") {
      assert.ok(projection.resourceCatalog);
      assert.deepEqual(route.request().postDataJSON(),{expected_revision:1,value:"9007199254740993.123456790",reason:"Precisie"});
      capWrites++;capability.value=route.request().postDataJSON().value;capability.revision=2;
      return json({revision:2});
    }
    const mayCard = () => projection.resourceCatalog || projection.resourceStatus || projection.global.includes("resource.catalog.manage");
    if (path === "/resources/cards") return mayCard()?json([{id:resourceEquipment.id,code:resourceEquipment.code,name:resourceEquipment.name,location:resourceArea.code}]):json({fout:"Geweigerd"},403);
    if (path === "/resources/equipment/equipment-1/card") {
      if (!mayCard()) return json({fout:"Geweigerd"},403);
      const {status,reason,created_at,created_by_name,revision}=technicalStatus;
      return json({id:resourceEquipment.id,code:resourceEquipment.code,name:resourceEquipment.name,location:["Fictief gebied"],classes:null,properties:null,assets:null,workstations:null,downtime:null,
        status:projection.resourceStatus?{status,reason,created_at,created_by_name}:null,status_history:projection.resourceStatus?(revision?[{revision,status,reason,created_at,created_by_name}]:[]):null});
    }
    if (path === "/resources/statuses") {
      statusRequests++;
      return projection.resourceStatus?json([{...technicalStatus,can_manage:statusCanManage}]):json({fout:"Geweigerd"},403);
    }
    if (path === "/resources/equipment/equipment-1/status"&&route.request().method()==="POST") {
      assert.ok(projection.resourceStatus&&statusCanManage);
      assert.deepEqual(route.request().postDataJSON(),{expected_revision:0,status:"blocked",reason:"Inspectie vereist"});
      statusWrites++;Object.assign(technicalStatus,{status:"blocked",revision:1,reason:"Inspectie vereist",created_at:"2026-01-01T10:00:00Z",created_by_name:"mes.quality"});
      return json({revision:1});
    }
    if (path === "/resources/equipment/equipment-1/status-history") {
      return projection.resourceStatus?json([{revision:1,status:"blocked",reason:"Inspectie vereist",created_at:"2026-01-01T10:00:00Z",created_by_name:"mes.quality"}]):json({fout:"Geweigerd"},403);
    }
    if(path==="/resources/workstations"){
      stationReads++;
      return projection.global.includes("resource.catalog.manage")?json(stationFixture):json({fout:"Geweigerd"},403);
    }
    if(path==="/resources/workstation-assignments"&&route.request().method()==="POST"){
      assert.ok(projection.global.includes("resource.catalog.manage"));
      assert.deepEqual(route.request().postDataJSON(),{pc_id:"pc1",equipment_id:resourceEquipment.id,reason:"Fictieve koppeling"});
      stationWrites++;stationFixture.assignments.push({id:"ws-1",pc_id:"pc1",equipment_id:resourceEquipment.id,opened_at:"2026-01-01T10:00:00Z",opened_by_name:"mes.quality",open_reason:"Fictieve koppeling",closed_at:null,closed_by_name:null,close_reason:null});
      return json({id:"ws-1"},201);
    }
    if(path==="/resources/workstation-assignments/ws-1/close"&&route.request().method()==="POST"){
      assert.ok(projection.global.includes("resource.catalog.manage"));
      assert.deepEqual(route.request().postDataJSON(),{reason:"Fictief ontkoppeld"});
      stationWrites++;Object.assign(stationFixture.assignments[0],{closed_at:"2026-01-01T11:00:00Z",closed_by_name:"mes.quality",close_reason:"Fictief ontkoppeld"});
      return json({id:"ws-1"});
    }
    if(path==="/stilstand/middelen"){
      downtimeReads++;
      if(downtimeError)return json({fout:"Geweigerd"},403);
      return projection.global.some(x=>["downtime.read","maintenance.downtime.read"].includes(x))?json(downtimeFixture):json({fout:"Geweigerd"},403);
    }
    if (path === "/resources/scopes") {
      scopeRequests++;
      return projection.global.includes("resource.scope.manage")?json(scopeFixture):json({fout:"Geweigerd"},403);
    }
    if (path === "/resources/scopes/areas" && route.request().method()==="POST") {
      assert.ok(projection.global.includes("resource.scope.manage"));
      assert.deepEqual(route.request().postDataJSON(),{area_code:"FICT-GRANT",hierarchy_id:resourceArea.id});
      scopeWrites++;
      scopeFixture.area_scopes.push({id:"map-1",area_code:"FICT-GRANT",hierarchy_id:resourceArea.id});
      return json({id:"map-1"},201);
    }
    if (path === "/auth/pc") {
      exchanges++;
      assert.equal(route.request().headers().authorization, "Bearer " + A);
      assert.equal(route.request().postDataJSON().pc, "PC-01");
      if (binding === "deny") return json({ fout: "Geweigerd" }, 403);
      if (binding === "delay") await new Promise(resolve => { pending = resolve; });
      return json({ token: BOUND, naamKiezen: false, operator: { id: "persoon-mes.quality", naam: "mes.quality" } });
    }
    if (path === "/gezondheid") return json({ ok: true });
    if (path === "/analyse/trend") return json({ veld, punten: trendPunten });
    return json([]);
  });
  const page = await context.newPage();
  const marker = "mes.portaloverdracht.v1";
  const set = async (p, values) => p.evaluate(values => {
    for (const [key, value] of Object.entries(values)) value === null ? localStorage.removeItem(key) : localStorage.setItem(key, value);
  }, values);
  const stored = (p, key) => p.evaluate(key => localStorage.getItem(key), key);
  const ids = selector => page.locator(selector).evaluateAll(nodes => nodes.map(n => n.getAttribute("data-portaal")));
  const landing = async expected => {
    await page.goto(origin + "/portaal/#/");
    await page.reload();
    await page.getByRole("heading", { name: /^Welkom/ }).waitFor();
    assert.deepEqual(await ids(".starttegel[data-portaal]"), expected);
    // D203: de tegels zijn de keuze; links staat geen tweede lijst met portalen.
    assert.equal(await page.locator("#menu").isVisible(), false);
    assert.equal(await page.locator("#topbar .mes-merk").innerText(), "MES");
    assert.ok((await page.locator("#topbar .mes-gebruiker").innerText()).length > 0);
    assert.ok(await page.locator("#topbar").getByRole("button", { name: "Afmelden" }).isVisible());
    await page.locator(".account-button").press("Enter");
    assert.ok((await page.locator(".account-panel .mes-versie").innerText()).startsWith("Versie "));
    await page.keyboard.press("Escape");
    assert.equal(await page.locator(".account-panel").isVisible(), false);
    assert.equal(await page.locator(".account-button").evaluate(el => document.activeElement === el), true);
  };
  const checkAanmeldkaart = async () => {
    const card = page.locator(".mes-aanmeldkaart");
    await card.waitFor();
    assert.equal(await card.locator("h1").innerText(), "Inloggen");
    assert.equal(await card.locator(".mes-aanmeldmerk").innerText(), "MES · Manufacturing Execution System");
    const css = await card.evaluate(el => ({ bg: getComputedStyle(el).backgroundColor, top: getComputedStyle(el).borderTopColor, radius: getComputedStyle(el).borderTopLeftRadius, width: el.getBoundingClientRect().width }));
    assert.equal(css.bg, "rgb(255, 255, 255)");
    assert.equal(css.top, "rgb(201, 208, 215)"); // D203: geen gekleurde rand
    assert.equal(css.radius, "8px");
    assert.ok(css.width <= 440);
    assert.equal(await card.locator("input[type=password]").getAttribute("autocomplete"), "current-password");
  };
  await page.goto(origin + "/portaal/#/login");
  await checkAanmeldkaart();
  await set(page, { "portaal.token": A, "invoer.pc": "PC-01" });
  await landing(["invoer", "kwaliteit"]);
  console.log("OK P01/P02: kwaliteitsprojectie, vaste balk zonder tweede portaallijst");
  projection = personal(["inspection.read"]);
  await landing(["kwaliteit"]);
  projection = personal(["inspection.read"], [{ product: "P1", permission: "inspection.record" }], false);
  await landing(["kwaliteit"]);
  projection = personal([], [{ product: "P1", permission: "recipe.draft.manage" }]);
  await landing(["engineering"]);
  assert.equal(await page.locator(".starttegel-beheer").count(), 0);
  // D203: in een portaal alleen de eigen onderdelen; bij Hulp blijft dat menu staan, de balk verandert niet van plek.
  await page.locator(".starttegel-engineering").click();
  await page.locator("#menu [aria-current=page]").waitFor();
  assert.deepEqual(await ids("#menu .menu-portaal"), ["engineering"]);
  const barLeft = () => page.locator("#topbar .account").evaluate(el => el.getBoundingClientRect().left);
  const before203 = await barLeft();
  await page.locator("#topbar").getByRole("link", { name: "Hulp" }).click();
  await page.locator(".hulp h1").waitFor();
  assert.deepEqual(await ids("#menu .menu-portaal"), ["engineering"]);
  assert.equal(await page.locator("#menu [aria-current=page]").count(), 0);
  assert.equal(await barLeft(), before203);
  console.log("OK P03/P04: beperkte rechten, gekoppelde persoon, geen globaal materiaalbeheer");
  // Geïsoleerd schermbewijs voor Process Engineering, zonder mutaties of database.
  await page.goto(origin + "/portaal/#/engineering/recepten");
  await page.getByRole("heading",{name:"Master Recipes",exact:true}).waitFor();
  await page.getByText("Er zijn geen producten waarvan jij de recepten mag beheren.",{exact:true}).waitFor();
  console.log("OK 139.3c: receptscherm met beperkte productscope en lege API-respons");
  // #114.6: native middelenbeheer en onafhankelijke securitybediening.
  projection = {...personal(),resourceCatalog:true};
  resourceGlobal=false;
  await landing(["maintenance"]);
  const openPart=async part=>{await page.goto(origin+"/portaal/#/maintenance/middelen/"+part);await page.locator(`.stappenlijst a[href$="/${part}"][aria-current]`).waitFor();};
  const dialog=()=>page.locator("dialog[open]");
  await page.goto(origin+"/portaal/#/maintenance/middelen");
  await page.getByRole("heading",{name:"Middelen beheren",exact:true}).waitFor();
  await page.getByText("Fictief middel",{exact:true}).waitFor();
  const actions=async()=>{await page.locator("tbody .more-menu > summary").first().click();const names=await page.locator(".more-menu[open] button").allInnerTexts();await page.keyboard.press("Escape");return names;};
  assert.deepEqual(await actions(),["Naam wijzigen","Klasse koppelen","Machine loskoppelen"]);
  await openPart("klassen");
  assert.equal(await page.getByRole("button",{name:"Klasse toevoegen",exact:true}).count(),0);
  await openPart("machines");
  assert.equal(await page.getByRole("button",{name:"Machine toevoegen",exact:true}).count(),0);
  assert.deepEqual(await actions(),["Machine loskoppelen"]);
  const scopeBefore=scopeRequests;
  await page.goto(origin+"/portaal/#/beheer/scopemapping");
  await page.getByRole("heading",{name:/^Welkom/}).waitFor();
  assert.equal(scopeRequests,scopeBefore);
  projection={...personal(["resource.catalog.manage"]),resourceCatalog:true};
  resourceGlobal=true;
  await landing(["maintenance"]);
  await openPart("klassen");
  assert.equal(await page.getByRole("button",{name:"Klasse toevoegen",exact:true}).count(),1);
  await openPart("machines");
  assert.equal(await page.getByRole("button",{name:"Machine toevoegen",exact:true}).count(),1);
  await openPart("middelen");
  assert.deepEqual(await actions(),["Naam wijzigen","Klasse koppelen","Machine koppelen","Machine loskoppelen"]);
  projection=personal(["resource.scope.manage"]);
  await landing(["beheer"]);
  const resourcesBefore=resourceRequests;
  await page.goto(origin+"/portaal/#/maintenance/middelen");
  await page.getByRole("heading",{name:/^Welkom/}).waitFor();
  assert.equal(resourceRequests,resourcesBefore);
  await page.goto(origin+"/portaal/#/beheer/scopemapping");
  await page.getByRole("heading",{name:"Rechten per gebied en middel",exact:true}).waitFor();
  const areaBlock=page.locator("section").filter({has:page.getByRole("heading",{name:"Gebieden",exact:true})});
  await areaBlock.getByRole("button",{name:"Code koppelen"}).click();
  await dialog().getByLabel("Code uit het recht").fill("FICT-GRANT");
  await dialog().getByLabel("Gebied",{exact:true}).selectOption(resourceArea.id);
  await dialog().getByRole("button",{name:"Koppelen"}).click();
  assert.equal(scopeWrites,0);
  await dialog().getByRole("checkbox").check();
  await dialog().getByRole("button",{name:"Koppelen"}).click();
  await areaBlock.getByText("FICT-GRANT",{exact:true}).waitFor();
  assert.equal(scopeWrites,1);
  assert.equal(await areaBlock.getByRole("button",{name:"Code koppelen"}).count(),0);
  projection=personal();
  await landing([]);
  console.log("OK F4-114: begrensd/globaal middelenbeheer, directe routeweigering, onafhankelijke mapping en bevestiging");
  // #115.6d: gescheiden portaalroutes, precieze waarde en statusovergang.
  projection={...personal(),resourceCatalog:true};resourceGlobal=false;
  await landing(["maintenance"]);
  const refsBefore=referenceRequests;
  await page.goto(origin+"/portaal/#/maintenance/capaciteiten");
  await page.getByRole("heading",{name:"Eigenschappen en capaciteit",exact:true}).waitFor();
  await page.getByText("9.007.199.254.740.993,123456789",{exact:true}).waitFor();
  assert.equal(referenceRequests,refsBefore);
  assert.equal(await page.getByText("Soort eigenschap toevoegen",{exact:true}).count(),0);
  // Punt 166: een waarde die niet als capaciteit is aangewezen, valt op.
  await page.getByText("1 middel heeft geen capaciteit: "+resourceEquipment.code,{exact:false}).waitFor();
  await page.getByRole("button",{name:"Aanwijzen",exact:true}).waitFor();
  await page.getByRole("button",{name:"Waarde wijzigen",exact:true}).click();
  await dialog().getByLabel(/^Waarde/).fill("9007199254740993.123456790");
  await dialog().getByLabel("Reden").fill("Precisie");
  await dialog().getByRole("button",{name:"Opslaan"}).click();
  await page.getByText("9.007.199.254.740.993,12345679",{exact:true}).waitFor();
  assert.equal(capWrites,1);
  const noStatus=statusRequests;
  await page.goto(origin+"/portaal/#/maintenance/status");
  await page.getByRole("heading",{name:"Middelen en status",exact:true}).waitFor();
  await page.getByRole("link",{name:resourceEquipment.code,exact:true}).waitFor();
  assert.equal(await page.getByRole("columnheader",{name:"Technische status"}).count(),0);
  assert.equal(statusRequests,noStatus);
  projection={...personal(["resource.catalog.manage"]),resourceCatalog:true};resourceGlobal=true;
  await landing(["maintenance"]);
  await page.goto(origin+"/portaal/#/maintenance/capaciteiten");
  await page.locator("summary",{hasText:"Soorten eigenschappen"}).click();
  await page.getByRole("button",{name:"Soort eigenschap toevoegen",exact:true}).click();
  const definition=dialog();
  await definition.getByLabel("Grootheid").selectOption("kind-1");
  assert.deepEqual(await definition.getByLabel("Eenheid").locator("option").evaluateAll(xs=>xs.map(x=>x.value)),["","unit-1"]);
  await definition.getByLabel("Eenheid").selectOption("unit-1");
  await definition.getByLabel("Grootheid").selectOption("kind-2");
  assert.deepEqual(await definition.getByLabel("Eenheid").locator("option").evaluateAll(xs=>xs.map(x=>x.value)),["","unit-2"]);
  assert.equal(await definition.getByLabel("Eenheid").inputValue(),"");
  projection={...personal(),resourceStatus:true};
  await landing(["maintenance"]);
  const noCatalog=capRequests;
  await page.goto(origin+"/portaal/#/maintenance/capaciteiten");
  await page.getByRole("heading",{name:"Middelen en status",exact:true}).waitFor();
  assert.equal(capRequests,noCatalog);
  await page.getByRole("cell",{name:"Onbekend",exact:true}).waitFor();
  await page.getByRole("button",{name:"Status vastleggen",exact:true}).click();
  await dialog().getByLabel("Nieuwe technische status").selectOption("blocked");
  await dialog().getByLabel("Reden").fill("Inspectie vereist");
  await dialog().getByRole("button",{name:"Opslaan"}).click();
  await page.getByRole("cell",{name:"Geblokkeerd"}).waitFor();
  assert.equal(statusWrites,1);
  const history=async()=>{await page.getByRole("link",{name:resourceEquipment.code,exact:true}).click();await page.getByRole("heading",{name:"Geschiedenis",exact:true}).waitFor();await page.locator(".card-history").getByRole("cell",{name:"Inspectie vereist",exact:true}).waitFor();};
  await history();
  statusCanManage=false;
  const noStatusDowntime=downtimeReads;
  projection={...personal(["resource.status.read"]),resourceStatus:true};
  await landing(["maintenance"]);
  await page.goto(origin+"/portaal/#/maintenance/status");
  await page.getByRole("cell",{name:"Geblokkeerd"}).waitFor();
  assert.equal(await page.getByRole("button",{name:/^Status (wijzigen|vastleggen)$/}).count(),0);
  assert.equal(await page.getByRole("columnheader",{name:"Stilstand"}).count(),0);
  await history();
  assert.equal(await page.getByRole("button",{name:/^Status (wijzigen|vastleggen)$/}).count(),0);
  assert.equal(statusWrites,1);
  console.log("OK F4-116: statuslezer ziet historie zonder mutatieformulier");
  assert.equal(downtimeReads,noStatusDowntime);
  projection={...personal(["resource.status.read","maintenance.downtime.read"]),resourceStatus:true};
  await landing(["maintenance"]);
  await page.goto(origin+"/portaal/#/maintenance/status");
  await page.getByRole("cell",{name:"Staat stil: Machinestoring",exact:true}).waitFor();
  await page.getByRole("cell",{name:"Geblokkeerd"}).waitFor();
  assert.equal(await page.getByRole("button",{name:/^Status (wijzigen|vastleggen)$/}).count(),0);
  const savedStops=downtimeFixture.splice(0);
  await page.getByRole("button",{name:"Vernieuwen",exact:true}).click();
  await page.getByRole("cell",{name:"Staat stil: Machinestoring",exact:true}).waitFor({state:"detached"});
  await page.getByRole("cell",{name:"Geblokkeerd"}).waitFor();
  downtimeFixture.push(...savedStops);
  downtimeError=true;
  await page.getByRole("button",{name:"Vernieuwen",exact:true}).click();
  await page.getByText("De stilstand kon niet worden opgehaald.",{exact:false}).waitFor();
  assert.equal(await page.getByRole("columnheader",{name:"Stilstand"}).count(),0);
  await page.getByRole("cell",{name:"Geblokkeerd"}).waitFor();
  downtimeError=false;
  await page.getByRole("button",{name:"Vernieuwen",exact:true}).click();
  await page.getByRole("cell",{name:"Staat stil: Machinestoring",exact:true}).waitFor();
  assert.equal(statusWrites,1);
  console.log("OK F4-116.2: onafhankelijke status/stilstand, ontbrekend recht, fout en herstel");
  statusCanManage=true;
  projection=personal();
  await landing([]);
  const deniedStatus=statusRequests;
  await page.goto(origin+"/portaal/#/maintenance/status");
  await page.getByRole("heading",{name:/^Welkom/}).waitFor();
  assert.equal(statusRequests,deniedStatus);
  console.log("OK F4-115: exacte waarde, eenhedenfilter, statusovergang, historie en onafhankelijke directe routeweigering");
  projection={...personal(["resource.catalog.manage"]),resourceCatalog:true};resourceGlobal=true;
  await landing(["maintenance"]);
  await page.goto(origin+"/portaal/#/maintenance/werkstations");
  await page.getByRole("heading",{name:"Pc's bij middelen",exact:true}).waitFor();
  const attach=page.getByRole("button",{name:"Pc koppelen",exact:true});
  await attach.click();
  assert.deepEqual(await dialog().getByLabel("Pc",{exact:true}).locator("option").evaluateAll(xs=>xs.map(x=>x.value)),["","pc1"]);
  await dialog().getByLabel("Pc",{exact:true}).selectOption("pc1");
  await dialog().getByLabel("Middel",{exact:true}).selectOption(resourceEquipment.id);
  await dialog().getByLabel("Reden",{exact:true}).fill("Fictieve koppeling");
  await dialog().getByRole("button",{name:"Opslaan"}).click();
  const detach=page.getByRole("button",{name:"Loskoppelen",exact:true});
  await detach.waitFor();
  assert.equal(stationWrites,1);
  await attach.click();
  await dialog().getByLabel("Pc",{exact:true}).selectOption("pc1");
  assert.deepEqual(await dialog().getByLabel("Middel",{exact:true}).locator("option").evaluateAll(xs=>xs.map(x=>x.value)),[""]);
  await dialog().getByRole("button",{name:"Terug"}).click();
  await detach.click();
  await dialog().getByLabel("Reden").fill("Fictief ontkoppeld");
  await dialog().getByRole("button",{name:"Loskoppelen"}).click();
  await page.locator("summary",{hasText:"Eerdere koppelingen (1)"}).click();
  await page.getByRole("cell",{name:"Fictief ontkoppeld",exact:true}).waitFor();
  assert.equal(stationWrites,2);
  const noDowntime=downtimeReads;
  await page.goto(origin+"/portaal/#/maintenance/middelstilstand");
  await page.getByRole("heading",{name:"Middelen en status",exact:true}).waitFor();
  assert.equal(downtimeReads,noDowntime);
  projection=personal(["maintenance.downtime.read"]);
  await landing(["maintenance"]);
  const noStations=stationReads;
  await page.goto(origin+"/portaal/#/maintenance/werkstations");
  await page.getByRole("heading",{name:"Stilstand van middelen",exact:true}).waitFor();
  assert.equal(stationReads,noStations);
  await page.getByRole("cell",{name:"Machinestoring",exact:true}).waitFor();
  assert.equal(await page.getByText("Fictieve storing",{exact:true}).count(),1);
  assert.equal(await page.getByRole("button",{name:"Beëindigen",exact:true}).count(),0);
  downtimeFixture.length=0;
  await page.getByRole("button",{name:"Vernieuwen",exact:true}).click();
  await page.getByText("Er staat nu geen middel stil.",{exact:true}).waitFor();
  // 156 en 157 (D209): de startpagina zegt ook dat er niets wacht, en verzwijgt niet dat een bron ontbreekt.
  await landing(["maintenance"]);
  await page.getByText("Er wacht nu niets op jou.",{exact:true}).waitFor();
  downtimeError=true;
  await landing(["maintenance"]);
  await page.getByText("Een deel van de lijst kon niet worden opgehaald.",{exact:false}).waitFor();
  assert.equal(await page.getByText("Er wacht nu niets op jou.",{exact:true}).count(),0);
  downtimeError=false;
  console.log("OK F4-115-e: werkstationkoppeling, historie, gescheiden alleen-lezen stilstand en routeweigering");
  projection = quality;
  await landing(["invoer", "kwaliteit"]);
  await set(page, { "invoer.token": OLD, "invoer.operatornaam": "ander" });
  binding = "deny";
  const before = exchanges;
  await page.locator(".starttegel-invoer").click();
  await page.getByLabel("Gebruikersnaam").waitFor();
  assert.equal(exchanges, before+1);
  assert.equal(await stored(page,"invoer.token"), null);
  assert.equal(await stored(page,"invoer.operatornaam"), null);
  await checkAanmeldkaart();
  assert.equal(await page.locator("#balk .mes-merk").innerText(), "MES");
  // Bevinding 58 (H4): de versie staat bij Hulp, zodat de verbindingsstatus een vaste plek in de bovenbalk heeft.
  const helpUrl = page.url();
  await page.goto(helpUrl.split("#")[0] + "#/hulp");
  assert.match(await page.locator(".hulp-voet").first().innerText(), /versie \d+\.\d+\.\d+/);
  await page.goto(helpUrl); await page.getByLabel("Gebruikersnaam").waitFor();
  assert.equal(await page.locator("#balk .mes-gebruiker").count(), 0);
  assert.ok((await page.locator(".mes-aanmeldcontext").innerText()).includes("PC-01"));
  console.log("OK 139.3a: gedeelde aanmeldkaart op beide frontends");
  console.log("OK P05: oude invoersessie gewist; geweigerde binding geen terugval");
  await landing(["invoer","kwaliteit"]);
  // Bewaar een geldige keuze, maar stop de standaardnavigatie om de randgevallen te testen.
  await page.locator(".starttegel-invoer").evaluate(el => {
    el.addEventListener("click", e => e.preventDefault(), { once: true }); el.click();
  });
  assert.ok(await page.evaluate(key => sessionStorage.getItem(key), marker));
  await page.evaluate(key => {
    const m = JSON.parse(sessionStorage.getItem(key)); m.tijd = Date.now()-120001; sessionStorage.setItem(key,JSON.stringify(m));
  }, marker);
  const expired = exchanges;
  await page.goto(origin+"/invoer/#/overstap");
  await page.getByLabel("Gebruikersnaam").waitFor();
  assert.equal(exchanges, expired);
  assert.equal(await page.evaluate(key => sessionStorage.getItem(key), marker), null);
  console.log("OK P06: verlopen keuze niet gebruikt en verbruikt");
  await landing(["invoer","kwaliteit"]);
  binding = "delay";
  await page.locator(".starttegel-invoer").click();
  for (let i=0; !pending && i<100; i++) await new Promise(resolve=>setTimeout(resolve,20));
  assert.ok(pending, "Geen vertraagd /auth/pc verzoek");
  await set(page, {"portaal.token": B});
  pending(); pending=null;
  await page.getByLabel("Gebruikersnaam").waitFor();
  assert.equal(await stored(page,"invoer.token"), null);
  assert.equal(await stored(page,"portaal.token"), B);
  console.log("OK P07: vertraagde binding herstelt geen oude identiteit");
  await set(page, {"portaal.token": A});
  projection = quality;
  await landing(["invoer","kwaliteit"]);
  projection = personal(["inspection.read"]);
  await landing(["kwaliteit"]);
  console.log("OK P08: intrekking verwijdert invoer uit beide navigaties");
  await page.getByRole("button",{name:"Afmelden"}).click();
  await page.getByLabel("Gebruikersnaam").waitFor();
  assert.equal(await stored(page,"portaal.token"), null);
  assert.equal(await stored(page,"invoer.token"), null);
  console.log("OK P10: centrale afmelding");
  // D154: "Trend per veld" is vervallen; een oude link komt bij de regelkaart uit (of bij Kwaliteit zonder regelkaartrecht).
  await set(page, {"portaal.token": A});
  projection = quality;
  await page.goto(origin+"/portaal/#/kwaliteit/trend/S3.2");
  await page.reload();
  await page.waitForFunction(() => !location.hash.includes("/trend"));
  assert.ok(!page.url().includes("/trend"), "Oude trendlink moet doorverwijzen");
  console.log("OK D154: oude trendlink verwijst door");
  await context.close();
} finally {
  pending?.();
  await browser?.close();
  await new Promise(resolve => server.close(resolve));
}

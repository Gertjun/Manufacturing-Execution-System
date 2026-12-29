import { mkdirSync } from "node:fs";
import { stopTestApi } from "../../tests/screen-api-lifecycle.mjs";
// #113.7b: functionele Process Engineering-regressie; uitsluitend fictieve database.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { chromium } from "playwright-core";
import pg from "pg";
const DB=process.env.DATABASE_URL, APP_DB=process.env.TEST_APP_DATABASE_URL;
assert.ok(DB && APP_DB && DB!==APP_DB,"Afzonderlijke test- en applicatieverbinding vereist");
const BASIS="http://localhost:3479";
const db=new pg.Client({connectionString:DB});
const api=spawn(process.execPath, ["--import", "tsx", "src/index.ts"], {
  cwd:new URL("../../api/",import.meta.url).pathname,
  env:{...process.env,DATABASE_URL:APP_DB,JWT_GEHEIM:"e2e-".repeat(10),POORT:"3479",
    PORTAAL_MAP:new URL("../dist",import.meta.url).pathname,INVOER_MAP:new URL("../../invoer/dist",import.meta.url).pathname},
  stdio:["ignore","ignore","inherit"],detached:true
});
let browser,pageForDiagnostics;
const errors=[];
try {
  await db.connect();
  const {rows:[product]}=await db.query("SELECT id FROM fabriek.product WHERE code='PRD-A'");
  assert.ok(product);
  let ready=false;
  for(let i=0;i<80;i++){
    try{if((await fetch(BASIS+"/gezondheid")).ok){ready=true;break;}}catch{}
    await new Promise(r=>setTimeout(r,250));
  }
  assert.ok(ready,"API niet bereikbaar");
  async function request(method,path,token,body,expected){
    const response=await fetch(BASIS+path,{method,headers:{...(token?{authorization:"Bearer "+token}:{}),...(body?{"content-type":"application/json"}:{})},...(body?{body:JSON.stringify(body)}:{})});
    const data=await response.json();
    assert.equal(response.status,expected,method+" "+path+": "+JSON.stringify(data));
    return data;
  }
  const loginApi=async naam=>(await request("POST","/auth/login",null,{gebruikersnaam:naam,wachtwoord:"demo"},200)).token;
  const engineer=await loginApi("mes.engineer");
  const approver=await loginApi("mes.eng.approver");
  const qa=await loginApi("mes.quality.approver");
  const production=await loginApi("mes.manager");
  const scopedName="mes.e2e.recipe.scoped";
  await db.query("INSERT INTO fabriek.gebruiker(gebruikersnaam,rol,wachtwoord_hash) VALUES ($1,'analist',fabriek.wachtwoord_hash('demo'))",[scopedName]);
  await db.query("INSERT INTO fabriek.authorization_grant(user_id,role_code,product_id) SELECT id,'process_engineer',$2 FROM fabriek.gebruiker WHERE gebruikersnaam=$1",[scopedName,product.id]);
  browser=await chromium.launch({executablePath:"/usr/bin/google-chrome",args:["--no-sandbox"]});
  const context=await browser.newContext({viewport:{width:1440,height:900},locale:"nl-NL",timezoneId:"Europe/Amsterdam"});
  const page=await context.newPage();
  pageForDiagnostics=page;
  page.on("pageerror",e=>errors.push(e.message));
  page.setDefaultTimeout(15000);
  async function login(naam){
    await page.goto(BASIS+"/portaal/#/login");
    await page.evaluate(()=>localStorage.clear());
    await page.reload();
    await page.getByLabel("Gebruikersnaam").fill(naam);
    await page.getByLabel("Wachtwoord",{exact:true}).fill("demo");
    await page.getByRole("button",{name:"Inloggen",exact:true}).click();
    await page.waitForURL(u=>u.hash==="#/" || u.pathname.startsWith("/invoer/"));
    await page.waitForFunction(()=>location.pathname.startsWith("/invoer/") || !!document.querySelector("main h1")?.textContent?.startsWith("Welkom,"));
  }
  async function route(path,heading){
    const target=BASIS+"/portaal/#/engineering/"+path;
    if(page.url()===target) await page.reload();
    else await page.goto(target);
    await page.getByRole("heading",{name:heading,exact:true}).waitFor();
  }
  // D208: één pagina per revisie, met links de onderdelen. Alles laadt vanzelf.
  const recipePage=page.locator(".recipe-page");
  async function openRecipe(code,revision=1,part="procedure",changeNo) {
    await route("recepten","Master Recipes");
    await page.getByRole("link",{name:`${code} revisie ${revision}`,exact:true}).click();
    await choosePart(part);
    if(changeNo!==undefined)await page.locator(`.recipe-page[data-change-no="${changeNo}"]`).waitFor();
    return recipePage;
  }
  async function choosePart(part) {
    await page.locator(".recipe-nav [data-part='moc']").waitFor();
    await page.locator(`.recipe-nav [data-part='${part}']`).click();
    await page.locator(`[data-part-view='${part}']:visible`).waitFor();
  }
  async function openRound(code,round) {
    await route("beoordelingen","Receptbeoordelingen");
    await page.getByLabel("Ook afgeronde tonen").check();
    await page.getByRole("link",{name:`${code} revisie 1 ronde ${round}`,exact:true}).click();
    await page.locator(".review-page .review-matrix").waitFor();
    return page.locator(".review-page");
  }
  const available=await request("GET","/recipes/products",engineer,null,200);
  assert.ok(available.some(p=>p.id===product.id&&p.can_edit),"PRD-A moet beschikbaar zijn voor de persoonlijke engineering-identiteit");
  await login("mes.engineer");
  await page.locator(".starttegel-engineering").waitFor();
  await route("materialen","Materialen");
  await route("eenheden","Eenheden");
  await route("recepten","Master Recipes");
  await page.getByRole("button",{name:"Nieuw recept",exact:true}).click();
  const newRecipe=page.getByRole("dialog");
  await newRecipe.getByLabel("Product").selectOption(product.id);
  await newRecipe.getByLabel("Receptcode").fill("E2E-PE");
  await newRecipe.getByLabel("Naam",{exact:true}).fill("Fictief schermrecept");
  await newRecipe.getByRole("button",{name:"Aanmaken",exact:true}).click();
  await page.getByRole("heading",{name:"E2E-PE · revisie 1",exact:true}).waitFor();
  const recipe=recipePage;
  const more=async(item)=>{await recipe.locator(".more-menu > summary").click();await recipe.getByRole("button",{name:item,exact:true}).click();};
  await choosePart("lot");
  await more("Naam en beschrijving");
  await page.getByRole("dialog").getByLabel("Naam",{exact:true}).fill("Fictief gewijzigd");
  await page.getByRole("dialog").getByRole("button",{name:"Opslaan",exact:true}).click();
  await recipe.locator(".fact-line").getByText("Fictief gewijzigd",{exact:true}).waitFor();
  await page.locator("[data-part-view='lot']:visible").waitFor();
  await route("recepten","Master Recipes");
  const recipeRow=page.getByRole("link",{name:"E2E-PE revisie 1",exact:true});
  const zoek=page.getByRole("searchbox",{name:"Zoeken"});
  await zoek.fill("geen-match-W46");
  await recipeRow.waitFor({state:"hidden"});
  await zoek.fill("Fictief gewijzigd");
  await recipeRow.waitFor({state:"visible"});
  await zoek.fill("");

  const {rows:[v]}=await db.query("SELECT v.id,v.change_no,v.lifecycle_status FROM fabriek.master_recipe_version v JOIN fabriek.master_recipe m ON m.id=v.master_recipe_id WHERE m.code='E2E-PE' AND m.product_id=$1",[product.id]);
  assert.equal(v.change_no,1);
  assert.equal(v.lifecycle_status,"draft");
  // Prepare review evidence through the real personal API, not privileged table writes.
  const base="/recipes/versions/"+v.id;
  const moc=await request("POST",base+"/moc",engineer,{expected_change_no:1,baseline_version_id:null,reason:"Fictieve invoer",impact_description:"Fictieve impact"},201);
  await request("POST",base+"/moc/impacts",engineer,{expected_change_no:2,request_id:moc.id,area:"header",explanation:"Fictieve impact"},201);
  await openRecipe("E2E-PE",1,"procedure",3);
  await recipe.getByRole("button",{name:"Indienen ter beoordeling",exact:true}).click();
  await page.locator("[data-part-view='moc']:visible").waitFor();
  await recipe.getByText("Zo kan het recept nog niet worden vrijgegeven.",{exact:true}).waitFor();
  // W46-02-H: vanuit een vrijgaveblokkade direct naar het juiste onderdeel.
  // W07-UX09: de blokkade noemt het probleem in gewone woorden; code en record-ID staan alleen ingeklapt.
  const formulaBlocker=recipe.locator(".release-blocker[data-blocker-code='missing_formula']");
  await formulaBlocker.getByText("Referentieformule ontbreekt",{exact:true}).waitFor();
  assert.equal(await recipe.getByText(/^missing_formula · /).first().isVisible(),false,"Technische code staat niet open in beeld");
  assert.equal(await recipe.getByRole("button",{name:"Indienen",exact:true}).count(),1,"Controle vooraf houdt indienen niet tegen");
  await formulaBlocker.getByRole("button",{name:"Naar het onderdeel",exact:true}).click();
  const formulaSection=recipe.locator("[data-record-key='section:formule']:visible");
  await formulaSection.getByText("Nog geen referentiehoeveelheid.",{exact:true}).waitFor({timeout:10000});
  await choosePart("moc");
  assert.match(await recipe.locator("[data-part-view='moc']").innerText(),/Beoordeling nodig van: .*Engineering/,"Wie moet beoordelen staat erbij");
  const submission={expected_change_no:3,expected_baseline_change_no:null,password:"demo"};
  const first=await request("POST",base+"/reviews",engineer,submission,201);
  const firstPath="/recipes/reviews/"+first.round_id+"/decisions";
  await request("POST",firstPath,qa,{expected_change_no:3,domain:"quality",decision:"reject",reason:"Fictieve afwijzing",password:"demo"},201);
  await openRecipe("E2E-PE");
  await recipe.locator(".recipe-rejection").getByText("Kwaliteit: Fictieve afwijzing",{exact:true}).waitFor();
  const second=await request("POST",base+"/reviews",engineer,submission,201);
  await openRecipe("E2E-PE");
  const facts=await recipe.locator(".fact-line").innerText();
  assert.match(facts,/Ter beoordeling[\s\S]*Wacht op /,"Stand en wie aan de beurt is");
  assert.ok(!facts.includes("Jij beoordeelt"),"Indiener ziet geen persoonlijke beoordelingstaak");
  assert.equal(await recipe.locator(".recipe-rejection").count(),0,"Afwijzing vorige ronde niet als actuele reden hergebruikt");
  await recipe.locator(".more-menu > summary").click();
  assert.equal(await recipe.getByRole("button",{name:"Naam en beschrijving",exact:true}).count(),0,"Ingediend recept is niet te wijzigen");
  await login("mes.eng.approver");
  const historical=await openRound("E2E-PE",1);
  await historical.locator(".dossier-status").getByText("Afgewezen door Kwaliteit, opnieuw ingediend als ronde 2",{exact:true}).waitFor();
  // W07-UX09/10/11: stand bovenaan met namen, één tabel met besluiten en leesbare vastgezette inhoud.
  await historical.locator(".dossier-status").getByText(/^Ronde 1, ingediend door mes\.engineer op \d+ \w+\.? \d{4}/).waitFor();
  const rejectedRow=historical.locator(".review-matrix tbody tr").filter({hasText:"Kwaliteit"});
  assert.match(await rejectedRow.innerText(),/Afgewezen[\s\S]*Fictieve afwijzing/);
  await historical.locator(".snapshot-overview").getByText("Naam en beschrijving",{exact:true}).waitFor();
  const dossierText=await historical.locator(".dossier-status, .review-matrix").allInnerTexts();
  assert.ok(!dossierText.join(" ").match(/[0-9a-f]{8}-[0-9a-f]{4}-/),"Geen interne ID's in stand of tabel: "+dossierText.join(" | "));
  assert.equal(await historical.getByRole("button",{name:"Besluit vastleggen"}).count(),0);
  await route("beoordelingen","Receptbeoordelingen");
  await page.locator("tbody tr").filter({hasText:"E2E-PE"}).getByText("Jij beoordeelt namens Engineering",{exact:true}).waitFor();
  const current=await openRound("E2E-PE",2);
  assert.equal(await current.getByLabel("Namens").inputValue(),"engineering","Eén bevoegd domein staat al gekozen");
  await current.getByLabel("Besluit",{exact:true}).selectOption("approve");
  await current.getByLabel("Reden",{exact:true}).fill("Fictieve onafhankelijke beoordeling");
  await current.getByLabel("Ik heb de inhoud van het recept bekeken").check();
  await current.getByLabel("Je wachtwoord (bevestiging)").fill("demo");
  await current.getByRole("button",{name:"Besluit vastleggen"}).click();
  await current.locator(".review-matrix tbody tr").filter({hasText:"Engineering"}).getByText("Goedgekeurd",{exact:true}).waitFor();
  assert.equal(await current.getByRole("button",{name:"Recept vrijgeven"}).count(),0);
  // Complete the remaining independent domains through the real API.
  for(const [token,domain] of [[production,"production"],[qa,"quality"]]) {
    await request("POST","/recipes/reviews/"+second.round_id+"/decisions",token,{expected_change_no:3,domain,decision:"approve",reason:"Fictieve goedkeuring",password:"demo"},201);
  }
  await openRound("E2E-PE",2);
  await current.locator(".dossier-status").getByText("Goedgekeurd, nog vrij te geven",{exact:true}).waitFor();
  await current.getByText("Zo kan het recept nog niet worden vrijgegeven.",{exact:true}).waitFor();
  await current.getByText("Referentieformule ontbreekt",{exact:true}).waitFor();
  assert.equal(await current.getByRole("button",{name:"Recept vrijgeven"}).count(),0);
  // 140.1: independent, complete fictitious recipe through personal APIs and formal UI decisions.
  const code="E2E-RELEASE";
  const releasedName="Fictieve formele vrijgave";
  const recipeId=(await request("POST","/recipes/",engineer,{
    product_id:product.id,code,name:releasedName,description:""
  },201)).id;
  const recipes=await request("GET","/recipes/?product_id="+product.id,engineer,null,200);
  const version=recipes.find(r=>r.id===recipeId).versions[0];
  assert.equal(version.revision,1);

  const dimension=await request("POST","/units/dimensions",engineer,{
    length_exp:0,mass_exp:1,time_exp:0,current_exp:0,temperature_exp:0,amount_exp:0,luminous_exp:0
  },201);
  const quantity=await request("POST","/units/quantity-kinds",engineer,{
    dimension_id:dimension.id,code:"E2E-MASS",name:"Massa",value_semantics:"ratio"
  },201);
  const unit=await request("POST","/units/units",engineer,{
    quantity_kind_id:quantity.id,code:"E2E-KG",symbol:"kg",name:"Kilogram"
  },201);

  const releaseBase="/recipes/versions/"+version.id;
  let changeNo=version.change_no;
  const editRecipe=(path, fields)=>request("POST",releaseBase+path,engineer,{
    ...fields,expected_change_no:changeNo++
  },201);
  let parent=null;
  for(const kind of ["procedure","unit_procedure","operation","phase"]){
    const element=await editRecipe("/procedure/elements",{
      parent_id:parent,kind,code:kind.toUpperCase(),name:kind,position:1,required:true
    });
    parent=element.id;
  }
  await editRecipe("/content/formulas",{reference_quantity:"1000.125",reference_unit:"kg",reference_unit_id:unit.id});
  // #116.3d.4c: explicitly link a historical equipment requirement in the UI.
  const {rows:[cls]}=await db.query("INSERT INTO fabriek.equipment_class(code,name) VALUES ('E2E-116-CLASS','Fictieve mengerklasse') RETURNING id");
  const {rows:[prop]}=await db.query("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('E2E-116-CAP','Fictieve capaciteit',$1,$2) RETURNING id",[quantity.id,unit.id]);
  const legacyEq=await editRecipe("/requirements/equipment-requirements",{
    procedural_element_id:parent,code:"E2E-116-EQ",equipment_class_code:"E2E-116-CLASS",
    description:"Fictieve capaciteitseis",required_count:2,minimum_capacity:"1000.125",capacity_unit_id:unit.id
  });
  const unlinked=await request("GET",releaseBase+"/release-validation",engineer,null,200);
  assert.ok(unlinked.blockers.some(b=>b.code==="equipment_class_unverified"&&b.record_id===legacyEq.id));
  await login("mes.engineer");
  const linkedRecipe=recipePage;
  await openRecipe(code,1,"middelen",changeNo);
  // Select the actual record summary, not an ancestor details container.
  const eqSummary=linkedRecipe.locator("summary").filter({hasText:/^E2E-116-EQ — E2E-116-CLASS$/});
  await eqSummary.click();
  const eqDetails=eqSummary.locator("..");
  await eqDetails.getByText("De middelklasse is nog niet gekoppeld. Kies haar opnieuw bij Wijzigen.",{exact:true}).waitFor();
  await eqDetails.getByText("Middel wijzigen",{exact:true}).click();
  const eqForm=eqDetails.locator("form");
  assert.equal(await eqForm.getByLabel(/^Middelklasse/).inputValue(),"");
  await eqForm.getByLabel(/^Middelklasse/).selectOption(cls.id);
  await eqForm.getByLabel(/^Capaciteitseigenschap/).selectOption(prop.id);
  await eqForm.getByText("Eenheid: kg",{exact:true}).waitFor();
  const [eqResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="PATCH"&&new URL(r.url()).pathname===releaseBase+"/requirements/linked-equipment-requirements/"+legacyEq.id),
    eqForm.getByRole("button",{name:"Opslaan",exact:true}).click()
  ]);
  assert.equal(eqResponse.status(),200,await eqResponse.text());
  changeNo++;
  await page.locator(`.recipe-page[data-change-no="${changeNo}"]`).waitFor();
  await page.locator("[data-part-view='middelen']:visible").waitFor();

  const eqRead=await request("GET",releaseBase+"/requirements",engineer,null,200);
  assert.equal(eqRead.change_no,changeNo);
  assert.equal(eqRead.equipment_requirements[0].equipment_class_id,cls.id);
  assert.equal(eqRead.equipment_requirements[0].capacity_property_definition_id,prop.id);
  assert.equal(eqRead.equipment_requirements[0].minimum_capacity,"1000.125");
  // #120.2 (D124/C2): verplichte receptfase via het scherm koppelen aan een processtap van de route.
  const phaseId=parent;
  const beforeBinding=await request("GET",releaseBase+"/release-validation",engineer,null,200);
  assert.ok(beforeBinding.blockers.some(b=>b.code==="unbound_required_phase"&&b.record_id===phaseId),JSON.stringify(beforeBinding.blockers));
  const {rows:[routeStep]}=await db.query("SELECT s.id,s.code FROM fabriek.route($1) r JOIN fabriek.processtap s ON s.id=r.processtap_id WHERE s.niveau='batch' ORDER BY r.plek LIMIT 1",[product.id]);
  await openRecipe(code,1,"procedure",changeNo);
  const procedureSection=linkedRecipe.locator("[data-part-view='procedure']");
  // #161: the inner locator of `has` is relative to each details element, so it must not start at procedureSection.
  const phaseBranch=procedureSection.locator("details.procedure-branch").filter({has:page.locator("summary").filter({hasText:/^phase \(PHASE\)/})}).last();
  await phaseBranch.waitFor();
  assert.equal(await phaseBranch.evaluate(d=>d.open),false,"Faseacties standaard ingeklapt");
  await phaseBranch.locator(":scope > summary").focus();
  await page.keyboard.press("Enter");
  assert.equal(await phaseBranch.evaluate(d=>d.open),true,"Fase opent via toetsenbord");
  const bindSummary=procedureSection.locator("summary").filter({hasText:/^Receptfase koppelen aan processtap$/});
  await bindSummary.click();
  const bindForm=bindSummary.locator("..").locator("form");
  await bindForm.getByLabel(/^Processtap/).selectOption(routeStep.id);
  const [bindResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="POST"&&new URL(r.url()).pathname===releaseBase+"/execution-bindings/steps"),
    bindForm.getByRole("button",{name:"Opslaan",exact:true}).click()
  ]);
  assert.equal(bindResponse.status(),201,await bindResponse.text());
  changeNo++;
  await openRecipe(code,1,"procedure",changeNo);
  // #161: phases are collapsed by default (f809847); the binding is present inside the closed phase.
  await procedureSection.getByText(new RegExp(`^Hoort bij .*\\(${routeStep.code}\\)$`)).first().waitFor({state:"attached"});
  const bindRead=await request("GET",releaseBase+"/execution-bindings",engineer,null,200);
  assert.equal(bindRead.change_no,changeNo);
  assert.deepEqual(bindRead.step_bindings.map(b=>[b.element_code,b.processtap_code]),[["PHASE",routeStep.code]]);
  const afterBinding=await request("GET",releaseBase+"/release-validation",engineer,null,200);
  assert.ok(!afterBinding.blockers.some(b=>b.code==="unbound_required_phase"),JSON.stringify(afterBinding.blockers));
  // #149 (C7 klasse 1 en 2): uitvoeringskeuze en aanpasbare instructie via het scherm vastleggen.
  const optPar=await editRecipe("/content/parameters",{procedural_element_id:phaseId,code:"E2E-149-DRUK",name:"Druk",data_type:"decimal",unit:"kg",frequency:"per batch",
    required:false,responsible_activity:"productie",critical:false,measurement_unit_id:unit.id});
  await editRecipe("/content/parameter-limits",{parameter_id:optPar.id,data_type:"decimal",category:"target",target_value:"80",lower_value:null,upper_value:null,scaling:"fixed"});
  const optIns=await editRecipe("/requirements/instructions",{procedural_element_id:phaseId,code:"E2E-149-I",position:1,instruction_text:"Fictieve instructie",confirmation_required:false});
  await openRecipe(code,1,"keuzes",changeNo);
  await linkedRecipe.getByText("E2E-149-I: ligt vast",{exact:true}).waitFor();
  await choosePart("parameters");
  // W46-02: zonder categorie geen invoer; grenssoort expliciet zichtbaar.
  const parSummary=linkedRecipe.locator("summary").filter({hasText:/^Druk \(E2E-149-DRUK\)/});
  await parSummary.click();
  const parDetails=parSummary.locator("..");
  const limitSummary=parDetails.locator("summary").filter({hasText:/^Doel of grens toevoegen$/});
  await limitSummary.click();
  const limitForm=limitSummary.locator("..").locator("form");
  assert.equal(await limitForm.getByLabel("Doelwaarde (kg)",{exact:true}).isEnabled(),false);
  assert.equal(await limitForm.getByLabel("Ondergrens (kg)",{exact:true}).isEnabled(),false);
  assert.equal(await limitForm.getByLabel("Bovengrens (kg)",{exact:true}).isEnabled(),false);
  await limitForm.getByText("Kies eerst een soort.",{exact:true}).waitFor();
  await limitForm.locator("select").first().selectOption("process_limit");
  assert.equal(await limitForm.getByLabel("Procesgrens, ondergrens (kg)",{exact:true}).isEnabled(),true);
  assert.equal(await limitForm.getByLabel("Procesgrens, bovengrens (kg)",{exact:true}).isEnabled(),true);
  assert.equal(await limitForm.getByLabel("Doelwaarde (kg)",{exact:true}).isEnabled(),false);
  await limitForm.getByText("Procesgrens: daarbuiten is het een afwijking.",{exact:true}).waitFor();
  await limitForm.locator("select").first().selectOption("specification_limit");
  await limitForm.getByLabel("Specificatiegrens, ondergrens (kg)",{exact:true}).waitFor();
  await limitSummary.click();
  await parSummary.click();
  await choosePart("keuzes");
  const [adjResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="PUT"&&new URL(r.url()).pathname===releaseBase+"/execution-options/instructions/"+optIns.id),
    linkedRecipe.getByRole("button",{name:"Aanpasbaar maken",exact:true}).click()
  ]);
  assert.equal(adjResponse.status(),200,await adjResponse.text());
  changeNo++;
  await openRecipe(code,1,"keuzes",changeNo);
  await linkedRecipe.getByText("E2E-149-I: de ploegleider mag haar aanpassen",{exact:true}).waitFor();
  const optSummary=linkedRecipe.locator("summary").filter({hasText:/^Nieuwe keuze$/});
  await optSummary.click();
  const optForm=optSummary.locator("..").locator("form");
  await optForm.getByLabel(/^Meting/).selectOption(optPar.id);
  await optForm.getByLabel("Code keuze").fill("HOOG");
  await optForm.getByLabel("Naam keuze").fill("Hoge druk");
  await optForm.getByLabel("Doelwaarde").fill("85.5");
  const [optResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="POST"&&new URL(r.url()).pathname===releaseBase+"/execution-options"),
    optForm.getByRole("button",{name:"Opslaan",exact:true}).click()
  ]);
  assert.equal(optResponse.status(),201,await optResponse.text());
  changeNo++;
  const optRead=await request("GET",releaseBase+"/execution-options",engineer,null,200);
  assert.equal(optRead.change_no,changeNo);
  assert.deepEqual([optRead.adjustable_instruction_ids,optRead.options.map(o=>[o.parameter_code,o.code,o.name,o.target_value])],[[optIns.id],[["E2E-149-DRUK","HOOG","Hoge druk","85.5"]]]);
  // W46: eigen parameterkoppeling toont alleen velden van de juiste stap en eenheid.
  // Een aparte conceptrevisie voorkomt invloed op de bestaande vrijgavefixture.
  const w46LinkRecipeId=(await request("POST","/recipes/",engineer,{product_id:product.id,code:"E2E-W46-LINK",name:"Fictieve veldkoppeling",description:""},201)).id;
  const w46LinkVersion=(await request("GET","/recipes/?product_id="+product.id,engineer,null,200)).find(r=>r.id===w46LinkRecipeId).versions[0];
  const w46LinkBase="/recipes/versions/"+w46LinkVersion.id;
  let w46LinkNo=w46LinkVersion.change_no,linkParent=null;
  const w46LinkEdit=async(path,body)=>{const result=await request("POST",w46LinkBase+path,engineer,{expected_change_no:w46LinkNo,...body},201);w46LinkNo++;return result;};
  for(const kind of ["procedure","unit_procedure","operation","phase"]){
    linkParent=(await w46LinkEdit("/procedure/elements",{parent_id:linkParent,kind,code:"W46-"+kind,name:kind,position:1,required:true})).id;
  }
  const w46LinkFields=(await request("GET",w46LinkBase+"/execution-bindings",engineer,null,200)).fields;
  const w46LinkField=w46LinkFields.find(f=>f.eenheid==="kg"&&w46LinkFields.some(other=>other.processtap_id!==f.processtap_id));
  assert.ok(w46LinkField,"Fixture vereist een kg-invoerveld en andere processtappen");
  await w46LinkEdit("/execution-bindings/steps",{procedural_element_id:linkParent,processtap_id:w46LinkField.processtap_id});
  const w46LinkParam=await w46LinkEdit("/content/parameters",{procedural_element_id:linkParent,code:"W46-KG",name:"Massa",data_type:"decimal",unit:"kg",frequency:"per batch",required:false,responsible_activity:"productie",critical:false,measurement_unit_id:unit.id});
  const w46LinkCard=await openRecipe("E2E-W46-LINK",1,"parameters");
  const w46LinkParSummary=w46LinkCard.locator("summary").filter({hasText:/^Massa \(W46-KG\)/});
  await w46LinkParSummary.click();
  const w46LinkParDetails=w46LinkParSummary.locator("..");
  const w46LinkSummary=w46LinkParDetails.locator("summary").filter({hasText:/^Invoerveld koppelen$/});
  await w46LinkSummary.click();
  const w46LinkForm=w46LinkSummary.locator("..").locator("form");
  const w46LinkSelect=w46LinkForm.locator("select");
  assert.deepEqual((await w46LinkSelect.locator("option").evaluateAll(opts=>opts.map(o=>o.value).filter(Boolean))).sort(),
    w46LinkFields.filter(f=>f.processtap_id===w46LinkField.processtap_id&&(f.eenheid??"").trim()==="kg").map(f=>f.id).sort());
  await w46LinkSelect.selectOption(w46LinkField.id);
  const [w46LinkResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="POST"&&new URL(r.url()).pathname===w46LinkBase+"/execution-bindings/parameters"),
    w46LinkForm.getByRole("button",{name:"Opslaan",exact:true}).click()
  ]);
  assert.equal(w46LinkResponse.status(),201,await w46LinkResponse.text());
  await w46LinkParDetails.getByText("("+w46LinkField.code+", kg",{exact:false}).waitFor();
  assert.equal(await w46LinkParDetails.evaluate(el=>el.open),true);
  const w46LinkRead=await request("GET",w46LinkBase+"/execution-bindings",engineer,null,200);
  assert.equal(w46LinkRead.change_no,w46LinkNo+1);
  assert.deepEqual(w46LinkRead.parameter_bindings.map(b=>[b.parameter_id,b.veld_id]),[[w46LinkParam.id,w46LinkField.id]]);
  // #142 (D127): SI-factor vastleggen via het scherm.
  await route("eenheden","Eenheden");
  const kgUnit=unit;
  const siBlok=page.locator(".unit-background");
  await siBlok.getByText("Factoren voor rekenregels",{exact:true}).click();
  const siSummary=siBlok.locator("summary").filter({hasText:/^Factor vastleggen$/});
  await siSummary.click();
  const siForm=siSummary.locator("..").locator("form");
  await siForm.getByLabel(/^Eenheid/).selectOption(kgUnit.id);
  await siForm.getByLabel("Bron").fill("Fictief: SI-eenheid");
  const [siResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="POST"&&new URL(r.url()).pathname==="/units/units/"+kgUnit.id+"/coherent-factor"),
    siForm.getByRole("button",{name:"Factor opslaan",exact:true}).click()
  ]);
  assert.equal(siResponse.status(),201,await siResponse.text());
  await siBlok.locator("td",{hasText:"Fictief: SI-eenheid"}).waitFor();
  // #116.3d.4d: separate fictitious draft; explicit catalogue link of a historical equipment scaling source.
  const scaleCode="E2E-116-SCALE";
  const scaleName="Fictieve schaalbronkoppeling";
  const scaleRecipeId=(await request("POST","/recipes/",engineer,{product_id:product.id,code:scaleCode,name:scaleName,description:""},201)).id;
  const scaleVersion=(await request("GET","/recipes/?product_id="+product.id,engineer,null,200)).find(r=>r.id===scaleRecipeId).versions[0];
  const scaleBase="/recipes/versions/"+scaleVersion.id;
  const scalingRoot=scaleBase+"/scaling";
  let scaleNo=scaleVersion.change_no;
  const gram=await request("POST","/units/units",engineer,{quantity_kind_id:quantity.id,code:"E2E-G",symbol:"g",name:"Gram"},201);
  const {rows:[scaleProp]}=await db.query("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('E2E-116-SRC','Fictieve schaalbron',$1,$2) RETURNING id",[quantity.id,unit.id]);
  const {rows:[gramProp]}=await db.query("INSERT INTO fabriek.equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id) VALUES ('E2E-116-SRC-G','Fictieve schaalbron in gram',$1,$2) RETURNING id",[quantity.id,gram.id]);
  const scaleRule=await request("POST",scalingRoot+"/rules",engineer,{expected_change_no:scaleNo++,code:"E2E-116-RULE",description:"Fictieve equipmentafhankelijke regel",
    rule_kind:"equipment_dependent",output_unit_id:unit.id,source_reference:"Fictieve bron",applicability:"Fictieve toepassing"},201);
  // Historical, unlinked source through the existing legacy interface (exact catalogue code, kg).
  const legacyInput=await request("POST",scalingRoot+"/inputs",engineer,{expected_change_no:scaleNo++,rule_id:scaleRule.id,code:"E2E-116-IN",
    source_kind:"equipment_property",parameter_id:null,equipment_property:"E2E-116-SRC",constant_value:null,unit_id:unit.id,conversion_version_id:null},201);
  assert.equal(legacyInput.change_no,scaleNo);
  const beforeLink=(await request("GET",scalingRoot,engineer,null,200)).inputs.find(i=>i.id===legacyInput.id);
  assert.equal(beforeLink.equipment_property_definition_id,null);
  const {rows:[engineerUser]}=await db.query("SELECT id FROM fabriek.gebruiker WHERE gebruikersnaam='mes.engineer'");
  async function openScaleSource(){
    const scaleRecipe=await openRecipe(scaleCode,1,"schaling",scaleNo);
    await scaleRecipe.locator("summary").filter({hasText:/^E2E-116-RULE wijzigen$/}).click();
    const summary=scaleRecipe.locator("summary").filter({hasText:/^E2E-116-IN · Eigenschap van het middel$/});
    await summary.click();
    return {scaleRecipe,details:summary.locator("..")};
  }
  let {scaleRecipe,details:inputDetails}=await openScaleSource();
  await inputDetails.getByText("Nog niet gekoppeld aan een eigenschap. Kies haar opnieuw bij Wijzigen.",{exact:true}).waitFor();
  await inputDetails.getByText("E2E-116-SRC · kg",{exact:true}).waitFor();
  await inputDetails.getByText("Geen omrekening",{exact:true}).waitFor();
  await inputDetails.getByText("Wijzigen",{exact:true}).click();
  const sourceForm=inputDetails.locator("form");
  assert.equal(await sourceForm.getByLabel("Code in de formule",{exact:true}).inputValue(),"E2E-116-IN");
  const propertySelect=sourceForm.getByLabel(/^Eigenschap van het middel/);
  assert.equal(await propertySelect.inputValue(),"","Geen impliciete voorselectie van een catalogusdefinitie");
  await sourceForm.getByText("Kies een eigenschap.",{exact:true}).waitFor();
  // A property in another unit must be refused in the UI without any request: no implicit conversion.
  const scaleMutations=[];
  const trackMutation=r=>{if(r.method()!=="GET"&&new URL(r.url()).pathname.startsWith(scalingRoot))scaleMutations.push(r.method()+" "+r.url());};
  page.on("request",trackMutation);
  await propertySelect.selectOption(gramProp.id);
  await sourceForm.getByText("Eenheid: g.",{exact:true}).waitFor();
  await sourceForm.getByRole("button",{name:"Opslaan",exact:true}).click();
  await scaleRecipe.getByText("Deze eigenschap heeft een andere eenheid. Er wordt niet vanzelf omgerekend; voeg zo nodig een nieuwe toe.",{exact:true}).waitFor();
  assert.deepEqual(scaleMutations,[],"Geweigerde eenheidswissel mag geen API-mutatie versturen");
  const afterRefusal=await request("GET",scalingRoot,engineer,null,200);
  assert.equal(afterRefusal.change_no,scaleNo);
  assert.equal(afterRefusal.inputs.find(i=>i.id===legacyInput.id).equipment_property_definition_id,null);
  // Explicit selection of the matching catalogue property (kg).
  await propertySelect.selectOption(scaleProp.id);
  await sourceForm.getByText("Eenheid: kg.",{exact:true}).waitFor();
  const linkedPath=scalingRoot+"/linked-equipment-inputs/"+legacyInput.id;
  const [linkResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="PATCH"&&new URL(r.url()).pathname===linkedPath),
    sourceForm.getByRole("button",{name:"Opslaan",exact:true}).click()
  ]);
  page.off("request",trackMutation);
  assert.equal(linkResponse.status(),200,await linkResponse.text());
  assert.deepEqual(scaleMutations,["PATCH "+BASIS+linkedPath],"Uitsluitend de persoonlijke gekoppelde route");
  const sentBody=JSON.parse(linkResponse.request().postData());
  assert.deepEqual(sentBody,{expected_change_no:scaleNo,rule_id:scaleRule.id,code:"E2E-116-IN",equipment_property_definition_id:scaleProp.id},"Strikte ID-body zonder eenheid");
  const linkResult=await linkResponse.json();
  assert.equal(linkResult.id,legacyInput.id);
  assert.equal(linkResult.change_no,++scaleNo);
  const afterLink=await request("GET",scalingRoot,engineer,null,200);
  assert.equal(afterLink.change_no,scaleNo);
  assert.equal(afterLink.inputs.length,1,"Geen nieuwe schaalinvoer naast de historische bron");
  const linkedInput=afterLink.inputs[0];
  assert.deepEqual(
    [linkedInput.id,linkedInput.rule_id,linkedInput.code,linkedInput.source_kind,linkedInput.equipment_property],
    [legacyInput.id,scaleRule.id,"E2E-116-IN","equipment_property","E2E-116-SRC"]
  );
  assert.equal(linkedInput.equipment_property_definition_id,scaleProp.id);
  assert.equal(linkedInput.unit_id,unit.id);
  assert.equal(linkedInput.conversion_version_id,null);
  const {rows:[audit]}=await db.query("SELECT count(*)::int AS n FROM fabriek.config_log WHERE tabel='recipe_scaling_input' AND record_id=$1 AND actie='UPDATE' AND actor_user_id=$2 AND actor_origin='personal'",[legacyInput.id,engineerUser.id]);
  assert.equal(audit.n,1,"Persoonlijke audit van de koppeling");
  ({scaleRecipe,details:inputDetails}=await openScaleSource());
  await inputDetails.getByText("Gekoppeld aan een eigenschap van het middel",{exact:true}).waitFor();
  await inputDetails.getByText("E2E-116-SRC · kg",{exact:true}).waitFor();
  await inputDetails.getByText("Wijzigen",{exact:true}).click();
  assert.equal(await inputDetails.locator("form").getByLabel(/^Eigenschap van het middel/).inputValue(),scaleProp.id);
  // Complex scaling remains blocked for formal release.
  const scaleValidation=await request("GET",scaleBase+"/release-validation",engineer,null,200);
  assert.equal(scaleValidation.change_no,scaleNo);
  assert.equal(scaleValidation.content_valid,false);
  assert.ok(scaleValidation.blockers.some(b=>b.code==="complex_scaling_unproven"&&b.record_id===scaleRule.id),JSON.stringify(scaleValidation.blockers));
  // W46-02-H: formule in gewone notatie met directe controle, opslaan als postfix en proefberekening via de server (0244).
  ({scaleRecipe}=await openScaleSource());
  const ruleDetails=scaleRecipe.locator("details").filter({has:page.locator("summary",{hasText:/^E2E-116-RULE wijzigen$/})}).first();
  const formulaField=ruleDetails.getByLabel("Formule voor E2E-116-RULE",{exact:true});
  const formulaFeedback=ruleDetails.locator(".formula-editor p.sub");
  await formulaField.fill("E2E-116-IN *");
  await ruleDetails.getByText("Na het laatste rekenteken ontbreekt een invoer.",{exact:true}).waitFor();
  assert.ok(await ruleDetails.getByRole("button",{name:"Formule opslaan",exact:true}).isDisabled(),"Onvolledige formule niet op te slaan");
  await formulaField.fill("2 * E2E-116-IN");
  assert.match(await formulaFeedback.innerText(),/vast getal voeg je eerst toe/);
  await formulaField.fill("(e2e-116-in");
  await ruleDetails.getByText("Er is een haakje niet gesloten.",{exact:true}).waitFor();
  await formulaField.fill("");
  await ruleDetails.getByRole("button",{name:/^E2E-116-IN \(/}).click();
  assert.equal(await formulaField.inputValue(),"E2E-116-IN");
  assert.match(await formulaFeedback.innerText(),/^Wordt opgeslagen als: E2E-116-IN in /);
  assert.ok(await ruleDetails.getByRole("button",{name:"Proefberekening",exact:true}).isDisabled(),"Proefberekening pas na opslaan");
  const savedExpression=page.waitForResponse(r=>r.url().endsWith("/rules/"+scaleRule.id+"/expression")&&r.request().method()==="PUT");
  await ruleDetails.getByRole("button",{name:"Formule opslaan",exact:true}).click();
  assert.equal((await savedExpression).status(),200);
  scaleNo++;
  const storedTokens=(await request("GET",scalingRoot,engineer,null,200)).expressions.find(e=>e.rule_id===scaleRule.id).tokens;
  assert.deepEqual(storedTokens,[{op:"input",id:legacyInput.id}],"Opgeslagen als dezelfde postfixreeks");
  await ruleDetails.getByText("Opgeslagen formule: E2E-116-IN",{exact:true}).waitFor();
  const trialResponse=page.waitForResponse(r=>r.url().endsWith("/rules/"+scaleRule.id+"/trial"));
  await ruleDetails.getByLabel(/^Geplande hoeveelheid/).fill("1000");
  await ruleDetails.getByRole("button",{name:"Proefberekening",exact:true}).click();
  const trialBody=await (await trialResponse).json();
  assert.equal(trialBody.status,"not_executable",JSON.stringify(trialBody));
  await ruleDetails.locator(".formula-trial .foutmelding").filter({hasText:/^Niet uit te rekenen: /}).waitFor();
  if(process.env.MES_SCREENSHOTS==="review"){mkdirSync("/tmp/shots-engineering",{recursive:true});await ruleDetails.screenshot({path:"/tmp/shots-engineering/formula-editor.png"});}
  // H4-T04/T05: presentatie met fictieve serverprojectie; de echte proef hierboven blijft ongewijzigd.
  const trialPath=url=>url.pathname.endsWith("/rules/"+scaleRule.id+"/trial");
  const duplicateInput={code:"BATCH",source_value:"1000.000",unit:"kg",si_value:"1000.000",source_kind:"batch_quantity"};
  const referenceInput={code:"REF",source_value:"1200.000",unit:"kg",si_value:"1200.000",source_kind:"constant"};
  await page.route(trialPath,route=>route.fulfill({json:{status:"ok",planned:"1000",reference:"1200",reference_unit:"kg",results:[
    {target_code:"FICTIEF-A",value:"0.1234567890123456789",output_unit:"kg",inputs:[duplicateInput,referenceInput,duplicateInput,referenceInput]},
    {target_code:"FICTIEF-B",value:"1.25",output_unit:"kg",inputs:[duplicateInput,referenceInput,duplicateInput,referenceInput]}
  ]}}));
  try{
    await ruleDetails.getByRole("button",{name:"Proefberekening",exact:true}).click();
    const evidence=ruleDetails.locator(".trial-evidence");
    await evidence.waitFor();
    assert.equal(await evidence.locator("tbody tr").count(),2,"Identieke invoerfeiten eenmaal, beide uitvoerdoelen behouden");
    assert.match(await evidence.innerText(),/0,1234567890123456789/,"Exacte decimaal zonder Number-afronding");
    assert.equal(await evidence.locator(".trial-output").count(),2);
    await ruleDetails.getByLabel(/^Geplande hoeveelheid/).fill("800");
    await evidence.waitFor({state:"detached"});
    assert.equal(await evidence.count(),0,"Verouderde proefuitkomst verdwijnt na wijziging hoeveelheid");
  }finally{await page.unroute(trialPath);}
  assert.equal((await db.query("SELECT count(*)::int AS n FROM fabriek.control_recipe_calculation WHERE rule_id=$1",[scaleRule.id])).rows[0].n,0,"Proefberekening schrijft niets");
  await request("DELETE",scalingRoot+"/rules/"+scaleRule.id+"/expression?expected_change_no="+scaleNo,engineer,null,200);
  scaleNo++;
  // Return to the independent review identity for the existing formal workflow.
  await login("mes.eng.approver");

  await editRecipe("/requirements/lot-rules",{nominal_batch_count:6,deviation_approval_required:true});
  // D185: elk meetveld van de gekoppelde stap krijgt een bewuste keuze; zonder keuze blokkeert de vrijgave.
  const limitState=await request("GET",releaseBase+"/execution-bindings",engineer,null,200);
  const openLimits=limitState.field_limits.filter(x=>x.state==="missing");
  const beforeLimits=await request("GET",releaseBase+"/release-validation",engineer,null,200);
  assert.equal(beforeLimits.blockers.filter(b=>b.code==="field_limit_missing").length,openLimits.length);
  assert.ok(openLimits.length>0);
  for(const x of openLimits){
    const symbol=limitState.fields.find(f=>f.id===x.veld_id).eenheid;
    if(symbol)await db.query(`WITH k AS (INSERT INTO fabriek.quantity_kind(dimension_id,code,name,value_semantics)
        SELECT (SELECT id FROM fabriek.quantity_dimension LIMIT 1),'E2E-D185-'||$1::text,'Fictief','ratio' WHERE NOT EXISTS (SELECT 1 FROM fabriek.measurement_unit WHERE symbol=$1::text) RETURNING id)
      INSERT INTO fabriek.measurement_unit(quantity_kind_id,code,symbol,name) SELECT id,'E2E-D185-'||$1::text,$1::text,'Fictief' FROM k`,[symbol]);
    await request("PUT",releaseBase+"/field-limits",engineer,{expected_change_no:changeNo++,procedural_element_id:x.procedural_element_id,veld_id:x.veld_id,choice:"none",reason:"Fictief: ter informatie"},200);
  }
  const releaseMoc=await editRecipe("/moc",{
    baseline_version_id:null,reason:"Fictieve receptwijziging",impact_description:"Fictieve impact"
  });
  await editRecipe("/moc/impacts",{request_id:releaseMoc.id,area:"formula",explanation:"Fictieve formule-impact"});

  const draftValidation=await request("GET",releaseBase+"/release-validation",engineer,null,200);
  assert.equal(draftValidation.change_no,changeNo);
  assert.equal(draftValidation.content_valid,true);
  assert.deepEqual(draftValidation.blockers,[]);

  const submitRound=()=>request("POST",releaseBase+"/reviews",engineer,{
    expected_change_no:changeNo,expected_baseline_change_no:null,password:"demo"
  },201);
  const decide=(round,token,domain,decision)=>request("POST","/recipes/reviews/"+round.round_id+"/decisions",token,{
    expected_change_no:changeNo,domain,decision,reason:"Fictief onafhankelijk besluit",password:"demo"
  },201);
  const rejected=await submitRound();
  await decide(rejected,qa,"quality","reject");
  const accepted=await submitRound();
  assert.notEqual(accepted.round_id,rejected.round_id);
  for(const [token,domain] of [[approver,"engineering"],[production,"production"],[qa,"quality"]]){
    await decide(accepted,token,domain,"approve");
  }

  const acceptedDossier="/recipes/reviews/"+accepted.round_id;
  const beforeRelease=await request("GET",acceptedDossier,approver,null,200);
  assert.equal(beforeRelease.lifecycle_status,"approved");
  assert.deepEqual(beforeRelease.decisions.map(d=>d.domain).sort(),["engineering","production","quality"]);
  assert.equal(new Set(beforeRelease.decisions.map(d=>d.reviewer_id)).size,3);
  const approvals=Object.fromEntries(beforeRelease.decisions.map(d=>[d.domain,d.reviewer_id]));
  assert.ok(!Object.values(approvals).includes(beforeRelease.round.created_by));

  const oldReleaseRound=await openRound(code,1);
  await oldReleaseRound.locator(".dossier-status").getByText(/^Afgewezen door Kwaliteit/).waitFor();
  assert.equal(await oldReleaseRound.getByRole("button",{name:"Recept vrijgeven"}).count(),0);
  const releaseRound=await openRound(code,2);
  await releaseRound.getByLabel("Vanaf wanneer").selectOption("now");
  const releaseReason="Fictief formeel vrijgavebesluit in de interface";
  async function confirmDecision(label,path,reason){
    const form=releaseRound.locator("form").filter({has:page.getByRole("button",{name:label,exact:true})});
    await form.getByLabel("Reden",{exact:true}).fill(reason);
    await form.getByLabel("Ik weet het zeker").check();
    await form.getByLabel("Je wachtwoord (bevestiging)",{exact:true}).fill("demo");
    const [response]=await Promise.all([
      page.waitForResponse(r=>r.request().method()==="POST"&&new URL(r.url()).pathname===path),
      form.getByRole("button",{name:label,exact:true}).click()
    ]);
    assert.equal(response.status(),201,await response.text());
    return response.json();
  }
  const release=await confirmDecision("Recept vrijgeven",releaseBase+"/releases",releaseReason);
  assert.equal(release.status,"released");
  await releaseRound.getByText(/^Vrijgegeven door mes\.eng\.approver op /).waitFor();
  await releaseRound.getByText("Technische gegevens",{exact:true}).click();
  await releaseRound.getByText("Vrijgave-ID: "+release.release_id,{exact:true}).waitFor();
  assert.equal(await releaseRound.getByRole("button",{name:"Recept vrijgeven"}).count(),0);
  const persisted=await request("GET",acceptedDossier,approver,null,200);
  assert.equal(persisted.round.snapshot_text,beforeRelease.round.snapshot_text);
  assert.deepEqual(
    [persisted.round.id,persisted.round.recipe_version_id,persisted.round.round_no,persisted.round.change_no],
    [accepted.round_id,version.id,2,changeNo]
  );
  assert.deepEqual(
    [persisted.release.id,persisted.release.master_recipe_id,persisted.release.recipe_version_id,
      persisted.release.round_id,persisted.release.released_by,persisted.release.reason],
    [release.release_id,recipeId,version.id,accepted.round_id,approvals.engineering,releaseReason]
  );
  assert.ok(Number.isFinite(Date.parse(persisted.release.released_at)));
  assert.equal(persisted.release.effective_from,persisted.release.released_at);
  const historicalRelease=await request("GET","/recipes/reviews/"+rejected.round_id,approver,null,200);
  assert.equal(historicalRelease.is_current,false);
  assert.equal(historicalRelease.release,null);

  await login("mes.engineer");
  const publishedRecipe=await openRecipe(code);
  await publishedRecipe.locator(".fact-line").getByText("Vrijgegeven",{exact:true}).waitFor();
  // W46-02-I: een vrijgegeven revisie kopiëren als nieuwe conceptrevisie; de kopie toont haar herkomst.
  await publishedRecipe.getByRole("button",{name:"Kopiëren om te wijzigen",exact:true}).click();
  await page.getByRole("dialog").getByLabel("Naam",{exact:true}).fill("Fictieve kopie");
  await page.getByRole("dialog").getByRole("button",{name:"Kopie maken",exact:true}).click();
  await page.getByRole("heading",{name:code+" · revisie 2",exact:true}).waitFor();
  await publishedRecipe.locator(".recipe-technical summary").click();
  await publishedRecipe.getByText(new RegExp("^Kopie van "+code+" revisie 1 \\(wijzigingsteller \\d+\\)$")).waitFor();
  const {rows:copied}=await db.query(`SELECT v.lifecycle_status,o.source_version_id FROM fabriek.master_recipe_version v
    JOIN fabriek.recipe_duplication_origin o ON o.recipe_version_id=v.id WHERE v.master_recipe_id=$1 AND v.revision=2`,[recipeId]);
  assert.deepEqual(copied,[{lifecycle_status:"draft",source_version_id:version.id}],"Kopie is een concept met herkomst");

  await login("mes.quality.approver");
  // Bevinding 12 (0257): wie ronde 1 afwees, ziet dat daar nog steeds, ook nu ronde 2 is vrijgegeven.
  await openRound(code,1);
  await releaseRound.locator(".dossier-status").getByText(/^Afgewezen door Kwaliteit, opnieuw ingediend als ronde 2$/).waitFor();
  await openRound(code,2);
  const withdrawalReason="Fictieve formele intrekking in de interface";
  await releaseRound.locator("summary").filter({hasText:/^Recept intrekken$/}).click();
  const withdrawn=await confirmDecision("Recept intrekken","/recipes/releases/"+release.release_id+"/withdrawals",withdrawalReason);
  assert.equal(withdrawn.status,"withdrawn");
  await releaseRound.locator(".dossier-status").getByText("Ingetrokken",{exact:true}).waitFor();
  await releaseRound.getByText(/^Ingetrokken door mes\.quality\.approver op /).waitFor();
  await releaseRound.getByText("Technische gegevens",{exact:true}).click();
  await releaseRound.getByText("Intrekkings-ID: "+withdrawn.withdrawal_id,{exact:true}).waitFor();
  assert.equal(await releaseRound.getByRole("button",{name:"Recept intrekken"}).count(),0);
  const finalDossier=await request("GET",acceptedDossier,qa,null,200);
  assert.deepEqual(finalDossier.release,persisted.release);
  assert.deepEqual(
    [finalDossier.withdrawal.id,finalDossier.withdrawal.release_id,finalDossier.withdrawal.withdrawn_by,finalDossier.withdrawal.reason],
    [withdrawn.withdrawal_id,release.release_id,approvals.quality,withdrawalReason]
  );
  console.log("Positieve MBR-vrijgave en intrekking via Process Engineering geslaagd.");

  await login(scopedName);
  await route("recepten","Master Recipes");
  await page.locator("#recipe-product").waitFor();
  const allowed=await page.locator("#recipe-product option").evaluateAll(options=>options.map(o=>o.value).filter(Boolean));
  assert.deepEqual(allowed,[product.id]);
  await page.goto(BASIS+"/portaal/#/engineering/materialen");
  await page.waitForURL(u=>u.hash==="#/engineering");
  await page.getByRole("heading",{name:"Process Engineering",exact:true}).waitFor();
  assert.equal(await page.getByRole("heading",{name:"Materialen",exact:true}).count(),0);
  // Direct URL must not expose unauthorized screens after identity change.
  for(const naam of ["mes.operator","mes.system"]){
    await login(naam);
    assert.equal(await page.locator(".starttegel-engineering").count(),0);
    await page.goto(BASIS+"/portaal/#/engineering/beoordelingen");
    await page.waitForURL(u=>u.hash==="#/" || u.pathname.startsWith("/invoer/"));
    await page.waitForFunction(()=>location.pathname.startsWith("/invoer/") || !!document.querySelector("main h1")?.textContent?.startsWith("Welkom,"));
    assert.equal(await page.getByRole("heading",{name:"Receptbeoordelingen",exact:true}).count(),0);
    assert.equal(await page.getByText(/E2E-PE · revisie/).count(),0);
  }
  // Login on an already active start hash (#/) must still open the start page (no hashchange).
  await page.goto(BASIS+"/portaal/#/");
  await page.evaluate(()=>localStorage.clear());
  await page.reload();
  await page.getByRole("button",{name:"Inloggen",exact:true}).waitFor();
  assert.equal(new URL(page.url()).hash,"#/");
  await page.getByLabel("Gebruikersnaam").fill("mes.engineer");
  await page.getByLabel("Wachtwoord",{exact:true}).fill("demo");
  await page.getByRole("button",{name:"Inloggen",exact:true}).click();
  await page.locator(".starttegel-engineering").waitFor();
  assert.deepEqual(errors,[],"Browserfouten");
  console.log("Process Engineering: functionele schermregressies geslaagd.");
} catch(e) {
  console.error("Process Engineering schermtest:",e.message);
  if(browser) {
    console.error("Actuele route:",pageForDiagnostics?.url());
    console.error("Schermtekst:",await pageForDiagnostics?.locator("main").innerText({timeout:2000}).catch(()=>"(niet beschikbaar)"));
  }
  throw e;
} finally {
  if(browser)await browser.close();
  await db.end().catch(()=>{});
  await stopTestApi(api);
}

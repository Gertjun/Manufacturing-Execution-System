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
  const available=await request("GET","/recipes/products",engineer,null,200);
  assert.ok(available.some(p=>p.id===product.id&&p.can_edit),"PRD-A moet beschikbaar zijn voor de persoonlijke engineering-identiteit");
  await login("mes.engineer");
  await page.locator(".starttegel-engineering").waitFor();
  await route("materialen","Materiaalstamgegevens");
  await route("eenheden","Eenhedencatalogus");
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  const create=page.locator("section.blok").filter({has:page.getByRole("heading",{name:"Nieuwe Master Recipe",exact:true})});
  await create.getByText("Recept aanmaken",{exact:true}).click();
  await create.getByLabel("Receptcode").fill("E2E-PE");
  await create.getByLabel("Naam",{exact:true}).fill("Fictief schermrecept");
  await create.getByRole("button",{name:"Opslaan",exact:true}).click();
  const recipe=page.locator("section.blok").filter({has:page.getByRole("heading",{name:"E2E-PE",exact:true})});
  await recipe.getByText("Revisie 1 — Fictief schermrecept · Concept",{exact:true}).click();
  await recipe.getByText("Conceptheader wijzigen",{exact:true}).click();
  const edit=recipe.locator("summary").filter({hasText:/^Conceptheader wijzigen$/}).locator("..").locator("form");
  await edit.getByLabel("Naam",{exact:true}).fill("Fictief gewijzigd");
  await edit.getByRole("button",{name:"Opslaan",exact:true}).click();
  await recipe.getByText("Revisie 1 — Fictief gewijzigd · Concept",{exact:true}).waitFor();
  assert.equal(await recipe.locator("details.engineering-revisie").evaluate(el=>el.open),true,"Revisie blijft open na opslaan");
  const zoek=page.getByRole("searchbox",{name:"Zoek Master Recipes"});
  await zoek.fill("geen-match-W46");
  await recipe.waitFor({state:"hidden"});
  await zoek.fill("Fictief gewijzigd");
  await recipe.waitFor({state:"visible"});
  await zoek.fill("");
  assert.equal(await recipe.locator("details.engineering-revisie").evaluate(el=>el.open),true);

  const {rows:[v]}=await db.query("SELECT v.id,v.change_no,v.lifecycle_status FROM fabriek.master_recipe_version v JOIN fabriek.master_recipe m ON m.id=v.master_recipe_id WHERE m.code='E2E-PE' AND m.product_id=$1",[product.id]);
  assert.equal(v.change_no,1);
  assert.equal(v.lifecycle_status,"draft");
  // Prepare review evidence through the real personal API, not privileged table writes.
  const base="/recipes/versions/"+v.id;
  const moc=await request("POST",base+"/moc",engineer,{expected_change_no:1,baseline_version_id:null,reason:"Fictieve invoer",impact_description:"Fictieve impact"},201);
  await request("POST",base+"/moc/impacts",engineer,{expected_change_no:2,request_id:moc.id,area:"header",explanation:"Fictieve impact"},201);
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await recipe.getByText("Revisie 1 — Fictief gewijzigd · Concept",{exact:true}).click();
  await recipe.getByRole("button",{name:"MOC laden / vernieuwen"}).click();
  await recipe.getByRole("button",{name:"Conceptvalidatie laden / vernieuwen"}).click();
  await recipe.getByText("Inhoudelijke vrijgave geblokkeerd.",{exact:true}).waitFor();
  await recipe.getByText("Referentieformule ontbreekt",{exact:true}).waitFor();
  // W46-02-H: vanuit een vrijgaveblokkade direct naar het juiste onderdeel; de receptinhoud wordt zo nodig geladen.
  // W07-UX09: de blokkade noemt het probleem in gewone woorden; code en record-ID staan alleen ingeklapt.
  const formulaBlocker=recipe.locator(".release-blocker[data-blocker-code='missing_formula']");
  await formulaBlocker.getByText("Referentieformule ontbreekt",{exact:true}).waitFor();
  assert.equal(await recipe.getByText(/^missing_formula · /).first().isVisible(),false,"Technische code staat niet open in beeld");
  await formulaBlocker.getByRole("button",{name:"Naar het onderdeel",exact:true}).click();
  const formulaSection=recipe.locator("details.content-section[data-record-key='section:formule']");
  await formulaSection.waitFor();
  // #161: wachten tot het onderdeel echt open is (het bestaat al voordat de receptinhoud geladen en geopend is).
  await recipe.locator("details.content-section[data-record-key='section:formule'][open]").waitFor({timeout:10000});
  assert.ok(await formulaSection.evaluate(d=>d.open),"Onderdeel Formule en materialen geopend vanuit de blokkade");
  // G-161-B5 R06: geladen inhoud buiten de summary (de kop "Referentieformule" en de lege-toestand bij een ontbrekende formule).
  await formulaSection.getByRole("heading",{name:"Referentieformule",exact:true}).waitFor({timeout:10000});
  assert.ok(await formulaSection.getByText("Nog geen referentieformule.",{exact:true}).isVisible(),"Onderdeel Formule en materialen toont geladen inhoud");
  await recipe.getByRole("button",{name:"Vergelijking en matrix laden / vernieuwen"}).click();
  await recipe.getByText(/Beoordeel technische uitvoerbaarheid/).waitFor();
  await recipe.getByText(/Beoordeel praktische uitvoerbaarheid/).waitFor();
  await recipe.getByText(/Beoordeel productspecificaties/).waitFor();
  assert.equal(await recipe.getByRole("button",{name:"Formeel indienen",exact:true}).count(),1,"Conceptpreflight is geen nieuwe indieningspoort");
  const submission={expected_change_no:3,expected_baseline_change_no:null,password:"demo"};
  const first=await request("POST",base+"/reviews",engineer,submission,201);
  const firstPath="/recipes/reviews/"+first.round_id+"/decisions";
  await request("POST",firstPath,qa,{expected_change_no:3,domain:"quality",decision:"reject",reason:"Fictieve afwijzing",password:"demo"},201);
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await recipe.getByText("Revisie 1 — Fictief gewijzigd · Concept",{exact:true}).click();
  await recipe.locator(".recipe-review-summary").getByText("Kwaliteit: Fictieve afwijzing",{exact:true}).waitFor();
  const second=await request("POST",base+"/reviews",engineer,submission,201);
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await recipe.getByText("Revisie 1 — Fictief gewijzigd · Ter beoordeling",{exact:true}).click();
  await recipe.getByText("Deze revisie is niet wijzigbaar.",{exact:true}).waitFor();
  const latestReview=recipe.locator(".recipe-review-summary");
  await latestReview.getByText(/Laatste beoordelingsronde 2.*Aan de beurt:/).waitFor();
  assert.ok((await latestReview.innerText()).includes("Geen persoonlijke beoordelingsactie beschikbaar"),"Indiener ziet geen persoonlijke beoordelingstaak");
  assert.ok(!(await latestReview.innerText()).includes("Fictieve afwijzing"),"Afwijzing vorige ronde niet als actuele reden hergebruikt");
  assert.equal(await recipe.getByText("Conceptheader wijzigen",{exact:true}).count(),0);
  await login("mes.eng.approver");
  await route("beoordelingen","Receptbeoordelingen");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  const rounds=page.locator("section.blok").filter({has:page.getByRole("heading",{name:/^E2E-PE · revisie 1/})});
  const historical=rounds.filter({has:page.locator("p.sub",{hasText:/· ronde 1$/})});
  const current=rounds.filter({has:page.locator("p.sub",{hasText:/· ronde 2$/})});
  await historical.getByRole("button",{name:"Vastgezet dossier laden / vernieuwen"}).click();
  await historical.getByText(/historische ronde, niet meer actueel/).waitFor();
  // W07-UX09/10/11: status bovenaan met namen, matrix, besluitenhistorie en leesbare vastgezette inhoud.
  await historical.locator(".dossier-status").getByText(/^Ronde 1 · ingediend door mes\.engineer op \d+ \w+\.? \d{4}/).waitFor();
  await historical.locator(".decision-history").getByRole("cell",{name:"Fictieve afwijzing",exact:true}).waitFor();
  assert.equal(await historical.locator(".review-matrix tbody tr").filter({hasText:"Kwaliteit"}).locator("td").nth(1).innerText(),"Afgewezen");
  await historical.getByText("Vastgezette receptinhoud",{exact:true}).click();
  await historical.locator(".snapshot-overview").getByText("Kop",{exact:true}).waitFor();
  const dossierText=await historical.locator(".dossier-status, .review-matrix, .decision-history").allInnerTexts();
  assert.ok(!dossierText.join(" ").match(/[0-9a-f]{8}-[0-9a-f]{4}-/),"Geen interne ID's in status, matrix of historie: "+dossierText.join(" | "));
  assert.equal(await historical.getByRole("button",{name:"Beoordeling bevestigen"}).count(),0);
  await current.locator(".review-task-summary").getByText(/Jouw beoordelingsactie: Engineering/).waitFor();
  await current.getByRole("button",{name:"Vastgezet dossier laden / vernieuwen"}).click();
  await current.getByLabel("Beoordelingsdomein").selectOption("engineering");
  await current.getByLabel("Besluit",{exact:true}).selectOption("approve");
  await current.getByLabel("Onderbouwing",{exact:true}).fill("Fictieve onafhankelijke beoordeling");
  await current.getByLabel("Ik heb het vastgezette dossier beoordeeld").check();
  await current.getByLabel("Persoonlijk wachtwoord").fill("demo");
  await current.getByRole("button",{name:"Beoordeling bevestigen"}).click();
  await current.getByText(/Goedgekeurd: Engineering/).waitFor();
  assert.equal(await current.getByRole("button",{name:"Formele vrijgave bevestigen"}).count(),0);
  // Complete the remaining independent domains through the real API.
  for(const [token,domain] of [[production,"production"],[qa,"quality"]]) {
    await request("POST","/recipes/reviews/"+second.round_id+"/decisions",token,{expected_change_no:3,domain,decision:"approve",reason:"Fictieve goedkeuring",password:"demo"},201);
  }
  await page.getByRole("button",{name:"Vernieuwen",exact:true}).click();
  await current.getByText(/Goedgekeurd · ronde 2/).waitFor();
  await current.getByRole("button",{name:"Vastgezet dossier laden / vernieuwen"}).click();
  await current.getByRole("button",{name:"Vrijgavevalidatie laden / vernieuwen"}).click();
  await current.getByText("Inhoudelijke vrijgave geblokkeerd.",{exact:true}).waitFor();
  await current.getByText("Referentieformule ontbreekt",{exact:true}).waitFor();
  assert.equal(await current.getByRole("button",{name:"Formele vrijgave bevestigen"}).count(),0);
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
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  const linkedRecipe=page.locator("section.blok").filter({has:page.getByRole("heading",{name:code,exact:true})});
  await linkedRecipe.getByText(`Revisie 1 — ${releasedName} · Concept`,{exact:true}).click();
  await linkedRecipe.getByRole("button",{name:"Receptinhoud laden / vernieuwen",exact:true}).click();
  await linkedRecipe.getByRole("button",{name:/openklappen$/}).click(); // W46-02-H: secties zijn standaard ingeklapt
  await linkedRecipe.getByText("Wijzigingsteller: "+changeNo+" · Concept",{exact:true}).waitFor();
  // Select the actual record summary, not an ancestor details container.
  const eqSummary=linkedRecipe.locator("summary").filter({hasText:/^E2E-116-EQ — E2E-116-CLASS$/});
  await eqSummary.click();
  const eqDetails=eqSummary.locator("..");
  await eqDetails.getByText("Historische, ongekoppelde middelklasse; expliciete koppeling vereist.",{exact:true}).waitFor();
  await eqDetails.getByText("Equipmentvereiste wijzigen",{exact:true}).click();
  const eqForm=eqDetails.locator("form");
  assert.equal(await eqForm.getByLabel(/^Equipmentklasse/).inputValue(),"");
  await eqForm.getByLabel(/^Equipmentklasse/).selectOption(cls.id);
  await eqForm.getByLabel(/^Capaciteitseigenschap/).selectOption(prop.id);
  await eqForm.getByText("Cataloguseenheid: kg",{exact:true}).waitFor();
  const [eqResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="PATCH"&&new URL(r.url()).pathname===releaseBase+"/requirements/linked-equipment-requirements/"+legacyEq.id),
    eqForm.getByRole("button",{name:"Opslaan",exact:true}).click()
  ]);
  assert.equal(eqResponse.status(),200,await eqResponse.text());
  changeNo++;
  await linkedRecipe.getByText("Wijzigingsteller: "+changeNo+" · Concept",{exact:true}).waitFor();
  assert.equal(await linkedRecipe.locator("details.engineering-revisie").evaluate(el=>el.open),true,"Revisie en geladen inhoud blijven beschikbaar");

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
  // Na het opslaan tekent het scherm de receptenlijst opnieuw: revisie opnieuw openen en inhoud laden.
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await linkedRecipe.getByText(`Revisie 1 — ${releasedName} · Concept`,{exact:true}).click();
  await linkedRecipe.getByRole("button",{name:"Receptinhoud laden / vernieuwen",exact:true}).click();
  await linkedRecipe.getByRole("button",{name:/openklappen$/}).click(); // W46-02-H: secties zijn standaard ingeklapt
  await linkedRecipe.getByText("Wijzigingsteller: "+changeNo+" · Concept",{exact:true}).waitFor();
  await linkedRecipe.getByRole("button",{name:"Procedure laden / vernieuwen",exact:true}).click();
  const procedureSection=linkedRecipe.locator("section.engineering-paneel").filter({has:page.getByRole("heading",{name:"Procedure en afhankelijkheden",exact:true})});
  // #161: the inner locator of `has` is relative to each details element, so it must not start at procedureSection.
  const phaseBranch=procedureSection.locator("details.procedure-branch").filter({has:page.locator("summary").filter({hasText:/^Phase · /})}).last();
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
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await linkedRecipe.getByText(`Revisie 1 — ${releasedName} · Concept`,{exact:true}).click();
  await linkedRecipe.getByRole("button",{name:"Receptinhoud laden / vernieuwen",exact:true}).click();
  await linkedRecipe.getByRole("button",{name:/openklappen$/}).click(); // W46-02-H: secties zijn standaard ingeklapt
  await linkedRecipe.getByRole("button",{name:"Procedure laden / vernieuwen",exact:true}).click();
  // #161: phases are collapsed by default (f809847); the binding is present inside the closed phase.
  await procedureSection.getByText("PHASE → "+routeStep.code,{exact:false}).first().waitFor({state:"attached"});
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
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await linkedRecipe.getByText(`Revisie 1 — ${releasedName} · Concept`,{exact:true}).click();
  await linkedRecipe.getByRole("button",{name:"Receptinhoud laden / vernieuwen",exact:true}).click();
  await linkedRecipe.getByRole("button",{name:/openklappen$/}).click(); // W46-02-H: secties zijn standaard ingeklapt
  await linkedRecipe.getByText("Wijzigingsteller: "+changeNo+" · Concept",{exact:true}).waitFor();
  await linkedRecipe.getByText("E2E-149-I: niet aanpasbaar",{exact:true}).waitFor();
  if(process.env.MES_SCREENSHOTS==="review"){ // W46-02-H: overzicht en secties ter beoordeling, geen synchronisatiebewijs
    mkdirSync("/tmp/shots-engineering",{recursive:true});
    await linkedRecipe.locator(".content-overview").screenshot({path:"/tmp/shots-engineering/content-overview.png"});
    await linkedRecipe.locator("details.content-section[data-record-key='section:parameters']").screenshot({path:"/tmp/shots-engineering/content-parameters.png"});
  }
  // W46-02: zonder categorie geen invoer; grenssoort expliciet zichtbaar.
  const parSummary=linkedRecipe.locator("summary").filter({hasText:/^E2E-149-DRUK — Druk( · |$)/});
  await parSummary.click();
  const parDetails=parSummary.locator("..");
  const limitSummary=parDetails.locator("summary").filter({hasText:/^Voorwaarde toevoegen$/});
  await limitSummary.click();
  const limitForm=limitSummary.locator("..").locator("form");
  assert.equal(await limitForm.getByLabel("Doelwaarde",{exact:true}).isEnabled(),false);
  assert.equal(await limitForm.getByLabel("Ondergrens",{exact:true}).isEnabled(),false);
  assert.equal(await limitForm.getByLabel("Bovengrens",{exact:true}).isEnabled(),false);
  await limitForm.getByText("Kies eerst een categorie; daarna worden de toepasselijke invoervelden beschikbaar.",{exact:true}).waitFor();
  await limitForm.locator("select").first().selectOption("process_limit");
  assert.equal(await limitForm.getByLabel("Procesgrens — ondergrens",{exact:true}).isEnabled(),true);
  assert.equal(await limitForm.getByLabel("Procesgrens — bovengrens",{exact:true}).isEnabled(),true);
  assert.equal(await limitForm.getByLabel("Doelwaarde",{exact:true}).isEnabled(),false);
  await limitForm.getByText("Procesgrenzen: toegestane proceswaarden, niet de statistische regelgrenzen.",{exact:true}).waitFor();
  await limitForm.locator("select").first().selectOption("specification_limit");
  await limitForm.getByLabel("Specificatiegrens — ondergrens",{exact:true}).waitFor();
  await limitSummary.click();
  await parSummary.click();
  const [adjResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="PUT"&&new URL(r.url()).pathname===releaseBase+"/execution-options/instructions/"+optIns.id),
    linkedRecipe.getByRole("button",{name:"Aanpasbaar maken",exact:true}).click()
  ]);
  assert.equal(adjResponse.status(),200,await adjResponse.text());
  changeNo++;
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await linkedRecipe.getByText(`Revisie 1 — ${releasedName} · Concept`,{exact:true}).click();
  await linkedRecipe.getByRole("button",{name:"Receptinhoud laden / vernieuwen",exact:true}).click();
  await linkedRecipe.getByRole("button",{name:/openklappen$/}).click(); // W46-02-H: secties zijn standaard ingeklapt
  await linkedRecipe.getByText("E2E-149-I: aanpasbaar na start door de Shift Supervisor",{exact:true}).waitFor();
  const optSummary=linkedRecipe.locator("summary").filter({hasText:/^Nieuwe uitvoeringskeuze$/});
  await optSummary.click();
  const optForm=optSummary.locator("..").locator("form");
  await optForm.getByLabel(/^Parameter/).selectOption(optPar.id);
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
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  const w46LinkCard=page.locator("section.blok").filter({has:page.getByRole("heading",{name:"E2E-W46-LINK",exact:true})});
  await w46LinkCard.getByText("Revisie 1 — Fictieve veldkoppeling · Concept",{exact:true}).click();
  await w46LinkCard.getByRole("button",{name:"Receptinhoud laden / vernieuwen",exact:true}).click();
  await w46LinkCard.getByRole("button",{name:/openklappen$/}).click(); // W46-02-H: secties zijn standaard ingeklapt
  const w46LinkParSummary=w46LinkCard.locator("summary").filter({hasText:/^W46-KG — Massa( · |$)/});
  await w46LinkParSummary.click();
  const w46LinkParDetails=w46LinkParSummary.locator("..");
  const w46LinkSummary=w46LinkParDetails.locator("summary").filter({hasText:/^Parameter koppelen aan invoerveld$/});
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
  await w46LinkParDetails.getByText("W46-KG → "+w46LinkField.code,{exact:false}).waitFor();
  assert.equal(await w46LinkParDetails.evaluate(el=>el.open),true);
  const w46LinkRead=await request("GET",w46LinkBase+"/execution-bindings",engineer,null,200);
  assert.equal(w46LinkRead.change_no,w46LinkNo+1);
  assert.deepEqual(w46LinkRead.parameter_bindings.map(b=>[b.parameter_id,b.veld_id]),[[w46LinkParam.id,w46LinkField.id]]);
  // #142 (D127): SI-factor vastleggen via het scherm.
  await route("eenheden","Eenhedencatalogus");
  const kgUnit=unit;
  const siBlok=page.locator("section.blok").filter({has:page.getByRole("heading",{name:"SI-factoren voor receptberekeningen",exact:true})});
  const siSummary=siBlok.locator("summary").filter({hasText:/^SI-factor vastleggen$/});
  await siSummary.click();
  const siForm=siSummary.locator("..").locator("form");
  await siForm.getByLabel(/^Eenheid/).selectOption(kgUnit.id);
  await siForm.getByLabel("Bron / onderbouwing").fill("Fictief: SI-eenheid");
  const [siResponse]=await Promise.all([
    page.waitForResponse(r=>r.request().method()==="POST"&&new URL(r.url()).pathname==="/units/units/"+kgUnit.id+"/coherent-factor"),
    siForm.getByRole("button",{name:"SI-factor opslaan",exact:true}).click()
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
    await route("recepten","Master Recipes");
    await page.getByLabel("Product",{exact:true}).selectOption(product.id);
    const scaleRecipe=page.locator("section.blok").filter({has:page.getByRole("heading",{name:scaleCode,exact:true})});
    await scaleRecipe.getByText(`Revisie 1 — ${scaleName} · Concept`,{exact:true}).click();
    await scaleRecipe.getByRole("button",{name:"Receptinhoud laden / vernieuwen",exact:true}).click();
    await scaleRecipe.getByRole("button",{name:/openklappen$/}).click(); // W46-02-H: secties zijn standaard ingeklapt
    await scaleRecipe.getByText("Wijzigingsteller: "+scaleNo+" · Concept",{exact:true}).waitFor();
    await scaleRecipe.locator("summary").filter({hasText:/^E2E-116-RULE — Equipmentafhankelijk$/}).click();
    const summary=scaleRecipe.locator("summary").filter({hasText:/^E2E-116-IN · Equipmenteigenschap$/});
    await summary.click();
    return {scaleRecipe,details:summary.locator("..")};
  }
  let {scaleRecipe,details:inputDetails}=await openScaleSource();
  await inputDetails.getByText("Historische, ongekoppelde schaalbron; expliciete koppeling vereist.",{exact:true}).waitFor();
  await inputDetails.getByText("E2E-116-SRC · kg",{exact:true}).waitFor();
  await inputDetails.getByText("Geen conversie",{exact:true}).waitFor();
  await inputDetails.getByText("Equipmentschaalbron koppelen of wijzigen",{exact:true}).click();
  const sourceForm=inputDetails.locator("form");
  assert.equal(await sourceForm.getByLabel("Code invoer",{exact:true}).inputValue(),"E2E-116-IN");
  const propertySelect=sourceForm.getByLabel(/^Equipmenteigenschap/);
  assert.equal(await propertySelect.inputValue(),"","Geen impliciete voorselectie van een catalogusdefinitie");
  await sourceForm.getByText("Kies expliciet een middeleneigenschap.",{exact:true}).waitFor();
  // A property in another unit must be refused in the UI without any request: no implicit conversion.
  const scaleMutations=[];
  const trackMutation=r=>{if(r.method()!=="GET"&&new URL(r.url()).pathname.startsWith(scalingRoot))scaleMutations.push(r.method()+" "+r.url());};
  page.on("request",trackMutation);
  await propertySelect.selectOption(gramProp.id);
  await sourceForm.getByText("Cataloguseenheid: g — geen conversie.",{exact:true}).waitFor();
  await sourceForm.getByRole("button",{name:"Opslaan",exact:true}).click();
  await scaleRecipe.getByText("De bestaande schaalbron heeft een andere eenheid. Geen automatische omzetting; maak zo nodig een nieuwe invoer.",{exact:true}).waitFor();
  assert.deepEqual(scaleMutations,[],"Geweigerde eenheidswissel mag geen API-mutatie versturen");
  const afterRefusal=await request("GET",scalingRoot,engineer,null,200);
  assert.equal(afterRefusal.change_no,scaleNo);
  assert.equal(afterRefusal.inputs.find(i=>i.id===legacyInput.id).equipment_property_definition_id,null);
  // Explicit selection of the matching catalogue property (kg).
  await propertySelect.selectOption(scaleProp.id);
  await sourceForm.getByText("Cataloguseenheid: kg — geen conversie.",{exact:true}).waitFor();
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
  await inputDetails.getByText("Catalogusgebonden schaalbron",{exact:true}).waitFor();
  await inputDetails.getByText("E2E-116-SRC · kg",{exact:true}).waitFor();
  await inputDetails.getByText("Equipmentschaalbron koppelen of wijzigen",{exact:true}).click();
  assert.equal(await inputDetails.locator("form").getByLabel(/^Equipmenteigenschap/).inputValue(),scaleProp.id);
  // Complex scaling remains blocked for formal release.
  const scaleValidation=await request("GET",scaleBase+"/release-validation",engineer,null,200);
  assert.equal(scaleValidation.change_no,scaleNo);
  assert.equal(scaleValidation.content_valid,false);
  assert.ok(scaleValidation.blockers.some(b=>b.code==="complex_scaling_unproven"&&b.record_id===scaleRule.id),JSON.stringify(scaleValidation.blockers));
  // W46-02-H: formule in gewone notatie met directe controle, opslaan als postfix en proefberekening via de server (0244).
  ({scaleRecipe}=await openScaleSource());
  const ruleDetails=scaleRecipe.locator("details").filter({has:page.locator("summary",{hasText:/^E2E-116-RULE — Equipmentafhankelijk$/})}).first();
  const formulaField=ruleDetails.getByLabel("Formule voor E2E-116-RULE",{exact:true});
  const formulaFeedback=ruleDetails.locator(".formula-editor p.sub");
  await formulaField.fill("E2E-116-IN *");
  await ruleDetails.getByText("Na het laatste rekenteken ontbreekt een invoer.",{exact:true}).waitFor();
  assert.ok(await ruleDetails.getByRole("button",{name:"Formule opslaan",exact:true}).isDisabled(),"Onvolledige formule niet op te slaan");
  await formulaField.fill("2 * E2E-116-IN");
  assert.match(await formulaFeedback.innerText(),/vast getal is een invoer van het soort Constante/);
  await formulaField.fill("(e2e-116-in");
  await ruleDetails.getByText("Er is een haakje niet gesloten.",{exact:true}).waitFor();
  await formulaField.fill("");
  await ruleDetails.getByRole("button",{name:/^E2E-116-IN \(/}).click();
  assert.equal(await formulaField.inputValue(),"E2E-116-IN");
  assert.match(await formulaFeedback.innerText(),/^Wordt opgeslagen als: E2E-116-IN · uitvoer in /);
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

  await route("beoordelingen","Receptbeoordelingen");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  const releaseRounds=page.locator("section.blok").filter({
    has:page.getByRole("heading",{name:`${code} · revisie 1 — ${releasedName}`,exact:true})
  });
  const releaseRound=releaseRounds.filter({has:page.locator("p.sub",{hasText:/· ronde 2$/})});
  const oldReleaseRound=releaseRounds.filter({has:page.locator("p.sub",{hasText:/· ronde 1$/})});
  const loadDossier=round=>round.getByRole("button",{name:"Vastgezet dossier laden / vernieuwen"}).click();
  await loadDossier(oldReleaseRound);
  await oldReleaseRound.getByText(/historische ronde, niet meer actueel/).waitFor();
  assert.equal(await oldReleaseRound.getByRole("button",{name:"Vrijgavevalidatie laden / vernieuwen"}).count(),0);
  await loadDossier(releaseRound);
  await releaseRound.getByRole("button",{name:"Vrijgavevalidatie laden / vernieuwen"}).click();
  await releaseRound.getByText("Geen inhoudelijke blokkades volgens de server. Dit is geen vrijgave.",{exact:true}).waitFor();
  await releaseRound.getByLabel(/^Ingangsdatum/).selectOption("now");
  const releaseReason="Fictief formeel vrijgavebesluit in de interface";
  async function confirmDecision(label,path,reason){
    const form=releaseRound.locator("form").filter({has:page.getByRole("button",{name:label,exact:true})});
    await form.getByLabel("Onderbouwing",{exact:true}).fill(reason);
    await form.getByLabel("Ik bevestig dit formele besluit").check();
    await form.getByLabel("Persoonlijk wachtwoord",{exact:true}).fill("demo");
    const [response]=await Promise.all([
      page.waitForResponse(r=>r.request().method()==="POST"&&new URL(r.url()).pathname===path),
      form.getByRole("button",{name:label,exact:true}).click()
    ]);
    assert.equal(response.status(),201,await response.text());
    return response.json();
  }
  const release=await confirmDecision("Formele vrijgave bevestigen",releaseBase+"/releases",releaseReason);
  assert.equal(release.status,"released");
  await releaseRound.getByText("Vrijgegeven · ronde 2",{exact:true}).waitFor();
  await loadDossier(releaseRound);
  await releaseRound.locator(".dossier-status").getByText(/^Vrijgegeven door mes\.eng\.approver op /).waitFor();
  await releaseRound.locator("details.technical-details").filter({hasText:"Ronde-ID"}).locator("summary").click();
  await releaseRound.getByText("Vrijgave-ID: "+release.release_id,{exact:true}).waitFor();
  assert.equal(await releaseRound.getByRole("button",{name:"Formele vrijgave bevestigen"}).count(),0);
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
  await route("recepten","Master Recipes");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  const publishedRecipe=page.locator("section.blok").filter({has:page.getByRole("heading",{name:code,exact:true})});
  await publishedRecipe.getByText(`Revisie 1 — ${releasedName} · Formeel vrijgegeven`,{exact:true}).click();
  await publishedRecipe.getByText("Deze revisie is niet wijzigbaar.",{exact:true}).waitFor();
  assert.equal(await publishedRecipe.getByText("Conceptheader wijzigen",{exact:true}).count(),0);
  // W46-02-I: een vrijgegeven revisie kopiëren als nieuwe conceptrevisie; de kopie toont haar herkomst.
  await publishedRecipe.getByText("Kopiëren als nieuwe revisie van "+code,{exact:true}).click();
  const copyForm=publishedRecipe.locator("summary").filter({hasText:"Kopiëren als nieuwe revisie van "+code}).locator("..").locator("form");
  await copyForm.getByLabel("Naam",{exact:true}).fill("Fictieve kopie");
  await copyForm.getByRole("button",{name:"Kopie maken",exact:true}).click();
  await publishedRecipe.getByText("Revisie 2 — Fictieve kopie · Concept",{exact:true}).click();
  await publishedRecipe.getByText(new RegExp("^Kopie van "+code+" revisie 1 \\(wijzigingsteller \\d+\\)$")).waitFor();
  const {rows:copied}=await db.query(`SELECT v.lifecycle_status,o.source_version_id FROM fabriek.master_recipe_version v
    JOIN fabriek.recipe_duplication_origin o ON o.recipe_version_id=v.id WHERE v.master_recipe_id=$1 AND v.revision=2`,[recipeId]);
  assert.deepEqual(copied,[{lifecycle_status:"draft",source_version_id:version.id}],"Kopie is een concept met herkomst");

  await login("mes.quality.approver");
  await route("beoordelingen","Receptbeoordelingen");
  await page.getByLabel("Product",{exact:true}).selectOption(product.id);
  await loadDossier(releaseRound);
  // Bevinding 12 (0257): wie ronde 1 afwees, ziet dat daar nog steeds, ook nu ronde 2 is vrijgegeven.
  await oldReleaseRound.getByText(/Afgewezen door [^·]+ · opnieuw ingediend als ronde 2/).waitFor();
  const withdrawalReason="Fictieve formele intrekking in de interface";
  const withdrawn=await confirmDecision("Intrekking bevestigen","/recipes/releases/"+release.release_id+"/withdrawals",withdrawalReason);
  assert.equal(withdrawn.status,"withdrawn");
  await releaseRound.getByText("Ingetrokken · ronde 2",{exact:true}).waitFor();
  await loadDossier(releaseRound);
  await releaseRound.locator(".dossier-status").getByText(/^Ingetrokken door mes\.quality\.approver op /).waitFor();
  await releaseRound.locator("details.technical-details").filter({hasText:"Ronde-ID"}).locator("summary").click();
  await releaseRound.getByText("Intrekkings-ID: "+withdrawn.withdrawal_id,{exact:true}).waitFor();
  assert.equal(await releaseRound.getByRole("button",{name:"Intrekking bevestigen"}).count(),0);
  const finalDossier=await request("GET",acceptedDossier,qa,null,200);
  assert.deepEqual(finalDossier.release,persisted.release);
  assert.deepEqual(
    [finalDossier.withdrawal.id,finalDossier.withdrawal.release_id,finalDossier.withdrawal.withdrawn_by,finalDossier.withdrawal.reason],
    [withdrawn.withdrawal_id,release.release_id,approvals.quality,withdrawalReason]
  );
  console.log("Positieve MBR-vrijgave en intrekking via Process Engineering geslaagd.");

  await login(scopedName);
  await route("recepten","Master Recipes");
  const allowed=await page.getByLabel("Product",{exact:true}).locator("option").evaluateAll(options=>options.map(o=>o.value).filter(Boolean));
  assert.deepEqual(allowed,[product.id]);
  await page.goto(BASIS+"/portaal/#/engineering/materialen");
  await page.waitForURL(u=>u.hash==="#/engineering");
  await page.getByRole("heading",{name:"Process Engineering",exact:true}).waitFor();
  assert.equal(await page.getByRole("heading",{name:"Materiaalstamgegevens",exact:true}).count(),0);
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

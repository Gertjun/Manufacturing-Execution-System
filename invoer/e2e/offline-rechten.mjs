// D101: echte IndexedDB in Chrome, geïsoleerde fictieve sessies en API-antwoorden.
import assert from "node:assert/strict";
import { createServer } from "vite";
import { chromium } from "playwright-core";
import { executionContextTests } from "./execution-context.mjs";
import { leaveScreenTests } from "./leave-screen.mjs";

const server = await createServer({ server: { host: "127.0.0.1", port: 0 }, logLevel: "error" });
let browser;
try {
  await server.listen();
  const origin = "http://127.0.0.1:" + server.httpServer.address().port;
  browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
  const page = await (await browser.newContext()).newPage();
  // Laad productiemodules via Vite in een geïsoleerde pagina met fictieve API-antwoorden.
  await page.route(origin + "/invoer/test-offline.html", route => route.fulfill({ contentType: "text/html", body: "<!doctype html><title>D101 test</title><main id=scherm tabindex=-1></main>" }));
  await page.goto(origin + "/invoer/test-offline.html");
  const results = await page.evaluate(async () => {
    const { sessie } = await import("/invoer/src/sessie.ts");
    const { vernieuwRechten } = await import("/invoer/src/rechten.ts");
    const { voegToe, voegActiesToe, controleerOfflineActie, verwerk } = await import("/invoer/src/wachtrij.ts");
    const { opslag } = await import("/invoer/src/opslag.ts");
    const { registratieSleutel } = await import("/invoer/src/registratieopslag.ts");
    const { slaWaardenOp } = await import("/invoer/src/registraties.ts");
    const geslaagd = [];
    const check = (naam, ok) => { if (!ok) throw new Error(naam); geslaagd.push(naam); };
    const weigert = async (naam, fn, patroon) => {
      let fout;
      try { await fn(); } catch (e) { fout = e; }
      check(naam, !!fout && patroon.test(String(fout)));
    };
    const token = sub => "test." + btoa(JSON.stringify({ sub, operatorId: "persoon-"+sub, rol: "operator", exp: Math.floor(Date.now()/1000)+3600 })) + ".test";
    const aToken = token("a");
    sessie.token = aToken;
    let projectie = { personal: true, linkedPerson: true, global: ["handover.record"], products: [{ product: "P1", permission: "execution.record" }] };
    let synchronisatie = "offline", rightsAnswer = false;
    window.fetch = async (url, options) => {
      if (url === "/auth/permissions" && rightsAnswer) return new Response(JSON.stringify(projectie), { status: 200 });
      if (options?.method === "POST" && synchronisatie === "weigeren")
        return new Response(JSON.stringify({ fout: "Geen actuele bevoegdheid" }), { status: 403 });
      throw new TypeError("Fictief offline");
    };
    const reg = { id: "12345678-1234-4234-8234-123456789012", product: "P1", stapcode: "PS1", velden: [
      { code: "P", gemeten_door: "productie", waarde: null },
      { code: "K", gemeten_door: "kwaliteit", waarde: null },
    ] };
    const context = { registratie: reg };
    const actie = codes => ({ methode: "POST", omschrijving: "Fictieve meting", pad: "/registraties/"+reg.id+"/waarden", registratieId: reg.id, body: { waarden: codes.map(veldcode => ({ veldcode })) } });
    const handover = { methode: "POST", omschrijving: "Fictieve overdracht", pad: "/overdracht", body: {} };
    // De pc vraagt de bevoegdheden zo nodig zelf op (D178); zonder antwoord blijft het een weigering.
    await weigert("Geen projectie", () => voegToe(actie(["P"]), context), /MES-bevoegdheden/);
    rightsAnswer = true;
    await vernieuwRechten();
    controleerOfflineActie(actie(["P"]), context);
    check("Productgebonden productiemeting toegestaan", true);
    await weigert("Verkeerde productscope", () => voegToe(actie(["P"]), { registratie: { ...reg, product: "P2" } }), /Geen MES-bevoegdheid/);
    await weigert("Kwaliteitsveld vereist eigen permission", () => voegToe(actie(["P","K"]), context), /Geen MES-bevoegdheid/);
    await weigert("Onbekend veld", () => voegToe(actie(["X"]), context), /Onbekend meetveld/);
    await weigert("Besluit niet offline", () => voegToe({ ...handover, pad: "/keuringen/test/besluit" }), /niet in de offline/);
    await weigert("Geheim niet offline", () => voegToe({ ...handover, body: { wachtwoord: "fictief" } }), /niet in de offline/);
    await weigert("Geen gedeeltelijke wijziging bij ontbrekend meetrecht", () => slaWaardenOp(reg, [{ code: "K", setting: null, gemeten: 1 }]), /Geen MES-bevoegdheid/);
    check("Originele registratie ongewijzigd", reg.velden.every(v => v.waarde === null));
    projectie.global.push("downtime.record");
    await vernieuwRechten();
    controleerOfflineActie({...handover,pad:"/stilstand",body:{id:reg.id}});
    controleerOfflineActie({...handover,pad:"/stilstand/"+reg.id+"/einde",body:{}});
    check("Stapstilstand blijft offline toegestaan",true);
    await weigert("Middelstilstand opening nooit offline",()=>voegToe({...handover,pad:"/stilstand/middelen",body:{id:reg.id}}),/niet in de offline/);
    // #169 pakket 3 (D172): gebruikt middel melden mag in de wachtrij (met uitvoeringsrecht); een middelkeuze nooit (D165).
    controleerOfflineActie({ methode: "POST", omschrijving: "Fictieve melding", pad: "/registraties/"+reg.id+"/middelen/gemeld", registratieId: reg.id,
      body: { id: "eeeeeeee-1720-4172-8172-000000000001", eis: "LIJN", middel: "V-01" } }, context);
    check("D172 gebruikt middel melden mag offline met uitvoeringsrecht", true);
    await weigert("D172 middel kiezen blijft niet offline", () => voegToe({ ...handover, pad: "/registraties/"+reg.id+"/middelen", registratieId: reg.id,
      body: { id: "eeeeeeee-1720-4172-8172-000000000002", eis: "LIJN", middel: "V-01" } }, context), /niet in de offline/);
    await weigert("Middelstilstand einde nooit offline",()=>voegToe({...handover,pad:"/stilstand/middelen/"+reg.id+"/einde",body:{}}),/niet in de offline/);
    check("Geen geweigerde acties opgeslagen", (await opslag.alle("wachtrij")).length === 0);

    // F4-115-G: echte operatorcomponent, zonder echte accounts/server.
    const { middelstilstandBlok, stilstandMelden } = await import("/invoer/src/schermen/werk.ts");
    const step={code:"PS1",naam:"Reactie",soort:"proces"};
    const eq={id:reg.id,code:"FICT-E",name:"Fictief middel",open_downtime_id:null};
    const sent=[];
    let lose=true, fresh=true, refreshes=0, choiceReads=0, noContext=false;
    const originalFetch=window.fetch;
    const originalOnline=Object.getOwnPropertyDescriptor(navigator,"onLine");
    Object.defineProperty(navigator,"onLine",{configurable:true,get:()=>fresh});
    window.fetch=async(url,options)=>{
      if(url==="/auth/permissions")return originalFetch(url,options);
      if(url==="/stilstand/middelen/keuzes?stapcode=PS1"){
        choiceReads++;
        if(noContext)return new Response(JSON.stringify({fout:"Geen geldige bevoegdheid voor deze handeling"}),{status:403});
        return new Response(JSON.stringify([eq]));
      }
      if(url==="/stilstand/oorzaken")return new Response(JSON.stringify([{code:"STOR",naam:"Storing",categorie:"storing"}]));
      if(url==="/stilstand/middelen"&&options?.method==="POST"){
        sent.push({body:JSON.parse(options.body),authorization:options.headers.authorization});
        if(lose)throw new TypeError("Antwoord verloren");
        eq.open_downtime_id=sent.at(-1).body.id;
        return new Response(JSON.stringify({id:eq.open_downtime_id}));
      }
      if(url==="/stilstand/middelen/"+eq.open_downtime_id+"/einde"&&options?.method==="POST"){
        sent.push({body:JSON.parse(options.body),authorization:options.headers.authorization,close:true});
        eq.open_downtime_id=null;
        return new Response(JSON.stringify({id:reg.id}));
      }
      return originalFetch(url,options);
    };
    const screen=document.getElementById("scherm");
    const render=async()=>{
      const node=await middelstilstandBlok(step,()=>refreshes++,()=>true);
      screen.replaceChildren(...(node?[node]:[]));
    };
    const wait=async(test)=>{
      for(let i=0;i<100;i++){if(test())return;await new Promise(r=>setTimeout(r,20));}
      throw new Error("F4-115-G timeout");
    };
    const button=(root,name)=>[...root.querySelectorAll("button")].find(b=>b.textContent===name);
    const openDialog=async()=>{
      void stilstandMelden(step,false,()=>refreshes++);
      await wait(()=>document.querySelector("dialog[open]"));
      const open=document.querySelector("dialog[open]");
      const what=open.querySelector("#v-wat");
      if(what)what.value=eq.id;
      open.querySelector("#v-oorzaak").value="STOR"; // bevinding 108: de oorzaak staat niet meer vooraf ingevuld
      return open;
    };
    try{
      await render();
      const d=await openDialog();
      check("F4-115-G actuele middelkeuze in de ene ingang voor stilstand (D187)",choiceReads===1&&!screen.querySelector("section")&&[...d.querySelector("#v-wat").options].map(o=>o.textContent).join("|")==="De hele stap Reactie|Middel FICT-E — Fictief middel");
      d.querySelector("#v-toelichting").value="Fictieve storing";
      button(d,"Stilstand melden").click();
      await wait(()=>refreshes===1);
      check("F4-115-G onzeker antwoord geen succesmelding",sent.length===1&&document.getElementById("melding").textContent.includes("Uitkomst onzeker"));
      await render();
      check("F4-115-G expliciete herhaalactie",!!button(screen,"Zelfde melding opnieuw proberen"));
      fresh=false;
      button(screen,"Zelfde melding opnieuw proberen").click();
      await wait(()=>screen.textContent.includes("Geen verbinding"));
      check("F4-115-G offline geen nieuw verzoek",sent.length===1);
      fresh=true;lose=false;
      button(screen,"Zelfde melding opnieuw proberen").click();
      await wait(()=>refreshes===2);
      check("F4-115-G identieke UUID en payload",sent.length===2&&JSON.stringify(sent[0])===JSON.stringify(sent[1]));
      await render();
      button(screen,"Beëindigen").click();
      await wait(()=>document.querySelector("dialog[open]"));
      const end=document.querySelector("dialog[open]");
      end.querySelector("#v-notitie").value="Hersteld";
      button(end,"Beëindigen").click();
      await wait(()=>refreshes===3);
      check("F4-115-G sluiting op registratie-ID",sent.length===3&&sent[2].close&&sent[2].body.notitie==="Hersteld");
      await render();
      const changed=await openDialog();
      sessie.token=token("b");
      await vernieuwRechten();
      button(changed,"Stilstand melden").click();
      await wait(()=>!document.querySelector("dialog[open]"));
      await new Promise(r=>setTimeout(r,30));
      check("F4-115-G sessiewisseling weigert oude melding",sent.length===3);
      sessie.token=aToken;await vernieuwRechten();
      fresh=false;
      await render();
      const offline=await openDialog();
      check("F4-115-G geen gecachete middelkeuze offline",!offline.querySelector("#v-wat")&&offline.textContent.includes("Een middel melden kan alleen met verbinding")&&!screen.querySelector("section")); // bevinding 5: zonder verbinding geen blok over machines
      button(offline,"Terug").click();
      check("F4-115-G geen middelactie in IndexedDB",(await opslag.alle("wachtrij")).length===0);
      // Phase 4 review: no resource context for this workstation (403) is not an operator error.
      // Windows-hertest 6.1 bevinding 7 / D156: explain it instead of hiding the block.
      fresh=true;noContext=true;
      const reads=choiceReads;
      await render();
      const none=await openDialog();
      check("F4-116.5 geen middelencontext: uitleg zonder foutmelding",choiceReads===reads+1&&!screen.querySelector(".foutmelding")&&none.textContent.includes("geen machine gekoppeld")&&!none.querySelector("#v-wat"));
      button(none,"Terug").click();
      noContext=false;
    }finally{
      window.fetch=originalFetch;
      if(originalOnline)Object.defineProperty(navigator,"onLine",originalOnline);
      else delete navigator.onLine;
      sessie.token=aToken;await vernieuwRechten();
      screen.replaceChildren();
    }

    const sleutel = registratieSleutel(reg.id, "a:persoon-a");
    check("Geen geweigerde lokale registratie", await opslag.haal("cache", sleutel) === undefined);
    await weigert("Dubbele batchactie zonder startrecht geheel geweigerd", () => voegActiesToe([
      { ...handover, pad: "/batches" },
      { ...actie(["P"]), pad: "/registraties" },
    ], { ...context, startRecht: "execution.start" }), /Geen MES-bevoegdheid/);
    sessie.token = token("b");
    // Zonder antwoord op de vraag voor de nieuwe aanmelding tellen de oude bevoegdheden niet mee.
    rightsAnswer = false;
    await weigert("Ander token heeft geen oude projectie", () => voegToe(handover), /MES-bevoegdheden/);
    rightsAnswer = true;
    await vernieuwRechten();
    await weigert("Oorspronkelijk token niet meer geldig voor opslag", () => voegToe(handover, undefined, aToken), /Sessie gewijzigd/);
    sessie.token = aToken;
    await vernieuwRechten();
    await voegToe(actie(["P"]), context);
    check("Bevoegde invoer in wachtrij", (await opslag.alle("wachtrij")).length === 1);
    check("Registratie tegelijk opgeslagen", (await opslag.haal("cache", sleutel))?.id === reg.id);
    // Eerste add wordt teruggedraaid als cache-put niet clonebaar blijkt.
    await weigert("Opslagfout breekt transactie af", () => opslag.voegActiesToe([{ omschrijving: "rollback" }], { prefix: "registratie:v2:a:persoon-a:", id: reg.id.toLowerCase(), waarde: () => {} }, () => {}), /clone|DataCloneError/i);
    check("Rollback bewaart vorige wachtrij", (await opslag.alle("wachtrij")).length === 1);
    check("Rollback bewaart vorige registratie", (await opslag.haal("cache", sleutel))?.id === reg.id);
    await weigert("Controle vlak voor opslag weigert sessiewisseling", () => opslag.voegActiesToe([{ omschrijving: "sessiewissel" }], undefined, () => { throw new Error("Sessie gewijzigd"); }), /Sessie gewijzigd/);
    check("Geen actie na geweigerde opslagcontrole", (await opslag.alle("wachtrij")).length === 1);
    // Wacht op de reeds gestarte offline-verwerking voordat de serverweigering wordt gesimuleerd.
    await new Promise(resolve => setTimeout(resolve, 100));
    projectie = { personal: true, linkedPerson: true, global: [], products: [] };
    await vernieuwRechten();
    synchronisatie = "weigeren";
    for (let n=0; n<20; n++) {
      await verwerk();
      const records = await opslag.alle("wachtrij");
      if (records[0]?.status === "fout") break;
      await new Promise(resolve => setTimeout(resolve, 20));
    }
    const bewaard = await opslag.alle("wachtrij");
    check("Serverweigering bewaart oorspronkelijke invoer", bewaard.length === 1 && bewaard[0].status === "fout" && bewaard[0].body.waarden[0].veldcode === "P");
    const { wachtrijScherm } = await import("/invoer/src/schermen/zoek.ts");
    const { volgnr: _volgnr, ...eigenActie } = bewaard[0];
    await opslag.zet("wachtrij", { ...eigenActie, omschrijving: "Oudere fout voor beoordeling", fout: "Persoonlijke herkomst moet worden beoordeeld" });
    await opslag.zet("wachtrij", { ...eigenActie, omschrijving: "Andere persoon", userId: "b", operatorId: "persoon-b" });
    await wachtrijScherm();

    const review = document.querySelector(".wachtrij-beoordeling");
    check("Oude persoonsgebonden fout staat in beoordelingsgroep met beoordelingsaccent",
      review?.textContent.includes("Oudere fout voor beoordeling")
      && review.closest("ul")?.previousElementSibling?.previousElementSibling?.textContent === "Gecontroleerde beoordeling nodig"
      && !review.querySelector("button"));
    const fout = document.querySelector(".wachtrij-fout");
    check("Gewone serverfout behoudt foutaccent en verwijderactie",
      fout?.textContent.includes("Fictieve meting") && fout.querySelector("button")?.textContent === "Verwijderen");
    check("Wachtrij toont afgeschermd aantal zonder inhoud van andere persoon",
      document.querySelector("#scherm .waarschuwing")?.textContent.startsWith("1 afgeschermde acties")
      && !document.getElementById("scherm")?.textContent.includes("Andere persoon"));
    // WP5.2b: selection is preserved in the payload, and a refused start never releases dependent input.
    const { toepassingsStart } = await import("/invoer/src/werkpakket.ts");
    const revision = "12345678-1234-4234-8234-123456789013";
    const stepId = "12345678-1234-4234-8234-123456789014";
    const pkg = { control_recipe: { revision_id: revision }, steps: [{ processtap_code: "PS1", control_recipe_stap_id: stepId }] };
    const { recepttoepassingContext } = await import("/invoer/src/schermen/werk.ts");
    const { metWerkpakket } = await import("/invoer/src/werkpakket.ts");
    const labelled = { ...pkg, control_recipe: { ...pkg.control_recipe, code: "CR-FICT", revision: 2 },
      steps: [{ ...pkg.steps[0], element_code: "PH1", element_name: "Voormengen", fields: [], instructions: [], equipment: [] }] };
    check("WP5.2b 0201 werkvoorraad toont echte receptfase", recepttoepassingContext(labelled, "PS1", 2).label === "Control Recipe CR-FICT · revisie 2 · receptfase PH1 — Voormengen");
    check("WP5.2b 0201 dubbelzinnige fase niet tonen als selectie", recepttoepassingContext({ ...labelled, steps: [...labelled.steps, ...labelled.steps] }, "PS1", 2).blocked);
    check("WP5.2b werkvoorraad biedt geen start aan bij ontbrekende V2-toepassing",
      recepttoepassingContext({ ...labelled, steps: [] }, "PS1", 2).blocked);
    check("WP5.2b bekende MES-batch zonder werkpakket biedt geen start aan",
      recepttoepassingContext(undefined, "PS1", undefined, true).blocked);
    const projected = metWerkpakket(structuredClone(reg), labelled, toepassingsStart(labelled, "PS1", 2));
    check("WP5.2b 0202 lokale registratie behoudt fasecode en naam", projected.control_recipe.receptfase.element_code === "PH1" && projected.control_recipe.receptfase.element_name === "Voormengen");
    await weigert("WP5.2b lokale projectie weigert een andere startsnapshot", () => metWerkpakket(structuredClone(reg), labelled,
      { control_recipe_revisie_id: revision, control_recipe_stap_id: revision }), /past niet bij dit werkpakket/);
    const oldProjected = metWerkpakket(structuredClone(reg), { ...labelled, steps: [{ ...labelled.steps[0], control_recipe_stap_id: undefined }] });
    check("WP5.2b 0202 historische selectie niet raden", oldProjected.control_recipe.receptfase === null);
    const ambiguous = { ...labelled, steps: [...labelled.steps, { ...labelled.steps[0], control_recipe_stap_id: revision, element_code: "PH2", element_name: "Namengen" }] };
    await weigert("WP5.2b lokale registratie weigert ambigue faseprojectie", () => metWerkpakket(structuredClone(reg), ambiguous), /niet eenduidig/);
    const selection = toepassingsStart(pkg, "PS1", 2);
    check("WP5.2b exacte werkpakketidentiteit", selection.control_recipe_revisie_id === revision && selection.control_recipe_stap_id === stepId);
    check("WP5.2b oud werkpakket blijft compatibel", toepassingsStart({ control_recipe: {}, steps: [{ processtap_code: "PS1" }] }, "PS1", 1) === null);
    await weigert("WP5.2b dubbele toepassing niet raden", () => toepassingsStart({ ...pkg, steps: [...pkg.steps, ...pkg.steps] }, "PS1", 2), /niet eenduidig/);
    await weigert("WP5.2b ontbrekende toepassing in bekende revisie weigeren", () => toepassingsStart({ ...pkg, steps: [] }, "PS1", 2), /Geen eenduidige batchtoepassing/);
    await weigert("WP5.2b lottoepassing niet per batch starten", () => toepassingsStart({ ...pkg, steps: [{ processtap_code: "PS1", control_recipe_stap_id: null }] }, "PS1", 2), /Geen eenduidige batchtoepassing/);
    await weigert("WP5.2b ontbrekende revisie weigeren", () => toepassingsStart({ ...pkg, control_recipe: {} }, "PS1", 2), /Receptrevisie ontbreekt/);
    await weigert("WP5.2b V2 zonder snapshot-ID valt niet terug op stapcode", () => toepassingsStart({ ...pkg, steps: [{ processtap_code: "PS1" }] }, "PS1", 2), /Geen eenduidige batchtoepassing/);
    await weigert("WP5.2b V2 zonder beide IDs valt niet terug op V1", () => toepassingsStart({ control_recipe: {}, steps: [{ processtap_code: "PS1" }] }, "PS1", 2), /Receptrevisie ontbreekt/);
    await weigert("WP5.2b onbekende pakketversie weigeren", () => toepassingsStart(pkg, "PS1", 3), /ondersteunt deze start niet/);
    for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
    const { startStap } = await import("/invoer/src/registraties.ts");
    const { vernieuwWerkpakket, wisWerkpakket } = await import("/invoer/src/werkpakket.ts");
    const packageExpiry = new Date(Date.now() + 600_000).toISOString();
    const batch = { ...labelled, batchnummer: "FICT", valid_until: packageExpiry };
    let activeBatch = batch;
    const previousPc = sessie.pc;
    const previousFetch = window.fetch;
    sessie.pc = "FICT-PC";
    projectie.products.push({ product: "P1", permission: "execution.start" }, { product: "P1", permission: "execution.record" });
    window.fetch = async (url, options) => {
      if (url === "/config/stappen") return Response.json([{ ...step, niveau: "batch", velden: [] }]);
      if (url === "/werkvoorraad/werkpakket") return Response.json({ version: 2, offline_valid_until: packageExpiry, batches: [activeBatch] });
      if (url === "/werkvoorraad/PS1")
        return Response.json({ open: [], wachtend: [{ soort: "batch", nummer: "FICT", product: "P1", recipe_application_required: true }] });
      if (options?.method === "POST") throw new TypeError("Fictief offline");
      return previousFetch(url, options);
    };
    try {
      await vernieuwRechten();
      await vernieuwWerkpakket();
      const displayed = recepttoepassingContext(batch, "PS1", 2, true);
      activeBatch = { ...batch, control_recipe: { ...batch.control_recipe, revision_id: stepId } };
      await vernieuwWerkpakket();
      await weigert("WP5.2b start weigert gewijzigde revisie sinds weergave werkvoorraad",
        () => startStap("PS1", { batchnummer: "FICT" }, displayed, "P1"), /Recepttoepassing gewijzigd/);
      activeBatch = { ...batch, steps: [{ ...batch.steps[0], control_recipe_stap_id: revision }] };
      await vernieuwWerkpakket();
      await weigert("WP5.2b start weigert gewijzigde snapshot sinds weergave werkvoorraad",
        () => startStap("PS1", { batchnummer: "FICT" }, displayed, "P1"), /Recepttoepassing gewijzigd/);
      check("WP5.2b gewijzigde werkpakketidentiteit schrijft geen wachtrijactie", (await opslag.alle("wachtrij")).length === 0);
      // H1a / bevinding 48: een inmiddels bekende hold blokkeert ook de online start,
      // zonder wachtrijactie. Dezelfde selectie werkt weer na bevestigde opheffing.
      activeBatch = { ...batch, held: true };
      await vernieuwWerkpakket();
      const onlineDescriptor = Object.getOwnPropertyDescriptor(navigator, "onLine");
      try {
        for (const online of [true, false]) {
          Object.defineProperty(navigator, "onLine", { configurable: true, get: () => online });
          await weigert(`H1-T01 bekende hold blokkeert ${online ? "online" : "offline"} start`,
            () => startStap("PS1", { batchnummer: "FICT" }, displayed, "P1"), /houdt deze batch vast/);
          check(`H1-T01 hold ${online ? "online" : "offline"} maakt geen wachtrijactie`, (await opslag.alle("wachtrij")).length === 0);
        }
      } finally {
        if (onlineDescriptor) Object.defineProperty(navigator, "onLine", onlineDescriptor);
        else delete navigator.onLine;
      }
      const { stapScherm } = await import("/invoer/src/schermen/werk.ts");
      const { startScanner, wisScanActie } = await import("/invoer/src/scan.ts");
      startScanner();
      await stapScherm("PS1");
      check("H1-T01 DOM toont hold zonder startknop",
        /houdt deze batch vast/.test(screen.textContent) &&
        ![...screen.querySelectorAll("button")].some(button => button.textContent === "Start"));
      const priorHash = location.hash;
      for (const key of ["F", "I", "C", "T", "Enter"])
        document.body.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true }));
      check("H1-T01 scanner toont hold en start niet", /houdt deze batch vast/.test(document.querySelector(".melding-fout")?.textContent ?? "") &&
        location.hash === priorHash && (await opslag.alle("wachtrij")).length === 0);
      wisScanActie();
      activeBatch = { ...batch, held: false };
      await vernieuwWerkpakket();
      const started = await startStap("PS1", { batchnummer: "FICT" }, displayed, "P1");
      const [queued] = await opslag.alle("wachtrij");
      check("WP5.2b start bewaart dezelfde snapshot als getoonde fase", queued?.body.control_recipe_revisie_id === revision &&
        queued.body.control_recipe_stap_id === stepId && started.control_recipe.receptfase.element_code === "PH1");
      await verwerk();
      await opslag.weg("wachtrij", queued.volgnr);
      // #169 pakket 2 (D171): de eigen geweigerde start opnieuw starten; alleen met verbinding, direct naar de server.
      {
        const wq2 = await import("/invoer/src/wachtrij.ts");
        const { restartStep, registratie: openReg } = await import("/invoer/src/registraties.ts");
        const { registratieScherm } = await import("/invoer/src/schermen/registratie.ts");
        await wq2.queueIdle();
        for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
        const oldId = "cccccccc-1690-4169-8169-000000000001";
        const own = { methode: "POST", userId: "a", operatorId: "persoon-a", aangemaakt: "2026-12-01T06:00:00.000Z", omschrijving: "Fictieve start" };
        const refusedRow = { ...own, pad: "/registraties", body: { id: oldId, stapcode: "PS1", batchnummer: "FICT", ...selection }, registratieId: oldId,
          status: "fout", serverRejected: true, fout: "Fictief: batch niet startbaar" };
        await opslag.zet("wachtrij", refusedRow);
        await opslag.zet("wachtrij", { ...own, aangemaakt: "2026-12-01T06:00:01.000Z", pad: `/registraties/${oldId}/waarden`, registratieId: oldId,
          body: { waarden: [{ id: "dddddddd-1690-4169-8169-000000000001", veldcode: "P", setting: null, gemeten: 3.5 }] }, status: "beoordeling",
          fout: "Startregistratie niet bevestigd; afhankelijke invoer bewaard voor gecontroleerde beoordeling" });
        const rows = async () => await opslag.alle("wachtrij");
        const oldStart = async () => (await rows()).find(r => r.pad === "/registraties");
        check("#169-2 een eigen start die de server weigerde, kan opnieuw", wq2.isRestartableStart(await oldStart()));
        check("#169-2 niet: start van een ander, onbevestigde herkomst of gearchiveerd",
          !wq2.isRestartableStart({ ...refusedRow, userId: "b", operatorId: "persoon-b" }) &&
          !wq2.isRestartableStart({ ...refusedRow, status: "beoordeling", serverRejected: undefined, fout: "Persoonlijke herkomst niet bevestigd" }) &&
          !wq2.isRestartableStart({ ...refusedRow, caseId: "eeeeeeee-1690-4169-8169-000000000001", caseStatus: "handled" }));
        let posted = [], answer = "offline", release = null, lookup = "exists";
        const detail = id => ({ id, product: "P1", stapcode: "PS1", stapnaam: "PS1 Fictief", niveau: "batch", batchnummer: "FICT", lotnummer: null, status: "open",
          velden: [{ code: "P", naam: "Fictieve parameter", soort: "meting", eenheid: null, verplicht: true, gemeten_door: "productie", decimalen: 1,
            grens_min: null, grens_max: null, tolerantie: null, tolerantie_soort: null, waarde: null }] });
        const restartFetch = window.fetch;
        window.fetch = async (url, options) => {
          if (options?.method === "POST" && url === "/registraties") {
            posted.push(JSON.parse(options.body));
            if (answer === "offline") throw new TypeError("Fictief: verbinding weg");
            if (answer === "hang") await new Promise(r => { release = r; });
            if (answer === "refuse" || answer === "hang") return new Response(JSON.stringify({ fout: "Fictief: batch staat niet klaar" }), { status: 409 });
            if (answer === "busy") return new Response(JSON.stringify({ fout: "Fictief: server druk" }), { status: 503 });
            if (answer === "switch") sessie.token = token("b");
            return new Response(JSON.stringify(detail(posted.at(-1).id)), { status: 201 });
          }
          if (options?.method !== "POST" && typeof url === "string" && /^\/registraties\/[0-9a-f-]{36}$/.test(url) && posted.length) {
            // G-169-B6 S03: opvraag van het nieuwe ID na een weigering bij een volgende poging.
            if (lookup === "offline") throw new TypeError("Fictief: verbinding weg");
            if (lookup === "missing") return new Response(JSON.stringify({ fout: "Registratie niet gevonden" }), { status: 404 });
            return Response.json(detail(url.split("/")[2]));
          }
          return restartFetch(url, options);
        };
        const onlineDescriptor2 = Object.getOwnPropertyDescriptor(navigator, "onLine");
        // G-169-B4 P04: de lokale kopie van de geweigerde start.
        const { bewaarEigenRegistratie, registratieIdentiteit } = await import("/invoer/src/registratieopslag.ts");
        await bewaarEigenRegistratie({ ...detail(oldId), lokaal: true }, registratieIdentiteit(), undefined);
        const scan = (code) => { for (const key of [...code, "Enter"]) document.body.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true })); };
        const settle = () => new Promise(r => setTimeout(r, 300));
        try {
          await stapScherm("PS1");
          const buttons = () => [...screen.querySelectorAll("button")].map(b => b.textContent);
          check("#169-2 de werkvoorraad toont de geweigerde start met Opnieuw starten, niet Start",
            /Start geweigerd/.test(screen.textContent) && /batch niet startbaar/.test(screen.textContent) && buttons().includes("Opnieuw starten") && !buttons().includes("Start"));
          check("#169-2 de tekst belooft alleen meetwaarden en noemt andere invoer", /Meetwaarden die je al had ingevoerd/.test(screen.textContent) && /andere invoer voer je opnieuw in/.test(screen.textContent));
          check("#169-2 de kopie van de geweigerde start staat niet bij Bezig", !screen.querySelector(`a[href="#/reg/${oldId}"]`) &&
            !!(await (await import("/invoer/src/registratieopslag.ts")).leesEigenRegistratie(oldId, registratieIdentiteit())));
          // G-169-B5 Q02: de reden bewijzen. Staat de meetwaarde op de oude registratie nog te wachten (zoals bij een weigering die
          // de pc nog niet kon wegschrijven, #172), dan houdt alleen de geweigerde start haar buiten "Bezig". Zonder verbinding,
          // zodat niets wordt verstuurd; daarna gaat de regel terug naar zijn stand.
          {
            const { lokaleRegistraties } = await import("/invoer/src/registraties.ts");
            Object.defineProperty(navigator, "onLine", { configurable: true, get: () => false });
            // Met leesrecht, anders valt de kopie al om die reden weg.
            const readRight = { product: "P1", permission: "execution.read" };
            projectie.products.push(readRight); await vernieuwRechten();
            const valueRow = (await rows()).find(r => /\/waarden$/.test(r.pad));
            const { fout: _reason, ...waiting } = valueRow;
            await opslag.zet("wachtrij", { ...waiting, status: "wacht" });
            const listed = (await lokaleRegistraties()).map(r => r.id);
            await stapScherm("PS1");
            const stillWaiting = (await rows()).find(r => /\/waarden$/.test(r.pad))?.status === "wacht";
            check("#169-2 Q02 ook met een wachtende meetwaarde staat de geweigerde start niet bij Bezig",
              stillWaiting && !listed.includes(oldId) && !screen.querySelector(`a[href="#/reg/${oldId}"]`) && posted.length === 0);
            await opslag.zet("wachtrij", valueRow);
            projectie.products = projectie.products.filter(p => p !== readRight); await vernieuwRechten();
            Object.defineProperty(navigator, "onLine", { configurable: true, get: () => true });
            await stapScherm("PS1");
          }
          Object.defineProperty(navigator, "onLine", { configurable: true, get: () => false });
          await weigert("#169-2 zonder verbinding niet opnieuw starten", () => restartStep(refusedRow, displayed, "P1"), /alleen met verbinding/);
          // G-169-B4 P01: scannen of een gewone start gaat niet om "alleen met verbinding" heen.
          const hashBefore = location.hash;
          document.querySelectorAll(".melding").forEach(m => m.remove());
          scan("FICT"); await settle(); await wq2.queueIdle();
          check("#169-2 scannen zonder verbinding: geen nieuwe start, melding", (await rows()).length === 2 && location.hash === hashBefore &&
            /Opnieuw starten kan alleen met verbinding/.test(document.querySelector(".melding-fout")?.textContent ?? ""));
          await weigert("#169-2 een gewone start van die batch wordt geweigerd (zonder verbinding)", () => startStap("PS1", { batchnummer: "FICT" }, displayed, "P1"), /Gebruik Opnieuw starten/);
          check("#169-2 zonder verbinding niets verstuurd of gereserveerd", posted.length === 0 && !(await oldStart()).restartId && (await rows()).length === 2);
          Object.defineProperty(navigator, "onLine", { configurable: true, get: () => true });
          await weigert("#169-2 een gewone start van die batch wordt geweigerd (met verbinding)", () => startStap("PS1", { batchnummer: "FICT" }, displayed, "P1"), /Gebruik Opnieuw starten/);
          // G-169-B4 P05: weigert de pc zelf (vastgehouden batch), dan wordt er geen ID vastgelegd.
          activeBatch = { ...batch, held: true }; await vernieuwWerkpakket();
          await weigert("#169-2 vastgehouden batch: niet opnieuw starten", async () => restartStep(await oldStart(), displayed, "P1"), /houdt deze batch vast/);
          check("#169-2 een weigering op de pc legt geen ID vast", !(await oldStart()).restartId && posted.length === 0);
          activeBatch = { ...batch, held: false }; await vernieuwWerkpakket();
          // G-169-B5 Q03: scannen mét verbinding gaat via Opnieuw starten, direct naar de server (niet via de wachtrij).
          await stapScherm("PS1");
          answer = "refuse";
          document.querySelectorAll(".melding").forEach(m => m.remove());
          scan("FICT"); await settle(); await wq2.queueIdle();
          check("#169-2 Q03 scannen met verbinding start opnieuw, direct naar de server",
            posted.length === 1 && posted[0].id !== oldId && posted[0].stapcode === "PS1" && posted[0].batchnummer === "FICT" &&
            (await rows()).length === 2 && !(await oldStart()).restartId && !(await oldStart()).restartAttempts &&
            /batch staat niet klaar/.test(document.querySelector(".melding-fout")?.textContent ?? ""));
          posted = [];
          // G-169-B4 P06: de knop toont dat hij bezig is; een tweede klik wordt tegengehouden.
          await stapScherm("PS1");
          answer = "hang";
          const restartButton = [...screen.querySelectorAll("button")].find(b => b.textContent === "Opnieuw starten");
          restartButton.click(); await settle();
          const busy = restartButton.classList.contains("knop-bezig");
          restartButton.click(); await settle();
          const postsWhileBusy = posted.length;
          release(); await settle(); await settle();
          check("#169-2 de knop is bezig tijdens het verzoek; een tweede klik stuurt niets", busy && postsWhileBusy === 1, `${busy}/${postsWhileBusy}`);
          const afterRefusal = await oldStart();
          check("#169-2 na een weigering: ID weer vrij, oude start ongewijzigd geblokkeerd", posted.length === 1 && posted[0].id !== oldId &&
            !afterRefusal.restartId && !afterRefusal.restartAttempts && !afterRefusal.restartedAs && afterRefusal.status === "fout" && wq2.isRestartableStart(afterRefusal));
          answer = "offline";
          await weigert("#169-2 verbinding weg tijdens de start: onzekere uitkomst", async () => restartStep(await oldStart(), displayed, "P1"), /niet zeker/i);
          const uncertain = await oldStart();
          check("#169-2 onzekere uitkomst: het nieuwe ID blijft gereserveerd", uncertain.restartId === posted[1].id && posted[1].id !== posted[0].id);
          // G-169-B4 P03: een serverfout geeft het ID niet vrij (de eerdere poging kan zijn aangenomen).
          answer = "busy";
          await weigert("#169-2 serverfout: onzekere uitkomst", async () => restartStep(await oldStart(), displayed, "P1"), /niet zeker/i);
          check("#169-2 na een serverfout blijft hetzelfde ID staan", (await oldStart()).restartId === posted[1].id && posted[2].id === posted[1].id);
          // G-169-B5 Q01: een 4xx na een onzekere poging is geen zekere weigering (de eerste poging kan zijn aangenomen).
          answer = "refuse"; lookup = "offline";
          await weigert("#169-2 Q01 weigering bij een volgende poging: onzekere uitkomst", async () => restartStep(await oldStart(), displayed, "P1"), /niet zeker.*ploegleider/i);
          lookup = "exists";
          check("#169-2 Q01 na een weigering bij een volgende poging blijft hetzelfde ID staan",
            (await oldStart()).restartId === posted[1].id && posted[3].id === posted[1].id && (await oldStart()).restartAttempts === 3);
          // G-169-B4 P02: wisselt de sessie terwijl het antwoord binnenkomt, dan staat de nieuwe start toch vast.
          answer = "switch";
          await weigert("#169-2 sessie gewisseld tijdens het antwoord: melding", async () => restartStep(await oldStart(), displayed, "P1"), /Sessie gewijzigd/);
          sessie.token = aToken;
          const startedId = posted[4].id;
          const after = await oldStart();
          const all = await rows();
          check("#169-2 opnieuw proberen gebruikt hetzelfde ID; de server start de nieuwe registratie",
            posted.length === 5 && posted[4].id === posted[1].id && posted[4].stapcode === "PS1" && posted[4].batchnummer === "FICT" &&
            posted[4].control_recipe_revisie_id === revision);
          const started = { id: startedId };
          check("#169-2 de geweigerde start en haar invoer blijven bewaard en geblokkeerd; geen nieuwe wachtrijregel",
            after.restartedAs === started.id && !after.restartId && !after.restartAttempts && after.status === "fout" && all.length === 2 &&
            all.find(r => /\/waarden$/.test(r.pad))?.status === "beoordeling" && !!wq2.refusedStart(all, oldId) && !wq2.isRestartableStart(after));
          await stapScherm("PS1");
          check("#169-2 na opnieuw starten toont de werkvoorraad geen geweigerde start meer en de oude kopie niet bij Bezig",
            !/Start geweigerd/.test(screen.textContent) && !screen.querySelector(`a[href="#/reg/${oldId}"]`));
          const earlier = await wq2.earlierValues(started.id);
          check("#169-2 eerdere meetwaarden horen bij de nieuwe registratie", earlier.get("P")?.gemeten === 3.5 && earlier.get("P")?.setting === null &&
            (await wq2.earlierValues("ffffffff-1690-4169-8169-000000000001")).size === 0);
          const postsBefore = posted.length;
          await registratieScherm(started.id);
          const field = screen.querySelector("#g-P");
          check("#169-2 het formulier zet de eerdere waarde klaar, gemarkeerd, zonder te versturen",
            field?.value === "3,5" && /Eerder ingevoerd/.test(screen.textContent) && /van je geweigerde start staat klaar/.test(screen.textContent) &&
            posted.length === postsBefore && (await rows()).length === 2);
          sessie.token = token("b");
          check("#169-2 een andere operator kan de geweigerde start niet opnieuw starten", !wq2.isRestartableStart({ ...after, restartedAs: undefined }) &&
            (await wq2.earlierValues(started.id)).size === 0);
          sessie.token = aToken;
          // G-169-B6 S03: na een onzekere poging (teller 1, ID gereserveerd) weigert de server. Bestaat de registratie met dat ID
          // niet (404), dan is het zeker niet aangenomen: ID vrij. Bestaat zij wel, dan is de start aangenomen.
          const s03Id = "cccccccc-1690-4169-8169-000000000003";
          await opslag.zet("wachtrij", { ...refusedRow, aangemaakt: "2026-12-01T07:00:00.000Z", body: { ...refusedRow.body, id: s03Id }, registratieId: s03Id,
            restartId: "cccccccc-1690-4169-8169-0000000000a1", restartAttempts: 1 });
          const s03 = async () => (await rows()).find(r => r.registratieId === s03Id);
          answer = "refuse"; lookup = "missing";
          await weigert("#169-2 S03 weigering en registratie bestaat niet: zekere weigering", async () => restartStep(await s03(), displayed, "P1"), /batch staat niet klaar/);
          check("#169-2 S03 het ID komt dan vrij", !(await s03()).restartId && !(await s03()).restartAttempts && wq2.isRestartableStart(await s03()));
          await opslag.zet("wachtrij", { ...(await s03()), restartId: "cccccccc-1690-4169-8169-0000000000a2", restartAttempts: 1 });
          lookup = "exists";
          const found = await restartStep(await s03(), displayed, "P1");
          check("#169-2 S03 weigering maar registratie bestaat: de start is aangenomen", found.id === "cccccccc-1690-4169-8169-0000000000a2" &&
            (await s03()).restartedAs === found.id && !(await s03()).restartId);
          // G-169-B6 S04: een ander tabblad reserveerde intussen nog een poging; een weigering van de eerste geeft het ID niet vrij.
          const s04Id = "cccccccc-1690-4169-8169-000000000004";
          await opslag.zet("wachtrij", { ...refusedRow, aangemaakt: "2026-12-01T08:00:00.000Z", body: { ...refusedRow.body, id: s04Id }, registratieId: s04Id });
          const s04 = async () => (await rows()).find(r => r.registratieId === s04Id);
          const first = await wq2.claimRestart(await s04());
          const second = await wq2.claimRestart(await s04());
          await wq2.finishRestart(await s04(), first.id, "refused", first.attempts);
          check("#169-2 S04 twee pogingen tegelijk: een weigering van de eerste laat het ID staan",
            first.id === second.id && second.attempts === 2 && (await s04()).restartId === first.id && (await s04()).restartAttempts === 2);
        } finally {
          window.fetch = restartFetch;
          if (onlineDescriptor2) Object.defineProperty(navigator, "onLine", onlineDescriptor2); else delete navigator.onLine;
          for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
        }
      }
    } finally {
      await wisWerkpakket();
      sessie.pc = previousPc;
      window.fetch = previousFetch;
    }
    // Eerder op de achtergrond gestarte verwerking eerst laten afronden (G-161-B3: wisselende uitkomst).
    const { queueIdle } = await import("/invoer/src/wachtrij.ts");
    await queueIdle();
    const calls = [];
    const startBody = { id: reg.id, stapcode: "PS1", batchnummer: "FICT", ...selection };
    const base = { methode: "POST", registratieId: reg.id, userId: "a", operatorId: "persoon-a", status: "wacht", aangemaakt: new Date().toISOString(), omschrijving: "WP5.2b" };
    await opslag.zet("wachtrij", { ...base, pad: "/registraties", body: startBody });
    await opslag.zet("wachtrij", { ...base, pad: "/registraties/"+reg.id+"/waarden", body: { waarden: [{ veldcode: "P", gemeten: 3 }] } });
    await opslag.zet("wachtrij", { ...base, pad: "/registraties/"+reg.id+"/afronden" });
    window.fetch = async (url, options) => {
      // #161 (D164): de zaakopvraag hoort niet bij de verzonden wachtrijacties; hier geen centrale zaak.
      if (url === "/conflicten/offline-invoer/status") return new Response("[]", { status: 200 });
      if (options?.method === "POST") { calls.push({url, body: JSON.parse(options.body ?? "{}")}); return new Response(JSON.stringify({ fout: "Revisie gewijzigd" }), { status: 409 }); }
      return originalFetch(url, options);
    };
    try {
      await verwerk();
      const pending = await opslag.alle("wachtrij");
      check("WP5.2b exacte selectie verzonden zonder herschrijven", calls.length === 1 && JSON.stringify(calls[0].body) === JSON.stringify(startBody));
      check("WP5.2b geweigerde start en vervolgacties blijven voor beoordeling", pending.length === 3 && pending.every(a => a.status === "beoordeling"));
      check("WP5.2b oorspronkelijke meetwaarde behouden", pending.some(a => a.body?.waarden?.[0]?.gemeten === 3));
      await weigert("H1-T02 weigert nieuwe invoer na geweigerde start", () =>
        slaWaardenOp(reg, [{ code: "P", setting: null, gemeten: 4 }]), /Startregistratie niet bevestigd/);
      check("H1-T02 behoudt bewijs zonder nieuwe actie", (await opslag.alle("wachtrij")).length === 3 &&
        calls.length === 1 && reg.velden.every(v => v.waarde === null));
      const { registratieScherm } = await import("/invoer/src/schermen/registratie.ts");
      await registratieScherm(reg.id);
      check("H1-T02 detail toont weigering en uitweg zonder invoervelden",
        screen.querySelector("h1")?.textContent.startsWith("Start geweigerd") &&
        screen.querySelector('[role="alert"]')?.textContent.includes("Revisie gewijzigd") &&
        screen.querySelector('a[href="#/wachtrij"]') !== null && !screen.querySelector("input"));
      for (const action of pending) await opslag.weg("wachtrij", action.volgnr);
      const invalid = { ...startBody, control_recipe_stap_id: null };
      await opslag.zet("wachtrij", { ...base, pad: "/registraties", body: invalid });
      await opslag.zet("wachtrij", { ...base, pad: "/registraties/"+reg.id+"/afronden" });
      await verwerk();
      const quarantined = await opslag.alle("wachtrij");
      check("WP5.2b null-snapshot gaat niet naar server en blokkeert vervolg",
        calls.length === 1 && quarantined.length === 2 && quarantined.every(a => a.status === "beoordeling"));
      check("WP5.2b null-snapshot blijft ongewijzigd beschikbaar voor beoordeling",
        JSON.stringify(quarantined[0].body) === JSON.stringify(invalid));
    } finally { window.fetch = originalFetch; }

    // #161 / G-161-B1 en G-161-B2 (D164): bevestigen, archiveren, nooit automatisch wissen; echte IndexedDB.
    {
      const { reconcileInputCases, opStatus, verwijder: removeAction } = await import("/invoer/src/wachtrij.ts");
      sessie.token = aToken;
      await vernieuwRechten();
      for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
      let latestStatus; opStatus(x => { latestStatus = x; });
      const at = "2026-12-01T06:00:00.000Z";
      const ownBase = { omschrijving: "Fictieve D164-actie", methode: "POST", aangemaakt: at, userId: "a", operatorId: "persoon-a" };
      const addRow = async (extra) => opslag.zet("wachtrij", { ...ownBase, ...extra });
      const readRow = async (k) => opslag.haal("wachtrij", k);
      const caseIds = new Map();
      const caseId = key => { if (!caseIds.has(key)) caseIds.set(key, "aaaaaaaa-1111-4111-8111-" + String(caseIds.size + 1).padStart(12, "0")); return caseIds.get(key); };
      const caseFor = (req, path, key, status, extra = {}) => req.filter(r => r.path === path && r.request_key === key)
        .map(r => ({ ...r, case_id: caseId(key), status, payload: {}, ...extra }));
      let answer = () => [];
      const seen = [];
      const sent = [];
      let onStatus = null;
      let onPost = null;
      let statusResponder = null;
      let getResponder = null;
      window.fetch = async (url, options) => {
        if (url === "/conflicten/offline-invoer/status") {
          const req = JSON.parse(options.body).requests;
          seen.push({ req, authorization: options.headers.authorization });
          if (statusResponder) return statusResponder(options);
          if (onStatus) await onStatus();
          return new Response(JSON.stringify(answer(req)), { status: 200 });
        }
        if (getResponder && (options?.method ?? "GET") === "GET") { const r = await getResponder(url, options); if (r !== undefined) return r; }
        if (url === "/conflicten/offline-invoer/mijn") { window.__mijnGets = (window.__mijnGets ?? 0) + 1; return new Response("[]", { status: 200 }); }
        if (options?.method === "POST") {
          sent.push({ url, headers: options.headers });
          if (onPost) return onPost(url, options);
          return new Response(JSON.stringify({ fout: "Fictieve serverfout" }), { status: 500 });
        }
        return originalFetch(url, options);
      };
      const refreshCounts = async () => { answer = answer; await verwerk(); };
      try {
        // Mislukte centrale opslag: weigering zonder bevestigde zaak blijft rood en blijft staan.
        const k1 = "11111111-1111-4111-8111-111111111111";
        const r1 = await addRow({ pad: "/overdracht", body: {}, status: "wacht", requestKey: k1 });
        await verwerk();
        const na500 = await readRow(r1);
        check("D164 weigering met eigen verzoeksleutel in de kop", sent.length === 1 && sent[0].headers["x-batchgui-request-key"] === k1);
        check("D164 serverfout zonder bevestigde zaak: rood, blijft staan", na500?.status === "fout" && na500.serverRejected === true && !na500.caseId &&
          latestStatus.fout === 1 && latestStatus.beoordeling === 0);
        check("D164 opvraag met pad, sleutel en moment", seen.at(-1)?.req.some(r => r.request_key === k1 && r.registered_at === at && r.path === "/overdracht"));
        // N01: scherm toont 'Verwijderen'; intussen bevestigt de server de zaak; de oude klik wist niets.
        const snapshot = await readRow(r1);
        answer = req => caseFor(req, "/overdracht", k1, "open");
        await reconcileInputCases();
        check("D164 open zaak bevestigd: ter beoordeling, niet rood", (await readRow(r1))?.caseStatus === "open" && latestStatus.beoordeling === 1 && latestStatus.fout === 0);
        await removeAction(r1, snapshot);
        await removeAction(r1);
        check("N01 bevestigde zaak niet te verwijderen, ook niet via een eerdere klik", !!(await readRow(r1)));
        // N02: afwijkende antwoorden veranderen niets.
        for (const bad of [{ status: undefined }, { status: "closed" }, { case_id: "aaaaaaaa-1111-4111-8111-999999999999", status: "handled" }, { case_id: "geen-uuid", status: "handled" }]) {
          answer = req => caseFor(req, "/overdracht", k1, "handled", bad);
          await reconcileInputCases();
        }
        check("N02 zonder status, onbekende status, andere of ongeldige zaak-ID: ongewijzigd", (await readRow(r1))?.caseStatus === "open");
        answer = req => [...caseFor(req, "/overdracht", k1, "handled"), ...caseFor(req, "/overdracht", k1, "handled")];
        await reconcileInputCases();
        check("N02 dubbel antwoord: ongewijzigd", (await readRow(r1))?.caseStatus === "open");
        answer = req => caseFor(req, "/overdracht", k1, "handled", { registered_at: "2026-12-01T06:00:01.000Z" });
        await reconcileInputCases();
        check("N04 ander moment in het antwoord: ongewijzigd", (await readRow(r1))?.caseStatus === "open");
        // N03: sessie verloopt tussen vraag en schrijven.
        const realNow = Date.now;
        answer = req => caseFor(req, "/overdracht", k1, "handled");
        onStatus = async () => { Date.now = () => realNow() + 2 * 3600 * 1000; };
        try { await reconcileInputCases(); } finally { Date.now = realNow; onStatus = null; }
        check("N03 verlopen sessie bij het schrijven: ongewijzigd", (await readRow(r1))?.caseStatus === "open");
        // Sessiewissel tijdens de opvraag.
        onStatus = async () => { sessie.token = token("b"); };
        await reconcileInputCases();
        onStatus = null; sessie.token = aToken;
        check("D164 sessiewissel tijdens opvraag: ongewijzigd", (await readRow(r1))?.caseStatus === "open" && seen.at(-1).authorization === "Bearer " + aToken);
        // N05: eerder bevestigd, nu bij een geldige opvraag niet meer: rood en niet te verwijderen.
        answer = () => [];
        await reconcileInputCases();
        const missing = await readRow(r1);
        await removeAction(r1, missing);
        check("N05 bevestiging vervalt: rood, niet te verwijderen", missing?.caseStatus === "missing" && latestStatus.fout === 1 && !!(await readRow(r1)));
        // Netwerkfout bij de opvraag verandert niets.
        const savedFetch = window.fetch;
        window.fetch = async (url, options) => url === "/conflicten/offline-invoer/status" ? Promise.reject(new TypeError("Fictief offline")) : savedFetch(url, options);
        await reconcileInputCases();
        window.fetch = savedFetch;
        check("N05 netwerkfout: ongewijzigd", (await readRow(r1))?.caseStatus === "missing");
        // Afgehandeld: gearchiveerd, niet gewist; telt niet meer mee.
        answer = req => caseFor(req, "/overdracht", k1, "handled");
        await reconcileInputCases();
        const archived = await readRow(r1);
        check("D164 afgehandeld: gearchiveerd in IndexedDB, niet gewist", archived?.caseStatus === "handled" && archived.caseId === caseId(k1) &&
          latestStatus.archived === 1 && latestStatus.fout === 0 && latestStatus.beoordeling === 0);
        await removeAction(r1, archived);
        check("D164 gearchiveerde regel niet te verwijderen en niet verstuurd", !!(await readRow(r1)) && !sent.some(x => x.url === "/overdracht" && sent.length > 1));
        const k2 = "22222222-2222-4222-8222-222222222222";
        const r2 = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: k2 });
        answer = req => caseFor(req, "/overdracht", k2, "rejected");
        await reconcileInputCases();
        check("D164 afgewezen: gearchiveerd", (await readRow(r2))?.caseStatus === "rejected");
        check("D164 gearchiveerde regels niet opnieuw opgevraagd", !seen.at(-1).req.some(r => r.request_key === k1));
        // Andere gebruiker op deze pc: niet opgevraagd en niet gewijzigd.
        const kB = "33333333-3333-4333-8333-333333333333";
        const rB = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kB, userId: "b", operatorId: "persoon-b" });
        answer = req => caseFor(req, "/overdracht", kB, "handled");
        seen.length = 0;
        await reconcileInputCases();
        check("D164 regel van een andere gebruiker niet opgevraagd of gewijzigd", seen.every(x => !x.req.some(r => r.request_key === kB)) && !(await readRow(rB)).caseId);
        await opslag.weg("wachtrij", rB);
        // Regel gewijzigd tussen opvraag en schrijven (ook alleen de registratiekoppeling).
        const kC = "44444444-4444-4444-8444-444444444444";
        const rC = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kC, registratieId: "r-oud" });
        answer = req => caseFor(req, "/overdracht", kC, "handled");
        onStatus = async () => { const cur = await readRow(rC); await opslag.zet("wachtrij", { ...cur, registratieId: "r-nieuw" }); };
        await reconcileInputCases();
        onStatus = null;
        check("N04 gewijzigde registratiekoppeling: ongewijzigd", !(await readRow(rC)).caseId);
        await opslag.weg("wachtrij", rC);
        // Oude regel zonder eigen sleutel en zonder id: dezelfde sha256 als de server.
        const old = { pad: "/overdracht", body: { notitie: "oud formaat" }, status: "fout", fout: "Fictief geweigerd" };
        const rOld = await addRow(old);
        const data = new TextEncoder().encode(JSON.stringify(["a", old.pad, at, old.body]));
        const hash = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", data)), b => b.toString(16).padStart(2, "0")).join("");
        answer = () => [];
        await verwerk();
        check("D164 oude regel zonder bevestiging: rood", !(await readRow(rOld)).caseId && latestStatus.fout >= 1 && seen.at(-1).req.some(r => r.request_key === hash));
        answer = req => caseFor(req, "/overdracht", hash, "handled", { payload: { notitie: "oud formaat" } });
        await reconcileInputCases();
        check("D164 oude regel na positieve servermatch op de hash gearchiveerd", (await readRow(rOld))?.caseStatus === "handled");
        // N06: afgewezen start blijft als blokkade; een open formulier kan niets meer versturen.
        const startId = "55555555-5555-4555-8555-555555555555";
        const rStart = await addRow({ pad: "/registraties", registratieId: reg.id, body: { id: startId }, status: "beoordeling", serverRejected: true, fout: "Fictief" });
        answer = req => caseFor(req, "/registraties", startId, "rejected", { payload: { id: startId } });
        await reconcileInputCases();
        check("N06 afgewezen start gearchiveerd en blijft staan", (await readRow(rStart))?.caseStatus === "rejected");
        sent.length = 0;
        await weigert("N06 open formulier na afgewezen start: geen nieuwe invoer", () =>
          slaWaardenOp(reg, [{ code: "P", setting: null, gemeten: 7 }]), /Startregistratie niet bevestigd/);
        const rNext = await addRow({ pad: "/registraties/"+reg.id+"/waarden", registratieId: reg.id, body: { waarden: [] }, status: "wacht", requestKey: "66666666-6666-4666-8666-666666666666" });
        await verwerk();
        check("N06 al wachtende vervolgactie niet verstuurd, lokaal tegengehouden", sent.length === 0 && (await readRow(rNext))?.status === "beoordeling");
        await opslag.weg("wachtrij", rNext); await opslag.weg("wachtrij", rStart);
        // N07: een geweigerde lotvorming blokkeert de afronding van die lotregistratie.
        const lotReg = "77777777-7777-4777-8777-777777777777";
        const rLot = await addRow({ pad: "/lots", registratieId: lotReg, body: { id: "77777777-7777-4777-8777-777777777778", registratieId: lotReg }, status: "fout", serverRejected: true, fout: "Fictief" });
        const rDone = await addRow({ pad: "/registraties/"+lotReg+"/afronden", registratieId: lotReg, body: {}, status: "wacht", requestKey: "88888888-8888-4888-8888-888888888888" });
        sent.length = 0;
        await verwerk();
        await removeAction(rLot);
        check("N07 afronding na geweigerde lotvorming niet verstuurd; lotvorming niet te verwijderen", sent.length === 0 &&
          (await readRow(rDone))?.status === "beoordeling" && !!(await readRow(rLot)));
        await opslag.weg("wachtrij", rDone); await opslag.weg("wachtrij", rLot);
        // Twee gelijktijdige opruimers: één keer gearchiveerd, andere regel ongemoeid.
        const kT = "99999999-9999-4999-8999-999999999991";
        const rT = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kT });
        const rKeep = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: "99999999-9999-4999-8999-999999999992" });
        answer = req => caseFor(req, "/overdracht", kT, "handled");
        await Promise.all([reconcileInputCases(), reconcileInputCases()]);
        check("D164 twee gelijktijdige opvragers: alleen de bedoelde regel gearchiveerd", (await readRow(rT))?.caseStatus === "handled" && !(await readRow(rKeep)).caseId);
        // G-161-B3 P01: een gearchiveerde zaak is definitief; een later 'open' of leeg antwoord verandert niets.
        answer = req => caseFor(req, "/overdracht", kT, "open");
        await reconcileInputCases();
        answer = () => [];
        await reconcileInputCases();
        check("P01 archief definitief: later open of leeg antwoord verandert niets", (await readRow(rT))?.caseStatus === "handled");
        // P06: twee regels met hetzelfde pad en dezelfde sleutel, andere tijden; alleen de buurregel krijgt een antwoord.
        const kSame = "eeeeeeee-eeee-4eee-8eee-000000000001";
        const rA = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kSame, aangemaakt: "2026-12-01T08:00:00.000Z" });
        const rBuur = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kSame, aangemaakt: "2026-12-01T09:00:00.000Z" });
        answer = req => req.filter(r => r.request_key === kSame).map(r => ({ ...r, case_id: caseId(kSame + r.registered_at), status: "open", payload: {} }));
        await reconcileInputCases();
        check("P06 elk eigen moment een eigen zaak", (await readRow(rA))?.caseId !== (await readRow(rBuur))?.caseId && (await readRow(rA))?.caseStatus === "open");
        answer = req => req.filter(r => r.request_key === kSame && r.registered_at === "2026-12-01T09:00:00.000Z").map(r => ({ ...r, case_id: caseId(kSame + r.registered_at), status: "open", payload: {} }));
        await reconcileInputCases();
        check("P06 geldige match voor de buurregel: de andere regel wordt missing", (await readRow(rA))?.caseStatus === "missing" && (await readRow(rBuur))?.caseStatus === "open");
        // P06: twee lokale regels met exact hetzelfde verzoek: niet te onderscheiden, rood laten.
        const kDup = "eeeeeeee-eeee-4eee-8eee-000000000002";
        const rD1 = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kDup });
        const rD2 = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kDup });
        answer = req => caseFor(req, "/overdracht", kDup, "handled");
        await reconcileInputCases();
        check("P06/Q07 dubbele lokale regels blijven rood en worden niet opgevraagd", !(await readRow(rD1)).caseId && !(await readRow(rD2)).caseId &&
          !seen.at(-1).req.some(r => r.request_key === kDup));
        // P07: andere opgeslagen inhoud: geen koppeling.
        const kPay = "eeeeeeee-eeee-4eee-8eee-000000000003";
        const rPay = await addRow({ pad: "/overdracht", body: { notitie: "lokaal" }, status: "fout", serverRejected: true, requestKey: kPay });
        answer = req => caseFor(req, "/overdracht", kPay, "handled", { payload: { notitie: "anders" } });
        await reconcileInputCases();
        check("P07 andere inhoud op de server: ongewijzigd", !(await readRow(rPay)).caseId);
        answer = req => caseFor(req, "/overdracht", kPay, "open", { payload: { notitie: "lokaal" } });
        await reconcileInputCases();
        check("P07 gelijke inhoud (veldvolgorde los): gekoppeld", (await readRow(rPay))?.caseStatus === "open");
        // #170 (D174): de server bewaart alleen bekende velden. Dezelfde inhoud zonder onbekende velden hoort bij deze regel;
        // een andere waarde of een veld dat hier niet staat, niet.
        for (const [label, serverPayload, linked] of [
          ["#170 server zonder onbekende velden (ook in een lijst): gekoppeld", { waarden: [{ veldcode: "P", gemeten: 1 }] }, true],
          ["#170 server met een andere waarde: niet gekoppeld", { waarden: [{ veldcode: "P", gemeten: 2 }] }, false],
          ["#170 server met een veld dat hier niet staat: niet gekoppeld", { waarden: [{ veldcode: "P", gemeten: 1, setting: 3 }] }, false],
          ["#170 server met een kortere lijst: niet gekoppeld", { waarden: [] }, false]]) {
          const kSub = "eeeeeeee-eeee-4eee-8eee-0000000017" + String(Math.floor(Math.random() * 90) + 10);
          const rSub = await addRow({ pad: "/overdracht", body: { waarden: [{ veldcode: "P", gemeten: 1, onbekend: "fictief" }], extra: { x: 1 } }, status: "fout", serverRejected: true, requestKey: kSub });
          answer = req => caseFor(req, "/overdracht", kSub, "open", { payload: serverPayload });
          await reconcileInputCases();
          check(label, linked ? (await readRow(rSub))?.caseStatus === "open" : !(await readRow(rSub)).caseId);
          await opslag.weg("wachtrij", rSub);
        }
        // P08: een regel met een ongeldig moment gaat niet mee en blokkeert de rest niet.
        const rBadAt = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: "eeeeeeee-eeee-4eee-8eee-000000000004", aangemaakt: "2026-02-31T06:00:00.000Z" });
        seen.length = 0;
        await reconcileInputCases();
        check("P08 ongeldig moment niet opgevraagd", seen.length === 1 && !seen[0].req.some(r => r.registered_at === "2026-02-31T06:00:00.000Z") && !(await readRow(rBadAt)).caseId);
        // P03: een geweigerde start van een andere operator blokkeert ook deze operator (hele pc), zonder diens reden te tonen.
        const otherStart = await addRow({ pad: "/registraties", registratieId: reg.id, body: { id: reg.id }, status: "beoordeling", serverRejected: true,
          fout: "Geheime fictieve reden", userId: "b", operatorId: "persoon-b" });
        let refusal = "";
        try { await slaWaardenOp(reg, [{ code: "P", setting: null, gemeten: 8 }]); } catch (e) { refusal = String(e); }
        check("P03 blokkade op de hele pc, zonder reden van de andere operator", /Startregistratie niet bevestigd op deze pc/.test(refusal) && !refusal.includes("Geheime"));
        const { corrigeer } = await import("/invoer/src/registraties.ts");
        sent.length = 0;
        await weigert("P03 ook de directe correctie geweigerd", () => corrigeer(reg, "P", 9, null, "Fictieve correctie"), /Startregistratie niet bevestigd/);
        const rOwnNext = await addRow({ pad: "/registraties/"+reg.id+"/waarden", body: { waarden: [] }, status: "wacht", requestKey: "eeeeeeee-eeee-4eee-8eee-000000000005" });
        await verwerk();
        check("P03 oudere vervolgactie zonder registratieId afgeleid uit het pad en tegengehouden", sent.length === 0 && (await readRow(rOwnNext))?.status === "beoordeling");
        await opslag.weg("wachtrij", otherStart); await opslag.weg("wachtrij", rOwnNext);
        // P04: een gearchiveerde meting is geen lopende wijziging.
        const { heeftWachtende } = await import("/invoer/src/wachtrij.ts");
        const regX = "eeeeeeee-eeee-4eee-8eee-000000000006";
        const rMeas = await addRow({ pad: "/registraties/"+regX+"/waarden", registratieId: regX, body: { waarden: [] }, status: "fout", serverRejected: true,
          requestKey: "eeeeeeee-eeee-4eee-8eee-000000000007", caseId: "aaaaaaaa-1111-4111-8111-777777777777", caseStatus: "rejected" });
        check("P04 gearchiveerde meting telt niet als lopende wijziging", !(await heeftWachtende(regX)));
        await opslag.weg("wachtrij", rMeas);
        // #177 (D174): invoer van een collega met een centrale zaak. Afgesloten: de pc archiveert zelf (alleen de status, geen
        // inhoud); open: houdt het besluit tegen, met de melding dat het bij de ploegleider ligt.
        {
          const { waitingOnlyForReview, isArchived: archived177 } = await import("/invoer/src/wachtrij.ts");
          const { beslisKeuring, REVIEW_PENDING_MESSAGE } = await import("/invoer/src/registraties.ts");
          const regY = "eeeeeeee-eeee-4eee-8eee-000000001771", caseOpen = "aaaaaaaa-1777-4177-8177-000000000001", caseClosed = "aaaaaaaa-1777-4177-8177-000000000002";
          const colleague = (caseIdValue, n) => addRow({ pad: "/registraties/"+regY+"/waarden", registratieId: regY, body: { waarden: [{ veldcode: "P", gemeten: n }] },
            status: "beoordeling", fout: "Door een ploegleider naar Invoer ter beoordeling gestuurd; wordt niet verstuurd", userId: "b", operatorId: "persoon-b",
            operatornaam: "Fictieve collega", requestKey: "eeeeeeee-eeee-4eee-8eee-00000000177" + n, caseId: caseIdValue, caseStatus: "open" });
          const rOpen = await colleague(caseOpen, 1), rClosed = await colleague(caseClosed, 2);
          // G-170-B1 V04: de optimistische kopie van de collega moet na het archiveren ongeldig zijn.
          const { registratieSleutel: sleutel177 } = await import("/invoer/src/registratieopslag.ts");
          const colleagueCopy = sleutel177(regY, "b:persoon-b");
          await opslag.zet("cache", { id: regY, product: "P1", stapcode: "PS1", lokaal: true, keuring: null, velden: [], fictiefZichtbaar: 1 }, colleagueCopy);
          let asked = [], zaakAnswer = () => [];
          const before177 = onPost;
          onPost = async (url, options) => {
            if (url === "/conflicten/offline-invoer/zaakstatus") { const b = JSON.parse(options.body); asked.push(b); return new Response(JSON.stringify(zaakAnswer(b.cases)), { status: 200 }); }
            return before177 ? before177(url, options) : new Response(JSON.stringify({ fout: "Fictieve serverfout" }), { status: 500 });
          };
          const regForDecision = { id: regY, product: "P1", stapcode: "PS1", keuring: { id: "k177", status: "open" }, velden: [] };
          await weigert("#177 open zaken van een collega: besluit wacht op de ploegleider, met die melding", () => beslisKeuring(regForDecision, "vrijgegeven", null, "fictief"),
            new RegExp(REVIEW_PENDING_MESSAGE.slice(0, 40)));
          zaakAnswer = ids => ids.map(id => ({ case_id: id, status: id === caseClosed ? "handled" : "open" }));
          await reconcileInputCases();
          const closedNow = await readRow(rClosed), openNow = await readRow(rOpen);
          check("#177 alleen zaak-ID's gevraagd, geen inhoud of naam", asked.length >= 1 && asked.every(b => Object.keys(b).join() === "cases") &&
            asked.at(-1).cases.includes(caseOpen) && asked.at(-1).cases.includes(caseClosed) && !JSON.stringify(asked).includes("Fictieve collega"));
          check("#177 kopie van de collega ongeldig na het archiveren", (await opslag.haal("cache", colleagueCopy))?.staleAfterRejection === true);
          check("#177 afgesloten zaak van een collega gearchiveerd; open zaak ongewijzigd", archived177(closedNow) && closedNow.caseStatus === "handled" &&
            openNow.caseStatus === "open" && !archived177(openNow));
          check("#177 open zaak houdt nog tegen", await heeftWachtende(regY) && await waitingOnlyForReview(regY));
          zaakAnswer = ids => ids.map(id => ({ case_id: id, status: "rejected" }));
          await reconcileInputCases();
          check("#177 ook de open zaak afgesloten: niets houdt de registratie nog tegen", !(await heeftWachtende(regY)) && (await readRow(rOpen)).caseStatus === "rejected");
          // Een ongevraagd of onleesbaar antwoord verandert niets.
          const rOther = await colleague("aaaaaaaa-1777-4177-8177-000000000003", 3);
          zaakAnswer = () => [{ case_id: "aaaaaaaa-1777-4177-8177-000000000099", status: "handled" }];
          await reconcileInputCases();
          check("#177 ongevraagd antwoord: niets gearchiveerd", (await readRow(rOther)).caseStatus === "open");
          zaakAnswer = ids => ids.map(id => ({ case_id: id, status: "verwijderd" }));
          await reconcileInputCases();
          check("#177 onbekende status: niets gearchiveerd", (await readRow(rOther)).caseStatus === "open");
          for (const r of [rOpen, rClosed, rOther]) await opslag.weg("wachtrij", r);
          await opslag.weg("cache", colleagueCopy);
          onPost = before177;
        }
        // ---- G-161-B4 ----
        const wq = await import("/invoer/src/wachtrij.ts");
        // Q01: sessiewissel tijdens een verzending: geaccepteerd verzoek weg, weigering vastgelegd voor A, ronde stopt.
        for (const [code, expectRow] of [[200, false], [409, true]]) {
          for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
          sessie.token = aToken;
          const q1 = await addRow({ pad: "/overdracht", body: { id: "f1f1f1f1-0000-4000-8000-00000000000" + (code === 200 ? "1" : "2") }, status: "wacht" });
          const q1b = await addRow({ pad: "/overdracht", body: { id: "f1f1f1f1-0000-4000-8000-00000000001" + (code === 200 ? "1" : "2") }, status: "wacht" });
          sent.length = 0;
          onPost = async () => { sessie.token = token("b"); return new Response(code === 200 ? "{}" : JSON.stringify({ fout: "Fictief geweigerd" }), { status: code }); };
          await verwerk(); await wq.queueIdle();
          onPost = null; sessie.token = aToken;
          const after = await readRow(q1);
          check(`Q01 sessiewissel tijdens verzending (${code}): ${expectRow ? "weigering vastgelegd voor A" : "geaccepteerd verzoek verwijderd"}, ronde gestopt`,
            sent.length === 1 && (expectRow ? after?.status === "fout" && after.userId === "a" : !after) && (await readRow(q1b))?.status === "wacht");
          await opslag.weg("wachtrij", q1b); if (after) await opslag.weg("wachtrij", q1);
        }
        // Q10: twee gelijktijdige verwerk-aanroepen: één gedeelde belofte dekt beide rondes.
        const q10 = await addRow({ pad: "/overdracht", body: { id: "f1f1f1f1-0000-4000-8000-000000000021" }, status: "wacht" });
        sent.length = 0;
        onPost = async () => { throw new TypeError("Fictief offline"); };
        const p1 = verwerk(); const p2 = verwerk();
        await wq.queueIdle();
        const attemptsAtIdle = sent.length;
        await Promise.all([p1, p2]);
        onPost = null;
        check("Q10 queueIdle wacht tot ook de tweede aangevraagde ronde klaar is", attemptsAtIdle === 2 && sent.length === 2 && (await readRow(q10))?.status === "wacht");
        await opslag.weg("wachtrij", q10);
        // Q09: een vastgelopen statusvraag en een stokkend antwoord houden het slot niet vast.
        wq.setQueueRequestTimeout(300);
        const q9 = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: "f1f1f1f1-0000-4000-8000-000000000031" });
        statusResponder = (options) => new Promise((_, reject) => options.signal.addEventListener("abort", () => reject(new DOMException("Afgebroken", "AbortError"))));
        const t0 = Date.now();
        const hung = await reconcileInputCases();
        check("Q09 vastgelopen statusvraag na de termijn afgebroken, niets veranderd", hung === false && Date.now() - t0 < 3000 && !(await readRow(q9)).caseId);
        statusResponder = (options) => new Response(new ReadableStream({ start(c) { options.signal.addEventListener("abort", () => c.error(new DOMException("Afgebroken", "AbortError"))); } }), { status: 200 });
        const stalled = await reconcileInputCases();
        statusResponder = null;
        const q9s = await addRow({ pad: "/overdracht", body: { id: "f1f1f1f1-0000-4000-8000-000000000032" }, status: "wacht" });
        onPost = (url, options) => new Response(new ReadableStream({ start(c) { options.signal.addEventListener("abort", () => c.error(new DOMException("Afgebroken", "AbortError"))); } }), { status: 200 });
        sent.length = 0;
        await verwerk(); await wq.queueIdle();
        onPost = null;
        wq.setQueueRequestTimeout(20000);
        check("Q09 stokkend antwoord: statusvraag afgebroken, verzending onzeker, regel blijft wachten", stalled === false && sent.length === 1 &&
          (await readRow(q9s))?.status === "wacht" && (await navigator.locks.query()).held.length === 0);
        await opslag.weg("wachtrij", q9); await opslag.weg("wachtrij", q9s);
        // Q02: keuringsbesluit en conflictoplossing geblokkeerd na een geweigerde lotvorming van een andere operator.
        const regQ2 = "f2f2f2f2-0000-4000-8000-000000000001";
        const lotB = await addRow({ pad: "/lots", registratieId: regQ2, body: { id: "f2f2f2f2-0000-4000-8000-000000000002", registratieId: regQ2 }, status: "beoordeling",
          serverRejected: true, caseId: "aaaaaaaa-1111-4111-8111-f20000000001", caseStatus: "rejected", userId: "b", operatorId: "persoon-b" });
        const { beslisKeuring, losConflictOp } = await import("/invoer/src/registraties.ts");
        sent.length = 0;
        await weigert("Q02 keuringsbesluit geblokkeerd", () => beslisKeuring({ ...reg, id: regQ2, lokaal: false, keuring: { id: "k-fictief" } }, "vrijgegeven", null, "fictief"), /Startregistratie niet bevestigd/);
        await weigert("Q02 conflictoplossing geblokkeerd", () => losConflictOp({ ...reg, id: regQ2 }, "c-fictief", "bestaand", null), /Startregistratie niet bevestigd/);
        check("Q02 niets verstuurd", sent.length === 0);
        await opslag.weg("wachtrij", lotB);
        // Q03: UUID in hoofdletters bij de start, kleine letters bij het vervolg: toch geblokkeerd.
        const upper = "F3F3F3F3-AAAA-4AAA-8AAA-00000000000A";
        const startU = await addRow({ pad: "/registraties", body: { id: upper }, status: "beoordeling", serverRejected: true,
          caseId: "aaaaaaaa-1111-4111-8111-f30000000001", caseStatus: "rejected", userId: "b", operatorId: "persoon-b" });
        const nextL = await addRow({ pad: "/registraties/" + upper.toLowerCase() + "/waarden", body: { waarden: [] }, status: "wacht" });
        sent.length = 0;
        await verwerk(); await wq.queueIdle();
        check("Q03 hoofdletter-/kleineletter-UUID: vervolg tegengehouden, niet verstuurd", sent.length === 0 && (await readRow(nextL))?.status === "beoordeling" &&
          !!(await wq.blockedRegistration(upper.toLowerCase())));
        await opslag.weg("wachtrij", startU); await opslag.weg("wachtrij", nextL);
        // Q04/R01: met leesrecht is de optimistische kopie offline eerst leesbaar; na afwijzing niet meer, ook niet tijdens
        // een lopende lezing of vanuit een open formulier (G-161-B5).
        const { registratieSleutel, STALE_COPY_MESSAGE } = await import("/invoer/src/registratieopslag.ts");
        const { registratie } = await import("/invoer/src/registraties.ts");
        projectie.products.push({ product: "P1", permission: "execution.read" });
        await vernieuwRechten();
        const regQ4 = "f4f4f4f4-0000-4000-8000-000000000001";
        const keyQ4 = registratieSleutel(regQ4, "a:persoon-a");
        const offlineGet = (url) => url.startsWith("/registraties/") ? Promise.reject(new TypeError("Fictief offline")) : undefined;
        getResponder = offlineGet;
        await opslag.zet("cache", { ...reg, id: regQ4, lokaal: true, keuring: null, fictiefZichtbaar: 8 }, keyQ4);
        const measKey = "f4f4f4f4-0000-4000-8000-000000000002";
        const meas = await addRow({ pad: "/registraties/" + regQ4 + "/waarden", registratieId: regQ4, body: { waarden: [{ id: "m1" }] }, status: "fout", serverRejected: true, requestKey: measKey });
        const beforeQ4 = await registratie(regQ4);
        check("Q04 vóór afwijzing: optimistische kopie offline leesbaar (waarde 8)", beforeQ4?.fictiefZichtbaar === 8);
        // Lopende lezing: de GET blijft hangen, intussen wordt de zaak afgewezen en gearchiveerd.
        let releaseGet;
        getResponder = (url) => url.startsWith("/registraties/") ? new Promise((_, reject) => { releaseGet = () => reject(new TypeError("Fictief offline")); }) : undefined;
        const pendingRead = registratie(regQ4).then(r => ({ ok: r }), e => ({ error: String(e) }));
        await new Promise(r => setTimeout(r, 50));
        answer = req => caseFor(req, "/registraties/" + regQ4 + "/waarden", measKey, "rejected", { payload: { waarden: [{ id: "m1" }] } });
        await reconcileInputCases();
        releaseGet();
        const raced = await pendingRead;
        getResponder = offlineGet;
        check("R01 lopende lezing na archivering: geen oude waarde, wel de specifieke melding", !raced.ok && raced.error.includes(STALE_COPY_MESSAGE) && (await readRow(meas))?.caseStatus === "rejected");
        let afterQ4 = "geen fout";
        try { await registratie(regQ4); } catch (e) { afterQ4 = String(e); }
        check("Q04 na afwijzing: offline de specifieke melding", afterQ4.includes(STALE_COPY_MESSAGE));
        // Open formulier met de oude kopie: geen nieuwe optimistische invoer, markering blijft.
        const queuedBefore = (await opslag.alle("wachtrij")).length;
        await weigert("R01 open formulier op ongeldige kopie geweigerd", () => slaWaardenOp(beforeQ4, [{ code: "P", setting: null, gemeten: 5 }]), /centraal afgewezen of afgehandeld/);
        check("R01 niets bijgezet en markering behouden", (await opslag.alle("wachtrij")).length === queuedBefore && (await opslag.haal("cache", keyQ4))?.staleAfterRejection === true);
        // Een nieuwe serverversie maakt de kopie weer bruikbaar.
        getResponder = (url) => url === "/registraties/" + regQ4 ? new Response(JSON.stringify({ ...reg, id: regQ4, lokaal: false, keuring: null, fictiefZichtbaar: 4 }), { status: 200 }) : undefined;
        const fresh = await registratie(regQ4);
        getResponder = offlineGet;
        const offlineFresh = await registratie(regQ4);
        check("Q04 na nieuwe serverversie: markering weg, offline de serverwaarde 4", fresh?.fictiefZichtbaar === 4 && offlineFresh?.fictiefZichtbaar === 4 &&
          !(await opslag.haal("cache", keyQ4))?.staleAfterRejection);
        // R03: een bevestigde serverkopie (lokaal=false) wordt bij een latere afwijzing niet ongeldig gemaakt.
        const measKey2 = "f4f4f4f4-0000-4000-8000-000000000003";
        const meas2 = await addRow({ pad: "/registraties/" + regQ4 + "/waarden", registratieId: regQ4, body: { waarden: [{ id: "m2" }] }, status: "fout", serverRejected: true, requestKey: measKey2 });
        answer = req => caseFor(req, "/registraties/" + regQ4 + "/waarden", measKey2, "rejected", { payload: { waarden: [{ id: "m2" }] } });
        await reconcileInputCases();
        check("R03 bevestigde serverkopie blijft bruikbaar na latere afwijzing", (await readRow(meas2))?.caseStatus === "rejected" &&
          !(await opslag.haal("cache", keyQ4))?.staleAfterRejection && (await registratie(regQ4))?.fictiefZichtbaar === 4);
        // ---- G-161-B6 ----
        const fieldP = (r) => r?.velden?.find(v => v.code === "P")?.waarde?.gemeten;
        const registrationOfLower = (a) => (a.registratieId ?? "").toLowerCase();
        const freshCase = async (id, key, payload) => {
          const row = await addRow({ pad: "/registraties/" + id + "/waarden", registratieId: id, body: payload, status: "fout", serverRejected: true, requestKey: key });
          return row;
        };
        // S01: lezing A houdt oude X=8 vast; na afwijzing haalt lezing B de serverwaarde 4; A eindigt offline en geeft 4.
        const regS1 = "a1a1a1a1-0000-4000-8000-000000000001";
        const keyS1 = registratieSleutel(regS1, "a:persoon-a");
        await opslag.zet("cache", { ...reg, id: regS1, lokaal: true, keuring: null, fictiefZichtbaar: 8 }, keyS1);
        const caseS1 = "a1a1a1a1-0000-4000-8000-000000000002";
        await freshCase(regS1, caseS1, { waarden: [{ id: "s1" }] });
        let releaseA; let getCalls = 0;
        getResponder = (url) => {
          if (url !== "/registraties/" + regS1) return url.startsWith("/registraties/") ? Promise.reject(new TypeError("Fictief offline")) : undefined;
          getCalls++;
          if (getCalls === 1) return new Promise((_, reject) => { releaseA = () => reject(new TypeError("Fictief offline")); });
          return new Response(JSON.stringify({ ...reg, id: regS1, lokaal: false, keuring: null, fictiefZichtbaar: 4 }), { status: 200 });
        };
        const readA = registratie(regS1).then(r => ({ ok: r }), e => ({ error: String(e) }));
        await new Promise(r => setTimeout(r, 50));
        answer = req => caseFor(req, "/registraties/" + regS1 + "/waarden", caseS1, "rejected", { payload: { waarden: [{ id: "s1" }] } });
        await reconcileInputCases();
        const readB = await registratie(regS1);
        releaseA();
        const resultA = await readA;
        check("S01 lopende lezing na verversing geeft de actuele kopie (4), nooit de oude 8", readB?.fictiefZichtbaar === 4 && resultA.ok?.fictiefZichtbaar === 4);
        getResponder = offlineGet;
        // S02: oud formulier (X=8) na afwijzing en verversing naar 4: nieuwe invoer P=5 komt op de actuele kopie (4), niet op 8.
        const regS2 = "a2a2a2a2-0000-4000-8000-000000000001";
        const keyS2 = registratieSleutel(regS2, "a:persoon-a");
        await opslag.zet("cache", { ...reg, id: regS2, lokaal: true, keuring: null, fictiefZichtbaar: 8 }, keyS2);
        const caseS2 = "a2a2a2a2-0000-4000-8000-000000000002";
        await freshCase(regS2, caseS2, { waarden: [{ id: "s2" }] });
        const oldForm = await registratie(regS2);
        const oldFormValue = oldForm?.fictiefZichtbaar;
        answer = req => caseFor(req, "/registraties/" + regS2 + "/waarden", caseS2, "rejected", { payload: { waarden: [{ id: "s2" }] } });
        await reconcileInputCases();
        getResponder = (url) => url === "/registraties/" + regS2 ? new Response(JSON.stringify({ ...reg, id: regS2, lokaal: false, keuring: null, fictiefZichtbaar: 4 }), { status: 200 }) : undefined;
        await registratie(regS2);
        getResponder = offlineGet;
        await slaWaardenOp(oldForm, [{ code: "P", setting: null, gemeten: 5 }]);
        const afterS2 = await registratie(regS2);
        check("S02 oud formulier: alleen de nieuwe wijziging op de actuele kopie (4 met P=5), nooit 8", oldFormValue === 8 &&
          afterS2?.fictiefZichtbaar === 4 && fieldP(afterS2) === 5 && oldForm.fictiefZichtbaar === 4);
        // S03: afwijzing precies tussen de voorcontrole en de opslagtransactie: transactie weigert, niets bijgezet, markering blijft.
        const regS3 = "a3a3a3a3-0000-4000-8000-000000000001";
        const keyS3 = registratieSleutel(regS3, "a:persoon-a");
        await opslag.zet("cache", { ...reg, id: regS3, lokaal: true, keuring: null, fictiefZichtbaar: 8 }, keyS3);
        const caseS3 = "a3a3a3a3-0000-4000-8000-000000000002";
        await freshCase(regS3, caseS3, { waarden: [{ id: "s3" }] });
        const formS3 = await registratie(regS3);
        const realAdd = opslag.voegActiesToe;
        opslag.voegActiesToe = async (...args) => {
          answer = req => caseFor(req, "/registraties/" + regS3 + "/waarden", caseS3, "rejected", { payload: { waarden: [{ id: "s3" }] } });
          await reconcileInputCases();
          return realAdd.apply(opslag, args);
        };
        const countS3 = (await opslag.alle("wachtrij")).length;
        let errS3 = "";
        try { await slaWaardenOp(formS3, [{ code: "P", setting: null, gemeten: 5 }]); } catch (e) { errS3 = String(e); } finally { opslag.voegActiesToe = realAdd; }
        check("S03 afwijzing tijdens het opslaan: transactie weigert, niets bijgezet, markering blijft", errS3.includes(STALE_COPY_MESSAGE) &&
          (await opslag.alle("wachtrij")).length === countS3 && (await opslag.haal("cache", keyS3))?.staleAfterRejection === true && (await opslag.haal("cache", keyS3))?.fictiefZichtbaar === 8);
        // S04: een identieke regel verschijnt tijdens de statusvraag: geen koppeling en de kopie blijft ongemoeid.
        const regS4 = "a4a4a4a4-0000-4000-8000-000000000001";
        const keyS4 = registratieSleutel(regS4, "a:persoon-a");
        await opslag.zet("cache", { ...reg, id: regS4, lokaal: true, keuring: null, fictiefZichtbaar: 8 }, keyS4);
        const caseS4 = "a4a4a4a4-0000-4000-8000-000000000002";
        const rowS4 = await freshCase(regS4, caseS4, { waarden: [{ id: "s4" }] });
        answer = req => caseFor(req, "/registraties/" + regS4 + "/waarden", caseS4, "rejected", { payload: { waarden: [{ id: "s4" }] } });
        onStatus = async () => { const cur = await readRow(rowS4); const { volgnr, ...copy } = cur; await opslag.zet("wachtrij", { ...copy, status: "wacht", serverRejected: undefined }); };
        await reconcileInputCases();
        onStatus = null;
        check("S04 laat duplicaat: geen koppeling en geen ongeldig-markering", !(await readRow(rowS4)).caseId && !(await opslag.haal("cache", keyS4))?.staleAfterRejection);
        // D164 (na G-161-B9): één sleutel per registratie, ID in kleine letters; invoer via een hoofdletter-ID en lezen in
        // kleine letters raken dezelfde kopie, en afwijzing maakt precies die kopie ongeldig.
        const regOne = "F5F5F5F5-0000-4000-8000-000000000001";
        const keyOne = registratieSleutel(regOne, "a:persoon-a");
        await opslag.zet("cache", { ...reg, id: regOne.toLowerCase(), lokaal: false, keuring: null }, keyOne);
        await slaWaardenOp({ ...reg, id: regOne, lokaal: false, keuring: null }, [{ code: "P", setting: null, gemeten: 6 }]);
        const caseOne = "f5f5f5f5-0000-4000-8000-000000000002";
        const rowOne = (await opslag.alle("wachtrij")).find(a => (a.registratieId ?? "").toLowerCase() === regOne.toLowerCase());
        const allCache = await opslag.alle("cache");
        const copiesOne = allCache.filter(c => (c.id ?? "").toLowerCase() === regOne.toLowerCase());
        await opslag.zet("wachtrij", { ...rowOne, status: "fout", serverRejected: true, requestKey: caseOne });
        answer = req => req.filter(r => r.request_key === (rowOne.body?.id ?? caseOne)).map(r => ({ ...r, case_id: caseId(caseOne), status: "rejected", payload: rowOne.body }));
        await reconcileInputCases();
        let errOne = "";
        try { await registratie(regOne.toLowerCase()); } catch (e) { errOne = String(e); }
        check("D164 één kopie onder één sleutel in kleine letters; afwijzing maakt die kopie ongeldig", copiesOne.length === 1 &&
          fieldP(await opslag.haal("cache", keyOne)) === 6 && (await opslag.haal("cache", keyOne))?.staleAfterRejection === true && errOne.includes(STALE_COPY_MESSAGE));
        await opslag.weg("wachtrij", rowOne.volgnr); await opslag.weg("cache", keyOne);
        for (const k of [keyS1, keyS2, keyS3, keyS4]) await opslag.weg("cache", k);
        // ---- G-161-B7 ----
        // T01: afwijzing precies tussen het lezen van de kopie en van de wachtrij: de lezer ziet één samenhangende stand.
        const regT1 = "b1b1b1b1-0000-4000-8000-000000000001";
        const keyT1 = registratieSleutel(regT1, "a:persoon-a");
        await opslag.zet("cache", { ...reg, id: regT1, lokaal: true, keuring: null, fictiefZichtbaar: 8 }, keyT1);
        const caseT1 = "b1b1b1b1-0000-4000-8000-000000000002";
        await freshCase(regT1, caseT1, { waarden: [{ id: "t1" }] });
        const realSnapshot = opslag.registrationSnapshot;
        let archivedDuringRead = false;
        opslag.registrationSnapshot = async (...args) => {
          const snap = await realSnapshot.apply(opslag, args);
          // Archiveren direct ná een momentopname: de oude lezer las hierna nog los de wachtrij.
          if (!archivedDuringRead) {
            archivedDuringRead = true;
            answer = req => caseFor(req, "/registraties/" + regT1 + "/waarden", caseT1, "rejected", { payload: { waarden: [{ id: "t1" }] } });
            await reconcileInputCases();
          }
          return snap;
        };
        let resultT1;
        try { resultT1 = await registratie(regT1).then(r => ({ ok: r }), e => ({ error: String(e) })); } finally { opslag.registrationSnapshot = realSnapshot; }
        const cachedT1 = await opslag.haal("cache", keyT1);
        check("T01 lezing toetst kopie en wachtrij als één stand; daarna geeft opnieuw lezen de melding", archivedDuringRead && cachedT1?.staleAfterRejection === true &&
          !resultT1.ok && resultT1.error?.includes(STALE_COPY_MESSAGE) &&
          String(await registratie(regT1).catch(e => e)).includes(STALE_COPY_MESSAGE));
        await opslag.weg("cache", keyT1);
        // T03: de actuele kopie mist het ingevoerde veld: hele invoer geweigerd, niets bijgezet.
        const regT3 = "d3d3d3d3-0000-4000-8000-000000000001";
        const keyT3 = registratieSleutel(regT3, "a:persoon-a");
        const formT3 = { ...reg, id: regT3, lokaal: false, keuring: null };
        await opslag.zet("cache", { ...formT3, velden: formT3.velden.filter(v => v.code !== "P") }, keyT3);
        const countT3 = (await opslag.alle("wachtrij")).length;
        await weigert("T03 veld ontbreekt in de actuele kopie: invoer geweigerd", () => slaWaardenOp(structuredClone(formT3), [{ code: "P", setting: null, gemeten: 5 }]), /intussen gewijzigd \(veld P/);
        check("T03 niets bijgezet en kopie ongewijzigd", (await opslag.alle("wachtrij")).length === countT3 && !(await opslag.haal("cache", keyT3)).velden.some(v => v.code === "P"));
        // T03: gewijzigde instructietekst en ontbrekend middel geweigerd.
        const { bevestigInstructie, chooseEquipment } = await import("/invoer/src/registraties.ts");
        const formT3b = { ...formT3, control_recipe: { ...(formT3.control_recipe ?? {}), instructies: [{ code: "I1", tekst: "Oude fictieve tekst" }],
          middelkeuze: [{ eis: "E1", gekozen: [], kandidaten: [{ middel: "M1" }] }] } };
        await opslag.zet("cache", { ...formT3b, control_recipe: { ...formT3b.control_recipe, instructies: [{ code: "I1", tekst: "Nieuwe fictieve tekst" }], middelkeuze: [{ eis: "E1", gekozen: [], kandidaten: [] }] } }, keyT3);
        await weigert("T03 instructietekst gewijzigd: bevestiging geweigerd", () => bevestigInstructie(structuredClone(formT3b), "I1"), /intussen gewijzigd \(instructie I1/);
        await weigert("T03 middel niet meer kandidaat: keuze geweigerd", () => chooseEquipment(structuredClone(formT3b), "E1", "M1"), /intussen gewijzigd|niet in de offline wachtrij/);
        check("T03 niets bijgezet bij instructie en middel", (await opslag.alle("wachtrij")).length === countT3);
        // T03: recht op het product van de actuele kopie opnieuw getoetst.
        await opslag.zet("cache", { ...formT3, product: "P2" }, keyT3);
        await weigert("T03 actuele kopie hoort bij een product zonder recht: geweigerd", () => slaWaardenOp(structuredClone(formT3), [{ code: "P", setting: null, gemeten: 5 }]), /Geen MES-bevoegdheid/);
        await opslag.weg("cache", keyT3);
        // ---- G-161-B8 ----
        const { bewaarEigenRegistratie } = await import("/invoer/src/registratieopslag.ts");
        // U01: na de eerste momentopname wordt de zaak afgewezen én schrijft een andere lezing de serverwaarde 4: nooit 8.
        const regU1 = "e1e1e1e1-0000-4000-8000-000000000001";
        const keyU1 = registratieSleutel(regU1, "a:persoon-a");
        await opslag.zet("cache", { ...reg, id: regU1, lokaal: true, keuring: null, fictiefZichtbaar: 8 }, keyU1);
        const caseU1 = "e1e1e1e1-0000-4000-8000-000000000002";
        await freshCase(regU1, caseU1, { waarden: [{ id: "u1" }] });
        const snapU1 = opslag.registrationSnapshot;
        let doneU1 = false;
        opslag.registrationSnapshot = async (...args) => {
          const snap = await snapU1.apply(opslag, args);
          if (!doneU1) {
            doneU1 = true;
            answer = req => caseFor(req, "/registraties/" + regU1 + "/waarden", caseU1, "rejected", { payload: { waarden: [{ id: "u1" }] } });
            await reconcileInputCases();
            await bewaarEigenRegistratie({ ...reg, id: regU1, lokaal: false, keuring: null, fictiefZichtbaar: 4 }, "a:persoon-a");
          }
          return snap;
        };
        let resultU1;
        try { resultU1 = await registratie(regU1).then(r => ({ ok: r }), e => ({ error: String(e) })); } finally { opslag.registrationSnapshot = snapU1; }
        check("U01 afwijzing plus verversing vóór de laatste toets: 4 of een veilige melding, nooit 8", doneU1 &&
          (resultU1.ok ? resultU1.ok.fictiefZichtbaar === 4 : !resultU1.error.includes("8")) && (await opslag.haal("cache", keyU1))?.fictiefZichtbaar === 4);
        await opslag.weg("cache", keyU1);
        // U03: oud formulier met hoofdletter-ID, actuele kopie in kleine letters: gewone invoer werkt.
        const regU3 = "e3e3e3e3-0000-4000-8000-00000000000a";
        await opslag.zet("cache", { ...reg, id: regU3, lokaal: false, keuring: null }, registratieSleutel(regU3, "a:persoon-a"));
        const countU3 = (await opslag.alle("wachtrij")).length;
        await slaWaardenOp({ ...reg, id: regU3.toUpperCase(), lokaal: false, keuring: null }, [{ code: "P", setting: null, gemeten: 6 }]);
        check("U03 andere hoofdletterspelling van hetzelfde ID: invoer bijgezet", (await opslag.alle("wachtrij")).length === countU3 + 1);
        for (const a of await opslag.alle("wachtrij")) if (registrationOfLower(a) === regU3) await opslag.weg("wachtrij", a.volgnr);
        await opslag.weg("cache", registratieSleutel(regU3, "a:persoon-a"));
        // U04: middelkeuze inhoudelijk getoetst, los van de offline-toelating; en een ontbrekende grondstof.
        const { applyEquipmentChoice, slaGrondstoffenOp } = await import("/invoer/src/registraties.ts");
        const baseU4 = { ...reg, id: "e4e4e4e4-0000-4000-8000-000000000001", control_recipe: { ...(reg.control_recipe ?? {}), middelkeuze: [{ eis: "E1", gekozen: [], kandidaten: [] }] } };
        let errU4 = "";
        try { applyEquipmentChoice(baseU4, "E1", "M1"); } catch (e) { errU4 = String(e); }
        const okU4 = applyEquipmentChoice({ ...baseU4, control_recipe: { ...baseU4.control_recipe, middelkeuze: [{ eis: "E1", gekozen: [], kandidaten: [{ middel: "M1" }] }] } }, "E1", "M1");
        check("U04 middel niet meer kandidaat: inhoudelijk geweigerd; wel kandidaat: gekozen", errU4.includes("intussen gewijzigd (middelenvereiste E1") &&
          okU4.control_recipe.middelkeuze[0].gekozen.includes("M1"));
        const regU4 = "e4e4e4e4-0000-4000-8000-000000000002";
        const keyU4 = registratieSleutel(regU4, "a:persoon-a");
        const formU4 = { ...reg, id: regU4, lokaal: false, keuring: null, grondstoffen: [{ code: "G1", naam: "Fictieve grondstof", gebruik: null }] };
        await opslag.zet("cache", { ...formU4, grondstoffen: [] }, keyU4);
        const countU4 = (await opslag.alle("wachtrij")).length;
        await weigert("U04 grondstof ontbreekt in de actuele kopie: geweigerd", () => slaGrondstoffenOp(structuredClone(formU4), [{ code: "G1", partij: "FICT-1", hoeveelheid: 1 }]), /intussen gewijzigd \(grondstof G1/);
        check("U04 niets bijgezet en kopie ongewijzigd", (await opslag.alle("wachtrij")).length === countU4 && (await opslag.haal("cache", keyU4)).grondstoffen.length === 0);
        await opslag.weg("cache", keyU4);
        getResponder = null;
        // Q05/Q06: acties() bevat nooit archief; alleen het wachtrijscherm leest het apart.
        check("Q05/Q06 acties() zonder archief, archivedActions() met", !(await wq.acties()).some(a => a.volgnr === meas) && (await wq.archivedActions()).some(a => a.volgnr === meas));
        await opslag.weg("wachtrij", meas); await opslag.weg("wachtrij", meas2); await opslag.weg("cache", keyQ4);
        // Q07: identieke verzoeken op positie 1 en 101 (99 andere ertussen) worden nooit gekoppeld.
        for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
        const dupKey = "f7f7f7f7-0000-4000-8000-000000000001";
        const d1 = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: dupKey });
        for (let i = 0; i < 99; i++) await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: "f7f7f7f7-1111-4111-8111-" + String(i).padStart(12, "0") });
        const d101 = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: dupKey });
        answer = req => caseFor(req, "/overdracht", dupKey, "handled");
        await reconcileInputCases(); await reconcileInputCases();
        check("Q07 dubbel verzoek over de groepsgrens: geen enkele koppeling", !(await readRow(d1)).caseId && !(await readRow(d101)).caseId);
        for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
        // Q08: één schermopening met één overgang: één statusvraag, één lezing van 'Mijn zaken'; open archief blijft open.
        const { wachtrijScherm } = await import("/invoer/src/schermen/zoek.ts");
        location.hash = "#/wachtrij";
        const k8 = "f8f8f8f8-0000-4000-8000-000000000001";
        await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: k8 });
        answer = req => caseFor(req, "/overdracht", k8, "handled");
        window.__mijnGets = 0; seen.length = 0;
        await wachtrijScherm();
        await new Promise(r => setTimeout(r, 300));
        const firstRender = { gets: window.__mijnGets, posts: seen.length, archive: !!document.querySelector("details.archief") };
        document.querySelector("details.archief").open = true;
        const k8b = "f8f8f8f8-0000-4000-8000-000000000002";
        await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: k8b });
        answer = req => [...caseFor(req, "/overdracht", k8, "handled"), ...caseFor(req, "/overdracht", k8b, "handled")];
        await reconcileInputCases();
        await new Promise(r => setTimeout(r, 300));
        check("Q08 één status-POST en één GET per overgang; open archief blijft open na verversen", firstRender.gets === 1 && firstRender.posts === 1 &&
          firstRender.archive && window.__mijnGets === 2 && document.querySelector("details.archief")?.open === true &&
          document.querySelector("details.archief summary")?.textContent === "Afgehandeld op de server (2)", JSON.stringify(firstRender) + " " + window.__mijnGets);
        location.hash = "";
        for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
        // R02: gelijk verzoek, één geweigerd en één nog wachtend (beide volgordes): nooit gekoppeld.
        for (const order of [["fout", "wacht"], ["wacht", "fout"]]) {
          for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
          const kMix = "f9f9f9f9-0000-4000-8000-00000000000" + (order[0] === "fout" ? "1" : "2");
          const m1 = await addRow({ pad: "/overdracht", body: {}, status: order[0], ...(order[0] === "fout" ? { serverRejected: true } : {}), requestKey: kMix });
          const m2 = await addRow({ pad: "/overdracht", body: {}, status: order[1], ...(order[1] === "fout" ? { serverRejected: true } : {}), requestKey: kMix });
          answer = req => caseFor(req, "/overdracht", kMix, "handled");
          seen.length = 0;
          await reconcileInputCases();
          check(`R02 gelijk verzoek ${order.join("+")}: niet opgevraagd en niet gekoppeld`, !(await readRow(m1)).caseId && !(await readRow(m2)).caseId &&
            !seen.some(x => x.req.some(r => r.request_key === kMix)));
        }
        for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
        // R04: een periodieke tik verlengt een lopende ronde niet.
        wq.setQueueRequestTimeout(300);
        const r4 = await addRow({ pad: "/overdracht", body: { id: "f9f9f9f9-0000-4000-8000-000000000010" }, status: "wacht" });
        sent.length = 0;
        onPost = (url, options) => new Promise((_, reject) => options.signal.addEventListener("abort", () => reject(new DOMException("Afgebroken", "AbortError"))));
        const running = verwerk();
        await new Promise(r => setTimeout(r, 50));
        void verwerk({ periodic: true }); void verwerk({ periodic: true });
        await running; await wq.queueIdle();
        onPost = null; wq.setQueueRequestTimeout(20000);
        check("R04 periodieke tikken tijdens een lopende ronde: één poging, regel blijft wachten", sent.length === 1 && (await readRow(r4))?.status === "wacht");
        await opslag.weg("wachtrij", r4);
        // #164: een late 401 op een verzoek van een eerdere sessie laat de nieuwe sessie ongemoeid. Verwachtingen vooraf:
        // (a) wissel A naar B: geen inlogvlag; de regel van A blijft van A en gaat nooit met het token van B mee;
        //     de regel van B wordt met het token van B verstuurd. (b) nieuw token voor A: dezelfde regel gaat met het
        //     nieuwe token. (c) 401 op het actuele token: vlag aan, regel blijft wachten, geen herhaling.
        const bearer = options => options.headers.authorization.slice("Bearer ".length);
        const clearQueue = async () => { for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr); };
        const unauthorized = () => new Response(JSON.stringify({ fout: "Sessie verlopen" }), { status: 401 });
        const renewed = "test." + btoa(JSON.stringify({ sub: "a", operatorId: "persoon-a", rol: "operator", exp: Math.floor(Date.now() / 1000) + 7200 })) + ".test";
        const bToken = token("b");
        // Het eerste verzoek wacht tot de sessie is gewisseld en krijgt dan pas 401; daarna geldt alleen het actuele token.
        const lateUnauthorized = async (nextToken, announce) => {
          const calls = [];
          let release;
          const gate = new Promise(r => { release = r; });
          onPost = async (url, options) => {
            calls.push({ url, token: bearer(options), id: JSON.parse(options.body).id });
            if (calls.length === 1) { await gate; return unauthorized(); }
            return bearer(options) === nextToken ? new Response("{}", { status: 200 }) : unauthorized();
          };
          const round = verwerk();
          for (let i = 0; i < 100 && !calls.length; i++) await new Promise(r => setTimeout(r, 10));
          sessie.token = nextToken;
          if (announce) wq.inloggenGelukt();
          release();
          await round; await wq.queueIdle();
          onPost = null;
          return calls;
        };
        const idA = "a1640000-0000-4000-8000-000000000001", idB = "b1640000-0000-4000-8000-000000000001";
        for (const announce of [true, false]) {
          const how = announce ? "na aanmelden in dit tabblad" : "na wissel buiten dit tabblad om";
          await clearQueue(); sessie.token = aToken; wq.inloggenGelukt(); await wq.queueIdle();
          const rowA = await addRow({ pad: "/overdracht", body: { id: idA }, status: "wacht" });
          const rowB = await addRow({ pad: "/overdracht", body: { id: idB }, status: "wacht", userId: "b", operatorId: "persoon-b" });
          const calls = await lateUnauthorized(bToken, announce);
          const keptA = await readRow(rowA);
          check(`#164 late 401 van A, ${how} naar B: geen inlogvlag`, latestStatus.inloggenNodig === false && latestStatus.verbonden === true);
          check(`#164 ${how} naar B: regel van A blijft van A en gaat niet met het token van B mee`, keptA?.userId === "a" &&
            keptA.operatorId === "persoon-a" && keptA.body.id === idA && calls.filter(c => c.id === idA).every(c => c.token === aToken), JSON.stringify(calls.map(c => c.id)));
          check(`#164 ${how} naar B: regel van B verstuurd met het token van B`, !(await readRow(rowB)) &&
            calls.filter(c => c.id === idB).length === 1 && calls.find(c => c.id === idB).token === bToken);
          await clearQueue(); sessie.token = aToken; wq.inloggenGelukt(); await wq.queueIdle();
          const rowRenewed = await addRow({ pad: "/overdracht", body: { id: idA }, status: "wacht" });
          const again = await lateUnauthorized(renewed, announce);
          check(`#164 late 401, ${how} met nieuw token voor A: geen inlogvlag en dezelfde regel met het nieuwe token verstuurd`,
            latestStatus.inloggenNodig === false && !(await readRow(rowRenewed)) && again.length === 2 && again[0].token === aToken &&
            again[1].token === renewed && again.every(c => c.id === idA));
        }
        await clearQueue(); sessie.token = aToken; wq.inloggenGelukt(); await wq.queueIdle();
        const rowCurrent = await addRow({ pad: "/overdracht", body: { id: idA }, status: "wacht" });
        let currentCalls = 0;
        onPost = async () => { currentCalls++; return unauthorized(); };
        await verwerk(); await wq.queueIdle();
        onPost = null;
        check("#164 401 op het actuele token: inlogvlag aan, één poging, regel blijft wachten", latestStatus.inloggenNodig === true &&
          currentCalls === 1 && (await readRow(rowCurrent))?.status === "wacht");
        await clearQueue(); wq.inloggenGelukt(); await wq.queueIdle();
        // #163 (D165): middel kiezen gaat alleen rechtstreeks en met verbinding. Verwachtingen vooraf: nooit een
        // wachtrijregel, de kopie verandert pas na bevestiging, en een onzekere poging hergebruikt haar verzoek-id.
        {
          sessie.token = aToken;
          projectie = { ...projectie, products: [{ product: "P1", permission: "execution.record" }, { product: "P1", permission: "execution.read" }, { product: "P1", permission: "execution.complete" }] };
          await vernieuwRechten();
          const { chooseEquipment, uncertainEquipment, registratie: openRegistration } = await import("/invoer/src/registraties.ts");
          const { registratieScherm } = await import("/invoer/src/schermen/registratie.ts");
          const { bewaarEigenRegistratie, storeEquipmentChoice } = await import("/invoer/src/registratieopslag.ts");
          const regId = "a1630000-0000-4000-8000-000000000001", path = `/registraties/${regId}/middelen`;
          const key = registratieSleutel(regId, "a:persoon-a"), pendingKey = `equipment-request:v1:a:persoon-a:${regId}`;
          const field = { code: "P", naam: "Fictief veld", soort: "meting", eenheid: "kg", grens_min: null, grens_max: null, tolerantie: null,
            tolerantie_soort: "absoluut", verplicht: true, decimalen: 1, gemeten_door: "productie", waarde: null };
          const build = (chosen = [], extra = {}) => ({ id: regId, product: "P1", stapcode: "PS18", stapnaam: "PS18 Verpakken", niveau: "lot", batchnummer: null,
            lotnummer: null, status: "open", gestart_op: at, operator: "Fictief", pc: "PC-F", velden: [structuredClone(field)], grondstoffen: [], keuring: null, conflicten: [],
            control_recipe: { code: "LCR-F", revisie: 1, baseline: "start", actuele_revisie: 1, receptfase: null, instructies: [], vastgehouden: false,
              middelen: [], middelkeuze: [{ eis: "LIJN", omschrijving: "Fictieve lijn", aantal: 2, gekozen: chosen,
                kandidaten: ["M1", "M2"].filter(m => !chosen.includes(m)).map(m => ({ middel: m, naam: "Fictief " + m, reden: null })) }] }, ...extra });
          const json = (value, status = 200) => new Response(JSON.stringify(value), { status });
          let online = true, serverChosen = [], requests = [];
          Object.defineProperty(navigator, "onLine", { configurable: true, get: () => online });
          getResponder = url => url === `/registraties/${regId}` ? (online ? json(build(serverChosen)) : Promise.reject(new TypeError("Fictief offline"))) : undefined;
          const reset = async (chosen = []) => {
            await clearQueue(); sessie.token = aToken; wq.inloggenGelukt(); await wq.queueIdle();
            online = true; serverChosen = chosen; requests = []; onPost = null;
            await opslag.weg("cache", pendingKey);
            await opslag.zet("cache", { ...build(chosen), lokaal: false, cacheRevision: "start" }, key);
            return build(chosen);
          };
          const server = async (url, options) => {
            const body = JSON.parse(options.body);
            requests.push({ url, body, headers: options.headers });
            if (!serverChosen.includes(body.middel)) serverChosen = [...serverChosen, body.middel];
            return json(build(serverChosen));
          };
          const copy = () => opslag.haal("cache", key);
          const chosenIn = r => r?.control_recipe.middelkeuze[0].gekozen.join(",");
          const queueLength = async () => (await opslag.alle("wachtrij")).length;
          try {
            let form = await reset(); onPost = server;
            const done = await chooseEquipment(form, "LIJN", "M1");
            check("#163 met verbinding: één rechtstreeks verzoek met eigen token, bevestigd en zonder wachtrijregel", requests.length === 1 && requests[0].url === path &&
              bearer(requests[0]) === aToken && !("x-batchgui-moment" in requests[0].headers) && chosenIn(done) === "M1" && !done.lokaal &&
              !done.control_recipe.middelkeuze[0].wacht && await queueLength() === 0);
            check("#163 heropenen met verbinding: keuze staat er", chosenIn(await openRegistration(regId)) === "M1");
            online = false;
            check("#163 heropenen zonder verbinding: bevestigde keuze staat er", chosenIn(await openRegistration(regId)) === "M1");

            form = await reset(); onPost = server; online = false;
            await weigert("#163 zonder verbinding: geweigerd met reden", () => chooseEquipment(form, "LIJN", "M1"), /kan alleen met verbinding/);
            check("#163 zonder verbinding: geen verzoek, geen wachtrijregel, kopie ongewijzigd", requests.length === 0 && await queueLength() === 0 && chosenIn(await copy()) === "");
            check("#163 heropenen zonder verbinding: geen keuze getoond", chosenIn(await openRegistration(regId)) === "");
            await weigert("#163 middelkeuze nooit in de wachtrij", () => voegToe({ omschrijving: "Fictief", methode: "POST", pad: path, body: { id: idA, eis: "LIJN", middel: "M1" },
              registratieId: regId }, { registratie: form }), /niet in de offline/);

            form = await reset();
            onPost = async (url, options) => { await server(url, options); throw new TypeError("Antwoord verloren"); };
            await weigert("#163 antwoord verloren: uitkomst onzeker gemeld", () => chooseEquipment(form, "LIJN", "M1"), /niet zeker of M1 is gekozen/);
            check("#163 antwoord verloren: niet als gekozen getoond en niets in de wachtrij", chosenIn(await copy()) === "" && await queueLength() === 0);
            onPost = server;
            await chooseEquipment(form, "LIJN", "M1");
            check("#163 herhaling van dezelfde keuze: zelfde verzoek-id en inhoud", requests.length === 2 && JSON.stringify(requests[0].body) === JSON.stringify(requests[1].body) && chosenIn(await copy()) === "M1");

            // G-163-B1 V01/V02: zolang een keuze onzeker is, gaat er geen ander middel uit; ook niet na een keuze op een andere
            // registratie, offline heropenen, een nieuw token of herladen. Alleen dezelfde poging geeft uitsluitsel.
            form = await reset();
            const lost = async (url, options) => { await server(url, options); throw new TypeError("Antwoord verloren"); };
            onPost = lost;
            await chooseEquipment(form, "LIJN", "M1").catch(() => {});
            const uncertainId = requests[0].body.id;
            const otherId = "a1630000-0000-4000-8000-000000000002", otherKey = registratieSleutel(otherId, "a:persoon-a");
            const other = { ...build(), id: otherId };
            await opslag.zet("cache", { ...other, lokaal: false, cacheRevision: "start" }, otherKey);
            onPost = async (url, options) => url === `/registraties/${otherId}/middelen` ? json({ ...build(["M2"]), id: otherId }) : server(url, options);
            await chooseEquipment(other, "LIJN", "M2");
            await opslag.weg("cache", otherKey);
            online = false;
            const offlineForm = await openRegistration(regId);
            online = true; requests = [];
            await weigert("V01 onzekere keuze blijft bekend na een keuze op een andere registratie en offline heropenen", () => chooseEquipment(offlineForm, "LIJN", "M2"), /niet zeker of M1 is gekozen/);
            check("V01/V02 ander middel bij een onzekere keuze: geen enkel verzoek", requests.length === 0 && serverChosen.join() === "M1");
            sessie.token = renewed; await vernieuwRechten();
            await weigert("V01 ook na een nieuw token voor dezelfde persoon geen ander middel", () => chooseEquipment(offlineForm, "LIJN", "M2"), /niet zeker of M1 is gekozen/);
            const settled = await chooseEquipment(offlineForm, "LIJN", "M1");
            check("V01 dezelfde poging geeft uitsluitsel met hetzelfde verzoek-id en het nieuwe token", requests.length === 1 && requests[0].body.id === uncertainId &&
              bearer(requests[0]) === renewed && chosenIn(settled) === "M1");
            await chooseEquipment(settled, "LIJN", "M2");
            check("V02 na uitsluitsel kan bewust een tweede middel worden gekozen", requests.length === 2 && requests[1].body.id !== uncertainId && chosenIn(await copy()) === "M1,M2");
            sessie.token = aToken; await vernieuwRechten();

            // De server is nog bezig: de stand toont M1 nog niet, maar dat bewijst niets. De keuze blijft dicht tot een definitief antwoord.
            form = await reset();
            onPost = async (url, options) => { requests.push({ url, body: JSON.parse(options.body) }); throw new TypeError("Tijdslimiet"); };
            await chooseEquipment(form, "LIJN", "M1").catch(() => {});
            onPost = server;
            await openRegistration(regId);
            await weigert("V02 serverstand zonder M1 is geen bewijs: ander middel blijft dicht", () => chooseEquipment(form, "LIJN", "M2"), /niet zeker of M1 is gekozen/);
            onPost = async () => json({ fout: "Niet ingelogd" }, 403);
            await chooseEquipment(form, "LIJN", "M1").catch(() => {});
            await weigert("V02 een weigering wegens rechten zegt niets over de eerste poging", () => chooseEquipment(form, "LIJN", "M2"), /niet zeker of M1 is gekozen/);
            // G-163-B2 N01: ook 400, 401, 404 en 409 zonder vastgelegde uitslag (zoals een botsing) zeggen niets over de eerste poging.
            for (const status of [400, 401, 404, 409, 422]) {
              onPost = async () => json({ fout: "Fictief zonder uitslag" }, status);
              await chooseEquipment(form, "LIJN", "M1").catch(() => {});
              sessie.token = aToken; await vernieuwRechten();
              requests = []; onPost = server;
              await weigert(`N01 antwoord ${status} bij een herhaling: ander middel blijft dicht`, () => chooseEquipment(form, "LIJN", "M2"), /niet zeker of M1 is gekozen/);
              check(`N01 antwoord ${status} bij een herhaling: geen verzoek voor het andere middel`, requests.length === 0);
            }
            onPost = async () => json({ fout: "Middel M1 is bezet", outcome: "refused", missing_exceptions: [] }, 409);
            await weigert("V02 definitieve weigering bij controle: reden getoond", () => chooseEquipment(form, "LIJN", "M1"), /M1 is bezet/);
            requests = []; onPost = server;
            await chooseEquipment(form, "LIJN", "M2");
            check("V02 na een definitieve weigering is een ander middel mogelijk", requests.length === 1 && requests[0].body.middel === "M2" && chosenIn(await copy()) === "M2");

            // V03, G-163-B3 V01 en G-163-B4 R01: komt een antwoord binnen terwijl de kopie intussen door een ander serverantwoord
            // is bijgewerkt, dan wordt niets samengevoegd: de kopie blijft staan en de pc vraagt de stand opnieuw op. `serverChosen`
            // is steeds wat de server op dat moment heeft.
            const serverGet = url => url === `/registraties/${regId}` ? (online ? json(build(serverChosen)) : Promise.reject(new TypeError("Fictief offline"))) : undefined;
            const lateOnce = (meanwhile, late) => { let first = true; return url => {
              if (url !== `/registraties/${regId}` || !first) return serverGet(url);
              first = false; return (async () => { await meanwhile(); return json(build(late)); })(); }; };
            const keyRevision = async () => (await opslag.haal("cache", key))?.equipmentRevision;
            const otherTabGet = async chosen => { serverChosen = chosen; await bewaarEigenRegistratie({ ...build(chosen), lokaal: false }, "a:persoon-a", await keyRevision()); };
            const otherTabChoice = async chosen => { serverChosen = chosen; await storeEquipmentChoice(build(chosen), "a:persoon-a", await keyRevision()); };
            const offlineCopy = async () => { getResponder = url => url === `/registraties/${regId}` ? Promise.reject(new TypeError("Fictief offline")) : undefined;
              online = false; const shown = chosenIn(await openRegistration(regId)); online = true; getResponder = serverGet; return shown; };

            form = await reset();
            onPost = async (url, options) => { if (url === path) return server(url, options); await otherTabChoice(["M1"]); return json(build([])); };
            await addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status: "wacht" });
            await verwerk(); await wq.queueIdle();
            check("V03 ouder wachtrijantwoord wist een bevestigde keuze niet", chosenIn(await copy()) === "M1");
            await reset();
            getResponder = lateOnce(() => otherTabChoice(["M1"]), []);
            check("V03 ouder GET-antwoord wist een bevestigde keuze niet", chosenIn(await openRegistration(regId)) === "M1" && chosenIn(await copy()) === "M1");
            getResponder = serverGet;
            await reset(["M1"]); serverChosen = [];
            check("V03 zonder tussentijdse wijziging blijft de server leidend", chosenIn(await openRegistration(regId)) === "" && chosenIn(await copy()) === "");

            for (const [label, start, meanwhile, late, expected] of [
              ["V01 ouder antwoord M1, intussen na herstel M2 bevestigd", [], () => otherTabChoice(["M2"]), ["M1"], "M2"],
              ["V01 ouder antwoord M1, intussen herstel naar leeg", ["M1"], () => otherTabGet([]), ["M1"], ""],
              ["V01 ouder leeg antwoord, intussen M2 bevestigd", [], () => otherTabChoice(["M2"]), [], "M2"],
              ["R01c ouder antwoord M1, intussen een nieuw antwoord met dezelfde lege stand", [], () => otherTabGet([]), ["M1"], ""]]) {
              await reset(start);
              getResponder = lateOnce(meanwhile, late);
              const shown = chosenIn(await openRegistration(regId));
              check(`${label}: getoond, bewaard en offline ${expected || "leeg"}`, shown === expected && chosenIn(await copy()) === expected && await offlineCopy() === expected,
                `${shown}/${chosenIn(await copy())}`);
            }
            // R01e: na het conflict haalt de pc de stand opnieuw op, ook als die van beide antwoorden verschilt.
            await reset();
            getResponder = lateOnce(async () => { await otherTabGet(["M2"]); serverChosen = ["M2", "M1"]; }, []);
            check("R01e na een conflict haalt de pc de actuele serverstand op", chosenIn(await openRegistration(regId)) === "M2,M1" && chosenIn(await copy()) === "M2,M1");
            // R01f: verandert de kopie ook tijdens die nieuwe opvraag, dan telt die opvraag niet. Was die wijziging zelf een
            // leidend serverantwoord, dan is er geen nieuwe opvraag meer nodig.
            {
              await reset(); let calls = 0;
              getResponder = url => {
                if (url !== `/registraties/${regId}`) return undefined;
                calls++;
                if (calls === 1) return (async () => { await otherTabGet(["M2"]); return json(build(["M1"])); })();
                if (calls === 2) return (async () => { await otherTabGet(["M1", "M2"]); return json(build(["M2"])); })();
                return serverGet(url);
              };
              const shown = chosenIn(await openRegistration(regId));
              check("R01f een opvraag waarbij de kopie intussen weer verandert, telt niet; de nieuwere serverstand blijft", shown === "M1,M2" && chosenIn(await copy()) === "M1,M2" && calls === 2, `${shown}/${calls}`);
            }
            getResponder = serverGet;

            // R01: de eigen keuze komt laat binnen; een ander tabblad bewaarde intussen een nieuwere stand.
            for (const [label, meanwhile, answer, expected, goOffline] of [
              ["R01a twee plaatsen: laat eigen antwoord M1 wist de intussen bevestigde M2 niet", () => otherTabGet(["M1", "M2"]), ["M1"], "M1,M2"],
              ["R01a ook als de pc daarna geen verbinding heeft", () => otherTabGet(["M1", "M2"]), ["M1"], "M1,M2", true],
              ["R01b na herstel tegengesteld: laat eigen antwoord M1 overschrijft M2 niet", () => otherTabGet(["M2"]), ["M1"], "M2"],
              ["R01d eigen keuze naast een intussen bevestigde M2", async () => { await otherTabChoice(["M2"]); serverChosen = ["M2", "M1"]; }, ["M2", "M1"], "M2,M1"]]) {
              form = await reset(); requests = [];
              onPost = async () => { await meanwhile(); if (goOffline) online = false; return json(build(answer)); };
              let shown = ""; try { shown = chosenIn(await chooseEquipment(form, "LIJN", "M1")); } finally { online = true; }
              check(`${label}: getoond, bewaard en offline`, shown === expected && chosenIn(await copy()) === expected && await offlineCopy() === expected, `${shown}/${chosenIn(await copy())}`);
              check(`${label}: opnieuw openen toont de serverstand`, chosenIn(await openRegistration(regId)) === serverChosen.join(","));
            }

            // G-163-B5 T01: een nieuwe opvraag die nooit antwoordt, houdt keuze, claim en wachtrij niet vast.
            {
              form = await reset();
              let lockFree = "";
              onPost = async () => { await otherTabGet(["M2"]); serverChosen = ["M2", "M1"]; return json(build(["M1"])); };
              getResponder = (url, options) => url !== `/registraties/${regId}` ? undefined : new Promise((_, reject) => {
                Promise.race([wq.withQueueLock(async () => "vrij"), new Promise(r => setTimeout(() => r("bezet"), 1000))]).then(v => { lockFree = v; });
                options?.signal?.addEventListener("abort", () => reject(options.signal.reason));
              });
              const started = Date.now();
              const shown = chosenIn(await chooseEquipment(form, "LIJN", "M1"));
              const took = Date.now() - started;
              check("T01 vastlopende opvraag na de keuze: binnen de tijdslimiet klaar, slot vrij en claim gewist", took < 9000 && lockFree === "vrij" &&
                !(await opslag.haal("cache", pendingKey)), `${took}/${lockFree}`);
              check("T01 daarbij blijft de bewaarde stand staan tot de volgende opvraag", shown === "M2" && chosenIn(await copy()) === "M2");
              getResponder = serverGet;
              check("T01 opnieuw openen haalt de serverstand op", chosenIn(await openRegistration(regId)) === "M2,M1" && !(await copy()).equipmentRefresh);
            }
            // G-163-B5 T02: de wachtrij doet na een geslaagde verzending nooit een extra opvraag; de verzonden regel verdwijnt.
            {
              form = await reset(); let gets = 0;
              getResponder = url => { if (url === `/registraties/${regId}`) gets++; return serverGet(url); };
              onPost = async () => { await otherTabGet(["M2"]); return json(build(["M1"])); };
              await addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status: "wacht" });
              await verwerk(); await wq.queueIdle();
              check("T02 geslaagde verzending met een conflict: regel weg, geen extra opvraag, bewaarde stand blijft", await queueLength() === 0 && gets === 0 &&
                chosenIn(await copy()) === "M2" && (await copy()).equipmentRefresh === true, `${await queueLength()}/${gets}`);
              getResponder = serverGet;
            }
            // G-163-B5 T03: na de nieuwe opvraag telt de actuele kopie, nooit het vooraf bewaarde exemplaar.
            for (const [label, during, expect] of [
              ["T03 een ander tabblad bewaart M3 en de opvraag mislukt: M3 getoond", async () => { await otherTabChoice(["M3"]); return Promise.reject(new TypeError("Fictief offline")); }, "M3"],
              ["T03 de kopie wordt intussen ongeldig: melding", async () => { await opslag.updateCacheEntry(key, c => ({ ...c, lokaal: true, staleAfterRejection: true })); return json(build(["M2"])); }, /centraal afgewezen/],
              ["T03 intussen een andere persoon: melding", async () => { sessie.token = bToken; return json(build(["M2"])); }, /Sessie gewijzigd/]]) {
              await reset(); let calls = 0;
              getResponder = url => {
                if (url !== `/registraties/${regId}`) return undefined;
                calls++;
                if (calls === 1) return (async () => { await otherTabChoice(["M2"]); return json(build(["M1"])); })();
                if (calls === 2) return during();
                return serverGet(url);
              };
              let shown = "", failure = "";
              try { shown = chosenIn(await openRegistration(regId)); } catch (e) { failure = String(e); }
              sessie.token = aToken;
              const ok = typeof expect === "string" ? shown === expect && !failure : expect.test(failure) && !shown;
              check(label, ok && (label.includes("persoon") ? chosenIn(await copy()) === "M2" : true), `${shown}/${failure}`);
            }
            await vernieuwRechten(); getResponder = serverGet;

            // G-163-B6 U01: na de nieuwe opvraag wijzigt iets precies op de eindlezing (de eerste momentopname daarna).
            const onFinalRead = (action) => {
              const original = opslag.registrationSnapshot; let armed = false;
              opslag.registrationSnapshot = async (...args) => { if (armed) { armed = false; opslag.registrationSnapshot = original; await action(); } return original.apply(opslag, args); };
              return () => { armed = true; };
            };
            for (const [label, mutate, expect] of [
              ["U01 kopie wordt ongeldig op de eindlezing: melding", () => opslag.updateCacheEntry(key, c => ({ ...c, lokaal: true, staleAfterRejection: true })), /centraal afgewezen/],
              ["U01 andere persoon op de eindlezing: melding", async () => { sessie.token = bToken; }, /Sessie gewijzigd/],
              ["U01 nieuwere kopie op de eindlezing: die wordt getoond", () => otherTabChoice(["M3"]), "M3"]]) {
              await reset(); let calls = 0; const arm = onFinalRead(mutate);
              getResponder = url => {
                if (url !== `/registraties/${regId}`) return undefined;
                calls++;
                if (calls === 1) return (async () => { await otherTabChoice(["M2"]); return json(build(["M1"])); })();
                if (calls === 2) { arm(); return json(build(["M2"])); }
                return serverGet(url);
              };
              let shown = "", failure = "";
              try { shown = chosenIn(await openRegistration(regId)); } catch (e) { failure = String(e); }
              sessie.token = aToken;
              check(label, typeof expect === "string" ? shown === expect && !failure : expect.test(failure) && !shown, `${shown}/${failure}`);
            }
            // U01 bij een keuze: de kopie wordt ongeldig op de eindlezing; de melding zegt dat de keuze wel is vastgelegd.
            {
              form = await reset(); const arm = onFinalRead(() => opslag.updateCacheEntry(key, c => ({ ...c, lokaal: true, staleAfterRejection: true })));
              onPost = async () => { await otherTabChoice(["M2"]); serverChosen = ["M2", "M1"]; return json(build(["M1"])); };
              getResponder = url => { if (url === `/registraties/${regId}`) arm(); return serverGet(url); };
              let failure = ""; await chooseEquipment(form, "LIJN", "M1").catch(e => { failure = String(e); });
              check("U01 keuze: ongeldig op de eindlezing geeft een melding dat de keuze is vastgelegd", /vastgelegd.*centraal afgewezen/.test(failure), failure);
              getResponder = serverGet;
            }
            // U01: een sessiewissel net vóór het overnemen van verse middelen laat de kopie van A ongemoeid.
            {
              await reset(); let calls = 0; const original = opslag.putRegistrationCopy;
              getResponder = url => {
                if (url !== `/registraties/${regId}`) return undefined;
                calls++;
                if (calls === 1) return (async () => { await otherTabChoice(["M2"]); return json(build(["M1"])); })();
                if (calls === 2) { opslag.putRegistrationCopy = async (...args) => { opslag.putRegistrationCopy = original; sessie.token = bToken; return original.apply(opslag, args); }; return json(build(["M3"])); }
                return serverGet(url);
              };
              let failure = ""; await openRegistration(regId).catch(e => { failure = String(e); });
              opslag.putRegistrationCopy = original; sessie.token = aToken;
              check("U01 sessiewissel vlak voor het overnemen: melding en middelen van A ongewijzigd", /Sessie gewijzigd/.test(failure) && chosenIn(await copy()) === "M2" && (await copy()).equipmentRefresh === true, failure);
            }
            await vernieuwRechten(); getResponder = serverGet;

            // G-163-B6 U02: geslaagde keuze, mislukte opvraag, en een eigen geweigerde meting die nog beoordeeld moet worden.
            {
              form = await reset();
              onPost = async () => { await otherTabGet(["M2"]); serverChosen = ["M2", "M1"]; return json(build(["M1"])); };
              getResponder = url => url === `/registraties/${regId}` ? Promise.reject(new TypeError("Fictief offline")) : undefined;
              check("U02 keuze bevestigd maar opvraag mislukt: bewaarde stand M2 met markering", chosenIn(await chooseEquipment(form, "LIJN", "M1")) === "M2" && (await copy()).equipmentRefresh === true);
              const rejected = { pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status: "fout", serverRejected: true, fout: "Fictief geweigerd" };
              await addRow(rejected);
              getResponder = serverGet;
              const opened = [];
              for (let i = 0; i < 3; i++) opened.push(chosenIn(await openRegistration(regId)));
              const rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("U02 opnieuw openen met verbinding toont de actuele middelen, ook met een open geweigerde meting", opened.every(v => v === "M2,M1") && !(await copy()).equipmentRefresh, opened.join("|"));
              check("U02 de geweigerde meting blijft ongewijzigd staan", rows.length === 1 && rows[0].status === "fout" && rows[0].serverRejected === true);
              await reset();
            }

            // G-163-B7 X01: een conflict tijdens een lopende opvraag. Tab 2 las revisie R1 en kiest M2; tab 1 opent (R2) en opent
            // opnieuw; de server beantwoordt die opvraag vóór hij M2 verwerkt, daarna komt het conflict van tab 2 binnen.
            const ownRows = async () => JSON.stringify((await opslag.alle("wachtrij")).filter(r => r.registratieId === regId));
            const rejectedRow = () => ({ pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status: "fout", serverRejected: true, fout: "Fictief geweigerd" });
            for (const [label, withRejected] of [["X01 zonder open invoer", false], ["X01 met een eigen geweigerde meting", true]]) {
              await reset(); let calls = 0;
              const r1 = await keyRevision();
              getResponder = url => {
                if (url !== `/registraties/${regId}`) return undefined;
                calls++;
                if (calls === 1) return json(build([]));
                if (calls === 2) return (async () => { await storeEquipmentChoice(build(["M2"]), "a:persoon-a", r1); serverChosen = ["M2"]; return json(build([])); })();
                return serverGet(url);
              };
              await openRegistration(regId);
              if (withRejected) await addRow(rejectedRow());
              const rowsBefore = await ownRows();
              const shown = chosenIn(await openRegistration(regId));
              const after = await copy();
              check(`${label}: het oudere antwoord wist de markering niet`, shown === "M2" || (after.equipmentRefresh === true && chosenIn(after) === ""), `${shown}/${chosenIn(after)}/${after.equipmentRefresh}`);
              // G-163-B8 Z01: met een bereikbare server haalt de pc na het conflict zelf M2 op (D165), in precies één extra opvraag.
              check(`${label}: na het conflict haalt de pc zelf M2 op`, shown === "M2" && chosenIn(after) === "M2" && !after.equipmentRefresh && calls === 3, `${shown}/${chosenIn(after)}/${after.equipmentRefresh}/${calls}`);
              const opened = [chosenIn(await openRegistration(regId)), chosenIn(await openRegistration(regId))];
              check(`${label}: opnieuw openen met verbinding toont M2`, opened.every(v => v === "M2") && chosenIn(await copy()) === "M2" && !(await copy()).equipmentRefresh, opened.join("|"));
              if (withRejected) check(`${label}: de geweigerde regel blijft precies gelijk`, await ownRows() === rowsBefore);
              getResponder = serverGet;
            }

            // G-163-B7 W01: eigen gewone invoer staat open en de kopie is niet gemarkeerd; de middelen volgen toch de server.
            const setLocalP = (value) => opslag.updateCacheEntry(key, c => ({ ...c, lokaal: true, velden: [{ ...c.velden[0], waarde: { gemeten: value, setting: null } }] }));
            for (const [label, start, server, row, expected] of [
              ["W01 kopie M1, server leeg, eigen foutregel", ["M1"], [], rejectedRow(), ""],
              ["W01 kopie leeg, server M2, eigen wachtende meetregel", [], ["M2"], { pad: `/registraties/${regId}/waarden`, body: { waarden: [{ veldcode: "P" }] }, registratieId: regId, status: "wacht" }, "M2"]]) {
              form = await reset(start); serverChosen = server; getResponder = serverGet;
              onPost = async () => { throw new TypeError("Fictief offline"); };
              await setLocalP(9); await addRow(row);
              const rowsBefore = await ownRows();
              const opened = [];
              for (let i = 0; i < 3; i++) opened.push(chosenIn(await openRegistration(regId)));
              const after = await copy();
              check(`${label}: drie keer openen toont en bewaart de serverstand`, opened.every(v => v === expected) && chosenIn(after) === expected && !after.equipmentRefresh, opened.join("|"));
              check(`${label}: lokale waarde en wachtrij ongemoeid`, after.velden[0].waarde?.gemeten === 9 && after.lokaal === true && await ownRows() === rowsBefore);
              if (expected === "M2") {
                await slaWaardenOp(await openRegistration(regId), [{ code: "P", setting: null, gemeten: 7 }]);
                await wq.queueIdle();
                const saved = await copy(), rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
                check(`${label}: een echte nieuwe meetwaarde daarna houdt M2 en de eerste regel`, saved.velden[0].waarde?.gemeten === 7 && chosenIn(saved) === "M2" &&
                  rows.length === 2 && JSON.stringify([rows[0]]) === rowsBefore, `${saved.velden[0].waarde?.gemeten}/${chosenIn(saved)}/${rows.length}`);
              }
            }
            // W01: een sessiewissel vlak vóór het overnemen bij open invoer laat de kopie van A ongemoeid.
            {
              await reset(["M1"]); serverChosen = []; await addRow(rejectedRow());
              const original = opslag.putRegistrationCopy;
              getResponder = url => {
                if (url !== `/registraties/${regId}`) return undefined;
                opslag.putRegistrationCopy = async (...args) => { opslag.putRegistrationCopy = original; sessie.token = bToken; return original.apply(opslag, args); };
                return json(build([]));
              };
              let failure = ""; await openRegistration(regId).catch(e => { failure = String(e); });
              opslag.putRegistrationCopy = original; sessie.token = aToken; getResponder = serverGet;
              check("W01 sessiewissel vlak voor het overnemen bij open invoer: melding en middelen van A ongewijzigd", /Sessie gewijzigd/.test(failure) && chosenIn(await copy()) === "M1", failure);
            }
            await vernieuwRechten(); onPost = null; await reset();

            // G-163-B7 W02: na de nieuwe opvraag ontstaat precies op de eindlezing een lokale stand die ook offline niet getoond wordt.
            for (const [label, mutate] of [
              ["W02 keuring wacht nog op de pc op de eindlezing: melding", () => opslag.updateCacheEntry(key, c => ({ ...c, lokaal: true, keuring: { id: "k1", status: "open", wacht: true } }))],
              ["W02 eigen regel ter beoordeling op de eindlezing: melding", () => addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status: "beoordeling" })]]) {
              await reset(); let calls = 0; const arm = onFinalRead(mutate);
              getResponder = url => {
                if (url !== `/registraties/${regId}`) return undefined;
                calls++;
                if (calls === 1) return (async () => { await otherTabChoice(["M2"]); return json(build(["M1"])); })();
                if (calls === 2) { arm(); return json(build(["M2"])); }
                return serverGet(url);
              };
              let shown = "", failure = "";
              try { shown = chosenIn(await openRegistration(regId)); } catch (e) { failure = String(e); }
              check(label, !shown && /ter beoordeling/.test(failure), `${shown}/${failure}`);
              getResponder = serverGet;
            }
            await reset();

            // #171 (D168): de server neemt de regel aan, maar het bewaren op deze pc mislukt. Nooit "geweigerd", nooit nog eens verstuurd.
            {
              const measurement = () => ({ pad: `/registraties/${regId}/waarden`, body: { waarden: [{ veldcode: "P" }] }, registratieId: regId, status: "wacht" });
              let posts = 0, statusNow = null;
              const stopStatus = wq.opStatus(s => { statusNow = s; });
              const failOnce = (name) => { const original = opslag[name]; opslag[name] = async (...args) => { opslag[name] = original; throw new DOMException("Fictieve opslagfout", "UnknownError"); }; return () => { opslag[name] = original; }; };
              // a) het antwoord bewaren mislukt; de regel verdwijnt wel.
              await reset(); onPost = async () => { posts++; return json(build([])); };
              await addRow(measurement());
              let restore = failOnce("putRegistrationCopy");
              await verwerk(); await wq.queueIdle(); restore();
              let rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#171 antwoord niet te bewaren: regel niet geweigerd maar weg, één verzending", posts === 1 && rows.length === 0, `${posts}/${JSON.stringify(rows.map(r => r.status))}`);
              check("#171 antwoord niet te bewaren: de balk meldt het opslagprobleem, niet 'geweigerd'", statusNow.opslagProbleem === true && statusNow.fout === 0);
              // b) ook het weghalen van de regel mislukt: geen tweede verzending vanaf deze pc in deze sessie.
              await reset(); posts = 0; onPost = async () => { posts++; return json(build([])); };
              await addRow(measurement());
              restore = failOnce("updateQueueEntry");
              await verwerk(); await wq.queueIdle(); restore();
              const problemAfterFirst = statusNow.opslagProbleem === true && statusNow.fout === 0;
              await verwerk(); await wq.queueIdle();
              rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#171 regel niet weg te halen: nooit nog eens verstuurd en nooit geweigerd; werkt de opslag weer, dan opgeruimd", posts === 1 && rows.length === 0, `${posts}/${JSON.stringify(rows.map(r => [r.status, r.serverRejected]))}`);
              check("#171 regel niet weg te halen: de balk meldt het opslagprobleem, tot de opruiming lukt", problemAfterFirst && statusNow.opslagProbleem === false);
              // c) een volgende geslaagde verzending wist de melding; een echte weigering blijft een weigering.
              await reset(); posts = 0; onPost = async () => { posts++; return json(build([])); };
              await addRow(measurement());
              await verwerk(); await wq.queueIdle();
              check("#171 daarna gewoon verstuurd en bewaard: melding weg", posts === 1 && statusNow.opslagProbleem === false && (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId).length === 0);
              await reset(); onPost = async () => json({ fout: "Fictief geweigerd" }, 400);
              await addRow(measurement());
              await verwerk(); await wq.queueIdle();
              rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#171 een echte serverweigering blijft geweigerd", rows.length === 1 && rows[0].status === "fout" && rows[0].serverRejected === true);
              // d) een lokale fout vóór het versturen: niets verstuurd, niet geweigerd, later gewoon verstuurd.
              await reset(); posts = 0; onPost = async () => { posts++; return json(build([])); };
              await addRow(measurement());
              restore = failOnce("registrationSnapshot");
              await verwerk(); await wq.queueIdle(); restore();
              rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#171 lokale fout vóór het versturen: niets verstuurd, regel wacht nog en is niet geweigerd", posts === 0 && rows.length === 1 && rows[0].status === "wacht" && !rows[0].serverRejected && statusNow.opslagProbleem === true, `${posts}/${JSON.stringify(rows.map(r => r.status))}`);
              await verwerk(); await wq.queueIdle();
              check("#171 daarna één keer verstuurd", posts === 1 && (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId).length === 0 && statusNow.opslagProbleem === false);
              // e) G-171-B2 V05: R1 alleen in het geheugen gemarkeerd, R2 ook op de pc. Opruimen van R1 mag de markering van R2 niet wissen.
              {
                const marks = () => { try { return JSON.parse(localStorage.getItem("batchgui:wachtrij:aangenomen:v1") ?? "[]"); } catch { return []; } };
                const realSet = Storage.prototype.setItem, realUpdate = opslag.updateQueueEntry;
                await reset(); posts = 0; onPost = async () => { posts++; return json(build([])); };
                const failUpdates = (when) => { opslag.updateQueueEntry = async (volgnr, fn) => { if (when(volgnr)) throw new DOMException("Fictieve opslagfout", "UnknownError"); return realUpdate.call(opslag, volgnr, fn); }; };
                await addRow(measurement());
                const r1 = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId).volgnr;
                Storage.prototype.setItem = function () { throw new DOMException("Fictief vol", "QuotaExceededError"); };
                failUpdates(() => true); await verwerk(); await wq.queueIdle();
                Storage.prototype.setItem = realSet;
                await addRow({ ...measurement(), aangemaakt: "2026-12-01T06:00:01.000Z" });
                const r2 = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId && r.volgnr !== r1).volgnr;
                await verwerk(); await wq.queueIdle(); // R1 overgeslagen, R2 aangenomen, weghalen mislukt; R2 staat op de pc
                failUpdates(v => v === r2); await verwerk(); await wq.queueIdle(); // R1 opgeruimd, R2 nog niet
                opslag.updateQueueEntry = realUpdate;
                const left = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId).map(r => r.volgnr);
                check("#171 V05 opruimen van een regel wist de markering van een andere regel niet", posts === 2 && left.length === 1 && left[0] === r2 &&
                  marks().length === 1 && JSON.parse(marks()[0])[0] === r2, `${posts}/${JSON.stringify(left)}/${JSON.stringify(marks())}`);
                await verwerk(); await wq.queueIdle();
              }
              // f) #172 (D169): de server weigert, maar de pc kan de weigering niet wegschrijven. Niet opnieuw versturen; later alsnog wegschrijven.
              {
                const realUpdate = opslag.updateQueueEntry;
                const broken = () => { opslag.updateQueueEntry = async () => { throw new DOMException("Fictieve opslagfout", "UnknownError"); }; };
                await reset(); posts = 0; onPost = async () => { posts++; return json({ fout: "Fictief geweigerd" }, 400); };
                await addRow(measurement());
                broken(); await verwerk(); await wq.queueIdle(); await verwerk(); await wq.queueIdle();
                const during = { posts, rows: (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId).map(r => [r.status, !!r.serverRejected]), problem: statusNow.opslagProbleem };
                opslag.updateQueueEntry = realUpdate;
                check("#172 weigering niet weg te schrijven: niet nog eens verstuurd, balk meldt het opslagprobleem",
                  during.posts === 1 && JSON.stringify(during.rows) === JSON.stringify([["wacht", false]]) && during.problem === true, JSON.stringify(during));
                await verwerk(); await wq.queueIdle();
                rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
                check("#172 werkt de opslag weer: de weigering wordt alsnog weggeschreven, zonder verzending, melding weg",
                  posts === 1 && rows.length === 1 && rows[0].status === "fout" && rows[0].serverRejected === true && rows[0].fout === "Fictief geweigerd" && statusNow.opslagProbleem === false,
                  `${posts}/${JSON.stringify(rows.map(r => [r.status, r.fout]))}/${statusNow.opslagProbleem}`);
              }
              // f2) G-172-B1 V01: een geweigerde start die de pc niet kon wegschrijven, houdt vervolginvoer voor die registratie tegen.
              {
                const realUpdate = opslag.updateQueueEntry;
                await reset(); posts = 0; let measurementPosts = 0;
                onPost = async (url) => { posts++; if (url === "/registraties") return json({ fout: "Fictieve startweigering" }, 400); measurementPosts++; return json(build([])); };
                await addRow({ pad: "/registraties", body: { id: regId }, registratieId: regId, status: "wacht" });
                await addRow({ ...measurement(), aangemaakt: "2026-12-01T06:00:03.000Z" });
                opslag.updateQueueEntry = async () => { throw new DOMException("Fictieve opslagfout", "UnknownError"); };
                await verwerk(); await wq.queueIdle(); await verwerk(); await wq.queueIdle();
                const blocked = measurementPosts === 0 && posts === 1 && (await wq.blockedRegistration(regId))?.pad === "/registraties";
                opslag.updateQueueEntry = realUpdate;
                await verwerk(); await wq.queueIdle();
                rows = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
                check("#172 G-172-B1 V01 een geweigerde start die nog niet is weggeschreven, houdt de meting tegen; daarna beide ter beoordeling",
                  blocked && measurementPosts === 0 && posts === 1 && rows.length === 2 && rows.every(r => r.status === "beoordeling"),
                  `${blocked}/${measurementPosts}/${posts}/${JSON.stringify(rows.map(r => [r.pad, r.status]))}`);
                await reset();
              }
              // g) #175 (D169): het opruimen van een aangenomen regel mislukt aan het begin van een ronde; een andere regel gaat daarna
              // wel goed. De melding blijft aan zolang de eerste regel openstaat.
              {
                const realUpdate = opslag.updateQueueEntry;
                await reset(); posts = 0; onPost = async () => { posts++; return json(build([])); };
                await addRow(measurement());
                const r1 = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId).volgnr;
                opslag.updateQueueEntry = async (volgnr, fn) => { if (volgnr === r1) throw new DOMException("Fictieve opslagfout", "UnknownError"); return realUpdate.call(opslag, volgnr, fn); };
                await verwerk(); await wq.queueIdle();
                await addRow({ ...measurement(), aangemaakt: "2026-12-01T06:00:02.000Z" });
                await verwerk(); await wq.queueIdle();
                // G-172-B1 V01: mislukt het opruimen, dan gaat er in die ronde niets naar de server; de melding blijft aan.
                const stillOn = statusNow.opslagProbleem === true && posts === 1;
                opslag.updateQueueEntry = realUpdate;
                await verwerk(); await wq.queueIdle();
                check("#175 de melding blijft aan zolang een aangenomen regel niet is opgeruimd; die ronde verstuurt niets, daarna wel",
                  stillOn && statusNow.opslagProbleem === false && posts === 2 && (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId).length === 0, `${stillOn}/${posts}`);
              }
              // h) #176 (D174): de opslag werkt maar half. Een aangenomen regel van registratie A is niet weg te halen; de latere regel van
              // A wacht, maar invoer voor registratie B gaat in dezelfde ronde gewoon door.
              const regB = "a1630000-0000-4000-8000-000000000176";
              const measurementB = (at) => ({ pad: `/registraties/${regB}/waarden`, body: { waarden: [{ veldcode: "P" }] }, registratieId: regB, status: "wacht", aangemaakt: at });
              const sentTo = [];
              const accepting = async (url) => { posts++; sentTo.push(url); return url.includes(regB) ? json({}) : json(build([])); };
              {
                const realUpdate = opslag.updateQueueEntry;
                await reset(); posts = 0; sentTo.length = 0; onPost = accepting;
                await addRow(measurement());
                const r1 = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId).volgnr;
                await addRow({ ...measurement(), aangemaakt: "2026-12-01T06:00:05.000Z" });
                await addRow(measurementB("2026-12-01T06:00:06.000Z"));
                opslag.updateQueueEntry = async (volgnr, fn) => { if (volgnr === r1) throw new DOMException("Fictieve opslagfout", "UnknownError"); return realUpdate.call(opslag, volgnr, fn); };
                await verwerk(); await wq.queueIdle();
                const during = { sentTo: [...sentTo], a: (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId).length,
                  b: (await opslag.alle("wachtrij")).filter(r => r.registratieId === regB).length, problem: statusNow.opslagProbleem };
                check("#176 opslag half kapot bij registratie A: invoer voor B gaat door, de latere regel van A wacht, melding aan",
                  during.sentTo.length === 2 && during.sentTo[1].includes(regB) && during.a === 2 && during.b === 0 && during.problem === true, JSON.stringify(during));
                opslag.updateQueueEntry = realUpdate;
                await verwerk(); await wq.queueIdle();
                check("#176 werkt de opslag weer: A opgeruimd zonder tweede verzending, de latere regel van A verstuurd, melding weg",
                  posts === 3 && (await opslag.alle("wachtrij")).length === 0 && statusNow.opslagProbleem === false, `${posts}/${statusNow.opslagProbleem}`);
              }
              // i) #176: is ook de markering niet buiten dit tabblad te bewaren (localStorage vol), dan stopt de hele ronde.
              {
                const realUpdate = opslag.updateQueueEntry, realSet = Storage.prototype.setItem;
                await reset(); posts = 0; sentTo.length = 0; onPost = accepting;
                await addRow(measurement());
                const r1 = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId).volgnr;
                await addRow(measurementB("2026-12-01T06:00:07.000Z"));
                opslag.updateQueueEntry = async (volgnr, fn) => { if (volgnr === r1) throw new DOMException("Fictieve opslagfout", "UnknownError"); return realUpdate.call(opslag, volgnr, fn); };
                Storage.prototype.setItem = function (k, v) { if (String(k).startsWith("batchgui:wachtrij:")) throw new DOMException("Fictief vol", "QuotaExceededError"); return realSet.call(this, k, v); };
                await verwerk(); await wq.queueIdle();
                Storage.prototype.setItem = realSet;
                check("#176 markering niet te bewaren: de ronde stopt, ook B gaat niet", posts === 1 && (await opslag.alle("wachtrij")).filter(r => r.registratieId === regB).length === 1, `${posts}`);
                opslag.updateQueueEntry = realUpdate;
                await verwerk(); await wq.queueIdle();
                check("#176 daarna: A opgeruimd zonder tweede verzending, B verstuurd", posts === 2 && (await opslag.alle("wachtrij")).length === 0, `${posts}`);
              }
              // i2) #176: de eigen kopie van registratie A is niet te lezen vóór het versturen. A wacht (niets verstuurd), B gaat door.
              {
                await reset(); posts = 0; sentTo.length = 0; onPost = accepting;
                await addRow(measurement());
                await addRow(measurementB("2026-12-01T06:00:08.000Z"));
                const restoreRead = failOnce("registrationSnapshot");
                await verwerk(); await wq.queueIdle(); restoreRead();
                const rowsA = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
                check("#176 kopie van A niet te lezen: A wacht en is niet geweigerd, B verstuurd",
                  posts === 1 && sentTo[0].includes(regB) && rowsA.length === 1 && rowsA[0].status === "wacht" && !rowsA[0].serverRejected && statusNow.opslagProbleem === true,
                  `${posts}/${JSON.stringify(sentTo)}/${JSON.stringify(rowsA.map(r => r.status))}`);
                await verwerk(); await wq.queueIdle();
                check("#176 daarna A ook verstuurd, melding weg", posts === 2 && (await opslag.alle("wachtrij")).length === 0 && statusNow.opslagProbleem === false, `${posts}/${statusNow.opslagProbleem}`);
              }
              // j0) G-170-B1 V02: een echte weigering van de server ({ fout }) blijft een weigering.
              {
                await reset(); posts = 0;
                onPost = async () => { posts++; return new Response(JSON.stringify({ fout: "Fictieve weigering" }), { status: 409 }); };
                await addRow(measurement());
                await verwerk(); await wq.queueIdle();
                const row = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId);
                check("G-170 V02 409 in de vorm van de API: geweigerd zoals voorheen", posts === 1 && row?.status === "fout" && row.serverRejected === true && row.fout === "Fictieve weigering", JSON.stringify(row));
              }
              // i3) G-170-B1 V03: blijft de markering alleen in dit tabblad, dan stopt ook de volgende ronde.
              {
                const realUpdate = opslag.updateQueueEntry, realSet = Storage.prototype.setItem;
                await reset(); posts = 0; sentTo.length = 0; onPost = accepting;
                await addRow(measurement());
                const r1 = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId).volgnr;
                await addRow(measurementB("2026-12-01T06:00:09.000Z"));
                opslag.updateQueueEntry = async (volgnr, fn) => { if (volgnr === r1) throw new DOMException("Fictieve opslagfout", "UnknownError"); return realUpdate.call(opslag, volgnr, fn); };
                Storage.prototype.setItem = function (k, v) { if (String(k).startsWith("batchgui:wachtrij:")) throw new DOMException("Fictief vol", "QuotaExceededError"); return realSet.call(this, k, v); };
                await verwerk(); await wq.queueIdle();
                const afterFirst = posts;
                await verwerk(); await wq.queueIdle();
                await verwerk(); await wq.queueIdle();
                check("G-170 V03 markering alleen in dit tabblad: ook de volgende rondes versturen niets, melding blijft",
                  afterFirst === 1 && posts === 1 && (await opslag.alle("wachtrij")).filter(r => r.registratieId === regB).length === 1 && statusNow.opslagProbleem === true, `${afterFirst}/${posts}`);
                Storage.prototype.setItem = realSet;
                await verwerk(); await wq.queueIdle();
                check("G-170 V03 kan de markering weer bewaard worden: B gaat, A wacht nog op opruimen", posts === 2 &&
                  (await opslag.alle("wachtrij")).filter(r => r.registratieId === regB).length === 0, `${posts}`);
                opslag.updateQueueEntry = realUpdate;
                await verwerk(); await wq.queueIdle();
                check("G-170 V03 werkt de opslag weer: A opgeruimd zonder tweede verzending", posts === 2 && (await opslag.alle("wachtrij")).length === 0, `${posts}`);
              }
              // i4) G-170-B2 T-V03: hetzelfde met een weigering (409 { fout }) die de pc niet kan wegschrijven en ook niet buiten
              // het tabblad kan markeren: elke ronde stopt; daarna gaat B, en wordt de weigering van A zonder tweede verzending bewaard.
              {
                const realUpdate = opslag.updateQueueEntry, realSet = Storage.prototype.setItem;
                await reset(); posts = 0; sentTo.length = 0;
                onPost = async (url) => { posts++; sentTo.push(url); return url.includes(regB) ? json({}) : new Response(JSON.stringify({ fout: "Fictieve weigering V03" }), { status: 409 }); };
                await addRow(measurement());
                const r1 = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId).volgnr;
                await addRow(measurementB("2026-12-01T06:00:10.000Z"));
                opslag.updateQueueEntry = async (volgnr, fn) => { if (volgnr === r1) throw new DOMException("Fictieve opslagfout", "UnknownError"); return realUpdate.call(opslag, volgnr, fn); };
                Storage.prototype.setItem = function (k, v) { if (String(k).startsWith("batchgui:wachtrij:")) throw new DOMException("Fictief vol", "QuotaExceededError"); return realSet.call(this, k, v); };
                await verwerk(); await wq.queueIdle();
                const afterFirst = posts;
                await verwerk(); await wq.queueIdle();
                await verwerk(); await wq.queueIdle();
                check("G-170 V03 weigering alleen in dit tabblad: ook de volgende rondes versturen niets, melding blijft",
                  afterFirst === 1 && posts === 1 && (await opslag.alle("wachtrij")).filter(r => r.registratieId === regB).length === 1 && statusNow.opslagProbleem === true, `${afterFirst}/${posts}`);
                Storage.prototype.setItem = realSet;
                await verwerk(); await wq.queueIdle();
                check("G-170 V03 weigering: kan de markering weer bewaard worden, dan gaat B", posts === 2 &&
                  (await opslag.alle("wachtrij")).filter(r => r.registratieId === regB).length === 0, `${posts}`);
                opslag.updateQueueEntry = realUpdate;
                await verwerk(); await wq.queueIdle();
                const rowA = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId);
                check("G-170 V03 weigering: werkt de opslag weer, dan staat A als geweigerd, zonder tweede verzending",
                  posts === 2 && rowA?.status === "fout" && rowA.serverRejected === true && rowA.fout === "Fictieve weigering V03", `${posts}/${JSON.stringify(rowA)}`);
              }
              // j) #173 (D174): een geslaagd antwoord dat niet te lezen is (of een foutpagina van een tussenstation), is een onzekere
              // uitkomst: nooit geweigerd, de regel wacht en gaat later met dezelfde sleutel.
              for (const [label, response] of [["200 met onleesbare inhoud", () => new Response("<html>Fictief tussenstation</html>", { status: 200 })],
                ["502 met een html-pagina", () => new Response("<html>Bad gateway</html>", { status: 502 })],
                // G-170-B1 V02: ook leeg, null, een lege 502 en een fout in een andere vorm dan { fout } zijn onzeker.
                ["200 met lege inhoud", () => new Response("", { status: 200 })],
                ["200 met inhoud null", () => new Response("null", { status: 200 })],
                ["502 met lege inhoud", () => new Response("", { status: 502 })],
                ["502 met andere JSON", () => new Response(JSON.stringify({ message: "Fictief tussenstation" }), { status: 502 })],
                ["503 in de vorm van de API", () => new Response(JSON.stringify({ fout: "Fictief" }), { status: 503 })],
                ["404 zonder het veld fout", () => new Response(JSON.stringify({ message: "Not Found" }), { status: 404 })]]) {
                await reset(); posts = 0; const keys = [];
                onPost = async (url, options) => { posts++; keys.push(options.headers["x-batchgui-request-key"]); return response(); };
                await addRow({ ...measurement(), requestKey: "eeeeeeee-1730-4173-8173-000000000001" });
                await verwerk(); await wq.queueIdle();
                const row = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId);
                check(`#173 ${label}: niet geweigerd, regel wacht nog`, posts === 1 && row?.status === "wacht" && !row.serverRejected && statusNow.fout === 0, JSON.stringify(row));
                onPost = async (url, options) => { posts++; keys.push(options.headers["x-batchgui-request-key"]); return json(build([])); };
                await verwerk(); await wq.queueIdle();
                check(`#173 ${label}: later met dezelfde sleutel verstuurd en weg`, posts === 2 && keys[0] === keys[1] && (await opslag.alle("wachtrij")).length === 0, JSON.stringify(keys));
              }
              // k) #174 (D174): in een ander tabblad is later een andere versie geladen. Dit tabblad verstuurt niets meer en kiest geen middel.
              {
                await reset(); posts = 0; onPost = accepting;
                await addRow(measurement());
                const realKey = "batchgui:invoer:bouw:v1", before = localStorage.getItem(realKey);
                const seq = JSON.parse(before).seq;
                localStorage.setItem(realKey, JSON.stringify({ build: "fictieve-nieuwere-versie", seq: seq + 1 }));
                await verwerk(); await wq.queueIdle();
                check("#174 verouderd tabblad: niets verstuurd, regel wacht, status 'verouderd'", posts === 0 && statusNow.verouderd === true &&
                  (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId && r.status === "wacht").length === 1, `${posts}/${statusNow.verouderd}`);
                await weigert("#174 verouderd tabblad: geen middelkeuze", () => chooseEquipment(build([]), "LIJN", "M1"), /nieuwere versie van het invoerscherm/);
                await weigert("#174 verouderd tabblad: geen achtergebleven invoer bevestigen", () => wq.confirmOwnLeftover("fictief"), /nieuwere versie/);
                check("#174 ook geen zaakopvraag", (await wq.reconcileInputCases()) === false);
                localStorage.setItem(realKey, JSON.stringify({ build: "fictieve-nieuwere-versie", seq: seq + 2 }));
                check("#174 dezelfde andere versie later nog eens: blijft verouderd", wq.isStaleTab());
                wq.announceBuildForTest(); // herladen
                await verwerk(); await wq.queueIdle();
                check("#174 na herladen: gewoon verstuurd", posts === 1 && statusNow.verouderd === false && (await opslag.alle("wachtrij")).length === 0, `${posts}`);
                // Een ander tabblad met dezelfde versie maakt niets verouderd.
                const mine = JSON.parse(localStorage.getItem(realKey));
                localStorage.setItem(realKey, JSON.stringify({ build: mine.build, seq: mine.seq + 5 }));
                check("#174 ander tabblad met dezelfde versie: niet verouderd", !wq.isStaleTab());
              }
              stopStatus(); onPost = null; await reset();
            }

            // #169 pakket 1 (D167): achtergebleven invoer van een collega. Eigen invoer bevestigen; ploegleider stuurt door.
            {
              const leftoverPath = `/registraties/${regId}/waarden`;
              const leftoverRow = (extra = {}) => ({ pad: leftoverPath, body: { waarden: [{ veldcode: "P", gemeten: 4 }] }, registratieId: regId, status: "wacht", ...extra });
              const viaOtherSession = async () => { sessie.token = bToken; await vernieuwRechten(); await verwerk(); await wq.queueIdle(); };
              const asA = async () => { sessie.token = aToken; projectie = { ...projectie, global: ["handover.record"] }; await vernieuwRechten(); };
              let confirmStatus = 200, forwardStatus = 200, forwardBody = null, rowPosts = 0;
              const leftoverServer = async (url, options) => {
                if (url === "/conflicten/offline-invoer/eigen-bevestigen") return confirmStatus === 200 ? json({ status: "ok" }) : json({ fout: "Het wachtwoord klopt niet" }, confirmStatus);
                if (url === "/conflicten/offline-invoer/achtergebleven") {
                  forwardBody = JSON.parse(options.body);
                  if (forwardStatus !== 200) return json({ fout: "Het wachtwoord klopt niet" }, forwardStatus);
                  return json({ status: "recorded", cases: forwardBody.regels.map((r, i) => ({ path: r.path, request_key: r.request_key, case_id: "bbbbbbbb-1690-4169-8169-00000000000" + (i + 1) })) });
                }
                if (url === leftoverPath) { rowPosts++; return json(build([])); }
                return json({ fout: "Fictief onverwacht" }, 500);
              };
              const fresh = async () => { await reset(); onPost = leftoverServer; };
              // a) Eigen invoer: na een andere sessie op "herkomst niet bevestigd"; zichtbaar voor de eigenaar, verstuurd na bevestigen.
              await fresh(); await asA(); await addRow(leftoverRow());
              await viaOtherSession(); await asA();
              const own = await wq.ownLeftoverInput();
              check("#169 eigen invoer van een eerdere keer staat klaar om te bevestigen, niet verstuurd", own.length === 1 && own[0].status === "beoordeling" && rowPosts === 0);
              confirmStatus = 403;
              let failure = ""; await wq.confirmOwnLeftover("fout").catch(e => { failure = String(e); });
              check("#169 onjuist wachtwoord: melding, regel ongewijzigd en niet verstuurd", /wachtwoord/i.test(failure) && (await wq.ownLeftoverInput()).length === 1 && rowPosts === 0, failure);
              confirmStatus = 200;
              const released = await wq.confirmOwnLeftover("fictief-goed"); await wq.queueIdle();
              const leftAfter = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#169 bevestigd: precies één keer op eigen naam verstuurd en weg", released === 1 && rowPosts === 1 && leftAfter.length === 0, `${released}/${rowPosts}/${leftAfter.length}`);
              // b) Een gewone operator ziet van een collega alleen een aantal.
              await fresh(); rowPosts = 0; await asA(); await addRow(leftoverRow());
              await viaOtherSession();
              check("#169 een operator zonder correctierecht ziet geen inhoud of naam van een collega", (await wq.leftoverOfOthers()).length === 0 && await wq.afgeschermdeActies() === 1);
              // G-169-B1 V04: correctierecht voor één product is niet genoeg om inhoud en naam van een collega te zien.
              projectie = { ...projectie, products: [...projectie.products, { product: "P1", permission: "execution.correct" }] }; await vernieuwRechten();
              check("#169 correctierecht voor één product: geen inhoud of naam van een collega", (await wq.leftoverOfOthers()).length === 0);
              // c) De ploegleider (bevoegd voor alle producten) ziet de invoer en stuurt hem met reden door; nooit verstuurd.
              projectie = { ...projectie, global: [...projectie.global, "execution.correct"] }; await vernieuwRechten();
              // G-169-B1 V01: een regel die de server al aannam (#171-markering), is geen achtergebleven invoer.
              const markedRow = (await opslag.alle("wachtrij")).find(r => r.registratieId === regId);
              const markKey = JSON.stringify([markedRow.volgnr ?? null, markedRow.userId ?? null, markedRow.operatorId ?? null, markedRow.pad, markedRow.aangemaakt, markedRow.requestKey ?? null]);
              localStorage.setItem("batchgui:wachtrij:aangenomen:v1", JSON.stringify([markKey]));
              check("#169 een regel die de server al aannam, staat niet bij achtergebleven invoer", (await wq.leftoverOfOthers()).length === 0);
              localStorage.removeItem("batchgui:wachtrij:aangenomen:v1");
              // G-169-B2 N03: hetzelfde voor een regel die de server weigerde (#172-markering).
              localStorage.setItem("batchgui:wachtrij:geweigerd:v1", JSON.stringify([{ key: markKey, status: "fout", fout: "Fictief geweigerd" }]));
              check("#169 een regel die de server weigerde, staat niet bij achtergebleven invoer", (await wq.leftoverOfOthers()).length === 0);
              localStorage.removeItem("batchgui:wachtrij:geweigerd:v1");
              const theirs = await wq.leftoverOfOthers();
              check("#169 de ploegleider ziet inhoud en naam van de collega", theirs.length === 1 && theirs[0].userId === "a" && JSON.stringify(theirs[0].body) === JSON.stringify(leftoverRow().body));
              // G-169-B2 N03: met een verouderde lijst (de server nam de regel intussen aan) wordt niets doorgestuurd.
              localStorage.setItem("batchgui:wachtrij:aangenomen:v1", JSON.stringify([markKey]));
              forwardBody = null;
              const staleCount = await wq.forwardLeftover(theirs, "Fictief: collega is naar huis", "fictief-goed");
              const afterStale = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#169 doorsturen met een verouderde lijst stuurt niets en koppelt niets", staleCount === 0 && forwardBody === null && afterStale.length === 1 && !afterStale[0].caseId,
                `${staleCount}/${JSON.stringify(forwardBody)}`);
              localStorage.removeItem("batchgui:wachtrij:aangenomen:v1");
              forwardStatus = 403;
              failure = ""; await wq.forwardLeftover(theirs, "Fictief: collega is naar huis", "fout").catch(e => { failure = String(e); });
              const untouched = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#169 onjuist wachtwoord bij doorsturen: regel ongewijzigd, geen koppeling", /wachtwoord/i.test(failure) && untouched.length === 1 && !untouched[0].caseId, failure);
              forwardStatus = 200;
              const n = await wq.forwardLeftover(theirs, "Fictief: collega is naar huis", "fictief-goed");
              const sentRow = forwardBody.regels[0];
              check("#169 doorsturen stuurt pad, sleutel, moment en de oorspronkelijke inhoud mee, en de reden",
                n === 1 && forwardBody.reden === "Fictief: collega is naar huis" && sentRow.path === leftoverPath && sentRow.registered_at === "2026-12-01T06:00:00.000Z" &&
                JSON.stringify(sentRow.payload) === JSON.stringify(leftoverRow().body) && sentRow.user_id === null && typeof sentRow.request_key === "string" && sentRow.request_key.length === 64,
                JSON.stringify(forwardBody).slice(0, 300));
              await verwerk(); await wq.queueIdle();
              const linked = (await opslag.alle("wachtrij")).filter(r => r.registratieId === regId);
              check("#169 doorgestuurde regel blijft op de pc, gekoppeld aan de zaak, en wordt nooit verstuurd",
                linked.length === 1 && linked[0].caseId === "bbbbbbbb-1690-4169-8169-000000000001" && linked[0].caseStatus === "open" && linked[0].status === "beoordeling" && rowPosts === 0);
              check("#169 na doorsturen staat de regel niet meer bij achtergebleven invoer", (await wq.leftoverOfOthers()).length === 0);
              check("#169 een doorgestuurde regel houdt de middelkeuze niet meer tegen (zoals een D166-uitzondering)", (await wq.heldInput(regId)).length === 0);
              check("#169 na doorsturen geen melding meer over afgeschermde acties", await wq.afgeschermdeActies() === 0);
              // d) De eigenaar kan een doorgestuurde regel niet meer zelf bevestigen.
              await asA();
              check("#169 een doorgestuurde regel kan de eigenaar niet meer bevestigen", (await wq.ownLeftoverInput()).length === 0 && await wq.confirmOwnLeftover("fictief-goed") === 0 && rowPosts === 0);
              projectie = { ...projectie, global: projectie.global.filter(c => c !== "execution.correct"), products: projectie.products.filter(p => p.permission !== "execution.correct") };
              await asA(); onPost = null; await reset();
            }

            // G-163-B2 N03: elk direct antwoordpad volgt de server als M1 daar niet (meer) bestaat, ook als er tijdens het
            // wachten gewoon iets is ingevuld; een keuze die tijdens het wachten is bevestigd, blijft staan.
            {
              const direct = await import("/invoer/src/registraties.ts");
              const paths = { corrigeerGrondstof: r => direct.corrigeerGrondstof(r, "g1", "L1", 1, "Fictieve reden"), beslisKeuring: r => direct.beslisKeuring({ ...r, keuring: { id: "k1", status: "open" } }, "vrijgegeven", "Fictieve reden", "fictief"),
                corrigeer: r => direct.corrigeer(r, "P", 4, undefined, "Fictieve reden"), losConflictOp: r => direct.losConflictOp(r, "c1", "nieuw", "Fictieve reden") };
              const rightsBefore = projectie;
              projectie = { ...projectie, products: ["execution.record", "execution.read", "execution.complete", "execution.correct", "inspection.record", "inspection.decide", "execution.conflict.resolve", "materials.correct"].map(permission => ({ product: "P1", permission })) };
              await vernieuwRechten();
              for (const [name, act] of Object.entries(paths)) {
                await reset(["M1"]); serverChosen = [];
                onPost = async () => { await opslag.updateCacheEntry(key, c => ({ ...c, cacheRevision: "gewone-invoer-tijdens-wachten" })); return json(build([])); };
                let failure = ""; await act(await copy()).catch(e => { failure = String(e); });
                check(`N03 ${name}: na een teruggezette back-up verdwijnt de niet-bestaande keuze${failure && " " + failure}`, !failure && chosenIn(await copy()) === "");
                await reset();
                onPost = async () => { await otherTabChoice(["M1"]); return json(build([])); };
                await act(await copy()).catch(() => {});
                check(`N03 ${name}: een keuze die tijdens het wachten is bevestigd, blijft staan`, chosenIn(await copy()) === "M1");
              }
              projectie = rightsBefore; await vernieuwRechten();
            }

            // G-163-B2 N02: de server weigert met een vaste uitslag (middel al gekozen voor een andere eis); daarna is de rij weer vrij.
            form = await reset();
            onPost = async (url, options) => { requests.push({ url, body: JSON.parse(options.body) }); return json({ fout: "Middel M1 is in deze stap al gekozen voor E2", outcome: "refused", missing_exceptions: [] }, 409); };
            await weigert("N02 middel al gekozen voor een andere eis: reden getoond", () => chooseEquipment(form, "LIJN", "M1"), /al gekozen voor E2/);
            check("N02 geen onzekere keuze meer open", !(await opslag.haal("cache", pendingKey)));
            onPost = server; requests = [];
            await chooseEquipment(form, "LIJN", "M2");
            check("N02 daarna is een ander middel te kiezen", requests.length === 1 && chosenIn(await copy()) === "M2");
            // Een onzekere keuze waarvan het middel intussen bij een andere eis staat, is ook uitgemaakt.
            form = await reset(); onPost = async () => { throw new TypeError("Tijdslimiet"); };
            await chooseEquipment(form, "LIJN", "M1").catch(() => {});
            {
              const two = build([]); two.control_recipe.middelkeuze.push({ eis: "E2", omschrijving: "Fictief", aantal: 1, gekozen: ["M1"], kandidaten: [] });
              await storeEquipmentChoice(two, "a:persoon-a", undefined);
              check("N02 middel staat bij een andere eis: geen blijvend onzekere keuze", !(await uncertainEquipment(await copy())));
            }

            // G-163-B2 N04: een ander tabblad bewaart invoer ná de controles maar vóór het vastleggen van de keuze.
            for (const [label, status, pattern] of [["wachtende", "wacht", /nog niet verstuurd/], ["tegengehouden", "beoordeling", /uitzondering/]]) {
              form = await reset(); onPost = server;
              const original = opslag.updateCacheEntry;
              opslag.updateCacheEntry = async (k, decide) => {
                if (k === pendingKey) { opslag.updateCacheEntry = original;
                  await addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status, userId: "b", operatorId: "persoon-b" }); }
                return original.call(opslag, k, decide);
              };
              try { await weigert(`N04 ${label} invoer uit een ander tabblad net vóór de keuze: geweigerd`, () => chooseEquipment(form, "LIJN", "M1"), pattern); } finally { opslag.updateCacheEntry = original; }
              check(`N04 ${label} invoer: geen verzoek en geen openstaande keuze`, requests.length === 0 && !(await opslag.haal("cache", pendingKey)));
            }
            // Oude regel zonder registratieId en met hoofdletters in het pad telt ook mee (D18).
            form = await reset(); onPost = server;
            await addRow({ pad: `/registraties/${regId.toUpperCase()}/waarden`, body: { waarden: [] }, status: "beoordeling", userId: "b", operatorId: "persoon-b" });
            await weigert("V04 oude regel zonder registratieId en met hoofdletters houdt de keuze ook dicht", () => chooseEquipment(form, "LIJN", "M1"), /uitzondering/);

            // V04: tegengehouden invoer van een ander is niet verstuurd en houdt de keuze dicht; een weigering door de server niet.
            form = await reset(); onPost = server;
            const foreign = await addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [{ veldcode: "P", gemeten: 3 }] }, registratieId: regId, status: "wacht", userId: "b", operatorId: "persoon-b" });
            await weigert("V04 nooit verzonden invoer van een andere persoon: geen middelkeuze", () => chooseEquipment(form, "LIJN", "M1"), /niet verstuurd/);
            const foreignRow = await readRow(foreign);
            check("V04 invoer van de ander blijft van hem en er ging niets uit", requests.length === 0 && foreignRow.status === "beoordeling" && foreignRow.userId === "b" && foreignRow.body.waarden[0].gemeten === 3);

            // D166: een ploegleider maakt met reden en wachtwoord een uitzondering. Verwachtingen vooraf: zonder recht, zonder
            // verbinding of zonder bevestiging verandert er niets; daarna telt alleen precies deze regel niet meer mee.
            const { makeEquipmentException } = await import("/invoer/src/registraties.ts");
            const exceptionPath = `${path}/uitzondering`, caseId = "c1660000-0000-4000-8000-000000000001";
            const asked = [];
            const approve = async (url, options) => { if (url !== exceptionPath) return server(url, options); asked.push(JSON.parse(options.body)); return json({ status: "recorded", id: caseId }); };
            const heldRow = () => readRow(foreign);
            onPost = approve;
            await weigert("D166 zonder ploegleidersrecht geen uitzondering", () => makeEquipmentException(form, "Fictieve reden", "fictief"), /Alleen een ploegleider/);
            const operatorRights = projectie;
            projectie = { ...projectie, products: [...projectie.products, { product: "P1", permission: "execution.correct" }] };
            await vernieuwRechten();
            online = false;
            await weigert("D166 zonder verbinding geen uitzondering", () => makeEquipmentException(form, "Fictieve reden", "fictief"), /alleen met verbinding/);
            online = true;
            check("D166 zonder recht of verbinding: geen verzoek", asked.length === 0);
            onPost = async () => json({ fout: "Het wachtwoord klopt niet" }, 403);
            await weigert("D166 onjuist wachtwoord: reden getoond", () => makeEquipmentException(form, "Fictieve reden", "fout"), /wachtwoord klopt niet/);
            onPost = async (url, options) => { await approve(url, options); throw new TypeError("Antwoord verloren"); };
            await weigert("D166 antwoord verloren: uitzondering geldt nog niet", () => makeEquipmentException(form, "Fictieve reden", "fictief"), /geldt nog niet/);
            onPost = approve;
            await weigert("D166 zonder bevestigde uitzondering blijft de keuze dicht", () => chooseEquipment(form, "LIJN", "M1"), /uitzondering/);
            check("D166 mislukte pogingen laten de regel ongewijzigd", JSON.stringify(await heldRow()) === JSON.stringify(foreignRow));
            await makeEquipmentException(form, "Fictieve reden", "fictief");
            const released = await heldRow();
            check("D166 herhaling met hetzelfde verzoek-id; alleen aantal, reden en bevestiging gaan mee", asked.length === 2 && asked[0].id === asked[1].id &&
              JSON.stringify(Object.keys(asked[1]).sort()) === JSON.stringify(["aantal", "id", "reden", "wachtwoord"]) && asked[1].aantal === 1);
            check("D166 regel van de ander verder ongewijzigd, met verwijzing naar de uitzondering", released.equipmentExceptionId === caseId &&
              JSON.stringify({ ...released, equipmentExceptionId: undefined }) === JSON.stringify({ ...foreignRow, equipmentExceptionId: undefined }));
            check("D166 geen wachtwoord bewaard op de pc", !JSON.stringify([await opslag.alle("wachtrij"), await opslag.alle("cache")]).includes('"wachtwoord"'));
            projectie = operatorRights; await vernieuwRechten();
            requests = [];
            check("D166 na de uitzondering kan ook een operator kiezen; de invoer van de ander wordt niet verzonden",
              chosenIn(await chooseEquipment(form, "LIJN", "M1")) === "M1" && requests.length === 1 && requests[0].url === path && !!(await heldRow()));
            check("N06 de keuze noemt de uitzondering waarop zij steunt", JSON.stringify(requests[0].body.uitzonderingen) === JSON.stringify([caseId]));
            // N06: na het terugzetten van een back-up kent de server de uitzondering niet meer.
            onPost = async () => json({ fout: "De uitzondering van de ploegleider is niet (meer) vastgelegd.", outcome: "refused", missing_exceptions: [caseId] }, 409);
            await weigert("N06 uitzondering ontbreekt op de server: keuze geweigerd", async () => chooseEquipment(await copy(), "LIJN", "M2"), /niet \(meer\) vastgelegd/);
            const blockedAgain = await heldRow();
            check("N06 de verwijzing vervalt en de invoer van de ander blijft ongewijzigd", !("equipmentExceptionId" in blockedAgain) && JSON.stringify(blockedAgain) === JSON.stringify(foreignRow));
            requests = []; onPost = server;
            await weigert("N06 zonder nieuwe uitzondering blijft de keuze dicht", async () => chooseEquipment(await copy(), "LIJN", "M2"), /uitzondering/);
            check("N06 daarbij gaat geen verzoek uit", requests.length === 0);
            await wq.markEquipmentException([blockedAgain], caseId);
            const later = await addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status: "beoordeling", userId: "b", operatorId: "persoon-b" });
            await weigert("D166 nieuwe tegengehouden invoer valt niet onder de oude uitzondering", async () => chooseEquipment(await copy(), "LIJN", "M2"), /uitzondering/);
            await opslag.weg("wachtrij", later);
            form = await reset(); onPost = server;
            await clearQueue();
            await addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [] }, registratieId: regId, status: "fout", serverRejected: true, fout: "Fictief geweigerd" });
            await chooseEquipment(form, "LIJN", "M1");
            check("V04 door de server geweigerde invoer houdt de keuze niet dicht", requests.length === 1 && chosenIn(await copy()) === "M1");

            form = await reset();
            onPost = async (url, options) => { requests.push({ body: JSON.parse(options.body) }); return json({ fout: "Middel M1 is bezet" }, 409); };
            await weigert("#163 serverweigering: reden getoond", () => chooseEquipment(form, "LIJN", "M1"), /M1 is bezet/);
            check("#163 serverweigering: kopie ongewijzigd, geen wachtrijregel", chosenIn(await copy()) === "" && await queueLength() === 0);
            onPost = server;
            await chooseEquipment(form, "LIJN", "M1");
            check("#163 nieuwe poging na een weigering krijgt een nieuw verzoek-id", requests.length === 2 && requests[0].body.id !== requests[1].body.id);

            form = await reset(); onPost = server;
            await weigert("#163 zonder productrecht: geweigerd", () => chooseEquipment({ ...form, product: "P2" }, "LIJN", "M1"), /Geen MES-bevoegdheid/);
            await weigert("#163 middel geen kandidaat in de actuele stand: geweigerd", () => chooseEquipment(form, "LIJN", "M9"), /intussen gewijzigd/);
            check("#163 geen recht of geen kandidaat: geen verzoek", requests.length === 0);

            onPost = async () => { throw new TypeError("Fictief offline"); };
            await slaWaardenOp(form, [{ code: "P", setting: null, gemeten: 5 }]);
            await wq.queueIdle();
            await weigert("#163 onverzonden invoer voor deze stap: eerst versturen", () => chooseEquipment(form, "LIJN", "M1"), /nog niet verstuurd/);
            check("#163 onverzonden meting blijft staan", await queueLength() === 1 && (await copy()).velden[0].waarde?.gemeten === 5);

            form = await reset();
            onPost = async (url, options) => {
              if (url !== path) throw new TypeError("Fictief offline");
              await slaWaardenOp(structuredClone(form), [{ code: "P", setting: null, gemeten: 7 }]);
              return server(url, options);
            };
            await chooseEquipment(form, "LIJN", "M1");
            const merged = await copy();
            check("#163 meting tijdens het wachten blijft staan naast de bevestigde keuze", merged.velden[0].waarde?.gemeten === 7 && merged.lokaal === true && chosenIn(merged) === "M1");
            await wq.queueIdle();

            form = await reset();
            onPost = async (url, options) => { sessie.token = bToken; return server(url, options); };
            await weigert("#163 sessiewissel tijdens het wachten: geen bevestiging voor de nieuwe gebruiker", () => chooseEquipment(form, "LIJN", "M1"), /Sessie gewijzigd/);
            check("#163 sessiewissel: kopie van A ongewijzigd, geen kopie voor B", chosenIn(await copy()) === "" && !(await opslag.haal("cache", registratieSleutel(regId, "b:persoon-b"))));
            check("V01 sessiewissel: de onzekere keuze blijft van A bewaard", (await opslag.haal("cache", pendingKey))?.middel === "M1" && !(await opslag.haal("cache", `equipment-request:v1:b:persoon-b:${regId}`)));

            // Het echte scherm: zonder verbinding uit met reden, met verbinding weer aan, getypte waarde blijft staan.
            await reset(); await vernieuwRechten(); onPost = async (url, options) => url === path ? server(url, options) : json({});
            await addRow({ pad: "/overdracht", body: { id: idB }, status: "wacht" });
            await verwerk(); await wq.queueIdle(); // een geslaagde verzending: de pc weet dat er verbinding is
            await registratieScherm(regId);
            const main = document.getElementById("scherm");
            const chooseButton = () => [...main.querySelectorAll("button")].find(b => b.textContent === "Kiezen");
            const notice = () => [...main.querySelectorAll(".waarschuwing")].find(x => x.textContent.includes("kan alleen met verbinding"));
            const usable = !chooseButton().disabled && notice().hidden;
            await addRow({ pad: "/overdracht", body: { id: idB }, status: "wacht" });
            onPost = async () => { throw new TypeError("Fictief offline"); };
            await verwerk(); await wq.queueIdle();
            check("#163 scherm zonder verbinding: knop uit en reden zichtbaar", usable && chooseButton().disabled && !notice().hidden);
            onPost = async (url, options) => url === path ? server(url, options) : json({});
            await verwerk(); await wq.queueIdle();
            check("#163 scherm met verbinding: knop weer aan", !chooseButton().disabled && notice().hidden);
            main.querySelector("#m-LIJN").value = "M2";
            main.querySelector("#g-P").value = "12,5";
            chooseButton().click();
            for (let i = 0; i < 100 && !main.querySelector(".veld-waarde")?.textContent.includes("M2"); i++) await new Promise(r => setTimeout(r, 20));
            check("#163 scherm na Kiezen: middel gekozen en getypte meting bewaard", main.querySelector(".veld-waarde")?.textContent === "M2" && main.querySelector("#g-P").value === "12,5");
            // D166 op het scherm: operator ziet wat te doen, ploegleider krijgt de knop; nooit inhoud of naam van de ander.
            await reset();
            await addRow({ pad: `/registraties/${regId}/waarden`, body: { waarden: [{ veldcode: "P", gemeten: 987 }] }, registratieId: regId, status: "beoordeling", userId: "b", operatorId: "persoon-b", operatornaam: "Fictieve collega" });
            const heldNotice = () => [...main.querySelectorAll(".waarschuwing")].find(x => x.textContent.includes("niet is verstuurd"));
            const settle = async () => { for (let i = 0; i < 100 && !(heldNotice() && !heldNotice().hidden); i++) await new Promise(r => setTimeout(r, 20)); };
            await registratieScherm(regId); await settle();
            const forOperator = heldNotice().textContent;
            check("D166 scherm operator: uitleg zonder knop, inhoud of naam", forOperator.includes("Een ploegleider kan op deze pc inloggen") && !heldNotice().querySelector("button") &&
              !forOperator.includes("987") && !main.textContent.includes("Fictieve collega"));
            projectie = { ...projectie, products: [...projectie.products, { product: "P1", permission: "execution.correct" }] }; await vernieuwRechten();
            await registratieScherm(regId); await settle();
            check("D166 scherm ploegleider: knop Uitzondering maken", heldNotice().querySelector("button")?.textContent === "Uitzondering maken");
            // V01/V02 op het scherm: onzekere keuze zichtbaar, geen keuzelijst meer, één knop om het uit te zoeken.
            await reset(); onPost = async (url, options) => { if (url !== path) return json({}); await server(url, options); throw new TypeError("Antwoord verloren"); };
            const waitFor = async (test) => { for (let i = 0; i < 150 && !test(); i++) await new Promise(r => setTimeout(r, 20)); return test(); };
            const buttonNamed = name => [...main.querySelectorAll("button")].find(b => b.textContent === name);
            await registratieScherm(regId);
            main.querySelector("#m-LIJN").value = "M1"; chooseButton().click();
            check("V02 scherm: onzekere keuze toont Controleer M1 en geen andere keuze", await waitFor(() => buttonNamed("Controleer M1")) && main.querySelector("#m-LIJN").disabled &&
              main.textContent.includes("Niet zeker of M1 is gekozen") && !chooseButton());
            online = false; await registratieScherm(regId); await waitFor(() => buttonNamed("Controleer M1"));
            check("V01 scherm na offline heropenen: nog steeds Controleer M1", !!buttonNamed("Controleer M1") && main.querySelector("#m-LIJN").disabled);
            online = true; onPost = async (url, options) => url === path ? server(url, options) : json({});
            await addRow({ pad: "/overdracht", body: { id: idB }, status: "wacht" });
            await verwerk(); await wq.queueIdle();
            buttonNamed("Controleer M1").click();
            check("V02 scherm na controle: M1 gekozen, knop Kiezen terug voor het tweede middel", await waitFor(() => main.querySelector(".veld-waarde")?.textContent === "M1") && !!chooseButton() &&
              !buttonNamed("Controleer M1") && !main.querySelector("#m-LIJN").disabled);
          } finally {
            delete navigator.onLine; getResponder = null; onPost = null;
            await clearQueue(); await opslag.weg("cache", key); await opslag.weg("cache", pendingKey);
            document.getElementById("scherm").replaceChildren();
            sessie.token = aToken;
          }
        }
        // P07 verscherpt: meerdere velden in omgekeerde volgorde.
        const kOrd = "f7f7f7f7-2222-4222-8222-000000000001";
        const rOrd = await addRow({ pad: "/overdracht", body: { a: 1, b: { c: 2, d: [1, 2] } }, status: "fout", serverRejected: true, requestKey: kOrd });
        answer = req => caseFor(req, "/overdracht", kOrd, "open", { payload: { b: { d: [1, 2], c: 2 }, a: 1 } });
        await reconcileInputCases();
        check("P07 omgekeerde veldvolgorde op meerdere niveaus: gekoppeld", (await readRow(rOrd))?.caseStatus === "open");
        answer = () => [];
        await opslag.weg("wachtrij", rOrd);
        // N09: meer dan 100 open regels: de volgende ronde komt regel 101 en verder aan de beurt.
        for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
        const many = [];
        for (let i = 0; i < 101; i++) many.push(await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true,
          requestKey: "cccccccc-cccc-4ccc-8ccc-" + String(i).padStart(12, "0") }));
        answer = () => []; seen.length = 0;
        await reconcileInputCases(); await reconcileInputCases();
        const asked = new Set(seen.flatMap(x => x.req.map(r => r.request_key)));
        check("N09 alle 101 regels binnen twee rondes opgevraagd, hoogstens 100 per keer", asked.size === 101 && seen.every(x => x.req.length <= 100));
        // N08: zonder Web Locks geen bijwerking van zaken.
        Object.defineProperty(navigator, "locks", { configurable: true, value: undefined });
        seen.length = 0; sent.length = 0;
        const rNoLock = await addRow({ pad: "/overdracht", body: {}, status: "wacht", requestKey: "eeeeeeee-eeee-4eee-8eee-000000000008" });
        await reconcileInputCases();
        await verwerk();
        const unsupportedShown = latestStatus.unsupported === true;
        delete navigator.locks;
        check("N08/P02 zonder Web Locks geen opvraag, geen verzending, melding niet ondersteund", seen.length === 0 && sent.length === 0 &&
          unsupportedShown && (await readRow(rNoLock))?.status === "wacht" && !!navigator.locks);
        for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
      } finally { window.fetch = originalFetch; }
    }
    return geslaagd;
  });
  // G-163-B1 V02/V03: twee echte tabbladen met dezelfde persoon en omgekeerde bevestigingen; daarna herladen.
  {
    const tabB = await page.context().newPage();
    await tabB.route(origin + "/invoer/test-offline.html", route => route.fulfill({ contentType: "text/html", body: "<!doctype html><title>D165 tab 2</title><main id=scherm tabindex=-1></main>" }));
    // Beide tabbladen delen één aanmelding. Elk een eigen token (tijd in seconden) zou bij een secondewissel de rechten van
    // het andere tabblad terecht ongeldig maken.
    const sharedToken = "test." + Buffer.from(JSON.stringify({ sub: "a", operatorId: "persoon-a", rol: "operator", exp: Math.floor(Date.now() / 1000) + 3600 })).toString("base64") + ".test";
    const prepare = async (sharedToken) => {
      const { sessie } = await import("/invoer/src/sessie.ts");
      sessie.token = sharedToken;
      const id = "a1630000-0000-4000-8000-000000000009";
      window.__build = chosen => ({ id, product: "P1", stapcode: "PS18", stapnaam: "Verpakken", niveau: "lot", status: "open", velden: [], grondstoffen: [], keuring: null,
        control_recipe: { middelen: chosen.map(middel => ({ eis: "LIJN", middel, status: "available" })), middelkeuze: [{ eis: "LIJN", omschrijving: "Fictief", aantal: 2, gekozen: chosen,
          kandidaten: ["M1", "M2"].filter(m => !chosen.includes(m)).map(middel => ({ middel, naam: middel, reden: null })) }] } });
      window.__posts = []; window.__answer = null;
      window.fetch = async (url, options) => {
        if (url === "/auth/permissions") return new Response(JSON.stringify({ personal: true, linkedPerson: true, global: [], products: [{ product: "P1", permission: "execution.record" }, { product: "P1", permission: "execution.read" }] }), { status: 200 });
        if (options?.method === "POST" && url.endsWith("/middelen")) { window.__posts.push(JSON.parse(options.body)); const chosen = await window.__answer(); return new Response(JSON.stringify(window.__build(chosen)), { status: 200 }); }
        throw new TypeError("Fictief offline");
      };
      await (await import("/invoer/src/rechten.ts")).vernieuwRechten();
      window.__choose = async middel => {
        const { chooseEquipment } = await import("/invoer/src/registraties.ts");
        try { return (await chooseEquipment(window.__build([]), "LIJN", middel)).control_recipe.middelkeuze[0].gekozen.join(); } catch (e) { return "FOUT " + e.message; }
      };
      window.__copy = async () => {
        const { leesEigenRegistratie } = await import("/invoer/src/registratieopslag.ts");
        const r = (await leesEigenRegistratie(id, "a:persoon-a"))?.control_recipe;
        return r && r.middelkeuze[0].gekozen.join() + "|" + r.middelen.map(m => m.middel).join();
      };
    };
    await tabB.goto(origin + "/invoer/test-offline.html");
    await page.evaluate(prepare, sharedToken); await tabB.evaluate(prepare, sharedToken);
    await page.evaluate(() => { window.__answer = () => new Promise(ok => { window.__release = () => ok(["M1"]); }); });
    const slowChoice = page.evaluate(() => window.__choose("M1"));
    await page.waitForFunction(() => window.__posts.length === 1);
    await tabB.evaluate(() => { window.__answer = async () => ["M1"]; });
    assert.match(await tabB.evaluate(() => window.__choose("M2")), /niet zeker of M1 is gekozen/, "tab 2: geen ander middel zolang tab 1 wacht");
    assert.equal(await tabB.evaluate(() => window.__posts.length), 0);
    results.push("V02 tweede tabblad: geen ander middel zolang de eerste keuze nog loopt");
    // G-163-B2 N01: dezelfde keuze in tab 2 wacht tot tab 1 antwoord heeft; nooit twee verzendingen tegelijk.
    const repeated = tabB.evaluate(() => window.__choose("M1"));
    await new Promise(r => setTimeout(r, 500));
    assert.equal(await tabB.evaluate(() => window.__posts.length), 0, "tab 2 wacht op het antwoord in tab 1");
    results.push("N01 tweede tabblad: dezelfde keuze gaat niet uit zolang de eerste poging nog loopt");
    await page.evaluate(() => window.__release());
    assert.equal(await slowChoice, "M1");
    assert.equal(await repeated, "M1");
    assert.equal(await tabB.evaluate(() => window.__posts.length), 0, "al bevestigd: geen tweede verzoek");
    await tabB.evaluate(() => { window.__answer = async () => ["M1", "M2"]; });
    assert.equal(await tabB.evaluate(() => window.__choose("M2")), "M1,M2");
    assert.equal(await tabB.evaluate(() => window.__copy()), "M1,M2|M1,M2");
    results.push("V03 na bevestiging in tab 1 vult tab 2 de keuze aan zonder haar te wissen");
    // Herladen terwijl een verzoek nog loopt: de poging blijft bekend.
    await tabB.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); const { registratieSleutel } = await import("/invoer/src/registratieopslag.ts");
      await opslag.zet("cache", window.__build([]), registratieSleutel("a1630000-0000-4000-8000-000000000009", "a:persoon-a")); window.__answer = () => new Promise(() => {}); window.__posts = []; void window.__choose("M1"); });
    await tabB.waitForFunction(() => window.__posts.length === 1);
    const interrupted = await tabB.evaluate(() => window.__posts[0].id);
    await tabB.reload(); await tabB.evaluate(prepare, sharedToken);
    await tabB.evaluate(() => { window.__answer = async () => ["M1"]; });
    assert.match(await tabB.evaluate(() => window.__choose("M2")), /niet zeker of M1 is gekozen/, "na herladen geen ander middel");
    assert.equal(await tabB.evaluate(() => window.__choose("M1")), "M1");
    assert.deepEqual(await tabB.evaluate(() => window.__posts.map(x => x.id)), [interrupted], "na herladen hetzelfde verzoek-id");
    results.push("V02 na herladen: onzekere keuze bekend, alleen dezelfde poging met hetzelfde verzoek-id");
    await tabB.close();
  }
  // G-171-B1 V01 (#171, D168): twee echte tabbladen. De server nam de regel aan in tab A, maar A kon hem niet weghalen.
  {
    const tabC = await page.context().newPage();
    await tabC.route(origin + "/invoer/test-offline.html", route => route.fulfill({ contentType: "text/html", body: "<!doctype html><title>#171 tab 2</title><main id=scherm tabindex=-1></main>" }));
    await tabC.goto(origin + "/invoer/test-offline.html");
    const token171 = "test." + Buffer.from(JSON.stringify({ sub: "a", operatorId: "persoon-a", rol: "operator", exp: Math.floor(Date.now() / 1000) + 3600 })).toString("base64") + ".test";
    const prep171 = async (token) => {
      const { sessie } = await import("/invoer/src/sessie.ts");
      sessie.token = token;
      window.__posts = 0; window.__answerStatus = 200;
      window.fetch = async (url, options) => {
        if (url === "/auth/permissions") return new Response(JSON.stringify({ personal: true, linkedPerson: true, global: [], products: [{ product: "P1", permission: "execution.record" }, { product: "P1", permission: "execution.read" }] }), { status: 200 });
        if (options?.method === "POST" && url.endsWith("/waarden")) { window.__posts++; return new Response(JSON.stringify(window.__answerStatus === 200 ? {} : { fout: "Fictief: al vastgelegd" }), { status: window.__answerStatus }); }
        throw new TypeError("Fictief offline");
      };
      await (await import("/invoer/src/rechten.ts")).vernieuwRechten();
      const wq = await import("/invoer/src/wachtrij.ts");
      wq.opStatus(s => { window.__statusNow = s; });
      const { opslag } = await import("/invoer/src/opslag.ts");
      window.__realUpdate = opslag.updateQueueEntry;
      window.__storage = (works) => { opslag.updateQueueEntry = works ? window.__realUpdate : async () => { throw new DOMException("Fictieve opslagfout", "UnknownError"); }; };
      window.__round = async () => { await wq.verwerk(); await wq.queueIdle(); };
      window.__rows = async () => (await opslag.alle("wachtrij")).filter(r => r.registratieId === "a1710000-0000-4000-8000-000000000001");
    };
    await page.evaluate(prep171, token171); await tabC.evaluate(prep171, token171);
    await page.evaluate(async () => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
      await opslag.zet("wachtrij", { omschrijving: "Fictieve meting", methode: "POST", pad: "/registraties/a1710000-0000-4000-8000-000000000001/waarden", body: { waarden: [] },
        registratieId: "a1710000-0000-4000-8000-000000000001", status: "wacht", aangemaakt: "2026-12-19T09:00:00.000Z", userId: "a", operatorId: "persoon-a" });
      window.__storage(false); await window.__round(); window.__storage(true);
    });
    const afterA = await page.evaluate(async () => ({ posts: window.__posts, rows: (await window.__rows()).map(r => r.status), problem: window.__statusNow.opslagProbleem }));
    assert.deepEqual(afterA, { posts: 1, rows: ["wacht"], problem: true }, "tab A: één keer aangenomen, regel niet weg te halen");
    results.push("#171 twee tabbladen: tab A verstuurt één keer en meldt het opslagprobleem");
    // Tab B: ook zijn opslag werkt nu niet; hij mag de regel niet versturen en niet als geweigerd tonen (zou 409 krijgen).
    await tabC.evaluate(async () => { window.__answerStatus = 409; window.__storage(false); await window.__round(); window.__storage(true); });
    const afterB = await tabC.evaluate(async () => ({ posts: window.__posts, rows: (await window.__rows()).map(r => [r.status, !!r.serverRejected]) }));
    assert.deepEqual(afterB, { posts: 0, rows: [["wacht", false]] }, "tab B: niet nog eens verstuurd, niet geweigerd");
    results.push("#171 twee tabbladen: tab B verstuurt een al aangenomen regel niet en toont hem niet als geweigerd");
    // Na herladen van tab B (geen geheugen meer, alleen de markering op deze pc): nog steeds niet versturen.
    await tabC.reload(); await tabC.evaluate(prep171, token171);
    await tabC.evaluate(async () => { window.__answerStatus = 409; window.__storage(false); await window.__round(); window.__storage(true); });
    const afterReload = await tabC.evaluate(async () => ({ posts: window.__posts, rows: (await window.__rows()).map(r => [r.status, !!r.serverRejected]), problem: window.__statusNow.opslagProbleem }));
    assert.deepEqual(afterReload, { posts: 0, rows: [["wacht", false]], problem: true }, "na herladen: niet nog eens verstuurd");
    results.push("#171 na herladen van een tabblad: een al aangenomen regel gaat niet nog eens naar de server");
    results.push("#171 G-171-B2 V06 lukt het opruimen na herladen niet, dan meldt de balk het opslagprobleem");
    // Werkt de opslag weer, dan ruimt de volgende ronde de regel op zonder te versturen; de melding verdwijnt.
    await tabC.evaluate(() => window.__round());
    await page.evaluate(() => window.__round());
    const cleaned = await page.evaluate(async () => ({ rows: (await window.__rows()).length, problem: window.__statusNow.opslagProbleem, posts: window.__posts,
      marks: JSON.parse(localStorage.getItem("batchgui:wachtrij:aangenomen:v1") ?? "[]").length }));
    assert.deepEqual({ ...cleaned, postsB: await tabC.evaluate(() => window.__posts) }, { rows: 0, problem: false, posts: 1, marks: 0, postsB: 0 }, "opgeruimd zonder te versturen");
    results.push("#171 werkt de opslag weer: regel weggehaald zonder te versturen, markering en melding weg");
    // G-171-B2 V07: ook de browseropslag faalt in tab A; alleen het bericht aan de andere tabbladen houdt tab B tegen.
    await page.evaluate(async () => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      await opslag.zet("wachtrij", { omschrijving: "Fictieve meting", methode: "POST", pad: "/registraties/a1710000-0000-4000-8000-000000000001/waarden", body: { waarden: [] },
        registratieId: "a1710000-0000-4000-8000-000000000001", status: "wacht", aangemaakt: "2026-12-19T09:00:05.000Z", userId: "a", operatorId: "persoon-a" });
      window.__realSet = Storage.prototype.setItem;
      Storage.prototype.setItem = function () { throw new DOMException("Fictief vol", "QuotaExceededError"); };
      window.__storage(false); await window.__round(); window.__storage(true);
      Storage.prototype.setItem = window.__realSet;
    });
    await new Promise(r => setTimeout(r, 300));
    await tabC.evaluate(async () => { window.__posts = 0; window.__answerStatus = 409; window.__storage(false); await window.__round(); window.__storage(true); });
    const viaMessage = await tabC.evaluate(async () => ({ posts: window.__posts, rows: (await window.__rows()).map(r => [r.status, !!r.serverRejected]) }));
    assert.deepEqual(viaMessage, { posts: 0, rows: [["wacht", false]] }, "alleen via het bericht: tab B verstuurt niet");
    results.push("#171 G-171-B2 V07 zonder browseropslag houdt het bericht een ander tabblad tegen");
    await page.evaluate(() => window.__round());
    assert.equal(await page.evaluate(async () => (await window.__rows()).length), 0, "daarna opgeruimd");
    // #172 (D169) met twee tabbladen: tab A krijgt een weigering die hij niet kan wegschrijven; tab B verstuurt niet en schrijft haar weg.
    await page.evaluate(async () => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      await opslag.zet("wachtrij", { omschrijving: "Fictieve meting", methode: "POST", pad: "/registraties/a1710000-0000-4000-8000-000000000001/waarden", body: { waarden: [] },
        registratieId: "a1710000-0000-4000-8000-000000000001", status: "wacht", aangemaakt: "2026-12-19T09:00:06.000Z", userId: "a", operatorId: "persoon-a" });
      window.__posts = 0; window.__answerStatus = 400;
      window.__storage(false); await window.__round(); window.__storage(true);
    });
    await new Promise(r => setTimeout(r, 300));
    await tabC.evaluate(async () => { window.__posts = 0; window.__answerStatus = 200; await window.__round(); });
    const rejectedB = { postsA: await page.evaluate(() => window.__posts), postsB: await tabC.evaluate(() => window.__posts),
      rows: await tabC.evaluate(async () => (await window.__rows()).map(r => [r.status, !!r.serverRejected])) };
    assert.deepEqual(rejectedB, { postsA: 1, postsB: 0, rows: [["fout", true]] }, "tab B: niet verstuurd, weigering weggeschreven");
    results.push("#172 twee tabbladen: een weigering die tab A niet kon wegschrijven, gaat niet opnieuw en wordt in tab B alsnog weggeschreven");
    // G-172-B1 V02: daarna gaat in beide tabbladen een nieuwe regel goed; de melding verdwijnt overal.
    for (const tab of [page, tabC]) await tab.evaluate(async () => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      await opslag.zet("wachtrij", { omschrijving: "Fictieve meting", methode: "POST", pad: "/registraties/a1710000-0000-4000-8000-000000000001/waarden", body: { waarden: [] },
        registratieId: "a1710000-0000-4000-8000-000000000001", status: "wacht", aangemaakt: new Date().toISOString(), userId: "a", operatorId: "persoon-a" });
      window.__answerStatus = 200; await window.__round();
    });
    const problems = [await page.evaluate(() => window.__statusNow.opslagProbleem), await tabC.evaluate(() => window.__statusNow.opslagProbleem)];
    assert.deepEqual(problems, [false, false], "na een geslaagde regel is de melding in beide tabbladen weg");
    results.push("#172 G-172-B1 V02 na het wegschrijven en een geslaagde regel verdwijnt de melding ook in het andere tabblad");
    await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr); });
    // Ook de browseropslag faalt in tab A: alleen het bericht houdt tab B tegen.
    await page.evaluate(async () => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      await opslag.zet("wachtrij", { omschrijving: "Fictieve meting", methode: "POST", pad: "/registraties/a1710000-0000-4000-8000-000000000001/waarden", body: { waarden: [] },
        registratieId: "a1710000-0000-4000-8000-000000000001", status: "wacht", aangemaakt: "2026-12-19T09:00:07.000Z", userId: "a", operatorId: "persoon-a" });
      window.__posts = 0; window.__answerStatus = 400;
      Storage.prototype.setItem = function () { throw new DOMException("Fictief vol", "QuotaExceededError"); };
      window.__storage(false); await window.__round(); window.__storage(true);
      Storage.prototype.setItem = window.__realSet;
    });
    await new Promise(r => setTimeout(r, 300));
    await tabC.evaluate(async () => { window.__posts = 0; window.__answerStatus = 200; await window.__round(); });
    const rejectedViaMessage = { postsA: await page.evaluate(() => window.__posts), postsB: await tabC.evaluate(() => window.__posts),
      rows: await tabC.evaluate(async () => (await window.__rows()).map(r => [r.status, !!r.serverRejected])) };
    assert.deepEqual(rejectedViaMessage, { postsA: 1, postsB: 0, rows: [["fout", true]] }, "alleen via het bericht: tab B verstuurt niet en schrijft de weigering weg");
    results.push("#172 zonder browseropslag houdt het bericht een ander tabblad tegen en schrijft dat de weigering weg");
    await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr); });
    await tabC.close();
  }
  // G-161-B2 N08: twee echte tabbladen (zelfde opslag, Web Locks en BroadcastChannel).
  {
    const second = await page.context().newPage();
    await second.route(origin + "/invoer/test-offline.html", route => route.fulfill({ contentType: "text/html", body: "<!doctype html><title>D164 tab 2</title><main id=scherm tabindex=-1></main>" }));
    await second.goto(origin + "/invoer/test-offline.html");
    const setup = async ({ key, answerStatus }) => {
      const { sessie } = await import("/invoer/src/sessie.ts");
      sessie.token = "test." + btoa(JSON.stringify({ sub: "a", operatorId: "persoon-a", rol: "operator", exp: Math.floor(Date.now()/1000)+3600 })) + ".test";
      window.__answer = answerStatus;
      window.fetch = async (url, options) => {
        if (url === "/conflicten/offline-invoer/status") {
          const req = JSON.parse(options.body).requests;
          const status = window.__answer;
          if (window.__delay) await new Promise(r => setTimeout(r, window.__delay));
          return new Response(JSON.stringify(status ? req.filter(r => r.request_key === key).map(r => ({ ...r, case_id: "bbbbbbbb-2222-4222-8222-000000000001", status, payload: {} })) : []), { status: 200 });
        }
        if (url === "/conflicten/offline-invoer/mijn") return new Response("[]", { status: 200 });
        throw new TypeError("Fictief offline");
      };
    };
    const key = "dddddddd-dddd-4ddd-8ddd-000000000001";
    await page.evaluate(setup, { key, answerStatus: null });
    await second.evaluate(setup, { key, answerStatus: null });
    await page.evaluate(async (key) => {
      const { opslag } = await import("/invoer/src/opslag.ts");
      for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
      await opslag.zet("wachtrij", { omschrijving: "Fictieve tweede-tab-actie", methode: "POST", pad: "/overdracht", body: {}, status: "fout", serverRejected: true,
        requestKey: key, aangemaakt: "2026-12-01T07:00:00.000Z", userId: "a", operatorId: "persoon-a" });
    }, key);
    await second.evaluate(async () => { location.hash = "#/wachtrij"; const { wachtrijScherm } = await import("/invoer/src/schermen/zoek.ts"); await wachtrijScherm(); });
    const before = await second.evaluate(() => document.getElementById("scherm").textContent.includes("Fictieve tweede-tab-actie") && !document.querySelector("details.archief"));
    // G-161-B3 P01: tab 2 heeft een traag, ouder antwoord 'open'; tab 1 krijgt 'handled'. Beide volgordes eindigen op handled.
    const reconcileIn = p => p.evaluate(async () => { const { reconcileInputCases } = await import("/invoer/src/wachtrij.ts"); return reconcileInputCases(); });
    await second.evaluate(() => { window.__answer = "open"; window.__delay = 400; });
    await page.evaluate(() => { window.__answer = "handled"; window.__delay = 0; });
    const slow = reconcileIn(second);
    await new Promise(r => setTimeout(r, 100));
    await Promise.all([slow, reconcileIn(page)]);
    const first = await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return (await opslag.alle("wachtrij"))[0]?.caseStatus; });
    await reconcileIn(second); // nogmaals het oude 'open'-antwoord
    const afterStale = await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return (await opslag.alle("wachtrij"))[0]?.caseStatus; });
    assert.equal(first, "handled", "traag ouder antwoord eerst, daarna handled");
    assert.equal(afterStale, "handled", "archief blijft definitief");
    results.push("P01 twee tabbladen, beide antwoordvolgordes: archief definitief");
    await second.waitForFunction(() => document.querySelector("details.archief summary")?.textContent === "Afgehandeld op de server (1)", null, { timeout: 5000 });
    const rows = await page.evaluate(async () => { const { opslag } = await import("/invoer/src/opslag.ts"); return opslag.alle("wachtrij"); });
    assert.ok(before, "tab 2 toont eerst de rode regel");
    assert.ok(rows.length === 1 && rows[0].caseStatus === "handled", "twee tabs: één regel, gearchiveerd, niet gewist");
    results.push("N08 twee echte tabbladen: één keer gearchiveerd, ander tabblad (dat zelf niets schreef als laatste) ververst");
    await second.close();
  }
  await executionContextTests({ browser, origin, check: (naam, ok) => { assert.ok(ok, naam); results.push("D175 " + naam); } });
  await leaveScreenTests({ browser, origin, check: (naam, ok) => { assert.ok(ok, naam); results.push("D181 " + naam); } });
  for (const naam of results) console.log("OK " + naam);
  // Exacte telling: een stil overgeslagen controle valt zo op (G-161-B4).
  assert.equal(results.length, 615, `aantal controles ${results.length}`);
  console.log(results.length + " D101-controles geslaagd");
} finally {
  await browser?.close();
  await server.close();
}

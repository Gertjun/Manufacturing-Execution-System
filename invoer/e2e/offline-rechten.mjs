// D101: echte IndexedDB in Chrome, geïsoleerde fictieve sessies en API-antwoorden.
import assert from "node:assert/strict";
import { createServer } from "vite";
import { chromium } from "playwright-core";

const server = await createServer({ server: { host: "127.0.0.1", port: 0 }, logLevel: "error" });
let browser;
try {
  await server.listen();
  const origin = "http://127.0.0.1:" + server.httpServer.address().port;
  browser = await chromium.launch({ executablePath: "/usr/bin/google-chrome", args: ["--no-sandbox"] });
  const page = await browser.newPage();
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
    let synchronisatie = "offline";
    window.fetch = async (url, options) => {
      if (url === "/auth/permissions") return new Response(JSON.stringify(projectie), { status: 200 });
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
    await weigert("Geen projectie", () => voegToe(actie(["P"]), context), /MES-bevoegdheden/);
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
    await weigert("Middelstilstand einde nooit offline",()=>voegToe({...handover,pad:"/stilstand/middelen/"+reg.id+"/einde",body:{}}),/niet in de offline/);
    check("Geen geweigerde acties opgeslagen", (await opslag.alle("wachtrij")).length === 0);

    // F4-115-G: echte operatorcomponent, zonder echte accounts/server.
    const { middelstilstandBlok } = await import("/invoer/src/schermen/werk.ts");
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
      button(screen,"Melden").click();
      await wait(()=>document.querySelector("dialog[open]"));
      return document.querySelector("dialog[open]");
    };
    try{
      await render();
      check("F4-115-G actuele middelkeuze",!!button(screen,"Melden")&&choiceReads===1);
      const d=await openDialog();
      d.querySelector("#v-toelichting").value="Fictieve storing";
      button(d,"Melden").click();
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
      button(changed,"Melden").click();
      await wait(()=>!document.querySelector("dialog[open]"));
      await new Promise(r=>setTimeout(r,30));
      check("F4-115-G sessiewisseling weigert oude melding",sent.length===3);
      sessie.token=aToken;await vernieuwRechten();
      fresh=false;
      await render();
      check("F4-115-G geen gecachete middelkeuze offline",!button(screen,"Melden")&&screen.textContent.includes("Geen verbinding"));
      check("F4-115-G geen middelactie in IndexedDB",(await opslag.alle("wachtrij")).length===0);
      // Phase 4 review: no resource context for this workstation (403) is not an operator error.
      // Windows-hertest 6.1 bevinding 7 / D156: explain it instead of hiding the block.
      fresh=true;noContext=true;
      const reads=choiceReads;
      await render();
      check("F4-116.5 geen middelencontext: uitleg zonder foutmelding",choiceReads===reads+1&&!screen.querySelector(".foutmelding")&&screen.textContent.includes("geen middel aan deze pc gekoppeld")&&!button(screen,"Melden"));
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
    await weigert("Ander token heeft geen oude projectie", () => voegToe(handover), /MES-bevoegdheden/);
    await vernieuwRechten();
    await weigert("Oorspronkelijk token niet meer geldig voor opslag", () => voegToe(handover, undefined, aToken), /Sessie gewijzigd/);
    sessie.token = aToken;
    await vernieuwRechten();
    await voegToe(actie(["P"]), context);
    check("Bevoegde invoer in wachtrij", (await opslag.alle("wachtrij")).length === 1);
    check("Registratie tegelijk opgeslagen", (await opslag.haal("cache", sleutel))?.id === reg.id);
    // Eerste add wordt teruggedraaid als cache-put niet clonebaar blijkt.
    await weigert("Opslagfout breekt transactie af", () => opslag.voegActiesToe([{ omschrijving: "rollback" }], { sleutel, waarde: () => {} }, () => {}), /clone|DataCloneError/i);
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
    } finally {
      await wisWerkpakket();
      sessie.pc = previousPc;
      window.fetch = previousFetch;
    }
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
        screen.querySelector("h1")?.textContent === "Start geweigerd" &&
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

    // #161 / G-161-B1 (D164): centrale zaak alleen na eigenaargebonden bevestiging; echte IndexedDB.
    {
      const { reconcileInputCases, opStatus, verwijder: verwijderActie } = await import("/invoer/src/wachtrij.ts");
      sessie.token = aToken;
      for (const a of await opslag.alle("wachtrij")) await opslag.weg("wachtrij", a.volgnr);
      let latestStatus; opStatus(x => { latestStatus = x; });
      const ownBase = { omschrijving: "Fictieve D164-actie", methode: "POST", aangemaakt: "2026-12-01T06:00:00.000Z", userId: "a", operatorId: "persoon-a" };
      const addRow = async (extra) => { const k = await opslag.zet("wachtrij", { ...ownBase, ...extra }); return k; };
      const readRow = async (k) => opslag.haal("wachtrij", k);
      let answer = () => [];
      const seen = [];
      const sent = [];
      let onStatus = null;
      window.fetch = async (url, options) => {
        if (url === "/conflicten/offline-invoer/status") {
          const req = JSON.parse(options.body).requests;
          seen.push({ req, authorization: options.headers.authorization });
          if (onStatus) await onStatus();
          return new Response(JSON.stringify(answer(req)), { status: 200 });
        }
        if (options?.method === "POST") { sent.push({ url, headers: options.headers }); return new Response(JSON.stringify({ fout: "Fictieve serverfout" }), { status: 500 }); }
        return originalFetch(url, options);
      };
      const caseFor = (req, path, key, status) => req.filter(r => r.path === path && r.request_key === key).map(r => ({ ...r, case_id: "aaaaaaaa-1111-4111-8111-"+String(Math.floor(Math.random()*1e12)).padStart(12,"0"), status }));
      try {
        // Mislukte centrale opslag: weigering zonder bevestigde zaak blijft rood en blijft staan.
        const k500 = "11111111-1111-4111-8111-111111111111";
        const r500 = await addRow({ pad: "/overdracht", body: {}, status: "wacht", requestKey: k500 });
        await verwerk();
        const na500 = await readRow(r500);
        check("D164 weigering met eigen verzoeksleutel in de kop", sent.length === 1 && sent[0].headers["x-batchgui-request-key"] === k500);
        check("D164 serverfout zonder bevestigde zaak: rood, blijft staan", na500?.status === "fout" && na500.serverRejected === true && !na500.caseId &&
          latestStatus.fout === 1 && latestStatus.beoordeling === 0);
        // Bevestigd open (ook een afronding of overdracht, keuze A): rustig en niet lokaal te verwijderen.
        answer = req => caseFor(req, "/overdracht", k500, "open");
        await reconcileInputCases();
        const open = await readRow(r500);
        check("D164 open zaak bevestigd: ter beoordeling, niet rood", typeof open?.caseId === "string" && latestStatus.beoordeling === 1 && latestStatus.fout === 0);
        await verwijderActie(r500);
        check("D164 bevestigde zaak niet lokaal te verwijderen", !!(await readRow(r500)));
        // Afgehandeld: verdwijnt; ook voor 'rejected'.
        answer = req => caseFor(req, "/overdracht", k500, "handled");
        await reconcileInputCases();
        check("D164 afgehandeld: lokale regel verdwenen uit IndexedDB", !(await readRow(r500)));
        const kRej = "22222222-2222-4222-8222-222222222222";
        const rRej = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kRej });
        answer = req => caseFor(req, "/overdracht", kRej, "rejected");
        await reconcileInputCases();
        check("D164 afgewezen: lokale regel verdwenen", !(await readRow(rRej)));
        // Sessiewissel tijdens de opvraag: antwoord hoort bij de vorige sessie, niets gewist.
        const kSw = "33333333-3333-4333-8333-333333333333";
        const rSw = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kSw });
        answer = req => caseFor(req, "/overdracht", kSw, "handled");
        onStatus = async () => { sessie.token = token("b"); };
        await reconcileInputCases();
        onStatus = null; sessie.token = aToken;
        check("D164 sessiewissel tijdens opvraag: niets gewist", !!(await readRow(rSw)) && seen.at(-1).authorization === "Bearer " + aToken);
        // Zelfde sleutel van een andere gebruiker: de server antwoordt niet; regel blijft.
        answer = () => [];
        await reconcileInputCases();
        check("D164 geen eigen zaak gevonden: regel blijft", !!(await readRow(rSw)));
        await opslag.weg("wachtrij", rSw);
        // Andere gebruiker op deze pc: diens regel wordt niet eens opgevraagd of gewist.
        const rB = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kSw, userId: "b", operatorId: "persoon-b" });
        answer = req => caseFor(req, "/overdracht", kSw, "handled");
        seen.length = 0;
        await reconcileInputCases();
        check("D164 regel van een andere gebruiker niet opgevraagd en niet gewist", seen.length === 0 && !!(await readRow(rB)));
        await opslag.weg("wachtrij", rB);
        // Regel gewijzigd tussen opvraag en schrijven: niet wissen.
        const kCh = "44444444-4444-4444-8444-444444444444";
        const rCh = await addRow({ pad: "/overdracht", body: { notitie: "oud" }, status: "fout", serverRejected: true, requestKey: kCh });
        answer = req => caseFor(req, "/overdracht", kCh, "handled");
        onStatus = async () => { const cur = await readRow(rCh); await opslag.zet("wachtrij", { ...cur, body: { notitie: "nieuw" } }); };
        await reconcileInputCases();
        onStatus = null;
        check("D164 gewijzigde regel niet gewist", (await readRow(rCh))?.body?.notitie === "nieuw");
        await opslag.weg("wachtrij", rCh);
        // Oude regel zonder eigen sleutel en zonder id: dezelfde sha256 als de server.
        const oud = { pad: "/overdracht", body: { notitie: "oud formaat" }, status: "fout", fout: "Fictief geweigerd" };
        const rOld = await addRow(oud);
        const data = new TextEncoder().encode(JSON.stringify(["a", oud.pad, ownBase.aangemaakt, oud.body]));
        const hash = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", data)), b => b.toString(16).padStart(2, "0")).join("");
        answer = () => [];
        await verwerk(); // telt opnieuw en vraagt de zaken op
        check("D164 oude regel zonder bevestiging: rood en blijft", !!(await readRow(rOld)) && latestStatus.fout >= 1 && seen.at(-1).req.some(r => r.request_key === hash));
        answer = req => caseFor(req, "/overdracht", hash, "handled");
        await reconcileInputCases();
        check("D164 oude regel na positieve servermatch op de hash opgeruimd", !(await readRow(rOld)));
        // Afhankelijke actie wacht nog: start blijft tot het vervolg lokaal is tegengehouden.
        const startId = "55555555-5555-4555-8555-555555555555";
        const rStart = await addRow({ pad: "/registraties", registratieId: reg.id, body: { id: startId }, status: "beoordeling", serverRejected: true, fout: "Fictief" });
        const rNext = await addRow({ pad: "/registraties/"+reg.id+"/afronden", registratieId: reg.id, body: {}, status: "wacht", requestKey: "66666666-6666-4666-8666-666666666666", caseId: "stale" });
        answer = req => caseFor(req, "/registraties", startId, "handled");
        await reconcileInputCases();
        check("D164 start blijft zolang een vervolgactie wacht", !!(await readRow(rStart)) && (await readRow(rNext))?.status === "wacht");
        sent.length = 0;
        await verwerk();
        const held = await readRow(rNext);
        check("D164 vervolgactie lokaal tegengehouden, niet verstuurd, zonder zaakbevestiging", sent.length === 0 && held?.status === "beoordeling" && held.caseId === undefined &&
          held.fout.startsWith("Startregistratie niet bevestigd"));
        check("D164 daarna start opgeruimd, tegengehouden vervolg blijft rood", !(await readRow(rStart)) && !!held && latestStatus.fout >= 1);
        await opslag.weg("wachtrij", rNext);
        // Twee gelijktijdige opruimers (zoals twee tabbladen): één keer gewist, geen fout.
        const kTwo = "77777777-7777-4777-8777-777777777777";
        const rTwo = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: kTwo });
        const rKeep = await addRow({ pad: "/overdracht", body: {}, status: "fout", serverRejected: true, requestKey: "88888888-8888-4888-8888-888888888888" });
        answer = req => caseFor(req, "/overdracht", kTwo, "handled");
        const both = await Promise.all([reconcileInputCases(), reconcileInputCases()]);
        check("D164 twee gelijktijdige opruimers: alleen de bedoelde regel weg", both.includes(true) && !(await readRow(rTwo)) && !!(await readRow(rKeep)));
        await opslag.weg("wachtrij", rKeep);
      } finally { window.fetch = originalFetch; }
    }
    return geslaagd;
  });
  for (const naam of results) console.log("OK " + naam);
  assert.ok(results.length >= 18);
  console.log(results.length + " D101-controles geslaagd");
} finally {
  await browser?.close();
  await server.close();
}

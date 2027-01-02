// Afzonderlijke fictieve uitzonderingsorders (#151-B); uitsluitend echte MES-API's.
import { api, sessie, nieuwId, uren, dagen, minuten, op, v } from "./kern.js";
import { issueDirectLot, planDirectLot, runDirectStep, type DirectRecipe } from "./direct.js";
import { formLevelLot, planLevelLot, runLevelStep, type LevelRecipe } from "./levels.js";
import { planWeek, geefVrij, type Context } from "./productie.js";

export async function planUitzonderingen(c: Context) {
  const dag = dagen(c.eind, 2);
  const jobs = await planWeek(c, [{ product: "PRD-A", slots: [6, 9, 12, 15].map(u => uren(dag, u)), eerste: 0 }], "SCN-WERKVRIJGAVE");
  const sv = await sessie(c.k, "mes.supervisor");
  const pl = await sessie(c.k, "mes.planner");
  const mg = await sessie(c.k, "mes.manager");
  const pad = "/work-planning";
  const detail = (id: string) => api(c.k, "GET", pad + "/jobs/" + id, pl);
  const wijzig = async (id: string, actie: string, token: string, reason: string) =>
    api(c.k, "POST", pad + "/jobs/" + id + "/" + actie, token,
      { expected_change_no: (await detail(id)).job.change_no, reason, password: "demo" });
  await geefVrij(c, jobs.slice(0, 3), "mes.supervisor");
  const nummer = jobs[0].batchnummer;
  await wijzig(jobs[0].id, "revoke", mg, "Fictief: werkvolgorde aangepast");
  await geefVrij(c, [jobs[0]], "mes.supervisor");
  if (jobs[0].batchnummer !== nummer) throw new Error("Hervrijgave veranderde batchnummer");
  await wijzig(jobs[1].id, "cancel-released", sv, "Fictief: productieorder vervalt");
  await wijzig(jobs[2].id, "revoke", mg, "Fictief: wacht op grondstoffen");
  const id = jobs[3].id;
  const spoed = await api(c.k, "POST", pad + "/releases", sv, {
    request_id: nieuwId(), job_order_ids: [id], expected_released_ids: [id],
    rush: true, reason: "Fictief: urgente klantvraag", valid_until: v(uren(dag, 23)), password: "demo"
  });
  if (spoed.status !== "completed" || !spoed.items?.[0]?.batchnummer) throw new Error("Spoedvrijgave onvolledig");
  const [a,b,d,e] = await Promise.all(jobs.map(j => detail(j.id)));
  if (a.job.status !== "dispatched" || a.dispatches.length !== 2 ||
      b.job.status !== "cancelled" || d.job.status !== "planned" ||
      e.job.status !== "dispatched" || !e.dispatches.some((x: any) => x.rush === true))
    throw new Error("Uitzonderingsscenario's werkvrijgave onvolledig");
  c.stats.uitzonderingsbatches = jobs.length;
}


// #151-C: afzonderlijke begonnen batches; geen geplande vervolgacties in de gewone agenda.
export async function uitvoeringUitzonderingen(c: Context) {
  const dag = c.stop;
  const jobs = await planWeek(c, [{ product: "PRD-B", slots: [0, 1, 18, 19].map(u => uren(dag, u)), eerste: 0, middelen: c.stam.referentie.middelen }], "SCN-UITVOERING");
  await geefVrij(c, jobs.slice(0, 2), "mes.supervisor");
  const sv = await sessie(c.k, "mes.supervisor");
  const en = await sessie(c.k, "mes.eng.approver");
  const pl = await sessie(c.k, "mes.planner");
  const pad = "/control-recipe-changes";
  const eerste = c.recepten.get("PRD-B")!.stappen[0].code;
  const batchIds: string[] = [];
  for (const job of jobs.slice(0, 2)) {
    const { rows: [j] } = await c.k.eigenaar.query("SELECT batch_id FROM fabriek.job_order WHERE id=$1", [job.id]);
    batchIds.push(j.batch_id);
    const pc = "PC-" + String(((Number(eerste.replace(/\D/g, "")) || 1) - 1) % 19 + 1).padStart(2, "0");
    await api(c.k, "POST", "/registraties", await sessie(c.k, job.operator, pc), { stapcode: eerste, batchnummer: job.batchnummer });
  }
  const hold = await api(c.k, "POST", pad + "/holds", sv, {
    id: nieuwId(), batch_id: batchIds[0], reason: "Fictief: technische controle voor vervolg", password: "demo"
  });
  const held = await api(c.k, "GET", pad + "/execution/jobs/" + jobs[0].id, sv);
  if (hold.status !== "held" || held.state !== "held") throw new Error("Vastgehouden batch ontbreekt");
  const ctx = await api(c.k, "GET", pad + "/batches/" + batchIds[1], sv);
  const item = ctx.items.find((i: any) => i.item_kind === "parameter_limit" && i.limit_category === "process_limit"
    && i.change_class === 3 && !i.executed && i.required_approvals?.includes('engineering') && i.required_approvals.length === 1
    && Number(i.old_value?.upper_value) > Number(i.old_value?.lower_value));
  if (!item) throw new Error("Geen wijzigbare toekomstige procesgrens");
  // Gebruik de actuele grens uit de context; een kleine vernauwing houdt de doelwaarde binnen de grens.
  const huidige = item.old_value;
  const lo = Number(huidige?.lower_value), hi = Number(huidige?.upper_value);
  if (!Number.isFinite(lo) || !Number.isFinite(hi) || hi <= lo) throw new Error("Ongeldige procesgrens in wijzigingscontext");
  const id = nieuwId();
  const aanvraag = await api(c.k, "POST", pad + "/", sv, {
    id, batch_id: batchIds[1], item_kind: item.item_kind, item_code: item.item_code, limit_category: item.limit_category,
    change_class: 3, new_value: { target_value: null, lower_value: String(lo), upper_value: (hi - (hi-lo)*0.01).toFixed(6) },
    reason: "Fictief: procesgrens aangescherpt na technische beoordeling", supersedes_id: null, password: "demo"
  });
  if (aanvraag.status !== "requested") throw new Error("Wijzigingsaanvraag ontbreekt");
  const goed = await api(c.k, "POST", pad + "/" + id + "/approve", en,
    { role: "engineering", fingerprint: aanvraag.fingerprint, password: "demo" });
  const cr = await api(c.k, "GET", "/work-planning/jobs/" + jobs[1].id + "/control-recipe", pl);
  if (goed.status !== "activated" || !cr.revisions.some((x: any) => x.baseline === "change" && x.change?.id === id))
    throw new Error("Geactiveerde Control Recipe-wijziging ontbreekt");
  c.stats.uitvoeringsscenarioBatches = 2;
}


// Bevindingen 5 en 34 (H5): uitgegeven maar nog niet gestarte referentiebatches, met een berekende hoeveelheid en een uitvoeringskeuze.
export async function referenceChoices(c: Context) {
  const jobs = await planWeek(c, [{ product: "REF-PRD", slots: [2, 3, 20, 21].map(u => uren(c.stop, u)), eerste: 0, middelen: c.stam.referentie.choice }], "SCN-KEUZE");
  await geefVrij(c, jobs.slice(0, 2), "mes.supervisor");
  const { rows: [r] } = await c.k.eigenaar.query(`SELECT count(DISTINCT k.id)::int AS calculated FROM fabriek.control_recipe_calculation k
    JOIN fabriek.control_recipe_revision v ON v.id=k.revision_id JOIN fabriek.control_recipe cr ON cr.id=v.control_recipe_id WHERE cr.job_order_id=ANY($1::uuid[])`, [jobs.slice(0, 2).map(j => j.id)]);
  if (r.calculated !== 2) throw new Error("Berekende hoeveelheid ontbreekt in de Control Recipes van SCN-KEUZE");
}


// SCN-DIRECT (D199): drie lots van REF-DIR zonder batches: één gereed, één bezig en één uitgegeven voor vandaag.
// De start hoort bij de echte klok (een lot start niet vóór zijn geplande dag); bij het terugzetten gaan alle tijden mee.
export async function directLots(c: Context, recipe: DirectRecipe) {
  const { k, stam } = c, stop = c.stop;
  const plan = (at: Date, mixer: number, person: string) => op(at, () => planDirectLot(k, stam, recipe, at, stam.referentie.direct[mixer], person, "SCN-DIRECT", undefined,
    { start: new Date().toISOString(), end: v(uren(at, 8)) }));
  const values = (dryness: number): Record<string, [number | null, number]> => ({ "S1.1": [80, 80.4], "S1.2": [null, 1496], "S3.1": [80, 79.8], "S3.2": [null, 1503], "S3.3": [5, 5.1],
    "S17.1": [95, 94.6], "S17.2": [null, 1498], "S18.1": [80, 80.2], "S18.2": [null, 1501], "S18.3": [null, dryness] });
  const pcs: Record<string, string> = { PS1: "PC-01", PS3: "PC-03", PS17: "PC-17", PS18: "PC-18" };
  const step = (at: Date, number: string, code: string, equipment?: string, by = "mes.operator") => op(at, () => runDirectStep(k, number, code, pcs[code], values(3), equipment, by));

  const done = await plan(dagen(stop, -2), 0, "mes.operator");
  await op(minuten(dagen(stop, -2), 5), () => issueDirectLot(k, done.job));
  await step(minuten(dagen(stop, -2), 20), done.number, "PS1", "REF-MIX-5");
  await step(minuten(dagen(stop, -2), 90), done.number, "PS3");
  await step(minuten(dagen(stop, -2), 150), done.number, "PS17");
  const last = await step(minuten(dagen(stop, -2), 210), done.number, "PS18");
  await op(minuten(dagen(stop, -2), 260), async () => {
    await api(k, "POST", `/registraties/${last.id}/waarden`, await sessie(k, "mes.quality", "PC-20"), { waarden: [{ id: nieuwId(), veldcode: "S18.3", setting: null, gemeten: 3 }] });
    const { rows: [inspection] } = await k.eigenaar.query("SELECT id FROM fabriek.keuring WHERE stapregistratie_id=$1", [last.id]);
    await api(k, "POST", `/keuringen/${inspection.id}/besluit`, await sessie(k, "mes.quality.approver"), { besluit: "vrijgegeven", wachtwoord: "demo" });
  });
  const running = await plan(minuten(stop, -120), 1, "mes.operator");
  await op(minuten(stop, -115), () => issueDirectLot(k, running.job));
  await step(minuten(stop, -100), running.number, "PS1", "REF-MIX-6");
  const ready = await plan(minuten(stop, -20), 2, "mes.operator");
  await op(minuten(stop, -10), () => issueDirectLot(k, ready.job));
  const { rows } = await k.eigenaar.query("SELECT l.status, j.status AS job FROM fabriek.lot l JOIN fabriek.job_order j ON j.lot_id=l.id WHERE l.direct_product_id=$1 ORDER BY l.lotnummer", [recipe.product]);
  if (JSON.stringify(rows.map(r => [r.status, r.job])) !== JSON.stringify([["gereed", "completed"], ["in_productie", "in_execution"], ["in_productie", "dispatched"]]))
    throw new Error("SCN-DIRECT onvolledig: " + JSON.stringify(rows));
}


// SCN-NIVEAU (D200): product REF-NIV met PS17 per batch en PS9 per lot. Eén lot wacht op PS18, twee batches lopen nog.
export async function stepLevels(c: Context, recipe: LevelRecipe) {
  const { k, stam } = c, at = (hours: number) => uren(c.stop, hours);
  const first = await op(at(-30), () => planLevelLot(k, stam, recipe, at(-29), "SCN-NIVEAU"));
  for (const [i, b] of first.batches.entries()) {
    await op(at(-29 + i), () => runLevelStep(k, "PS1", { batchnummer: b }));
    await op(at(-26 + i), () => runLevelStep(k, "PS17", { batchnummer: b }));
  }
  const lot = await op(at(-23), () => formLevelLot(k, first.request));
  await op(at(-21), () => runLevelStep(k, "PS9", { lotnummer: lot }));
  const second = await op(at(-4), () => planLevelLot(k, stam, recipe, at(-3), "SCN-NIVEAU"));
  await op(at(-3), () => runLevelStep(k, "PS1", { batchnummer: second.batches[0] }));
  const { rows: [state] } = await k.eigenaar.query(`SELECT (SELECT string_agg(soort || nummer, ',') FROM fabriek.werkvoorraad('PS17') WHERE nummer = $1) AS batch,
    (SELECT string_agg(soort || nummer, ',') FROM fabriek.werkvoorraad('PS18') WHERE nummer = $2) AS lot`, [second.batches[0], lot]);
  if (state.batch !== "batch" + second.batches[0] || state.lot !== "lot" + lot) throw new Error("SCN-NIVEAU onvolledig: " + JSON.stringify(state));
}


// #151-D: geweigerde offline start via de gewone synchronisatieroute; dezelfde id bij herhaling.
export async function offlineUitzonderingen(c: Context) {
  const { rows: [b] } = await c.k.eigenaar.query(`
    SELECT b.batchnummer, s.code AS stap FROM fabriek.job_order j
    JOIN fabriek.work_request w ON w.id=j.work_request_id
    JOIN fabriek.production_order o ON o.id=w.production_order_id
    JOIN fabriek.batch b ON b.id=j.batch_id
    JOIN fabriek.processtap s ON s.id=fabriek.route_eerste(o.product_id,'batch')
    WHERE o.external_reference='SCN-WERKVRIJGAVE' AND j.status='planned' LIMIT 1`);
  if (!b) throw new Error("Ingetrokken batch voor offline scenario ontbreekt");
  const pc = "PC-" + String(((Number(b.stap.replace(/\D/g, "")) || 1) - 1) % 19 + 1).padStart(2, "0");
  const op = await sessie(c.k, "mes.operator", pc);
  const sv = await sessie(c.k, "mes.supervisor");
  for (let i=0; i<2; i++) {
    const id = nieuwId();
    const body = { id, batchnummer: b.batchnummer, stapcode: b.stap };
    const kop = { "x-batchgui-moment": new Date(Date.now()-(i===0 ? 20 : 45)*60000).toISOString(),
      "x-batchgui-verzonden": new Date().toISOString() };
    for (let poging=0; poging<2; poging++)
      await api(c.k, "POST", "/registraties", op, body, [409], kop);
    let zaken: any[] = [];
    for (let poging=0; poging<40 && !zaken.length; poging++) {
      zaken = (await c.k.eigenaar.query("SELECT id,status FROM fabriek.execution_input_case WHERE request_key=$1", [id])).rows;
      if (!zaken.length) await new Promise(r=>setTimeout(r,50));
    }
    if (zaken.length !== 1 || zaken[0].status !== "open") throw new Error("Offline conflict niet uniek opgeslagen");
    if (i===1) {
      const af = await api(c.k, "POST", "/conflicten/offline-invoer/"+zaken[0].id+"/afhandelen", sv,
        { besluit: "rejected", reden: "Fictief: vrijgave was ingetrokken", wachtwoord: "demo" });
      if (af.status !== "rejected") throw new Error("Offline conflict niet afgehandeld");
    }
  }
  c.stats.offlineScenarioZaken = 2;
}


// #151-E: de technische pilotregistratie blijft bestaan; rapportage blijft gesloten (D99/D101).
export async function pilotGegevens(c: Context) {
  const { rows: [b] } = await c.k.eigenaar.query(`
    SELECT b.batchnummer, s.code AS stap FROM fabriek.job_order j
    JOIN fabriek.work_request w ON w.id=j.work_request_id
    JOIN fabriek.production_order o ON o.id=w.production_order_id
    JOIN fabriek.batch b ON b.id=j.batch_id
    JOIN fabriek.processtap s ON s.id=fabriek.route_eerste(o.product_id,'batch')
    WHERE o.external_reference='SCN-WERKVRIJGAVE' AND j.status='planned' LIMIT 1`);
  if (!b) throw new Error("Pilotvoorbeeld ontbreekt");
  // De weigering loopt langs de echte API, zonder offline wachtrijheaders.
  const token = await sessie(c.k, "mes.operator", "PC-01");
  await api(c.k, "POST", "/registraties", token, { id: nieuwId(), batchnummer: b.batchnummer, stapcode: b.stap }, [409]);
  let n = 0;
  for (let poging=0; poging<40 && n===0; poging++) {
    n = Number((await c.k.eigenaar.query("SELECT count(*) FROM fabriek.geweigerde_invoer WHERE batchnummer=$1 AND status=409", [b.batchnummer])).rows[0].count);
    if (!n) await new Promise(r=>setTimeout(r,50));
  }
  if (!n) throw new Error("Technische weigering niet geregistreerd");
  await api(c.k, "GET", "/pilot", await sessie(c.k, "mes.manager"), undefined, [403]);
  c.stats.pilotWeigeringen = n;
}

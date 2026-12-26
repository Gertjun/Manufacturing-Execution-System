// MES-testdatagenerator (#151, docs/mes/TESTDATA.md). Alleen fictieve gegevens.
// Gebruik (vanuit api/): npx tsx ../tools/testdata/genereer.ts <eigenaar-url> <mes_app-url> [dagen] [zaad]
import { startKern, stopKern, op, api, sessie, nieuwId, zetTijdenTerug, zetVirtueleReeks, dagen, uren, minuten, maakToeval } from "./kern.js";
import { maakStam, PLOEGLEIDERS } from "./stam.js";
import { maakRecept, reviseer, type Recept } from "./recept.js";
import { directProduct, directRecipe } from "./direct.js";
import { levelProduct, levelRecipe } from "./levels.js";
import { planOverig } from "./overig.js";
import { planUitzonderingen, uitvoeringUitzonderingen, referenceChoices, offlineUitzonderingen, pilotGegevens, directLots, stepLevels } from "./scenarios.js";
import { Agenda, eindBeoordeling, maakLotindeling, planWeek, geefVrij, startBatch, vormLot, type Context, type Job, type Lot } from "./productie.js";

const [eigenaarUrl, appUrl, dagenArg, zaadArg] = process.argv.slice(2);
if (!eigenaarUrl || !appUrl) {
  console.error("Gebruik: genereer.ts <eigenaar-url> <mes_app-url> [dagen] [zaad]");
  process.exit(2);
}
const periode = Number(dagenArg ?? 90);

// De nagebootste periode eindigt 30 dagen vóór nu (zie TESTDATA.md §2), op een hele dag.
const vandaag = new Date(); vandaag.setUTCHours(0, 0, 0, 0);
const eind = dagen(vandaag, -30);
const begin = dagen(eind, -periode);

const k = await startKern(eigenaarUrl, appUrl);
const t0 = Date.now();
try {
  zetVirtueleReeks(begin);
  const stam = await op(dagen(begin, -30), () => maakStam(k, begin));
  const recepten = new Map<string, Recept>();
  for (const [i, code] of ["PRD-A", "PRD-B", "PRD-C"].entries())
    recepten.set(code, await op(dagen(begin, -14 + i), () => maakRecept(k, stam, code)));
  recepten.set("REF-PRD", await op(dagen(begin, -10), () => maakRecept(k, stam, "REF-PRD", "REF-RECEPT")));

  // D199: product dat zonder batches rechtstreeks een lot wordt. De ingang volgt de echte klok, net als de start van zulke lots.
  const direct = await op(dagen(begin, -9), async () => {
    const recipe = await directRecipe(k, stam, await directProduct(k), new Date(Date.now() + 1500).toISOString());
    await new Promise((r) => setTimeout(r, 1600));
    return recipe;
  });

  // D200: product waarvan het recept per stap afwijkt van Beheer.
  const levels = await op(dagen(begin, -8), async () => levelRecipe(k, stam, await levelProduct(k)));

  const c: Context = {
    k, stam, rnd: maakToeval(Number(zaadArg ?? 42)), agenda: new Agenda(), recepten, begin, eind,
    stop: uren(dagen(eind, -1), 14), lopend: new Set(),
    natteWeek: [dagen(begin, Math.floor(periode * 0.45)), dagen(begin, Math.floor(periode * 0.45) + 7)],
    zwarePeriode: [dagen(begin, Math.floor(periode * 0.6)), dagen(begin, Math.floor(periode * 0.6) + 14)],
    stats: { batches: 0, stappen: 0, lots: 0, herbewerkingen: 0, afgekeurd: 0, beoordeling: 0, batchAfgekeurd: 0, stilstand: 0 },
  };

  // Per week: weekplanning op vrijdag ervoor; iedere ochtend de werkvrijgave van de batches van die dag.
  const lots = maakLotindeling(c, begin, dagen(eind, 7)); // ook een week vooruit gepland
  const alleJobs: Job[] = [];
  const klaar = new Map<string, { klaar: number; af: number }>();
  for (let week = new Date(begin); week < dagen(eind, 7); week = dagen(week, 7)) {
    const eindWeek = dagen(week, 7);
    const deze = lots.filter((l) => l.slots[0] >= week && l.slots[0] < eindWeek);
    c.agenda.plan(uren(dagen(week, -3), 10), async () => { alleJobs.push(...await planWeek(c, deze)); });
  }
  // Halverwege: PRD-A krijgt revisie 2 (ingang bij het eerste lot van de week erna); PRD-B een afgekeurde ronde.
  const weekMidden = dagen(begin, Math.floor(periode / 14) * 7);
  const volgendeLot = lots.find((l) => l.slots[0] >= dagen(weekMidden, 7));
  if (periode >= 14 && volgendeLot) c.agenda.plan(uren(dagen(weekMidden, 2), 10), async () => {
    c.recepten.set("PRD-A", await reviseer(k, stam, c.recepten.get("PRD-A")!, volgendeLot.slots[0]));
    await reviseer(k, stam, c.recepten.get("PRD-B")!, volgendeLot.slots[0], "Onderbouwing ontbreekt");
  });
  for (let d = new Date(begin); d < eind; d = dagen(d, 1)) {
    const dag = new Date(d);
    c.agenda.plan(minuten(uren(dag, 5), 30), async () => {
      const vandaag = alleJobs.filter((j) => !j.batchnummer && j.start >= dag && j.start < dagen(dag, 1));
      await geefVrij(c, vandaag, PLOEGLEIDERS[dag.getUTCDate() % 2]);
      for (const j of vandaag) {
        c.stats.batches++;
        startBatch(c, j, (job, t, afgekeurd) => {
          const s = klaar.get(job.wr) ?? { klaar: 0, af: 0 };
          if (afgekeurd) s.af++; else s.klaar++;
          klaar.set(job.wr, s);
          if (s.klaar + s.af === 4 && s.klaar > 0) vormLot(c, job.wr, job.product, minuten(t, c.rnd.geheel(10, 120)), s.af > 0);
        });
      }
    });
  }
  // Referentieset (TESTDATA.md §4): één lot REF-PRD van vier batches op REF-MIX-1/2, vijf dagen vóór het eind.
  const refDag = dagen(eind, -5);
  const refLot: Lot = { product: "REF-PRD", slots: [7, 9, 11, 13].map((u) => uren(refDag, u)), eerste: 0,
    middelen: stam.referentie.middelen, personeel: "mes.supervisor.b" };
  if (refDag > begin) c.agenda.plan(uren(dagen(refDag, -3), 11), async () => { alleJobs.push(...await planWeek(c, [refLot])); });
  planOverig(c, begin, eind);
  eindBeoordeling(c);
  // De laatste dag ("vandaag") stopt halverwege: batches lopen nog, andere zijn vrijgegeven maar niet gestart.
  await c.agenda.draai(c.stop);
  // Vaste voorbeelden voor de schermregressie; niet afhankelijk van toevallige open opdrachten.
  if (periode >= 90) await op(c.stop, async () => {
    const { rows } = await k.eigenaar.query(`
      SELECT l.lotnummer AS nummer, s.code AS stap
      FROM fabriek.lot l
      JOIN fabriek.stapregistratie r ON r.lot_id=l.id AND r.status='afgerond'
      JOIN fabriek.processtap s ON s.id=r.processtap_id AND s.code='PS17'
      WHERE l.status='gereed' AND NOT EXISTS (SELECT 1 FROM fabriek.herbewerking h WHERE h.lot_id=l.id AND h.status='open')
        AND NOT EXISTS (SELECT 1 FROM fabriek.stapregistratie x WHERE x.lot_id=l.id AND x.status='open')
      GROUP BY l.id,l.lotnummer,s.code ORDER BY l.aangemaakt_op DESC,l.lotnummer LIMIT 2`);
    if (rows.length !== 2) throw new Error("Twee voltooide lots voor open herbewerking vereist");
    const manager = await sessie(k, "mes.manager");
    for (const row of rows) {
      await api(k, "POST", "/herbewerkingen", manager, { id: nieuwId(), nummer: row.nummer,
        stapcode: row.stap, reden: "controle na verpakken", wachtwoord: "demo" });
      c.stats.herbewerkingen++;
    }
    const dag = c.stop.toISOString().slice(0, 10);
    await api(k, "PUT", "/planning/stappen", await sessie(k, "mes.planner"), {
      dag, stap: rows[1].stap, items: [{ nummer: rows[1].nummer, opmerking: "herbewerking ingepland" }]
    });
  });
  if (periode >= 90) {
    await op(c.stop, () => planUitzonderingen(c));
    await op(c.stop, () => uitvoeringUitzonderingen(c));
    await op(c.stop, () => referenceChoices(c));
    await directLots(c, direct);
    await stepLevels(c, levels);
    await op(c.stop, () => offlineUitzonderingen(c));
    await op(c.stop, () => pilotGegevens(c));
  }
  await zetTijdenTerug(k);
  if (periode >= 90) {
    const { rows: [controle] } = await k.eigenaar.query(`
      SELECT
        (SELECT count(*) FROM fabriek.lot l JOIN fabriek.job_order j ON j.lot_id=l.id WHERE l.direct_product_id IS NOT NULL AND j.planned_end>j.planned_start
           AND NOT EXISTS (SELECT 1 FROM fabriek.stapregistratie r WHERE r.lot_id=l.id AND r.gestart_op<j.planned_start)) = 3 AS lots_zonder_batches,
        EXISTS (SELECT 1 FROM fabriek.personnel_qualification WHERE qualification_code='scn-herhaling' AND valid_until > valid_from AND valid_until IS NOT NULL) AS eindige_kwalificatie,
        EXISTS (SELECT 1 FROM fabriek.geweigerde_invoer WHERE status=409 AND pad='/registraties') AS pilot_weigering,
        EXISTS (SELECT 1 FROM fabriek.execution_input_case WHERE status='open') AS offline_open,
        (SELECT count(*) FROM fabriek.job_dispatch d JOIN fabriek.job_order j ON j.id=d.job_order_id JOIN fabriek.work_request w ON w.id=j.work_request_id JOIN fabriek.production_order o ON o.id=w.production_order_id WHERE o.external_reference='SCN-WERKVRIJGAVE')=5 AS vrijgavehistorie,
        EXISTS (SELECT 1 FROM fabriek.job_dispatch d JOIN fabriek.job_order j ON j.id=d.job_order_id JOIN fabriek.work_request w ON w.id=j.work_request_id JOIN fabriek.production_order o ON o.id=w.production_order_id WHERE o.external_reference='SCN-WERKVRIJGAVE' AND d.rush) AS spoed,
        EXISTS (SELECT 1 FROM fabriek.control_recipe_revision r JOIN fabriek.control_recipe cr ON cr.id=r.control_recipe_id JOIN fabriek.job_order j ON j.id=cr.job_order_id JOIN fabriek.work_request w ON w.id=j.work_request_id JOIN fabriek.production_order o ON o.id=w.production_order_id WHERE o.external_reference='SCN-UITVOERING' AND r.baseline='change') AS receptwijziging,
        EXISTS (SELECT 1 FROM fabriek.execution_input_case WHERE status='rejected') AS offline_afgehandeld,
        EXISTS (SELECT 1 FROM fabriek.herbewerking_stand WHERE stand='te_plannen' AND door='mes.manager') AS te_plannen,
        EXISTS (SELECT 1 FROM fabriek.herbewerking_stand WHERE stand='gepland') AS gepland,
        EXISTS (SELECT 1 FROM fabriek.stapregistratie r JOIN fabriek.lot l ON l.id=r.lot_id
          WHERE r.herbewerking_start AND r.reden='te nat na verpakken'
          AND EXISTS (SELECT 1 FROM fabriek.lotpaspoort p WHERE p.lotnummer=l.lotnummer AND p.veld='S18.3' AND p.markering<>'ok')) AS nat_lot,
        (SELECT count(DISTINCT dag) FROM fabriek.overdracht) >= 89 AS overdrachtsdagen,
        NOT EXISTS (SELECT 1 FROM fabriek.overdracht o WHERE NOT EXISTS
          (SELECT 1 FROM fabriek.ploeg_van(o.geschreven_op) p WHERE p.dag=o.dag AND p.ploeg_id=o.ploeg_id)) AS ploeg_consistent`);
    console.log("Verplichte testdatascenario's:", controle);
    if (!Object.values(controle).every(Boolean)) throw new Error("Verplichte testdatascenario's ontbreken");
  }
  console.log(`Klaar in ${Math.round((Date.now() - t0) / 1000)} s: ${JSON.stringify(c.stats)}, periode ${begin.toISOString().slice(0, 10)} t/m ${eind.toISOString().slice(0, 10)}`);
} finally {
  await stopKern(k);
}

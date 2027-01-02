// Alle schermen per rol, voor de controle op schermformaten en op bediening met het toetsenbord.
// Een nieuw scherm komt hier één keer in; beide proeven nemen het dan mee.
const PORTAL = {
  kwaliteit1: ["#/", "#/kwaliteit/overzicht", "#/kwaliteit/beoordelen", "#/kwaliteit/lotpaspoort", "#/kwaliteit/lotpaspoort/L-2026-0131",
    "#/kwaliteit/certificaat/L-2026-0131", "#/kwaliteit/batch/B-2026-0235", "#/kwaliteit/grondstoffen", "#/kwaliteit/regelkaarten",
    "#/kwaliteit/regelkaarten/S18.3", "#/kwaliteit/afwijkingen", "#/kwaliteit/herbewerkingen", "#/kwaliteit/specificaties/PRD-C", "#/kwaliteit/wachttijden"],
  ploegleider1: ["#/", "#/productie/overzicht", "#/productie/stap/PS3", "#/productie/doorlooptijden", "#/productie/week", "#/productie/correcties", "#/productie/offline-invoer", "#/productie/receptwijzigingen", "#/productie/uitvoering",
    "#/productie/overdracht", "#/productie/stilstand", "#/nainvoeren", "#/nainvoeren/formulier/PS3", "#/hulp", "#/wachtwoord"],
  planner1: ["#/planning/week", "#/planning/dag", "#/planning/overzicht", "#/planning/route", "#/planning/producten", "#/planning/capaciteit", "#/planning/werkvrijgave"],
  beheerder1: ["#/beheer/accounts", "#/beheer/pcs", "#/beheer/logboek", "#/beheer/startblokkades", "#/beheer/server"],
  "mes.engineer": ["#/engineering/overzicht", "#/engineering/materialen", "#/engineering/eenheden", "#/engineering/recepten", "#/engineering/recepten/DRAFT", "#/engineering/recepten/RELEASED", "#/engineering/beoordelingen", "#/engineering/regelkaarten", "#/engineering/regelkaarten/S3.2", "#/beheer/stappen", "#/beheer/grondstoffen"],
  productiemanager1: ["#/beheer/operators", "#/beheer/ploegen", "#/beheer/oorzaken", "#/kwaliteit/herbewerkingen"],
  // Fase 4 (#114-#116): Maintenance en scopemapping, tegen de echte server.
  "mes.maintenance": ["#/maintenance/middelkaart", "#/maintenance/middelkaart/EQUIPMENT", "#/maintenance/middelen", "#/maintenance/middelen/locaties", "#/maintenance/middelen/klassen", "#/maintenance/middelen/machines", "#/maintenance/capaciteiten", "#/maintenance/werkstations", "#/maintenance/middelstilstand"],
  "mes.security.a": ["#/beheer/scopemapping"],
  "mes.security.b": ["#/", "#/hulp"],
  // #120.6: wijzigingen Control Recipe voor goedkeurders (aanvrager: ploegleider1 hierboven).
  "mes.eng.approver": ["#/engineering/overzicht", "#/engineering/beoordelingen", "#/engineering/beoordelingen/ROUND", "#/engineering/receptwijzigingen"],
  "mes.quality.approver": ["#/kwaliteit/receptwijzigingen"],
  scherm1: ["#/wandscherm"],
  "mes.supervisor": ["#/meldingen", "#/meldingen/alle", "#/planning/batch/ISSUED", "#/planning/route/B-2026-0541", "#/productie/batch/B-2026-0541", "#/productie/lot/L-2026-0130",
    "#/productie/uitvoering/B-2026-0541", "#/etiketten/batch/B-2026-0541"],
  "mes.planner": ["#/planning/batch/PLANNED"],
};
// Invoerscherm: route en de kop die bij die route hoort.
const INPUT = {
  "#/stappen": /^Kies een stap$/,
  "#/stap/PS3": /^Processtap 3$/,
  "#/zoek": /^Zoeken$/,
  "#/zoek/B-2026-0235": /^B-2026-0235 · /,
  "#/overdracht": /^Overdracht(?: .+)?$/,
  "#/wachtrij": /^Verzenden$/,
  "#/hulp": /^Hulp voor operators$/,
  "#/reg/OPEN": /^B-2026-0549 · /,
  "#/reg/LOT": /^L-2026-0134 · /,
  "#/stap/PS16": /^Processtap 16$/,
};

/** Vult de nummers in die per testdata verschillen. `query` geeft de rijen van een SQL-opdracht. */
export async function screenRoutes(query) {
  const id = async (sql) => {
    const [row] = await query(sql);
    if (!row) throw new Error("Testdata mist een voorbeeld voor een scherm: " + sql);
    return row.id;
  };
  const ids = {
    EQUIPMENT: await id("SELECT id FROM fabriek.equipment WHERE code='M-01'"),
    ISSUED: await id("SELECT j.id FROM fabriek.job_order j JOIN fabriek.batch b ON b.id=j.batch_id WHERE b.batchnummer='B-2026-0545'"),
    DRAFT: await id("SELECT v.id FROM fabriek.master_recipe_version v JOIN fabriek.master_recipe m ON m.id=v.master_recipe_id WHERE m.code='MR-PRD-B' AND v.lifecycle_status='draft'"),
    RELEASED: await id("SELECT v.id FROM fabriek.master_recipe_version v JOIN fabriek.master_recipe m ON m.id=v.master_recipe_id WHERE m.code='MR-PRD-A' AND v.lifecycle_status='released' ORDER BY v.revision DESC LIMIT 1"),
    ROUND: await id("SELECT r.id FROM fabriek.recipe_review_round r JOIN fabriek.master_recipe_version v ON v.id=r.recipe_version_id JOIN fabriek.master_recipe m ON m.id=v.master_recipe_id WHERE m.code='MR-PRD-A' ORDER BY v.revision DESC, r.round_no DESC LIMIT 1"),
    PLANNED: await id("SELECT id FROM fabriek.job_order WHERE status='planned' ORDER BY code LIMIT 1"),
    OPEN: await id("SELECT r.id FROM fabriek.stapregistratie r JOIN fabriek.batch b ON b.id=r.batch_id WHERE b.batchnummer='B-2026-0549' AND r.status='open'"),
    LOT: await id("SELECT r.id FROM fabriek.stapregistratie r JOIN fabriek.lot l ON l.id=r.lot_id WHERE l.lotnummer='L-2026-0134' ORDER BY r.gestart_op LIMIT 1"),
  };
  const fill = (route) => route.replace(/[A-Z]{3,}$/, (name) => ids[name] ?? name);
  return {
    portal: Object.fromEntries(Object.entries(PORTAL).map(([name, routes]) => [name, routes.map(fill)])),
    input: Object.fromEntries(Object.entries(INPUT).map(([route, heading]) => [fill(route), heading])),
  };
}

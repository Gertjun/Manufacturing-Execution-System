// Lotpaspoort en batchpagina (D203, D207): waar bestaat het uit, wat week af, wat zei Kwaliteit, en wat moet er nu gebeuren.
import { stepText, readableUnit, wordFor } from "../../../gedeeld/notatie";
import { lotDispatches, lotHoldButton, lotHoldText, lotSource, lotSteps, type DirectLot } from "../productie/direct-lot";
import type { WorkContext } from "../../../gedeeld/work-context";
import { genealogyPanel, tables } from "../../../gedeeld/genealogy";
import { disclosure, formatDateTime, h, laden, melding, toon, vastHouden, vraag } from "../../../gedeeld/ui";
import { toonGetal } from "../../../gedeeld/markering";
import { gekozenProduct, haal, heeftRecht, qs, rechten, sessie, stuur } from "../basis";
import { downloadXlsx, xlsxBladen, type TypedSheet } from "../excel";
import { controlChartLink } from "./control-charts";
import { decisionText, fieldText, measurementTable, type MeasurementRow } from "./measurements";
import { decisionButtons, reworkButton, reworkTable, mayOrderRework, mayReworkProduct, openRework, reworkBlocked, REWORK_STATE, type Rework } from "./quality-decisions";
import { datum, fout, kop, kort, productKeuze, tabel, type GsPaspoort } from "./schermen";

interface Lot { lotnummer: string; status: string; aangemaakt_op: string; batches: string[]; direct_lot?: boolean; product?: string | null; product_name?: string | null; afwijkingen?: number; herbewerkingen?: number; rework_open?: boolean }
const lotStatus: Record<string, string> = { in_productie: "In productie", gereed: "Gereed", geblokkeerd: "Geblokkeerd", vervallen: "Vervallen" };
/** De pagina van een batch of lot in het portaal waar je nu bent; niet iedereen in Operations mag in Kwaliteit. */
const inOperations = () => location.hash.startsWith("#/productie/");
const batchHref = (number: string) => `#/${inOperations() ? "productie/batch" : "kwaliteit/batch"}/${number}`;
const lotHref = (number: string) => `#/${inOperations() ? "productie/lot" : "kwaliteit/lotpaspoort"}/${number}`;
/** 56: een lot met een open herbewerking heet niet zomaar gereed. */
const lotState = (status: string, open: boolean) => open && status === "gereed" ? h("span", { class: "label label-buiten_tolerantie" }, "Gereed, maar herbewerking open")
  : h("span", { class: `label${status === "gereed" ? " label-ok" : status === "geblokkeerd" ? " label-buiten_grens" : ""}` }, lotStatus[status] ?? status);
const factLine = (...facts: (Node | string | null | undefined | false)[]) => h("p", { class: "fact-line" }, facts.filter((f): f is Node | string => !!f).map((f) => h("span", {}, f)));

export async function lotPassport(nummer?: string) {
  if (nummer) return showLotPassport(nummer);
  const isCurrent = vastHouden();
  const search = h("input", { id: "zoek-lot", type: "text", placeholder: "Lot- of batchnummer, of een deel ervan", autocomplete: "off" }) as HTMLInputElement;
  const list = h("div", {}, laden());
  // Alleen het antwoord op de laatste zoekopdracht tonen; een trager eerder antwoord mag dat niet overschrijven.
  let latest = 0;
  const load = async () => {
    const mine = ++latest;
    try {
      const lots = await haal<Lot[]>(`/lots${qs({ zoek: search.value.trim(), product: gekozenProduct.code ?? "", limiet: 30 })}`);
      if (!isCurrent() || mine !== latest) return;
      list.replaceChildren(lots.length
        ? tabel(["Lot", "Product", "Status", "Gemaakt", "Batches", "Afwijkingen", "Herbewerkingen"], lots.map((l) => [
            h("a", { href: `#/kwaliteit/lotpaspoort/${l.lotnummer}`, class: "sterk" }, l.lotnummer), l.product_name ?? l.product ?? "", lotState(l.status, !!l.rework_open), datum(l.aangemaakt_op),
            l.direct_lot ? "Zonder batches" : l.batches.join(", "), h("span", { class: "getal" }, l.afwijkingen ?? 0), h("span", { class: "getal" }, l.herbewerkingen ?? 0),
          ]))
        : h("p", { class: "leeg" }, "Geen lots gevonden."));
    } catch (e) { if (isCurrent() && mine === latest) list.replaceChildren(h("p", { class: "leeg" }, (e as Error).message)); }
  };
  let timer: number | undefined;
  search.addEventListener("input", () => { clearTimeout(timer); timer = window.setTimeout(load, 250); });
  toon(
    kop("Lotpaspoort", null, h("div", { class: "filter-groep" }, h("label", { for: "zoek-lot", class: "filter breed" }, "Zoeken op lot of batch", search), productKeuze(() => void load()))),
    list,
  );
  await load();
  search.focus();
}

function formationSection(number: string, active: () => boolean) {
  return genealogyPanel({
    number, active, token: () => sessie.token, scope: rechten,
    fetch: signal => stuur("GET", `/lots/${encodeURIComponent(number)}/genealogy`, undefined, undefined, signal),
    excel(data) {
      const selection: TypedSheet = { naam: "Selectie", typed: true, koppen: ["Kenmerk", "Waarde"], rijen: [
        ["Lot", data.lot.number], ["Lot-ID", data.lot.id], ["Schemaversie", data.schema_version],
        ["Gelezen op", new Date(data.read_at)], ["Gelezen op (exacte tijd, UTC)", data.read_at],
        ["Filter", "Alle registraties van dit lot en zijn batches"],
      ] };
      // B1-F06, 140: elke tijd als Excel-datum in Nederlandse tijd, en de exacte tekst (UTC) ernaast. Aantallen zijn getallen,
      // codes tekst; het soort komt uit het bronveld, niet uit de kop. 141: lange codes staan achteraan.
      const sheets = tables(data).map(({ title, rows, headers, status, kinds }): TypedSheet => {
        selection.rijen.push([title, status]);
        const code = (key: string) => rows.some(row => /^[0-9a-f]{8}-[0-9a-f]{4}-/i.test(String(row[key] ?? "")));
        const times = headers.filter(key => kinds[key] === "time"), plain = headers.filter(key => kinds[key] !== "time" && !code(key)), codes = headers.filter(code);
        const name = (key: string) => key.replace(" (UTC)", "");
        return { naam: title, typed: true, koppen: ["Sectiestatus", ...plain, ...times.map(name), ...times.map(key => name(key) + " (exacte tijd, UTC)"), ...codes],
          rijen: rows.length ? rows.map(row => [status, ...plain.map(key => row[key] ?? null),
            ...times.map(key => typeof row[key] === "string" && Number.isFinite(Date.parse(String(row[key]))) ? new Date(String(row[key])) : null),
            ...times.map(key => row[key] ?? null), ...codes.map(key => row[key] ?? null)]) : [[status]] };
      });
      downloadXlsx(xlsxBladen([selection, ...sheets]), number + "-genealogie.xlsx");
    },
  });
}

interface Inspection { registration_id: string; number?: string; step: string; step_name: string; attempt: number; status: string; decided_by: string | null; decided_at: string | null; reason?: string | null }
const inspectionText: Record<string, string> = { open: "Wacht op Kwaliteit", vrijgegeven: "Vrijgegeven", afgekeurd: "Afgekeurd", herbewerken: "Terug voor herbewerking" };
const inspectionLabel = (status: string) => h("span", { class: `label${status === "vrijgegeven" ? " label-ok" : status === "afgekeurd" ? " label-buiten_grens" : " label-buiten_tolerantie"}` }, inspectionText[status] ?? status);
interface LotPassport { aantal_afwijkingen: number; regels: MeasurementRow[]; grondstoffen?: GsPaspoort[]; product?: string | null; product_name?: string | null; order?: string | null;
  planned_batches?: number | null; formed_by?: string | null; formed_at?: string | null; members?: { batch: string; recipe: string | null; recipe_revision: number | null }[]; inspections?: Inspection[] }

/** "Waar bestaat dit lot uit?": één regel per batch, met recept, afwijkingen en per grondstof de hoeveelheid en de partij (138). */
function originTable(lot: Lot, pas: LotPassport) {
  const used = pas.grondstoffen ?? [], materials = [...new Map(used.map((g) => [g.grondstof, g.grondstofnaam])).entries()];
  const members = pas.members ?? lot.batches.map((batchPage) => ({ batch: batchPage, recipe: null, recipe_revision: null }));
  const recipes = [...new Set(members.map((m) => m.recipe).filter(Boolean))];
  const cell = (number: string, code: string) => {
    const uses = used.filter((g) => g.batch_of_lot === number && g.grondstof === code);
    return uses.length ? h("span", { class: "getal" }, uses.map((g) => h("span", { class: "material-use" },
      g.hoeveelheid !== null ? `${toonGetal(g.hoeveelheid)}${g.eenheid ? ` ${readableUnit(g.eenheid)}` : ""}` : "Niet vastgelegd", g.gecorrigeerd ? " (gecorrigeerd)" : "",
      h("a", { class: "sub sub-line", href: `#/kwaliteit/grondstoffen/${encodeURIComponent(g.partij)}` }, g.partij)))) : "";
  };
  const count = (number: string) => { const n = pas.regels.filter((r) => r.batch_of_lot === number && r.markering !== "ok").length; return h("strong", { class: `getal${n ? " label-buiten_grens" : ""}` }, n); };
  const own = lot.lotnummer, hasOwn = used.some((g) => g.batch_of_lot === own) || pas.regels.some((r) => r.batch_of_lot === own);
  const rows = members.map((m) => [h("a", { href: batchHref(m.batch), class: "sterk" }, m.batch),
    m.recipe_revision ? `${recipes.length > 1 ? `${m.recipe} ` : ""}Revisie ${m.recipe_revision}` : "Onbekend", count(m.batch), ...materials.map(([code]) => cell(m.batch, code))] as (Node | string)[]);
  if (hasOwn) rows.push([h("strong", {}, lot.direct_lot ? "Dit lot" : "Bij het samenvoegen en daarna"), "", count(own), ...materials.map(([code]) => cell(own, code))]);
  return tabel([lot.direct_lot ? "Lot" : "Batch", recipes.length === 1 ? `Recept ${recipes[0]}` : "Recept", "Afwijkingen", ...materials.map(([, name]) => name)], rows, "compact origin-table");
}

async function showLotPassport(nummer: string) {
  const isCurrent = vastHouden();
  toon(kop(`Lot ${nummer}`), laden());
  let lot: Lot, pas: LotPassport, herb: Rework[];
  try {
    [lot, pas, herb] = await Promise.all([haal<Lot>(`/lots/${nummer}`), haal<LotPassport>(`/lots/${nummer}/paspoort`), haal<Rework[]>(`/herbewerkingen${qs({ nummer })}`)]);
  } catch (e) { return fout(e, `Lot ${nummer}`); }
  if (!isCurrent()) return;
  // D199: een lot zonder batches heeft geen samenstelling, wel een uitgifte en een vastgezet recept.
  let direct: DirectLot | null = null;
  if (lot.direct_lot) {
    try { direct = await haal<DirectLot | null>(`/lots/${encodeURIComponent(nummer)}/direct`); } catch (e) { return fout(e, `Lot ${nummer}`); }
    if (!isCurrent()) return;
  }
  const reload = () => showLotPassport(nummer), open = openRework(herb), product = pas.product ?? lot.product ?? null;
  const afw = pas.regels.filter((r) => r.markering !== "ok"), good = pas.regels.filter((r) => r.markering === "ok")
    .sort((a, b) => a.stap.localeCompare(b.stap, "nl", { numeric: true }) || a.batch_of_lot.localeCompare(b.batch_of_lot));
  const oneField = afw.length > 0 && afw.every((r) => r.veld === afw[0].veld);
  const last = [...(pas.inspections ?? [])].reverse().find((k) => k.number === lot.lotnummer) ?? null;
  const lastRows = last ? pas.regels.filter((r) => r.registration_id === last.registration_id) : [];
  const allGood = disclosure(good.length === 1 ? "Eén meting binnen de grenzen" : `Alle ${good.length} metingen binnen de grenzen`, measurementTable(good, { batch: true, lot: lot.lotnummer, selection: "Metingen binnen grenzen", result: false }));
  allGood.id = "all-good";
  const canRework = mayReworkProduct(product) && ["in_productie", "gereed"].includes(lot.status);
  toon(
    h("p", { class: "terug" }, h("a", inOperations() ? { href: "#/productie" } : { href: "#/kwaliteit/lotpaspoort" }, inOperations() ? "Batches en lots" : "Alle lots")),
    h("div", { class: "kop" }, h("div", {}, h("h1", {}, `${lot.lotnummer}${pas.product_name ? ` · ${pas.product_name}` : ""}`),
      factLine(lotState(lot.status, !!open), lot.direct_lot ? "Zonder batches gemaakt" : `${lot.batches.length}${pas.planned_batches ? ` van ${pas.planned_batches}` : ""} ${wordFor(pas.planned_batches ?? lot.batches.length, "batch", "batches")}`,
        pas.order ? `Order ${pas.order}` : null, pas.formed_by && !lot.direct_lot ? `Gevormd door ${pas.formed_by} op ${datum(pas.formed_at ?? null)}` : `Gemaakt op ${datum(lot.aangemaakt_op)}`,
        herb.length ? herb.map((r) => `Herbewerking ${stepText(r.stapnaam, r.stap)}: ${r.reden} (${REWORK_STATE[r.stand].toLowerCase()})`).join("; ") : "Geen herbewerkingen")),
      h("div", { class: "kop-rechts" }, h("div", { class: "knoppen-klein" },
        h("a", { class: "knop knop-stil", href: `#/etiketten/printer/${encodeURIComponent(lot.lotnummer)}` }, "Etiket"),
        h("a", { class: "knop knop-stil", href: `#/kwaliteit/certificaat/${encodeURIComponent(lot.lotnummer)}` }, "Certificaat"),
        canRework ? reworkButton(lot.lotnummer, reload, false, reworkBlocked(open)) : null,
        h("button", { class: "knop", type: "button", onclick: () => window.print() }, "Afdrukken")))),
    direct ? h("section", { class: "blok", id: "direct-lot" },
      h("div", { class: "blok-kop" }, h("h2", {}, "Recept en uitvoering"), lotHoldButton(direct, reload, isCurrent)),
      h("p", {}, lotSource(direct)), direct.external_reference ? h("p", { class: "sub" }, `Externe referentie ${direct.external_reference}`) : null,
      lotHoldText(direct), lotSteps(direct, tabel as never), h("h3", {}, "Werkuitgifte"), lotDispatches(direct, tabel as never)) : null,
    h("section", { class: "blok", id: "lot-origin" }, h("h2", {}, "Waar bestaat dit lot uit?"), originTable(lot, pas)),
    h("div", { class: "split-even" },
      h("section", { class: "blok", id: "lot-deviations" },
        h("h2", {}, !afw.length ? "Afwijkingen" : `${afw.length} ${wordFor(afw.length, "afwijking", "afwijkingen")}${oneField ? `: ${fieldText(afw[0])[0].toLocaleLowerCase("nl")}${fieldText(afw[0]).slice(1)}` : ""}`),
        afw.length ? measurementTable(afw, { batch: true, field: !oneField, lot: lot.lotnummer, selection: "Afwijkingen", result: afw.some((r) => r.markering === "buiten_tolerantie") })
          : h("p", { class: "leeg goed" }, lot.direct_lot ? "Geen afwijkingen in dit lot." : "Geen afwijkingen in dit lot en zijn batches."),
        oneField ? h("p", { class: "geen-print" }, controlChartLink({ field: afw[0].veld, product, registration: afw[0].registration_id }, "Bekijk op de regelkaart")) : null),
      h("section", { class: "blok", id: "lot-inspection" },
        h("h2", {}, last?.step_name ?? "Keuring van het lot"),
        last ? h("p", {}, inspectionLabel(last.status), last.decided_by ? ` door ${last.decided_by}, ${datum(last.decided_at)}` : "") : h("p", { class: "leeg" }, "Dit lot is nog niet door Kwaliteit gekeurd."),
        lastRows.length ? measurementTable(lastRows, { batch: false, lot: undefined, selection: last!.step_name, compact: true }) : null,
        good.length ? h("button", { type: "button", class: "link-button", onclick: () => { allGood.open = true; allGood.scrollIntoView({ block: "start" }); } }, `Alle ${good.length} metingen binnen de grenzen`) : null)),
    herb.length ? h("section", { class: "blok" }, h("h2", {}, "Herbewerkingen"), reworkTable(herb, reload, false)) : null,
    h("section", { class: "blok" }, good.length ? allGood : null,
      // Op papier komt dit bewijs apart, met de knop Genealogie afdrukken.
      !lot.direct_lot ? h("div", { class: "geen-print" }, disclosure("Technische gegevens", formationSection(nummer, isCurrent))) : null),
    h("p", { class: "afdruk-voet" }, `Afgedrukt ${formatDateTime(new Date().toISOString())} door ${sessie.naam}. ${good.length} metingen binnen de grenzen; de tijden zijn de tijden van invoeren. Fictieve gegevens.`),
  );
}

interface BatchPassport {
  work_context?: WorkContext; inspections?: Inspection[];
  batchnummer: string; status: string; lotnummer: string | null; aantal_afwijkingen: number;
  besluiten: { besluit: string; reden: string; besloten_door: string; besloten_op: string }[]; regels: MeasurementRow[];
}
interface Registration { id: string; stapcode: string; stapnaam: string; poging: number; status: string; operator: string; afgerond_door?: string | null; gestart_op: string; afgerond_op: string | null; reden: string | null }
const batchStatus: Record<string, string> = { gepland: "Gepland", in_productie: "In productie", in_beoordeling: "In beoordeling", in_lot: "In een lot", afgekeurd: "Afgekeurd" };

/** 134: wat er nu moet gebeuren met deze batch, in één zin. */
function nextAction(b: BatchPassport, open: Rework | null, running: Registration | undefined, waiting: Inspection | undefined): (Node | string)[] {
  const last = b.besluiten[b.besluiten.length - 1];
  const why = last ? ` ${last.besloten_door}, ${kort(last.besloten_op)}: ${last.reden}.` : "";
  if (b.status === "afgekeurd") return [h("strong", {}, "Deze batch is afgekeurd."), " Er hoeft niets meer te gebeuren.", why];
  if (b.status === "in_beoordeling") return [h("strong", {}, "Kwaliteit moet over deze batch besluiten."), why];
  if (b.status === "in_lot") return [h("strong", {}, "Deze batch zit in een lot."), " Verdere stappen en een herbewerking gaan via ", h("a", { href: lotHref(b.lotnummer!) }, `lot ${b.lotnummer}`), "."];
  if (open) return [h("strong", {}, `${stepText(open.stapnaam, open.stap).replace(/^./, (c) => c.toUpperCase())} moet opnieuw.`), ` Reden: ${open.reden}. De operator start de stap in het invoerscherm.`];
  if (waiting) return [h("strong", {}, `Kwaliteit moet ${stepText(waiting.step_name, waiting.step)} afronden.`), " Meten en besluiten gaat in het invoerscherm."];
  if (running) return [h("strong", {}, `${stepText(running.stapnaam, running.stapcode).replace(/^./, (c) => c.toUpperCase())} loopt.`), ` Gestart door ${running.operator}, ${kort(running.gestart_op)}.`];
  if (b.status === "gepland") return [h("strong", {}, "Deze batch is nog niet gestart.")];
  return [h("strong", {}, "De volgende stap kan starten."), " Kwaliteit hoeft nu niets te doen."];
}

/** 135: alles wat er met de batch gebeurde in één tijdlijn, nieuwste bovenaan. */
function timeline(b: BatchPassport, registrations: Registration[], herb: Rework[]) {
  const events: { at: string; what: string; who: string; why?: string | null; strong?: boolean }[] = [];
  for (const r of registrations) {
    const step = stepText(r.stapnaam, r.stapcode).replace(/^./, (c) => c.toUpperCase()), again = r.poging > 1 ? ` (${r.poging}e keer)` : "";
    if (r.afgerond_op) events.push({ at: r.afgerond_op, what: `${step}${again} ${r.status === "afgebroken" ? "gestopt" : "afgerond"}`, who: r.afgerond_door ?? r.operator });
    else events.push({ at: r.gestart_op, what: `${step}${again} gestart`, who: r.operator });
  }
  for (const d of b.besluiten) events.push({ at: d.besloten_op, what: decisionText[d.besluit] ?? d.besluit, who: d.besloten_door, why: d.reden, strong: true });
  for (const k of b.inspections ?? []) if (k.decided_at) events.push({ at: k.decided_at, what: `${k.step_name}: ${(inspectionText[k.status] ?? k.status).toLocaleLowerCase("nl")}`, who: k.decided_by ?? "Onbekend", why: k.reason, strong: true });
  for (const x of herb) events.push({ at: x.aangemaakt_op, what: `Herbewerking aangemaakt, terug naar ${stepText(x.stapnaam, x.stap)}`, who: x.door ?? "Zonder opdracht gestart", why: x.reden, strong: true });
  // Op hetzelfde moment: eerst het besluit, dan wat daarop volgde.
  events.sort((x, y) => Date.parse(y.at) - Date.parse(x.at) || Number(!!y.strong) - Number(!!x.strong));
  return h("ol", { class: "timeline" }, events.map((e) => h("li", {}, h(e.strong ? "strong" : "span", {}, e.what), h("span", { class: "sub" }, `${kort(e.at)} · ${e.who}${e.why ? ` · ${e.why}` : ""}`))));
}

export async function batchPage(nummer: string) {
  const isCurrent = vastHouden();
  toon(kop(`Batch ${nummer}`), laden());
  let b: BatchPassport, herb: Rework[], registrations: Registration[];
  try {
    const [a, x, r] = await Promise.all([haal<BatchPassport>(`/batches/${nummer}/paspoort`), haal<Rework[]>(`/herbewerkingen${qs({ nummer })}`), haal<{ registraties: Registration[] }>(`/batches/${nummer}`)]);
    b = a; herb = x; registrations = r.registraties;
  } catch (e) { return fout(e, `Batch ${nummer}`); }
  if (!isCurrent()) return;
  const reload = () => batchPage(nummer), open = openRework(herb), c = b.work_context;
    const bad = b.regels.filter((r) => r.markering !== "ok"), good = b.regels.filter((r) => r.markering === "ok");
  const back = inOperations() ? { href: "#/productie", text: "Batches en lots" } : b.status === "in_beoordeling" || b.inspections?.some((k) => k.status === "open") ? { href: "#/kwaliteit/beoordelen", text: "Te beoordelen" }
    : b.lotnummer ? { href: lotHref(b.lotnummer!), text: `Lot ${b.lotnummer}` } : { href: "#/kwaliteit/afwijkingen", text: "Afwijkingen" };
  const statusClass = b.status === "afgekeurd" ? " label-buiten_grens" : b.status === "in_beoordeling" ? " label-buiten_tolerantie" : "";
  toon(
    h("p", { class: "terug" }, h("a", { href: back.href }, back.text)),
    h("div", { class: "kop" }, h("div", {}, h("h1", {}, `${b.batchnummer}${c?.product_name ? ` · ${c.product_name}` : ""}`),
      factLine(h("span", { class: `label${statusClass}` }, batchStatus[b.status] ?? b.status), c?.recipe ? `Recept ${c.recipe} revisie ${c.recipe_revision}` : null, c?.order ? `Order ${c.order}` : null,
        b.lotnummer ? h("a", { href: lotHref(b.lotnummer!) }, `Lot ${b.lotnummer}`) : null)),
      h("div", { class: "kop-rechts" }, h("div", { class: "knoppen-klein" },
        b.status === "in_productie" && mayOrderRework() ? reworkButton(b.batchnummer, reload, false, reworkBlocked(open)) : null,
        b.status === "in_productie" && heeftRecht("execution.hold", "inspection.hold")
          ? h("button", { class: "knop", type: "button", onclick: async () => {
              const r = await vraag(`${b.batchnummer} in beoordeling zetten`, [{ naam: "reden", label: "Reden" }], "In beoordeling zetten");
              if (!r) return;
              try { await stuur("POST", `/batches/${b.batchnummer}/besluiten`, { besluit: "in_beoordeling", reden: r.reden }); reload(); }
              catch (e) { melding((e as Error).message, "fout"); }
            } }, "In beoordeling zetten")
          : null))),
    h("section", { class: "blok next-action", id: "next-action" }, h("p", {}, nextAction(b, open, registrations.find((r) => r.status === "open"), b.inspections?.find((k) => k.status === "open"))),
      b.status === "in_beoordeling" ? decisionButtons(b.batchnummer, reload) : null),
    h("div", { class: "split-main" },
      h("section", { class: "blok", id: "batch-measurements" }, h("h2", {}, bad.length ? `${bad.length} ${wordFor(bad.length, "afwijking", "afwijkingen")}` : "Metingen"),
        bad.length ? measurementTable(bad, { batch: false, selection: "Afwijkingen" }) : h("p", { class: b.regels.length ? "leeg goed" : "leeg" }, b.regels.length ? "Geen afwijkingen in deze batch." : "Nog geen metingen."),
        good.length ? disclosure(good.length === 1 ? "Eén meting binnen de grenzen" : `Alle ${good.length} metingen binnen de grenzen`, measurementTable(good, { batch: false, selection: "Metingen binnen grenzen", result: false })) : null,
        herb.length ? h("div", { class: "sub-section" }, h("h2", {}, "Herbewerkingen"), reworkTable(herb, reload, false)) : null),
      h("section", { class: "blok" }, h("h2", {}, "Tijdlijn"), timeline(b, registrations, herb))),
  );
}

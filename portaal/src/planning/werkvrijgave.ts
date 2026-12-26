import { formatDateTime, formatPeriod, h, toon, vastHouden, melding, vraag, laden, decimalField } from "../../../gedeeld/ui";
import { haal, stuur, sessie, magWerkplanning, gekozenProduct, heeftProductRecht } from "../basis";
import { productKeuze } from "../kwaliteit/schermen";
import { formatExactDecimal as dec, distinctCalculationInputs, wordFor, readableUnit } from "../../../gedeeld/notatie";

// Fase 5 (#117.5): productieorders, lots (work requests), batches (job orders) en werkvrijgave.
// De UI is geen beveiligingsgrens: iedere handeling wordt in API en database opnieuw getoetst.
// De bestaande dagplanning blijft afzonderlijk werken (D120).

type Dispatch = { dispatch_no: number; released_at: string; released_by_name: string; rush: boolean; reason: string | null; valid_until: string | null };
type Job = { id: string; code: string; recipe_release_id: string; recipe_code: string; recipe_revision: number; planned_quantity: string;
  measurement_unit_id: string; unit: string; planned_start: string; planned_end: string; sequence: number; status: string; change_no: number;
  batchnummer: string | null; dispatch: Dispatch | null;
  /** D186 (K2): later gepland en nog niet gestart; en het laatste besluit om het naar voren te halen. */
  /** D188: de batch hoort bij een order; het lot mag leeg zijn en wisselen tot het gevormd is. */
  batch_status: string | null; work_request_id: string | null; work_request_code: string | null; lot_number?: string | null; work_request_status: string | null;
  production_order_id: string; production_order_code: string; hierarchy_code: string;
  /** D199: rechtstreeks een lot, zonder batches; het lotnummer staat al bij de planning vast. */ direct_lot?: boolean; lot_status?: string | null;
  can_advance?: boolean; advance?: { advanced_at: string; advanced_by_name: string; reason: string; valid_until: string; shift_name: string } | null };
type Request = { id: string; code: string; lot_number?: string | null; hierarchy_id: string; hierarchy_code: string; norm_recipe_release_id: string; nominal_batch_count: number | null; production_mode?: "batches" | "direct_lot";
  deviation_reason: string | null; description: string; status: string; change_no: number; jobs: Job[] };
type Order = { id: string; code: string; product_id: string; product_code: string; requested_quantity: string; measurement_unit_id: string; unit: string;
  due_at: string; priority: number; external_reference: string | null; description: string; status: string; change_no: number; can_manage: boolean; requests: Request[];
  /** Batches zonder lot, of in een lot van een andere order. */ jobs: Job[] };
type Product = { id: string; code: string; name: string; can_manage: boolean };
type Release = { id: string; recipe_code: string; revision: number; effective_from: string; withdrawn: boolean; nominal_batch_count: number | null; direct_lot?: boolean;
  measured_duration?: { batches: number; median_minutes: number } | null;
  reference_quantity: string | null; measurement_unit_id: string | null; unit: string | null };
type References = { releases: Release[]; areas: { id: string; code: string; name: string; level: string }[] };
// D155: may_release ontbreekt bij een oudere server; dan geldt de vroegere betekenis (alleen wie vrijgeeft, controleert).
type Preview = { items: { job_order_id: string; code: string; releasable: boolean; blockers: string[]; may_release?: boolean }[] };
type Field = { label: string; input: HTMLInputElement | HTMLSelectElement };

const STATUS: Record<string, string> = { draft: "Concept", released: "Vrij voor planning", closed: "Afgesloten", cancelled: "Geannuleerd",
  planned: "Gepland", dispatched: "Uitgegeven", in_execution: "In uitvoering", completed: "Afgerond", lot_formed: "Lot gevormd", lot_issued: "Lot uitgegeven" };
// Vaste woorden voor blokkades en waarschuwingen (D51): geen technische codes op het scherm.
export const BEVINDING: Record<string, string> = {
  no_permission: "Geen bevoegdheid voor dit gebied of product", not_planned: "Opdracht is niet gepland",
  order_not_released: "Order is niet vrij voor planning", request_not_planned: "Lot is niet meer in planning",
  release_withdrawn: "Recept is ingetrokken", recipe_not_effective: "Recept geldt niet op het geplande begin",
  unit_mismatch: "Eenheid wijkt af van het recept", equipment_missing: "Niet alle middelen gepland",
  lot_qualification_unavailable: "Niemand heeft een geldige kwalificatie voor een lotfase van dit recept; regel die eerst",
  personnel_missing: "Niet alle personeel gepland", equipment_blocked: "Middel technisch geblokkeerd", equipment_status_unknown: "Technische status van een middel onbekend; Maintenance legt die eerst vast",
  capacity_insufficient: "Capaciteit middel te klein", capacity_unknown: "Capaciteit middel onbekend",
  equipment_overlap: "Middel ook gepland voor ander werk", equipment_conflict: "Middel al in gebruik door uitgegeven werk",
  qualification_missing: "Persoon mist geldige kwalificatie", unknown_job: "Onbekende batch",
  // D184: deze blokkades stonden als "Onbekende blokkade" op het scherm.
  not_dispatched: "Werk is niet (meer) uitgegeven", already_started: "Werk is al gestart", not_later: "Werk staat al voor vandaag klaar",
  dispatch_expired: "Werkuitgifte is verlopen", batch_held: "Batch is vastgehouden", binding_step_changed: "Processtap van het recept is gewijzigd",
  binding_field_changed: "Invoerveld van het recept is gewijzigd", control_recipe_missing: "Recept van de batch ontbreekt",
  control_recipe_no_reference: "Recept heeft geen geldige referentiehoeveelheid; vraag Process Engineering",
  control_recipe_unit_mismatch: "Eenheid van de batch wijkt af van de referentie-eenheid van het recept",
  control_recipe_unsupported_scaling: "Schaalregel van het recept is niet volledig; vraag Process Engineering",
  control_recipe_calculation_failed: "Receptwaarden zijn voor deze hoeveelheid niet te berekenen; vraag Process Engineering",
  // D199: rechtstreeks een lot.
  lot_number_missing: "Dit product heeft geen lotnummering; stel die in bij Producten",
  direct_lot_contract_invalid: "Recept kan geen lot zonder batches meer maken; vraag Process Engineering",
  direct_lot_calculation_failed: "Receptwaarden zijn voor deze lothoeveelheid niet te berekenen; vraag Process Engineering",
  control_recipe_binding_invalid: "Koppeling van het recept met een processtap of invoerveld klopt niet meer; vraag Process Engineering",
};
const bevinding = (code: string) => BEVINDING[code] ?? "Onbekende blokkade";
const datum = (v: string | null) => formatDateTime(v) || "—";
const iso = (local: string) => new Date(local).toISOString();
/** Een tijdstip van de server als waarde voor een invoerveld met lokale datum en tijd. */
const localInput = (value: string) => { const d = new Date(value); return new Date(d.getTime() - d.getTimezoneOffset() * 60_000).toISOString().slice(0, 16); };
const veld = (label: string, input: HTMLInputElement | HTMLSelectElement): Field => ({ label, input });
const tekst = (label: string, required = true, max = 2000) => veld(label, h("input", { type: "text", required, maxlength: max }));
const decimaal = (label: string) => { const f = tekst(label, true, 256); decimalField(f.input as HTMLInputElement, false); return f; };
const moment = (label: string) => veld(label, h("input", { type: "datetime-local", required: true }));
const keuze = (label: string, items: { id: string; label: string }[]) =>
  veld(label, h("select", { required: true }, h("option", { value: "" }, "Maak een keuze"), items.map(x => h("option", { value: x.id }, x.label))));
const waarde = (f: Field) => f.input.value.trim();

/** D188: klaar gemaakt, maar nog in geen lot ingedeeld. */
const waitsForLot = (j: Job) => !j.work_request_id && j.status === "completed" && j.batch_status === "in_productie";
/** D199: het nummer waaronder de vloer dit werk kent. */
const issuedNumber = (j: Job) => j.direct_lot ? j.lot_number ?? null : j.batchnummer;
/** D189: het lotnummer als dat er al is, anders alleen de opdracht. */
const lotName = (code: string | null | undefined, number?: string | null) => number ? `${number} (${code})` : code ?? "";
type LotOptions = { current_work_request_id: string | null; lots: { id: string; code: string; lot_number?: string | null; production_order_code: string; hierarchy_code: string; nominal_batch_count: number; batch_count: number }[] };

const advancedNow = (j: Job) => j.status === "dispatched" && !!j.advance && new Date(j.advance.valid_until) > new Date();

const overdue = (j: Job) => j.status === "planned" && Date.parse(j.planned_end) < Date.now();

let generatie = 0;
const geselecteerd = new Set<string>();
let selectionToken: string | null | undefined;
// W46-01-A: filters en opengeklapte orders blijven staan zolang het portaal open is (ook na Vernieuwen of een handeling).
type StatusFilter = "open" | "draft" | "released" | "closed";
const orderFilter = { status: "open" as StatusFilter, search: "" };
const openOrders = new Set<string>();
const STATUS_FILTERS: [StatusFilter, string][] = [["open", "Open (concept en vrij voor planning)"], ["draft", "Concept"], ["released", "Vrij voor planning"], ["closed", "Afgesloten of geannuleerd"]];

export async function werkvrijgave() {
  const mijn = ++generatie, route = vastHouden(), token = sessie.token, hash = location.hash;
  const actueel = () => mijn === generatie && route() && token === sessie.token && hash === location.hash;
  if (selectionToken !== token) { geselecteerd.clear(); selectionToken = token; }
  if (!magWerkplanning()) return toon(h("p", { class: "leeg", role: "alert" }, "Geen actuele planningsbevoegdheid."));
  toon(h("div", { class: "kop" }, h("h1", {}, "Productieorders en werkuitgifte")), laden("Planning ophalen…"));
  try {
    const [ov, producten] = await Promise.all([haal<{ orders: Order[]; staffing?: Record<string, { equipment_missing: boolean; personnel_missing: boolean }> }>("/work-planning/overview" + (orderFilter.status === "closed" ? "?include_closed=true" : "")),
      haal<Product[]>("/work-planning/products")]);
    if (!actueel()) return;
    const herlaad = async (tekstOk: string) => { melding(tekstOk, "ok"); if (actueel()) await werkvrijgave(); };
    const fout = (e: unknown) => { if (actueel()) melding((e as Error).message, "fout"); };
    const handeling = async (fn: () => Promise<unknown>, ok: string) => { try { await fn(); await herlaad(ok); } catch (e) { fout(e); } };
    const reden = async (titel: string, knop: string, wachtwoord: boolean) => vraag(titel, [
      { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 500 },
      ...(wachtwoord ? [{ naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }] : []),
    ], knop);

    function formulier(titel: string, velden: Field[], verstuur: () => Promise<unknown>, ok: string) {
      const melder = h("p", { class: "foutmelding", role: "alert" });
      return h("details", { class: "engineering-details" }, h("summary", {}, titel),
        h("form", { class: "formulier-blok", onsubmit: async (e: Event) => {
          e.preventDefault(); if (!actueel()) return; melder.textContent = "";
          try { await verstuur(); } catch (x) { if (actueel()) melder.textContent = (x as Error).message; return; }
          await herlaad(ok);
        } }, velden.map(f => h("label", {}, f.label, f.input)), melder, h("button", { class: "knop knop-hoofd", type: "submit" }, "Opslaan")));
    }

    // Nieuwe productieorder: eenheid uit de vrijgegeven recepten van het product (geen vrije eenheid).
    const beheerbaar = producten.filter(p => p.can_manage);
    const pKeuze = keuze("Product", beheerbaar.map(p => ({ id: p.id, label: p.code + " — " + p.name })));
    // Het gekozen product van de filterbalk staat alvast klaar in een nieuwe order.
    const preferred = beheerbaar.find(p => p.code === gekozenProduct.code);
    if (preferred) (pKeuze.input as HTMLSelectElement).value = preferred.id;
    const eKeuze = keuze("Eenheid", []);
    const hoeveel = decimaal("Gevraagde hoeveelheid"), gereed = moment("Gereed op (lokale tijd)");
    const prio = veld("Prioriteit (1 hoog – 9 laag)", h("input", { type: "number", min: 1, max: 9, step: 1, value: "5", required: true }));
    const extern = tekst("Externe referentie (optioneel)", false, 100);
    pKeuze.input.addEventListener("change", async () => {
      eKeuze.input.replaceChildren(h("option", { value: "" }, "Maak een keuze"));
      if (!waarde(pKeuze)) return;
      const refs = await haal<References>("/work-planning/references/" + waarde(pKeuze));
      const units = new Map(refs.releases.filter(r => r.measurement_unit_id && !r.withdrawn).map(r => [r.measurement_unit_id!, r.unit!]));
      units.forEach((sym, id) => eKeuze.input.append(h("option", { value: id }, sym)));
    });
    // Wissel je het product in de filterbalk, dan wisselt een nog niet zelf gekozen product in de nieuwe order mee.
    let suggested = preferred?.id ?? "";
    const followProduct = () => {
      if (waarde(pKeuze) !== suggested) return;
      suggested = beheerbaar.find(p => p.code === gekozenProduct.code)?.id ?? "";
      (pKeuze.input as HTMLSelectElement).value = suggested;
      pKeuze.input.dispatchEvent(new Event("change"));
    };
    if (preferred) pKeuze.input.dispatchEvent(new Event("change"));
    const nieuweOrder = beheerbaar.length > 0 && formulier("Nieuwe productieorder", [pKeuze, hoeveel, eKeuze, gereed, prio, extern], () => stuur("POST", "/work-planning/orders", {
      product_id: waarde(pKeuze), requested_quantity: waarde(hoeveel), measurement_unit_id: waarde(eKeuze), due_at: iso(waarde(gereed)),
      priority: Number(waarde(prio)), external_reference: waarde(extern) || null, description: "" }), "Productieorder aangemaakt");

    const vrijgeefbaar = new Set<string>();
    let selectionRevision = 0;
    const changeSelection = () => {
      selectionRevision++;
      controle.replaceChildren(h("p", { class: "sub" }, "Selectie gewijzigd. Controleer het gekozen werk opnieuw."));
    };
    // D188: planner of ploegleider deelt in, ook als de batch al loopt of klaar is. De server toetst product, recept en of het lot nog open is.
    const assignLot = async (j: Job) => {
      const options = await haal<LotOptions>(`/work-planning/jobs/${j.id}/lots`).catch(e => { fout(e); return null; });
      if (!options || !actueel()) return;
      const current = options.current_work_request_id;
      if (!options.lots.length && !current) return melding("Er is geen open lot voor dit product. De planner voegt een lot toe bij de productieorder.", "info");
      const naam = j.batchnummer ?? j.code;
      const r = await vraag(`${current ? "Ander lot" : "Lot kiezen"} — ${naam}`, [
        { naam: "lot", label: "Lot", opties: [...options.lots.map(l => [l.id, `${lotName(l.code, l.lot_number)} · order ${l.production_order_code}, ${l.hierarchy_code}: ${l.batch_count} van ${l.nominal_batch_count} batches`] as [string, string]),
          ...(current ? [["none", "Geen lot: later indelen"] as [string, string]] : [])] },
        { naam: "reden", label: current ? "Reden" : "Reden (niet verplicht)", type: "tekstvak", maxLengte: 500, optioneel: !current }], "Opslaan",
        current ? `Nu in lot ${lotName(j.work_request_code, j.lot_number)}. Wisselen kan tot het lot is gevormd.` : "Wisselen kan tot het lot is gevormd.");
      if (!r || !actueel()) return;
      const target = r.lot === "none" ? null : r.lot;
      await handeling(() => stuur("POST", `/work-planning/jobs/${j.id}/lot`, { expected_work_request_id: current, work_request_id: target, reason: r.reden?.trim() || null }),
        target ? `${naam} ingedeeld in lot ${options.lots.find(l => l.id === target)?.code}` : `${naam} uit het lot gehaald`);
    };
    const canAssign = (o: Order, j: Job) => (o.can_manage || heeftProductRecht("planning.lot.assign")) && !j.direct_lot && j.status !== "cancelled"
      && (j.work_request_id ? j.work_request_status === "planned" : !["afgekeurd", "vervallen", "in_lot"].includes(j.batch_status ?? ""));

    // Bevinding 22: is de bezetting rond? Bevinding 85: een tijd die al voorbij is, valt op vóór de uitgifte.
    const staffingNote = (j: Job) => {
      const x = j.status === "planned" ? ov.staffing?.[j.id] : undefined;
      if (!x) return null;
      const missing = [x.equipment_missing ? "middelen" : null, x.personnel_missing ? "personeel" : null].filter(Boolean).join(" en ");
      return h("span", { class: "sub job-note" }, missing ? `Nog kiezen: ${missing}` : "Bezetting rond");
    };
    const overdueNote = (j: Job) => overdue(j) ? h("span", { class: "label label-buiten_tolerantie job-note" }, "Geplande tijd is voorbij") : null;
    const jobRij = (o: Order, j: Job) => {
      const kies = h("input", { type: "checkbox", "aria-label": "Selecteer " + j.code, checked: geselecteerd.has(j.id),
        onchange: (e: Event) => { (e.target as HTMLInputElement).checked ? geselecteerd.add(j.id) : geselecteerd.delete(j.id); changeSelection(); } });
      if (j.status === "planned") vrijgeefbaar.add(j.id);
      const acties = h("div", { class: "knoppen" },
        h("a", { class: "knop", href: "#/planning/batch/" + j.id }, "Bezetting"),
        canAssign(o, j) && h("button", { class: "knop", onclick: () => assignLot(j) }, j.work_request_id ? "Ander lot" : "Lot kiezen"),
        // Bevinding 27 (D184): alleen nog niet uitgegeven werk; bezetting en recept blijven. Overlap toetst de server bij de controle.
        j.status === "planned" && o.can_manage && h("button", { class: "knop", onclick: async () => {
          const from = localInput(j.planned_start), until = localInput(j.planned_end);
          const r = await vraag(`Tijd wijzigen — ${issuedNumber(j) ?? j.code}`, [
            { naam: "begin", label: "Begin (lokale tijd)", type: "datetime-local", waarde: from },
            { naam: "eind", label: "Eind (lokale tijd)", type: "datetime-local", waarde: until }], "Opslaan",
            "Middelen, personeel en recept blijven staan. Controleer het werk daarna opnieuw.");
          if (!r || r.begin === from && r.eind === until) return;
          await handeling(() => stuur("PATCH", `/work-planning/jobs/${j.id}`, { expected_change_no: j.change_no, recipe_release_id: j.recipe_release_id,
            planned_quantity: j.planned_quantity, measurement_unit_id: j.measurement_unit_id, sequence: j.sequence,
            planned_start: r.begin === from ? j.planned_start : iso(r.begin), planned_end: r.eind === until ? j.planned_end : iso(r.eind) }), "Tijd gewijzigd");
        } }, "Tijd wijzigen"),
        j.status === "planned" && !j.batchnummer && !j.lot_status && o.can_manage && h("button", { class: "knop", onclick: async () => {
          const r = await reden(j.direct_lot ? "Gepland lot annuleren" : "Geplande batch annuleren", "Annuleren", false); if (!r) return;
          await handeling(() => stuur("POST", `/work-planning/jobs/${j.id}/cancel`, { expected_change_no: j.change_no, reason: r.reden }), j.direct_lot ? "Lot geannuleerd" : "Batch geannuleerd");
        } }, "Annuleren"),
        // D160/K2 (D186): de ploegleider haalt werk van een latere dag naar voren; het plan blijft staan.
        j.can_advance && heeftProductRecht("dispatch.release") && !advancedNow(j) && h("button", { class: "knop", onclick: async () => {
          const r = await vraag(`Naar voren halen — ${issuedNumber(j)}`, [
            { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 500 },
            { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], "Naar voren halen",
            `Gepland op ${datum(j.planned_start)}. ${j.direct_lot ? "Het lot" : "De batch"} kan daarna direct starten, tot het eind van deze dienst en alleen met verbinding. De planning verandert niet.`);
          if (!r || !actueel()) return;
          try {
            const x = await stuur<{ status: string; blockers?: string[]; valid_until?: string }>("POST", `/work-planning/jobs/${j.id}/advance`, {
              request_id: crypto.randomUUID(), expected_change_no: j.change_no, reason: r.reden, password: r.wachtwoord });
            if (x.status === "blocked") return fout(new Error("Kan nu niet naar voren: " + (x.blockers ?? []).map(bevinding).join("; ")));
            await herlaad(`${issuedNumber(j)} kan nu starten, tot ${datum(x.valid_until ?? null)}`);
          } catch (e) { fout(e); }
        } }, "Naar voren halen"),
        j.status === "dispatched" && h("button", { class: "knop", onclick: async () => {
          const r = await reden("Werkuitgifte intrekken — " + (issuedNumber(j) ?? j.code), "Intrekken", true); if (!r) return;
          await handeling(() => stuur("POST", `/work-planning/jobs/${j.id}/revoke`, { expected_change_no: j.change_no, reason: r.reden, password: r.wachtwoord }), j.direct_lot ? "Uitgifte ingetrokken; lotnummer blijft" : "Uitgifte ingetrokken; batchnummer blijft");
        } }, "Intrekken"),
        ["planned", "dispatched"].includes(j.status) && (j.batchnummer || j.lot_status) && h("button", { class: "knop knop-gevaar", onclick: async () => {
          const r = await reden("Uitgegeven werk annuleren — " + issuedNumber(j), "Annuleren", true); if (!r) return;
          await handeling(() => stuur("POST", `/work-planning/jobs/${j.id}/cancel-released`, { expected_change_no: j.change_no, reason: r.reden, password: r.wachtwoord }), j.direct_lot ? "Werk geannuleerd; lot vervallen" : "Werk geannuleerd; batch vervallen");
        } }, "Annuleren uitgegeven werk"));
      return h("tr", {}, h("td", {}, j.status === "planned" ? kies : ""), h("td", { class: "code-cell" }, j.code, j.production_order_id !== o.id ? h("span", { class: "sub" }, ` van order ${j.production_order_code}`) : ""), h("td", {}, issuedNumber(j) ?? "Nog geen nummer"),
        h("td", {}, j.recipe_code + " r" + j.recipe_revision), h("td", {}, dec(j.planned_quantity) + " " + readableUnit(j.unit)),
        h("td", {}, formatPeriod(j.planned_start, j.planned_end)), h("td", {}, h("span", { class: "label" }, STATUS[j.status] ?? j.status),
          staffingNote(j), overdueNote(j),
          j.dispatch ? h("span", { class: "sub" }, " " + (j.dispatch.rush ? "Spoed · " : "") + j.dispatch.released_by_name + " " + datum(j.dispatch.released_at)) : "",
          advancedNow(j) ? h("span", { class: "sub" }, ` Naar voren gehaald door ${j.advance!.advanced_by_name}, tot ${datum(j.advance!.valid_until)}: ${j.advance!.reason}`) : ""), h("td", {}, acties));
    };

    const jobTable = (o: Order, jobs: Job[], numberHeading = "Batchnummer") => h("div", { class: "tabel-kader" }, h("table", { class: "tabel compact job-table" },
      h("thead", {}, h("tr", {}, ["Kies", "Opdracht", numberHeading, "Recept", "Hoeveelheid", "Gepland", "Status", "Actie"].map(x => h("th", { scope: "col" }, x)))),
      h("tbody", {}, jobs.map(j => jobRij(o, j)))));

    /** Batch plannen: in een lot, of zonder lot met een eigen gebied (D188). */
    const batchFormulier = (o: Order, w: Request | null, jobs: Job[], refs: () => Promise<References>) => {
      const gebied = keuze("Gebied", []);
      const recept = keuze("Receptrevisie", []), qty = decimaal("Hoeveelheid"), start = moment("Begin (lokale tijd)"), eind = moment("Eind (lokale tijd)");
      // Bevinding 18 (D187): alleen wat echt is gemeten; het vult niets in.
      const measured = h("p", { class: "sub", role: "status" });
      recept.input.addEventListener("change", async () => {
        const chosen = waarde(recept);
        const d = (await refs()).releases.find(x => x.id === chosen)?.measured_duration;
        if (chosen !== waarde(recept)) return;
        const m = d?.median_minutes ?? 0;
        measured.textContent = !chosen ? "" : d ? `Gemeten duur met dit recept: meestal ${m < 60 ? `${m} minuten` : `${Math.floor(m / 60)} uur en ${m % 60} minuten`} (${d.batches} ${d.batches === 1 ? "batch" : "batches"}, van eerste start tot laatste afronding).`
          : "Nog geen gemeten duur met dit recept.";
      });
      const volg = veld(w ? "Volgorde in het lot" : "Volgorde", h("input", { type: "number", min: 1, step: 1, required: true, value: String(jobs.filter(j => j.status !== "cancelled").length + 1) }));
      const vulRecepten = async () => {
        const r = await refs();
        if (!w) gebied.input.replaceChildren(h("option", { value: "" }, "Maak een keuze"), ...r.areas.map(a => h("option", { value: a.id }, a.code + " — " + a.name)));
        recept.input.replaceChildren(h("option", { value: "" }, "Maak een keuze"),
          ...r.releases.filter(x => !x.withdrawn && !x.direct_lot && x.measurement_unit_id === o.measurement_unit_id).map(x => h("option", { value: x.id }, `${x.recipe_code} revisie ${x.revision} (vanaf ${datum(x.effective_from)})`)));
      };
      const formBatch = formulier(w ? "Batch toevoegen" : "Batch toevoegen zonder lot", [...(w ? [] : [gebied]), recept, qty, start, eind, volg], () => stuur("POST", "/work-planning/jobs", {
        ...(w ? { work_request_id: w.id } : { production_order_id: o.id, hierarchy_id: waarde(gebied), work_request_id: null }), recipe_release_id: waarde(recept), planned_quantity: waarde(qty), measurement_unit_id: o.measurement_unit_id,
        planned_start: iso(waarde(start)), planned_end: iso(waarde(eind)), sequence: Number(waarde(volg)) }), "Batch gepland");
      formBatch.querySelector("form")!.insertBefore(measured, formBatch.querySelector("form .foutmelding"));
      formBatch.addEventListener("toggle", () => { if ((formBatch as HTMLDetailsElement).open) void vulRecepten(); });
      return formBatch;
    };

    /** D199: lot en opdracht zijn één; geen batches, geen lotnorm en geen indeling. */
    const directLotBlok = (o: Order, w: Request) => h("section", { class: "blok mes-kaart-uitvoering direct-lot" },
      h("h3", {}, `Lot ${lotName(w.code, w.lot_number)} · ${w.hierarchy_code}`, w.status === "cancelled" ? h("span", { class: "label" }, STATUS.cancelled) : ""),
      h("p", { class: "sub" }, "Zonder batches: het recept maakt rechtstreeks een lot. Het lotnummer staat vast."),
      w.jobs.length ? jobTable(o, w.jobs, "Lotnummer") : null);

    /** Lot plannen met een recept dat rechtstreeks een lot maakt (D199). */
    const directLotFormulier = (o: Order, refs: () => Promise<References>, releases: Release[]) => {
      const gebied = keuze("Gebied", []), recept = keuze("Receptrevisie", releases.map(x => ({ id: x.id, label: `${x.recipe_code} revisie ${x.revision} (vanaf ${datum(x.effective_from)})` })));
      const qty = decimaal(`Hoeveelheid van het lot (${readableUnit(o.unit)})`), start = moment("Begin (lokale tijd)"), eind = moment("Eind (lokale tijd)");
      void refs().then(r => gebied.input.append(...r.areas.map(a => h("option", { value: a.id }, a.code + " — " + a.name))));
      return formulier("Lot zonder batches toevoegen", [gebied, recept, qty, start, eind], () => stuur("POST", "/work-planning/direct-lots", {
        production_order_id: o.id, hierarchy_id: waarde(gebied), recipe_release_id: waarde(recept), planned_quantity: waarde(qty), measurement_unit_id: o.measurement_unit_id,
        planned_start: iso(waarde(start)), planned_end: iso(waarde(eind)), description: "" }), "Lot gepland");
    };

    const lotBlok = (o: Order, w: Request, refs: () => Promise<References>) => {
      if (w.production_mode === "direct_lot") return directLotBlok(o, w);
      const formBatch = o.can_manage && o.status === "released" && w.status === "planned" && batchFormulier(o, w, w.jobs, refs);
      const open = w.jobs.filter(j => j.status !== "cancelled").length;
      // Bevinding 17 (D184): een lot zonder open batches apart annuleren, zonder de hele order.
      const cancelLot = o.can_manage && w.status === "planned" && open === 0 && h("div", { class: "knoppen" }, h("button", { class: "knop", onclick: async () => {
        const r = await reden(`Lot ${w.code} annuleren`, "Lot annuleren", false); if (!r) return;
        await handeling(() => stuur("POST", `/work-planning/requests/${w.id}/cancel`, { expected_change_no: w.change_no, reason: r.reden }), `Lot ${w.code} geannuleerd`);
      } }, "Lot annuleren"));
      return h("section", { class: "blok mes-kaart-uitvoering" },
        h("h3", {}, `Lot ${lotName(w.code, w.lot_number)} · ${w.hierarchy_code}`, w.status === "cancelled" ? h("span", { class: "label" }, STATUS.cancelled) : ""),
        !w.lot_number && w.status === "planned" ? h("p", { class: "sub" }, "Nog geen lotnummer: stel de lotnummers van dit product in bij Producten, anders typt de operator een nummer.") : null,
        h("p", { class: "sub" }, `Lotnorm ${w.nominal_batch_count} ${wordFor(w.nominal_batch_count, "batch", "batches")} · gepland ${open}` + (open !== w.nominal_batch_count ? " · afwijking" + (w.deviation_reason ? ": " + w.deviation_reason : " zonder reden") : "")),
        w.jobs.length ? jobTable(o, w.jobs) : h("p", { class: "leeg" }, "Nog geen batches."),
        formBatch, cancelLot,
        o.can_manage && w.status === "planned" && open !== w.nominal_batch_count && (() => {
          const afw = tekst("Reden afwijking aantal batches");
          return formulier("Afwijkingsreden vastleggen", [afw], () => stuur("PATCH", `/work-planning/requests/${w.id}`, { expected_change_no: w.change_no, deviation_reason: waarde(afw), description: w.description }), "Afwijkingsreden opgeslagen");
        })());
    };

    const orderKaart = (o: Order) => {
      let refCache: Promise<References> | null = null;
      const refs = () => refCache ??= haal<References>("/work-planning/references/" + o.product_id);
      const gebied = keuze("Gebied", []), norm = keuze("Lotnorm volgens receptrevisie", []);
      const lotForm = o.can_manage && o.status === "released" && formulier("Lot toevoegen", [gebied, norm], async () => {
        const r = await refs(); const rel = r.releases.find(x => x.id === waarde(norm));
        return stuur("POST", "/work-planning/requests", { production_order_id: o.id, hierarchy_id: waarde(gebied), norm_recipe_release_id: waarde(norm),
          nominal_batch_count: rel?.nominal_batch_count ?? 0, description: "" });
      }, "Lot aangemaakt");
      if (lotForm) lotForm.addEventListener("toggle", async () => {
        if (!(lotForm as HTMLDetailsElement).open) return; const r = await refs();
        gebied.input.replaceChildren(h("option", { value: "" }, "Maak een keuze"), ...r.areas.map(a => h("option", { value: a.id }, a.code + " — " + a.name)));
        norm.input.replaceChildren(h("option", { value: "" }, "Maak een keuze"), ...r.releases.filter(x => !x.withdrawn && x.nominal_batch_count)
          .map(x => h("option", { value: x.id }, `${x.recipe_code} revisie ${x.revision}: ${x.nominal_batch_count} ${wordFor(x.nominal_batch_count, "batch", "batches")}`)));
      });
      const loose = o.jobs.filter(j => !j.work_request_id), elsewhere = o.jobs.filter(j => j.work_request_id);
      const waiting = loose.filter(waitsForLot).length;
      const looseForm = o.can_manage && o.status === "released" && batchFormulier(o, null, loose, refs);
      const looseBlok = (loose.length > 0 || looseForm) && h("section", { class: "blok mes-kaart-uitvoering order-loose" },
        h("h3", {}, "Batches zonder lot"),
        h("p", { class: "sub" }, waiting ? `${waiting} ${waiting === 1 ? "batch is" : "batches zijn"} klaar en ${waiting === 1 ? "wacht" : "wachten"} op een lot.` : "Een lot kies je nu of later, tot het lot is gevormd."),
        loose.length ? jobTable(o, loose) : null, looseForm);
      const elsewhereBlok = elsewhere.length > 0 && h("section", { class: "blok mes-kaart-uitvoering" }, h("h3", {}, "In een lot van een andere order"),
        h("ul", {}, elsewhere.map(j => h("li", {}, `${j.batchnummer ?? j.code} in lot ${lotName(j.work_request_code, j.lot_number)} · ${STATUS[j.status] ?? j.status}`))));
      const lots = o.requests.filter(w => w.status !== "cancelled").length;
      const count = (jobs: Job[]) => jobs.filter(j => j.status !== "cancelled").length;
      const batches = o.requests.reduce((n, w) => n + count(w.jobs.filter(j => !j.direct_lot)), 0) + count(loose);
      const directHost = h("div", {});
      const lotsPanel = h("details", { class: "engineering-details order-lots", open: openOrders.has(o.id),
          ontoggle: (e: Event) => { (e.target as HTMLDetailsElement).open ? openOrders.add(o.id) : openOrders.delete(o.id); } },
        h("summary", {}, lots || batches ? `Lots en batches (${lots} ${lots === 1 ? "lot" : "lots"}, ${batches} ${batches === 1 ? "batch" : "batches"})` : "Lots en batches (nog geen lot)"),
        o.requests.map(w => lotBlok(o, w, refs)), lotForm, directHost, looseBlok, elsewhereBlok);
      // Het formulier voor een lot zonder batches staat er alleen als het product zo'n recept heeft (D199).
      let directAsked = false;
      const askDirect = async () => {
        if (directAsked || !lotForm || !(lotsPanel as HTMLDetailsElement).open) return;
        directAsked = true;
        const usable = (await refs().catch(() => null))?.releases.filter(x => !x.withdrawn && x.measurement_unit_id === o.measurement_unit_id) ?? [];
        const releases = usable.filter(x => x.direct_lot);
        if (!releases.length || !actueel()) return;
        directHost.replaceChildren(directLotFormulier(o, refs, releases));
        // Heeft het product alleen recepten zonder batches, dan is er niets te plannen met batches.
        if (releases.length === usable.length) { lotForm.hidden = true; if (looseBlok && !loose.length) looseBlok.hidden = true; }
      };
      lotsPanel.addEventListener("toggle", () => void askDirect());
      void askDirect();
      const card = h("section", { class: "blok mes-kaart-structuur engineering-kaart order-card" },
        h("div", { class: "kop" }, h("h2", {}, `${o.code} · ${o.product_code}`), h("span", { class: "label" }, STATUS[o.status] ?? o.status)),
        h("p", { class: "sub" }, `${dec(o.requested_quantity)} ${readableUnit(o.unit)} · gereed ${datum(o.due_at)} · prioriteit ${o.priority}` + (o.external_reference ? " · " + o.external_reference : "")),
        o.can_manage && h("div", { class: "knoppen" },
          o.status === "draft" && h("button", { class: "knop knop-hoofd", onclick: () => { openOrders.add(o.id); return handeling(() => stuur("POST", `/work-planning/orders/${o.id}/release`, { expected_change_no: o.change_no }), "Order vrij voor planning"); } }, "Vrijgeven voor planning"),
          ["draft", "released"].includes(o.status) && h("button", { class: "knop", onclick: async () => {
            const r = await reden("Productieorder annuleren", "Annuleren", false); if (!r) return;
            await handeling(() => stuur("POST", `/work-planning/orders/${o.id}/cancel`, { expected_change_no: o.change_no, reason: r.reden }), "Order geannuleerd");
          } }, "Annuleren")),
        lotsPanel);
      // Zoektekst: ordernummer, externe referentie, lot, batch en batchnummer.
      const searchText = [o.code, o.external_reference, ...o.requests.flatMap(w => [w.code, w.lot_number, ...w.jobs.flatMap(j => [j.code, j.batchnummer])]), ...o.jobs.flatMap(j => [j.code, j.batchnummer, j.work_request_code])]
        .filter(Boolean).join(" ").toLocaleLowerCase("nl-NL");
      const nestedText = [...o.requests.flatMap(w => [w.code, w.lot_number]), ...o.requests.flatMap(w => w.jobs.flatMap(j => [j.code, j.batchnummer])), ...o.jobs.flatMap(j => [j.code, j.batchnummer])]
        .filter(Boolean).join(" ").toLocaleLowerCase("nl-NL");
      const hasSelection = o.requests.some(w => w.jobs.some(j => geselecteerd.has(j.id))) || loose.some(j => geselecteerd.has(j.id));
      return { o, card, lotsPanel: lotsPanel as HTMLDetailsElement, searchText, nestedText, hasSelection, waiting };
    };

    // Werkvrijgave: eerst controle (geen wachtwoord), dan bevestigen met één wachtwoord.
    const controle = h("div", { class: "werkvrijgave-controle", "aria-live": "polite" });
    const vrijgaveBlok = h("section", { class: "blok mes-kaart-uitvoering", id: "werkuitgifte-blok" }, h("h2", {}, "Werkuitgifte"),
      h("p", { class: "sub" }, "Kies gepland werk, controleer het en geef het uit. Werkuitgifte is geen start en geen kwaliteitsvrijgave; het batchnummer ontstaat bij de eerste uitgifte."),
      h("button", { class: "knop knop-hoofd", onclick: async () => {
        const ids = [...geselecteerd].filter(id => vrijgeefbaar.has(id));
        const revisie = selectionRevision;
        const checkIsCurrent = () => actueel() && revisie === selectionRevision;
        if (!ids.length) { controle.replaceChildren(); melding("Kies eerst een of meer geplande batches", "info"); return; }
        controle.replaceChildren(h("p", { class: "sub" }, "Selectie controleren…"));
        try {
          const pv = await stuur<Preview>("POST", "/work-planning/release-preview", { job_order_ids: ids });
          if (!checkIsCurrent()) return;
          const ok = pv.items.filter(i => i.releasable && i.may_release !== false).map(i => i.job_order_id);
          // D155: de planner en de productieleiding controleren; vrijgeven doet de ploegleider.
          const all = new Map(ov.orders.flatMap(o => [...o.requests.flatMap(w => w.jobs), ...o.jobs]).map(j => [j.id, j]));
          const late = new Set(ids.filter(id => { const j = all.get(id); return !!j && overdue(j); }));
          const jobName = (id: string, code: string) => { const job = all.get(id), nr = job && issuedNumber(job); return nr ? `${nr} (${code})` : code; };
          const ready = pv.items.filter(i => i.releasable && i.may_release === false).length;
          controle.replaceChildren(h("div", { class: "tabel-kader release-check" }, h("table", { class: "tabel compact" },
            h("thead", {}, h("tr", {}, h("th", { scope: "col" }, "Opdracht"), h("th", { scope: "col" }, "Uitkomst"))),
            h("tbody", {}, pv.items.map(i => h("tr", {}, h("td", {}, jobName(i.job_order_id, i.code)), h("td", {}, late.has(i.job_order_id) ? h("span", { class: "label label-buiten_tolerantie job-note" }, "Geplande tijd is al voorbij") : null, !i.releasable
              ? h("span", { class: "label label-buiten_grens" }, "Niet uitgiftegereed: " + i.blockers.map(bevinding).join("; "))
              : i.may_release === false ? h("span", { class: "label label-ok" }, "Klaar voor uitgifte door de ploegleider")
              : h("span", { class: "label label-ok" }, "Klaar voor uitgifte – bevestiging nodig")))))) ),
            ready && !ok.length ? h("p", { class: "sub" }, "Je kunt deze batches controleren, maar niet zelf uitgeven. De ploegleider geeft het werk uit.")
            : ok.length ? h("button", { class: "knop knop-hoofd", onclick: async () => {
              const r = await vraag(ok.length === 1 ? "Eén batch uitgeven" : `${ok.length} batches uitgeven`, [
                { naam: "spoed", label: "Spoeduitgifte", opties: [["nee", "Nee"], ["ja", "Ja — reden verplicht"]] },
                { naam: "reden", label: "Reden (verplicht bij spoed)", type: "tekstvak", maxLengte: 500, optioneel: true },
                { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], "Werk uitgeven",
                ok.some(id => late.has(id)) ? "Let op: van een of meer batches is de geplande tijd al voorbij. Uitgeven kan; pas zo nodig eerst de tijd aan." : undefined);
              if (!r || !checkIsCurrent()) return;
              try {
                const res = await stuur<{ status: string; items: { outcome: string; batchnummer?: string | null; lotnummer?: string | null }[] }>("POST", "/work-planning/releases", {
                  request_id: crypto.randomUUID(), job_order_ids: ids, expected_released_ids: ok, rush: r.spoed === "ja",
                  reason: r.reden?.trim() || null, valid_until: null, password: r.wachtwoord });
                ids.forEach(id => geselecteerd.delete(id));
                await herlaad("Uitgegeven: " + res.items.filter(i => i.outcome === "released").map(i => i.batchnummer ?? i.lotnummer).join(", "));
              } catch (e) { fout(e); }
            } }, `Bevestig uitgifte van ${ok.length} ${ok.length === 1 ? "batch" : "batches"}`) : h("p", { class: "leeg" }, "Geen van de gekozen batches kan nu worden uitgegeven."));
        } catch (e) { if (checkIsCurrent()) { controle.replaceChildren(); fout(e); } }
      } }, "Gekozen batches controleren"), controle);

    // W46-01-A: product kiezen (onthouden), status en zoeken. Filteren verbergt alleen cards;
    // gekozen batches, open formulieren en de werkvrijgave blijven ongemoeid.
    const cards = ov.orders.map(orderKaart);
    for (const id of geselecteerd) if (!vrijgeefbaar.has(id)) geselecteerd.delete(id);
    const list = h("div", { class: "werkorders" }, cards.map(k => k.card));
    const counter = h("p", { class: "sub", "aria-live": "polite" });
    const emptyNote = h("p", { class: "leeg", hidden: true });
    const naarControle = h("button", { class: "knop knop-hoofd release-shortcut", hidden: true, onclick: () => {
      const knop = vrijgaveBlok.querySelector("button");
      knop?.focus(); knop?.scrollIntoView({ block: "nearest" });
    } }, "Naar controle gekozen batches");
    const applyFilters = () => {
      const search = orderFilter.search.trim().toLocaleLowerCase("nl-NL"), product = gekozenProduct.code;
      let visible = 0;
      for (const k of cards) {
        const status = orderFilter.status === "closed" ? ["closed", "cancelled"].includes(k.o.status)
          : orderFilter.status === "open" ? ["draft", "released"].includes(k.o.status) || k.waiting > 0 : k.o.status === orderFilter.status;
        const show = status && (!product || k.o.product_code === product) && (!search || k.searchText.includes(search));
        k.card.hidden = !show;
        if (show) visible++;
      }
      for (const k of cards) if (!k.card.hidden && ((search && k.nestedText.includes(search)) || k.hasSelection || visible === 1)) k.lotsPanel.open = true;
      const selected = [...geselecteerd].filter(id => vrijgeefbaar.has(id)).length;
      counter.textContent = `${visible} van ${cards.length} ${cards.length === 1 ? "order" : "orders"}` + (product ? ` van ${product}` : "") + (selected ? ` · ${selected} ${selected === 1 ? "batch" : "batches"} gekozen voor uitgifte` : "");
      naarControle.hidden = selected === 0;
      emptyNote.hidden = visible > 0 || cards.length === 0;
      emptyNote.textContent = "Geen orders die passen bij deze selectie." + (product ? " Kies eventueel Alle producten." : "");
    };
    list.addEventListener("change", e => { if ((e.target as HTMLElement).matches("input[type=checkbox]")) applyFilters(); });
    const statusSelect = h("select", { id: "order-status", onchange: async (e: Event) => {
      const previous = orderFilter.status; orderFilter.status = (e.target as HTMLSelectElement).value as StatusFilter;
      if ((previous === "closed") !== (orderFilter.status === "closed")) await werkvrijgave(); else applyFilters();
    } }, STATUS_FILTERS.map(([w, t]) => h("option", { value: w, selected: w === orderFilter.status }, t)));
    const searchField = h("input", { id: "order-search", type: "search", value: orderFilter.search, placeholder: "Ordernummer, referentie, lot of batch", autocomplete: "off",
      oninput: (e: Event) => { orderFilter.search = (e.target as HTMLInputElement).value; applyFilters(); } });
    const filters = h("div", { class: "filters" },
      productKeuze(() => { followProduct(); applyFilters(); }),
      h("label", { for: "order-status", class: "filter" }, "Status", statusSelect),
      h("label", { for: "order-search", class: "filter breed" }, "Zoeken", searchField));
    applyFilters();

    toon(h("div", { class: "kop" }, h("div", {}, h("h1", {}, "Productieorders en werkuitgifte"),
        h("p", { class: "sub" }, "Plan per order de lots en batches, kies middelen en personeel, en geef het werk uit.")),
        h("button", { class: "knop", onclick: werkvrijgave }, "Vernieuwen")),
      nieuweOrder, vrijgaveBlok,
      h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, "Productieorders"), filters, counter,
        cards.length ? list : h("p", { class: "leeg" }, orderFilter.status === "closed" ? "Geen afgesloten of geannuleerde orders binnen je bevoegdheid." : "Geen open productieorders binnen je bevoegdheid."), emptyNote, naarControle));
  } catch (e) {
    if (actueel()) toon(h("p", { class: "foutmelding", role: "alert" }, (e as Error).message), h("button", { class: "knop", onclick: werkvrijgave }, "Opnieuw proberen"));
  }
}

type Requirement = { id: string; code: string; description?: string; qualification_description?: string; required_count: number;
  planned: { id: string; equipment_code?: string; user_name?: string | null }[]; candidates: { id: string; code?: string; name: string }[] };
type Detail = { job: Job; occupancy?: { id: string; planned_start: string; planned_end: string }[]; lot_history?: { from_code: string | null; to_code: string | null; reason: string | null; assigned_at: string; assigned_by_name: string }[]; warnings: string[]; equipment_requirements: Requirement[]; personnel_requirements: Requirement[];
  history: { change_no: number; from_status: string | null; to_status: string; changed_at: string; changed_by_name: string; reason: string | null }[];
  dispatches: { dispatch_no: number; released_at: string; released_by_name: string; rush: boolean; revoked_at: string | null; revoked_by_name: string | null; revoke_reason: string | null }[] };

export async function batchBezetting(id?: string) {
  const mijn = ++generatie, route = vastHouden(), token = sessie.token, hash = location.hash;
  const actueel = () => mijn === generatie && route() && token === sessie.token && hash === location.hash;
  if (!id || !magWerkplanning()) return toon(h("p", { class: "leeg", role: "alert" }, "Geen batch of geen actuele planningsbevoegdheid."));
  toon(h("div", { class: "kop" }, h("h1", {}, "Bezetting")), laden());
  try {
    const [d, cr, calc] = await Promise.all([haal<Detail>("/work-planning/jobs/" + id), haal<ControlRecipe | null>("/work-planning/jobs/" + id + "/control-recipe"),
      haal<Berekeningen>("/work-planning/jobs/" + id + "/control-recipe/calculations")]);
    if (!actueel()) return;
    const j = d.job, open = j.status === "planned";
    const opnieuw = async (t: string) => { melding(t, "ok"); if (actueel()) await batchBezetting(id); };
    const doe = async (fn: () => Promise<unknown>, t: string) => { try { await fn(); await opnieuw(t); } catch (e) { if (actueel()) melding((e as Error).message, "fout"); } };
    const vereiste = (r: Requirement, soort: "equipment" | "personnel") => {
      // Windows-hertest 6.1, bevinding 19: geen voorgekozen "Zonder naam"; personeel zonder naam is een bewuste keuze.
      // Bevinding 20: wie of wat in deze tijd al ander werk heeft, staat er als bezet bij; kiezen mag nog, met een waarschuwing.
      const busy = (id: string) => { const x = d.occupancy?.find(o => o.id === id); return x ? ` (bezet ${formatPeriod(x.planned_start, x.planned_end)})` : ""; };
      const sel = h("select", { "aria-label": "Kies voor " + r.code }, h("option", { value: "" }, "Maak een keuze"),
        soort === "personnel" ? h("option", { value: UNNAMED }, "Zonder naam (later invullen)") : null,
        r.candidates.map(c => h("option", { value: c.id }, (c.code ? c.code + " — " + c.name : c.name) + busy(c.id))));
      return h("tr", {}, h("td", {}, r.code), h("td", {}, r.description ?? r.qualification_description ?? ""), h("td", {}, `${r.planned.length} van ${r.required_count}`),
        h("td", {}, r.planned.map(p => h("span", { class: "assigned" }, p.equipment_code ?? p.user_name ?? "Zonder naam",
          open && h("button", { class: "knop knop-klein", "aria-label": "Verwijderen", title: "Verwijderen", onclick: () => doe(() => stuur("POST", `/work-planning/${soort}-plans/${p.id}/remove`, { expected_change_no: j.change_no }), "Verwijderd") }, "×")))),
        h("td", {}, open && r.planned.length < r.required_count && h("span", {}, sel, h("button", { class: "knop", onclick: () => {
          if (!sel.value) return melding(soort === "equipment" ? "Kies een middel" : "Kies een persoon of \"Zonder naam\"", "info");
          return doe(() => stuur("POST", `/work-planning/jobs/${j.id}/${soort}`, soort === "equipment"
            ? { expected_change_no: j.change_no, requirement_id: r.id, equipment_id: sel.value }
            : { expected_change_no: j.change_no, requirement_id: r.id, user_id: sel.value === UNNAMED ? null : sel.value }), "Opgeslagen");
        } }, "Toevoegen"))));
    };
    const tabel = (koppen: string[], rijen: Node[], leeg = "Geen vereisten in dit recept.") => rijen.length ? h("div", { class: "tabel-kader" }, h("table", { class: "tabel compact" },
      h("thead", {}, h("tr", {}, koppen.map(k => h("th", { scope: "col" }, k)))), h("tbody", {}, rijen))) : h("p", { class: "leeg" }, leeg);
    toon(h("div", { class: "kop" }, h("div", {}, h("h1", {}, `Bezetting ${j.code}`),
        h("p", { class: "sub" }, `${j.direct_lot ? j.lot_number ?? "Nog geen lotnummer" : j.batchnummer ?? "Nog geen batchnummer"} · ${STATUS[j.status] ?? j.status} · ${j.recipe_code} r${j.recipe_revision} · ${formatPeriod(j.planned_start, j.planned_end)}`),
        h("p", { class: "sub" }, `Order ${j.production_order_code} · ${j.work_request_code ? "lot " + lotName(j.work_request_code, j.lot_number) : "nog geen lot"}`)),
        h("a", { class: "knop", href: "#/planning/werkvrijgave" }, "Terug")),
      !open && h("p", { class: "sub" }, "Uitgegeven of gestart werk is bevroren; wijzigen kan alleen via een toegestane route. Intrekking is uitsluitend vóór de start mogelijk."),
      h("section", { class: "blok mes-kaart-uitvoering" }, h("h2", {}, "Waarschuwingen"),
        d.warnings.length ? h("ul", { class: "mes-meldingenlijst" }, d.warnings.map(w => h("li", { class: "mes-waarschuwing" }, bevinding(w)))) : h("p", { class: "leeg" }, "Geen waarschuwingen.")),
      open && (d.equipment_requirements.length || d.personnel_requirements.length) ? h("p", { class: "sub" }, "Toevoegen slaat de keuze direct op; met × haal je hem weer weg.") : null,
      h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, "Middelen"), tabel(["Vereiste", "Omschrijving", "Gepland", "Middelen", "Toevoegen"], d.equipment_requirements.map(r => vereiste(r, "equipment")))),
      h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, "Personeel"), tabel(["Vereiste", "Kwalificatie", "Gepland", "Personen", "Toevoegen"], d.personnel_requirements.map(r => vereiste(r, "personnel")))),
      // D199: een lot zonder batches heeft geen Control Recipe per batch; het bevroren recept hoort bij het lot.
      j.direct_lot ? h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, "Recept van dit lot"),
          h("p", { class: "sub" }, j.lot_status ? "Hoeveelheden en grenzen zijn bij de eerste uitgifte voor dit lot vastgezet." : "Bij de eerste uitgifte worden hoeveelheden en grenzen voor dit lot berekend en vastgezet."),
          j.lot_status && j.lot_number ? h("p", {}, h("a", { href: `#/productie/lot/${encodeURIComponent(j.lot_number)}` }, "Naar het lotpaspoort")) : null)
        : cr ? controlRecipeBlok(cr, tabel) : null,
      j.direct_lot ? null : berekeningBlok(calc, tabel),
      d.lot_history?.length ? h("section", { class: "blok mes-kaart-uitvoering" }, h("h2", {}, "Wissels van lot"),
        tabel(["Moment", "Van lot", "Naar lot", "Door", "Reden"], d.lot_history.map(x => h("tr", {}, h("td", {}, datum(x.assigned_at)), h("td", {}, x.from_code ?? "Geen lot"),
          h("td", {}, x.to_code ?? "Geen lot"), h("td", {}, x.assigned_by_name), h("td", {}, x.reason ?? "—"))))) : null,
      h("section", { class: "blok mes-kaart-uitvoering" }, h("h2", {}, "Historie"),
        tabel(["Moment", "Van", "Naar", "Door", "Reden"], d.history.map(x => h("tr", {}, h("td", {}, datum(x.changed_at)), h("td", {}, x.from_status ? STATUS[x.from_status] ?? x.from_status : "—"),
          h("td", {}, STATUS[x.to_status] ?? x.to_status), h("td", {}, x.changed_by_name), h("td", {}, x.reason ?? "—")))),
        d.dispatches.length ? tabel(["Uitgifte", "Moment", "Door", "Spoed", "Ingetrokken"], d.dispatches.map(x => h("tr", {}, h("td", {}, String(x.dispatch_no)), h("td", {}, datum(x.released_at)),
          h("td", {}, x.released_by_name), h("td", {}, x.rush ? "Ja" : "Nee"), h("td", {}, x.revoked_at ? `${datum(x.revoked_at)} door ${x.revoked_by_name}: ${x.revoke_reason}` : "—")))) : ""));
  } catch (e) {
    if (actueel()) toon(h("p", { class: "foutmelding", role: "alert" }, (e as Error).message), h("a", { class: "knop", href: "#/planning/werkvrijgave" }, "Terug"));
  }
}

// #120.3 (D124/C1, C3): Control Recipe per baseline. Receptwaarden, geen geregistreerde proceswaarden.
const CATEGORIE: Record<string, string> = { target: "Doelwaarde", operating_tolerance: "Bedieningstolerantie", process_limit: "Procesgrens",
  specification_limit: "Specificatiegrens", statistical_control_limit: "Statistische regelgrens" };
const BASELINE: Record<string, string> = { release: "Vrijgavebaseline", start: "Startbaseline", change: "Gecontroleerde wijziging" };
interface CrLimit { category: string; scaling: string; target_value: string | null; lower_value: string | null; upper_value: string | null; source_target: string | null; source_lower: string | null; source_upper: string | null }
interface CrRevision { revision: number; baseline: string; planned_quantity: string; reference_quantity: string; unit: string; created_at: string; created_by_name: string;
  steps: { element_code: string; element_name: string; required: boolean; processtap_code: string | null; processtap_naam: string | null; execution_level?: "batch" | "lot" | null }[];
  parameters: { code: string; name: string; unit: string | null; veld_code: string | null; limits: CrLimit[] }[];
  materials: { code: string; direction: string; scaling: string; source_quantity: string; quantity: string; unit: string }[] }
interface ControlRecipe { control_recipe: { code: string } | null; revisions: CrRevision[] }
function controlRecipeBlok(cr: ControlRecipe, tabel: (koppen: string[], rijen: Node[], leeg?: string) => Node) {
  if (!cr.control_recipe) return h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, "Control Recipe"), h("p", { class: "leeg" }, "Ontstaat bij de werkuitgifte."));
  const waarde = (l: CrLimit) => l.category === "target" ? dec(l.target_value) : `${dec(l.lower_value)} tot ${dec(l.upper_value)}`;
  const bron = (l: CrLimit) => l.category === "target" ? dec(l.source_target) : `${dec(l.source_lower)} tot ${dec(l.source_upper)}`;
  return h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, "Control Recipe " + cr.control_recipe.code),
    cr.revisions.map(r => h("details", { class: "engineering-details", open: r === cr.revisions[cr.revisions.length - 1] },
      h("summary", {}, `Revisie ${r.revision} · ${BASELINE[r.baseline] ?? r.baseline} · ${dec(r.planned_quantity)} ${readableUnit(r.unit)} (referentie ${dec(r.reference_quantity)} ${readableUnit(r.unit)}) · ${r.created_by_name} ${datum(r.created_at)}`),
      tabel(["Receptfase", "Processtap", "Per", "Verplicht"], r.steps.map(s => h("tr", {}, h("td", {}, `${s.element_code} — ${s.element_name}`), h("td", {}, s.processtap_code ? `${s.processtap_code} ${s.processtap_naam}` : "Niet gekoppeld"),
        h("td", {}, s.execution_level === "lot" ? h("span", { class: "label" }, "Lot") : s.execution_level === "batch" ? "Batch" : "—"), h("td", {}, s.required ? "Ja" : "Nee"))), "Geen receptfasen."),
      tabel(["Parameter", "Invoerveld", "Voorwaarde", "Waarde", "Bron in recept", "Omrekening"], r.parameters.flatMap(p => p.limits.map(l => h("tr", {}, h("td", {}, `${p.code} — ${p.name}`),
        h("td", {}, p.veld_code ?? "—"), h("td", {}, CATEGORIE[l.category] ?? l.category), h("td", {}, waarde(l) + (p.unit ? " " + readableUnit(p.unit) : "")), h("td", {}, bron(l)), h("td", {}, OMREKENING[l.scaling] ?? l.scaling)))), "Geen procesparameters in dit recept."),
      tabel(["Materiaal", "Richting", "Gepland", "Bron in recept", "Omrekening"], r.materials.map(m => h("tr", {}, h("td", {}, m.code), h("td", {}, m.direction === "output" ? "Uit" : "In"),
        h("td", {}, `${dec(m.quantity)} ${readableUnit(m.unit)}`), h("td", {}, `${dec(m.source_quantity)} ${readableUnit(m.unit)}`), h("td", {}, OMREKENING[m.scaling] ?? m.scaling))), "Geen materialen in dit recept."))));
}

// #142 (D127): herleiding van berekende waarden; vóór de vrijgave een proefberekening met uitkomst of reden.
const UNNAMED = "__zonder_naam__";
const OMREKENING: Record<string, string> = { fixed: "Vast", linear: "Lineair", rule: "Berekend (regel)" };
interface Invoer { code: string; source_kind: string; source_value: string; unit: string; si_value: string; parameter_code?: string; equipment_code?: string;
  material_requirement_code?: string; property_kind?: string; property_revision?: number; conditions?: string; capability_revision?: number }
interface Resultaat { rule_code: string; target_kind: string; target_code: string; value?: string; result?: string; unrounded: string; output_unit: string; inputs: Invoer[]; revision?: number }
interface Berekeningen { preview: { ok: boolean; error?: string; results?: Resultaat[] } | null; calculations: Resultaat[] }
const BRON: Record<string, string> = { batch_quantity: "Batchhoeveelheid", constant: "Constante", parameter: "Doelwaarde", equipment_property: "Middel", material_property: "Materiaal" };
function invoerTekst(i: Invoer) {
  const extra = i.parameter_code ?? (i.equipment_code ? `${i.equipment_code} r${i.capability_revision}` : i.material_requirement_code
    ? `${i.material_requirement_code} ${i.property_kind === "density" ? "dichtheid" : "molmassa"} r${i.property_revision}, ${i.conditions}` : "");
  return `${i.code}: ${BRON[i.source_kind] ?? i.source_kind}${extra ? " (" + extra + ")" : ""} ${dec(i.source_value)} ${readableUnit(i.unit)}`;
}
function berekeningBlok(b: Berekeningen, tabel: (koppen: string[], rijen: Node[]) => Node) {
  const rijen = (xs: Resultaat[]) => xs.map(x => h("tr", {}, ...(x.revision !== undefined ? [h("td", {}, String(x.revision))] : []), h("td", {}, x.rule_code),
    h("td", {}, (x.target_kind === "material_requirement" ? "Materiaal " : "Doelwaarde ") + x.target_code), h("td", {}, distinctCalculationInputs(x.inputs).map(invoerTekst).join(" · ")),
    h("td", {}, `${dec(x.result ?? x.value)} ${readableUnit(x.output_unit)}`), h("td", { class: "sub" }, dec(x.unrounded))));
  if (!b.preview && !b.calculations.length) return null;
  return h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, "Berekeningen"),
    h("p", { class: "sub" }, "De uitkomst wordt bij de werkuitgifte vastgelegd en daarna niet meer opnieuw berekend."),
    h("details", { class: "technical-details" }, h("summary", {}, "Hoe wordt er gerekend?"),
      h("p", { class: "sub" }, "In SI-eenheden, afgerond op 6 decimalen (de helft naar boven, weg van nul). De kolom Onafgerond toont de exacte waarde vóór afronding.")),
    b.preview ? (b.preview.ok ? tabel(["Regel", "Uitkomst voor", "Invoer", "Proefuitkomst", "Onafgerond"], rijen(b.preview.results ?? []))
      : h("p", { class: "foutmelding", role: "alert" }, "Proefberekening lukt niet: " + b.preview.error)) : "",
    b.calculations.length ? tabel(["Revisie", "Regel", "Uitkomst voor", "Invoer", "Uitkomst", "Onafgerond"], rijen(b.calculations)) : "");
}

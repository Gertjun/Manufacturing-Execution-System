import { disclosure, formatDateTime, h, toon, vastHouden, melding, vraag, laden } from "../../../gedeeld/ui";
import { haal, stuur } from "../basis";
import { kort, kop, tabel } from "../kwaliteit/schermen";
import type { WorkContext } from "../../../gedeeld/work-context";
import { WORK_STATE, lotHoldButton, lotProgress, type DirectLot } from "./direct-lot";
import { reworkText, type Rework } from "../../../gedeeld/rework";

// #121 (D128): uitvoeringsstatus per batch met Control Recipe (ISA-88: klaar voor start, actief, vastgehouden,
// voltooid, afgebroken) en vasthouden door de ploegleider. Vasthouden staat los van de kwaliteitsbeoordeling:
// geen nieuwe stap tot vrijgeven, lopende stappen mogen worden afgerond. Regels in de database;
// docs/mes/CONTROL-RECIPE-EXECUTION.md §19.

interface Vasthouden { id: string; reason: string; held_at: string; held_by_name: string;
  release_reason?: string | null; released_at?: string | null; released_by_name?: string | null }
interface Fase { element_code: string; element_name: string; required: boolean; processtap_code: string | null; processtap_naam: string | null;
  progress_state?: string | null; status: "open" | "running" | "done" | "not_bound"; blocked_equipment: string[] | null; execution_level?: string | null; last_attempt?: number | null;
  started_at?: string; completed_at?: string | null; performed_by?: string }
interface Uitvoering { batch_id: string; batchnummer: string; batch_status: string; job_order_code: string; job_status: string;
  control_recipe_code: string; revision: number; state: string; hold: Vasthouden | null; holds: Vasthouden[]; phases: Fase[]; may_hold: boolean; work_context?: WorkContext; rework?: Rework | null }

const tijd = (t: string | null | undefined) => formatDateTime(t);
const FASE: Record<Fase["status"], string> = { open: "Nog te doen", running: "Bezig", done: "Afgerond", not_bound: "Niet gekoppeld" };

const PROGRESS: Record<string, string> = { unresolved: "Uitvoeringsbewijs onduidelijk", not_completed: "Niet voltooid",
  quality_blocked: "Geblokkeerd door keuring", rework_invalidated: "Opnieuw vereist na herbewerking" };

/** Wat de ploegleider ziet: een batch in beoordeling loopt niet door, ook al is het werk uitgegeven (punt 31). */
const displayState = (b: Uitvoering) => (b.batch_status === "in_beoordeling" && b.state === "running" ? "review" : b.state);
const stateLabel = (state: string) => h("span", { class: `label label-uitvoering-${state}` }, WORK_STATE[state] ?? state);
const phaseName = (f: Fase) => f.processtap_naam ?? f.element_name;
/** De code van de receptfase alleen als die iets toevoegt aan de naam van de stap. */
const phaseCode = (f: Fase) => (f.element_code === f.processtap_code ? "" : ` (${f.element_code})`);
function currentWork(b: Uitvoering): string {
  const running = b.phases.filter(f => f.status === "running");
  if (running.length) return `Bezig met ${running.map(phaseName).join(", ")}`;
  const next = b.phases.find(f => f.status === "open" && f.required);
  return next ? `Hierna: ${phaseName(next)}` : "Alle verplichte stappen afgerond";
}
const progress = (done: number, total: number) => h("span", { class: "getal-inline" }, `${done} van ${total}`);
const doneCount = (b: Uitvoering) => b.phases.filter(f => f.status === "done").length;
const STATE_ORDER = ["held", "review", "rework", "running", "ready"];
const byState = (a: string, b: string) => (STATE_ORDER.indexOf(a) + 9) % 9 - (STATE_ORDER.indexOf(b) + 9) % 9;

// Zonder nummer: één regel per batch of lot. Met een batchnummer (D157, doorklik vanaf het invoerscherm): die batch met alle stappen.
export async function batchuitvoering(batchnummer?: string): Promise<void> {
  const actueel = vastHouden();
  const heading = kop(batchnummer ?? "Batchuitvoering");
  toon(heading, laden());
  try {
    const [lijst, lots] = await Promise.all([haal<Uitvoering[]>("/control-recipe-changes/execution"),
      batchnummer ? Promise.resolve([] as DirectLot[]) : haal<DirectLot[]>("/control-recipe-changes/lot-execution").catch(() => [] as DirectLot[])]);
    if (!actueel()) return;
    const opnieuw = () => actueel() ? batchuitvoering(batchnummer) : undefined;
    const fout = (e: unknown) => { if (actueel()) melding((e as Error).message, "fout"); };

    const vasthouden = async (b: Uitvoering) => {
      const r = await vraag(`${b.batchnummer} vasthouden`, [
        { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000 },
        { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], "Vasthouden",
        "Er start geen nieuwe stap tot je vrijgeeft. Een stap die al loopt, mag worden afgerond. Dit is geen kwaliteitsbeoordeling.");
      if (!r) return;
      try {
        await stuur("POST", "/control-recipe-changes/holds", { id: crypto.randomUUID(), batch_id: b.batch_id, reason: r.reden, password: r.wachtwoord });
        melding(`${b.batchnummer} wordt vastgehouden`, "ok");
        await opnieuw();
      } catch (e) { fout(e); }
    };
    const vrijgeven = async (b: Uitvoering) => {
      if (!b.hold) return;
      const r = await vraag(`${b.batchnummer} vrijgeven`, [
        { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000 },
        { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], "Vrijgeven",
        `Vastgehouden door ${b.hold.held_by_name}: ${b.hold.reason}`);
      if (!r) return;
      try {
        await stuur("POST", `/control-recipe-changes/holds/${b.hold.id}/release`, { request_id: crypto.randomUUID(), reason: r.reden, password: r.wachtwoord });
        melding(`${b.batchnummer} vrijgegeven; de volgende stap kan starten`, "ok");
        await opnieuw();
      } catch (e) { fout(e); }
    };

    const action = (b: Uitvoering) => !b.may_hold ? null
      : b.state === "held" ? h("button", { class: "knop knop-hoofd", onclick: () => vrijgeven(b) }, "Vrijgeven")
      : b.state === "running" || b.state === "rework" ? h("button", { class: "knop", onclick: () => vasthouden(b) }, "Vasthouden") : null;
    /** Waarom het werk niet gewoon doorloopt: vasthouden en herbewerking, met reden en persoon. */
    const reasons = (b: Uitvoering) => [
      b.hold ? h("p", { class: "attention-text" }, `Vastgehouden door ${b.hold.held_by_name} op ${tijd(b.hold.held_at)}: ${b.hold.reason}`) : null,
      // #181 (D176): een batch met een open herbewerking is niet voltooid, ook niet na een eerder kwaliteitsbesluit.
      b.rework ? h("p", { class: "attention-text" }, reworkText(b.rework)) : null,
      displayState(b) === "review" ? h("p", { class: "attention-text" }, "Kwaliteit beoordeelt deze batch. Tot het besluit start er geen nieuwe stap.") : null];

    if (batchnummer) {
      const b = lijst.find(x => x.batchnummer === batchnummer);
      const back = h("p", { class: "terug" }, h("a", { href: "#/productie/uitvoering" }, "Batchuitvoering"));
      if (!b) { toon(back, heading, h("p", { class: "leeg" }, `Batch ${batchnummer} loopt niet (meer), of je mag haar niet zien.`)); return; }
      const c = b.work_context, notes = reasons(b).filter(Boolean), earlier = b.holds.filter(x => x.released_at);
      const showEquipment = b.phases.some(f => f.blocked_equipment?.length), showOptional = b.phases.some(f => !f.required);
      toon(back, h("div", { class: "batchuitvoering", "data-batch": b.batchnummer },
        kop(`${b.batchnummer}${c?.product_name ? ` · ${c.product_name}` : ""}`,
          h("span", { class: "fact-line" }, stateLabel(displayState(b)), h("span", {}, `${doneCount(b)} van ${b.phases.length} stappen afgerond`),
            c?.order ? h("span", {}, `Order ${c.order}`) : null, c?.lot ? h("span", {}, `Lot ${c.lot}`) : null),
          h("a", { class: "knop", href: `#/productie/batch/${b.batchnummer}` }, "Metingen en besluiten"), action(b)),
        notes.length ? h("section", { class: "blok" }, notes) : null,
        h("section", { class: "blok" }, h("h2", {}, "Stappen"),
          tabel(["Stap", ...(showOptional ? ["Verplicht"] : []), "Stand", "Gestart", "Afgerond", "Door", ...(showEquipment ? ["Middel"] : [])], b.phases.map(f => [
            h("span", {}, h("strong", {}, phaseName(f)), phaseCode(f)), ...(showOptional ? [f.required ? "Ja" : "Nee"] : []),
            h("span", {}, (f.progress_state ? PROGRESS[f.progress_state] : undefined) ?? FASE[f.status] ?? f.status, f.last_attempt && f.last_attempt > 1 ? `, ${f.last_attempt}e keer` : ""),
            kort(f.started_at ?? null), kort(f.completed_at ?? null), f.performed_by ?? "",
            ...(showEquipment ? [f.blocked_equipment?.length ? h("span", { class: "label label-buiten_grens" }, `Geblokkeerd: ${f.blocked_equipment.join(", ")}`) : ""] : [])]), "compact")),
        h("section", { class: "blok" },
          earlier.length ? disclosure(`Eerder vastgehouden (${earlier.length})`, h("ul", {}, earlier.map(x => h("li", {},
            `${tijd(x.held_at)} door ${x.held_by_name}: ${x.reason}. Vrijgegeven op ${tijd(x.released_at)} door ${x.released_by_name ?? ""}: ${x.release_reason ?? ""}`)))) : null,
          disclosure("Technische gegevens", h("p", {}, `Recept ${c?.recipe ?? "onbekend"} revisie ${c?.recipe_revision ?? "onbekend"} · opdracht ${b.job_order_code} · Control Recipe ${b.control_recipe_code} revisie ${b.revision}`)))));
      return;
    }

    interface Row { number: string; attribute: "batch" | "lot"; state: string; cells: (Node | string | null)[] }
    const rows: Row[] = [
      ...lijst.map((b): Row => ({ number: b.batchnummer, attribute: "batch", state: displayState(b), cells: [
        h("a", { class: "sterk", href: `#/productie/uitvoering/${b.batchnummer}` }, b.batchnummer), b.work_context?.product_name ?? "", b.work_context?.order ?? "",
        stateLabel(displayState(b)), h("div", {}, h("p", { class: "current-work" }, currentWork(b)), reasons(b)), progress(doneCount(b), b.phases.length), action(b)] })),
      // D199: lots die zonder batches worden gemaakt, met dezelfde handeling voor de ploegleider.
      ...lots.map((l): Row => ({ number: l.lot_number, attribute: "lot", state: l.state, cells: [
        h("span", {}, h("a", { class: "sterk", href: `#/productie/lot/${encodeURIComponent(l.lot_number)}` }, l.lot_number), h("span", { class: "sub sub-line" }, "Lot zonder batches")),
        l.recipe_name, l.production_order_code, stateLabel(l.state),
        h("div", {}, h("p", { class: "current-work" }, lotProgress(l).text), l.hold ? h("p", { class: "attention-text" }, `Vastgehouden door ${l.hold.held_by} op ${tijd(l.hold.held_at)}: ${l.hold.reason}`) : null),
        progress(lotProgress(l).done, lotProgress(l).total), lotHoldButton(l, () => opnieuw(), actueel)] })),
    ].sort((a, b) => byState(a.state, b.state) || a.number.localeCompare(b.number, "nl", { numeric: true }));
    const count = (state: string) => rows.filter(r => r.state === state).length;
    const states = STATE_ORDER.filter(count);
    const stateFilter = h("select", { id: "work-state" }, h("option", { value: "" }, `Alles (${rows.length})`), states.map(t => h("option", { value: t }, `${WORK_STATE[t]} (${count(t)})`)));
    const list = h("div", {});
    const render = () => {
      const shown = rows.filter(r => !stateFilter.value || r.state === stateFilter.value);
      const table = tabel(["Batch of lot", "Product", "Order", "Stand", "Nu", "Stappen klaar", ""], shown.map(r => r.cells), "work-table");
      table.querySelectorAll<HTMLElement>("tbody tr").forEach((tr, i) => { tr.dataset[shown[i].attribute] = shown[i].number; });
      list.replaceChildren(table);
    };
    stateFilter.addEventListener("change", render);
    toon(kop("Batchuitvoering", "Al het uitgegeven werk. Wat aandacht vraagt, staat bovenaan.", rows.length ? h("label", { class: "filter", for: "work-state" }, "Toon", stateFilter) : null),
      rows.length ? list : h("p", { class: "leeg" }, "Er is geen uitgegeven of lopend werk dat je mag zien."));
    if (rows.length) render();
  } catch (e) {
    if (actueel()) toon(heading, h("p", { class: "foutmelding", role: "alert" }, (e as Error).message));
  }
}

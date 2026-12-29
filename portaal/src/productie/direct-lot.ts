import { formatDateTime, h, melding, vraag } from "../../../gedeeld/ui";
import { formatExactDecimal as dec, readableUnit } from "../../../gedeeld/notatie";
import { stuur } from "../basis";

// D199 (K7): een lot dat zonder batches is gemaakt: recept, uitgifte, stappen en vasthouden. Gebruikt in Batchuitvoering en het lotpaspoort.
export interface DirectLot {
  lot_number: string; lot_status: string; state: string; work_request_code: string; job_order_code: string; production_order_code: string; external_reference: string | null;
  area_code: string; planned_quantity: string; unit: string; recipe_code: string; recipe_revision: number; recipe_name: string; may_hold: boolean;
  hold: { id: string; reason: string; held_at: string; held_by: string } | null;
  dispatches: { dispatch_no: number; released_at: string; released_by: string; revoked_at: string | null; revoke_reason: string | null }[] | null;
  steps: { position: number; step_code: string; step_name: string; element_code: string; element_name: string; state: string; attempt_no: number | null }[] | null;
}
/** Eén woord per stand, voor batches en lots op elk scherm (punten 16 en 31). */
export const WORK_STATE: Record<string, string> = { ready: "Klaar om te starten", running: "Loopt", held: "Vastgehouden door de ploegleider", review: "In beoordeling bij Kwaliteit",
  rework: "Herbewerking open", complete: "Voltooid", aborted: "Geblokkeerd door Kwaliteit", cancelled: "Vervallen", not_released: "Niet uitgegeven" };
const STEP_STATE: Record<string, string> = { todo: "Nog te doen", open: "Bezig", quality: "Wacht op Kwaliteit", done: "Afgerond" };
type Table = (headings: string[], rows: (Node | string | null)[][], cls?: string) => Node;

/** Vasthouden of vrijgeven door de ploegleider, met reden en wachtwoord. De server toetst opnieuw. */
export function lotHoldButton(lot: DirectLot, refresh: () => unknown, active: () => boolean): Node | null {
  const held = lot.hold;
  if (!lot.may_hold || !held && !["running", "rework"].includes(lot.state)) return null;
  return h("button", { class: held ? "knop knop-hoofd" : "knop", onclick: async () => {
    const r = await vraag(`${lot.lot_number} ${held ? "vrijgeven" : "vasthouden"}`, [
      { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000 },
      { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], held ? "Vrijgeven" : "Vasthouden",
      held ? `Vastgehouden door ${held.held_by}: ${held.reason}`
        : "Er start geen nieuwe stap tot je vrijgeeft. Een stap die al loopt, mag worden afgerond. Dit is geen kwaliteitsbeoordeling.");
    if (!r) return;
    try {
      await stuur("POST", held ? `/control-recipe-changes/lot-holds/${held.id}/release` : "/control-recipe-changes/lot-holds",
        { id: crypto.randomUUID(), ...(held ? {} : { lot_number: lot.lot_number }), reason: r.reden, password: r.wachtwoord });
      melding(held ? `${lot.lot_number} vrijgegeven; de volgende stap kan starten` : `${lot.lot_number} wordt vastgehouden`, "ok");
      if (active()) await refresh();
    } catch (e) { melding((e as Error).message, "fout"); }
  } }, held ? "Vrijgeven" : "Vasthouden");
}

export const lotSource = (lot: DirectLot) => `Order ${lot.production_order_code} · opdracht ${lot.job_order_code} · recept ${lot.recipe_code} revisie ${lot.recipe_revision} · ${dec(lot.planned_quantity)} ${readableUnit(lot.unit)}`;
export const lotHoldText = (lot: DirectLot) => lot.hold ? h("p", { class: "waarschuwing" }, `Vastgehouden door ${lot.hold.held_by} op ${formatDateTime(lot.hold.held_at)}: ${lot.hold.reason}`) : null;
export const lotSteps = (lot: DirectLot, table: Table) => table(["Stap", "Stand", "Keer uitgevoerd"], (lot.steps ?? []).map(s => [
  `${s.step_name}${s.element_code === s.step_code ? "" : ` (${s.element_code})`}`, STEP_STATE[s.state] ?? s.state, s.attempt_no ? String(s.attempt_no) : "–"]), "compact");
export const lotDispatches = (lot: DirectLot, table: Table) => table(["Uitgifte", "Moment", "Door", "Ingetrokken"], (lot.dispatches ?? []).map(d => [
  String(d.dispatch_no), formatDateTime(d.released_at), d.released_by, d.revoked_at ? `${formatDateTime(d.revoked_at)}: ${d.revoke_reason ?? ""}` : "–"]), "compact");

export function lotProgress(lot: DirectLot) {
  const steps = lot.steps ?? [], busy = steps.find(s => s.state === "open" || s.state === "quality"), next = steps.find(s => s.state === "todo");
  return { done: steps.filter(s => s.state === "done").length, total: steps.length,
    text: busy ? (busy.state === "quality" ? `${busy.step_name} wacht op Kwaliteit` : `Bezig met ${busy.step_name}`) : next ? `Hierna: ${next.step_name}` : "Alle stappen afgerond" };
}

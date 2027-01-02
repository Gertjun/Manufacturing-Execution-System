// Gedeeld door de schermen van Maintenance (D209): invoervelden, bewaking van het scherm en de woorden voor de technische status.
import { formDialog, h, melding, toon, vastHouden, type FormField } from "../../../gedeeld/ui";
import { sessie } from "../basis";
import { kop } from "../kwaliteit/schermen";

export interface Item { id: string; code: string; name: string }
export type Status = "unknown" | "blocked" | "available";
export const STATUS: Record<Status, string> = { unknown: "Onbekend", blocked: "Geblokkeerd", available: "Beschikbaar" };
export const statusTag = (s: Status) => h("span", { class: `label ${s === "blocked" ? "label-buiten_grens" : s === "unknown" ? "label-buiten_tolerantie" : ""}` }, STATUS[s]);
export interface Downtime { id: string; equipment_id: string; equipment_code: string; equipment_name: string; step_code: string; step_name: string; reason_code: string; reason_name: string; category: string; note: string | null; started_at: string; workstation: string | null; operator: string | null }

export const text = (label: string, value = "", max = 250, hint?: string): FormField => ({ label, hint, input: h("input", { type: "text", required: true, maxlength: max, value, autocomplete: "off" }) });
export const select = (label: string, options: { id: string; label: string }[], hint?: string): FormField =>
  ({ label, hint, input: h("select", { required: true }, h("option", { value: "" }, "Maak een keuze"), options.map((o) => h("option", { value: o.id }, o.label))) });
export const options = (items: Item[]) => items.map((x) => ({ id: x.id, label: `${x.code} — ${x.name}` }));
export const value = (f: FormField) => f.input.value.trim();
export const byCode = <T extends { code: string }>(items: T[]) => [...items].sort((a, b) => a.code.localeCompare(b.code, "nl", { numeric: true }));
export const cardLink = (x: { id: string; code: string }) => h("a", { class: "sterk", href: `#/maintenance/middelkaart/${x.id}` }, x.code);

let generation = 0;
/** Geeft false zodra iemand anders is ingelogd, een ander scherm is geopend of dit scherm opnieuw is opgehaald. */
export function guard(): () => boolean {
  const mine = ++generation, route = vastHouden(), token = sessie.token, hash = location.hash;
  return () => mine === generation && route() && token === sessie.token && hash === location.hash;
}
/** Venster met formulier; na opslaan een korte melding en een vers scherm. */
export async function edit(title: string, fields: FormField[], save: () => Promise<unknown>, current: () => boolean, refresh: () => Promise<void>, extra: { button?: string; explain?: string } = {}) {
  const saved = await formDialog(title, fields, extra.button ?? "Opslaan", async () => {
    if (!current()) throw new Error("Dit scherm is intussen veranderd. Sluit dit venster en probeer het opnieuw.");
    try { await save(); } catch (e) { throw /^Bestaat al/.test((e as Error).message) ? new Error("Dit bestaat al. Controleer de code of je keuze.") : e; }
  }, extra.explain);
  if (saved && current()) { melding("Opgeslagen", "ok"); await refresh(); }
}
export const refused = (title: string, message: string) => toon(kop(title), h("p", { class: "leeg", role: "alert" }, message));
export const failed = (title: string, e: unknown, retry: () => unknown) =>
  toon(kop(title), h("p", { class: "foutmelding", role: "alert" }, (e as Error).message), h("button", { class: "knop", onclick: retry }, "Opnieuw proberen"));
export const section = (title: string, action: Node | null | false, ...nodes: (Node | null | false)[]) =>
  h("section", { class: "blok" }, h("div", { class: "kop" }, h("h2", {}, title), action ? h("div", { class: "knoppen-klein" }, action) : null), nodes);

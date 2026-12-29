// Afwijkingen (D193, #158, D207): alle metingen buiten de grens of de tolerantie, met waar ze zijn gemeten en wat ermee is gedaan.
import { isBatchNumber } from "../../../gedeeld/nummers";
import { h, laden, toon, vastHouden } from "../../../gedeeld/ui";
import type { Stap } from "../../../gedeeld/types";
import { toonGetal } from "../../../gedeeld/markering";
import { haal, periode, qs } from "../basis";
import type { ExportCell } from "../excel";
import { controlChartLink } from "./control-charts";
import { fieldText, measuredValue, measurementExport, recordedAt, recordedBy, type MeasurementRow } from "./measurements";
import { afgekapt, fout, kop, kort, label, periodeKeuze, tabel } from "./schermen";

export interface Deviation extends MeasurementRow { lotnummer: string | null; ingevoerd_op: string; product?: string | null; product_name?: string | null; purpose?: string; registration_id?: string;
  recipe?: { code: string; revision: number } | null; notes?: { id: string; note: string; written_by: string; written_at: string; current: boolean }[]; correction_open?: boolean;
  inspection?: { status: string; decided_by: string | null; decided_at: string | null } | null; subject_status?: string | null }
/** D193 (95): hoe ver de beoordeling van de meting is. */
function deviationState(r: Deviation): string {
  if (r.correction_open) return "Tikfout gemeld, wacht op beoordeling";
  if (r.subject_status === "in_beoordeling") return "Batch in beoordeling";
  if (r.inspection) {
    const by = r.inspection.decided_by ? ` door ${r.inspection.decided_by}` : "";
    return ({ open: "Wacht op besluit", vrijgegeven: `Stap vrijgegeven${by}`, afgekeurd: `Afgekeurd${by}`, herbewerken: `Herbewerken${by}` } as Record<string, string>)[r.inspection.status] ?? r.inspection.status;
  }
  return r.subject_status === "afgekeurd" ? "Batch afgekeurd" : r.subject_status === "geblokkeerd" ? "Lot geblokkeerd" : "Geen keuring in deze stap";
}
const deviationNotes = (r: Deviation) => (r.notes ?? []).map((n) => `${n.note} (${n.written_by}, ${kort(n.written_at)}${n.current ? "" : "; bij de vorige waarde"})`).join("; ");
let filterStep = "", filterKind = "", filterPurpose = "";

export async function deviationsPage() {
  const isCurrent = vastHouden();
  toon(kop("Afwijkingen"), laden());
  let rows: Deviation[], steps: Stap[];
  const query = { ...periode.bereik(), stapcode: filterStep, markering: filterKind, purpose: filterPurpose };
  try {
    [rows, steps] = await Promise.all([
      haal<Deviation[]>(`/analyse/afwijkingen${qs(query)}`),
      haal<Stap[]>("/config/stappen"),
    ]);
  } catch (e) { return fout(e); }
  if (!isCurrent()) return;
  const choice = (id: string, name: string, value: string, options: [string, string][], set: (v: string) => void) =>
    h("label", { for: id, class: "filter" }, name, h("select", { id, onchange: (e: Event) => { set((e.target as HTMLSelectElement).value); void deviationsPage(); } },
      options.map(([v, text]) => h("option", { value: v, selected: v === value }, text))));
  toon(
    kop("Afwijkingen", `${rows.length} ${rows.length === 1 ? "meting" : "metingen"}, nieuwste eerst`, h("div", { class: "filter-groep" },
      choice("f-purpose", "Metingen van", filterPurpose, [["", "Alles"], ["process", "Proces"], ["product", "Product"]], (v) => { filterPurpose = v; }),
      choice("f-stap", "Stap", filterStep, [["", "Alle stappen"], ...steps.map((s) => [s.code, s.naam] as [string, string])], (v) => { filterStep = v; }),
      choice("f-soort", "Buiten", filterKind, [["", "Grens of tolerantie"], ["buiten_grens", "Grens"], ["buiten_tolerantie", "Tolerantie"]], (v) => { filterKind = v; }),
      periodeKeuze(deviationsPage))),
    afgekapt(rows.length, 500, "afwijkende metingen"),
    rows.length
      ? deviationTable(rows, [["Scherm", "Afwijkingen"], ["Van (inclusief)", query.van ?? "Geen ondergrens"], ["Tot (exclusief)", "Geen bovengrens"], ["Product", query.product ?? "Alle producten"], ["Metingen van", query.purpose === "process" ? "Proces" : query.purpose === "product" ? "Product" : "Alles"], ["Stap", query.stapcode || "Alle stappen"], ["Resultaat", query.markering || "Beide"], ["Limiet", 500]])
      : h("p", { class: "leeg goed" }, "Geen afwijkingen met deze filters."),
  );
}

/** Tabel met afwijkende metingen (scherm Afwijkingen en de lijst in het overzicht). Bijzaken staan onder de hoofdzaak in dezelfde cel. */
export function deviationTable(rows: Deviation[], context: [string, ExportCell][]) {
  const sub = (...x: (Node | string | null)[]) => h("span", { class: "sub sub-line" }, ...x);
  const link = (number: string) => h("a", { href: `#/kwaliteit/${isBatchNumber(number) ? "batch" : "lotpaspoort"}/${number}`, class: "sterk" }, number);
  const limit = (n: number | null, r: Deviation) => h("span", { class: "getal" }, n === null ? "" : toonGetal(n, r.decimalen));
  return tabel(["Wanneer", "Batch of lot", "Product", "Meting", "Ondergrens", "Gemeten", "Bovengrens", "Buiten", "Wat is ermee gedaan", "Wie"],
    rows.map((r) => [
      kort(r.original_recorded_at ?? r.ingevoerd_op),
      h("span", {}, link(r.batch_of_lot), r.lotnummer && r.lotnummer !== r.batch_of_lot ? sub("In lot ", link(r.lotnummer)) : null),
      h("span", {}, r.product_name ?? r.product ?? "", r.recipe ? sub(`${r.recipe.code} revisie ${r.recipe.revision}`) : null),
      // 139: de meting heet altijd hetzelfde, zodat een filter op de stap ook de tweede keer vindt.
      // 129: de meting zelf is de weg naar de regelkaart, dus altijd in beeld.
      controlChartLink({ field: r.veld, product: r.product, registration: r.registration_id, purpose: r.purpose }, fieldText(r)) || fieldText(r), limit(r.grens_min, r), measuredValue(r), limit(r.grens_max, r), label(r.markering),
      h("span", {}, deviationState(r), r.poging > 1 ? sub(`Stap voor de ${r.poging}e keer gedaan`) : null, deviationNotes(r) ? sub(`Toelichting: ${deviationNotes(r)}`) : null),
      h("span", {}, recordedBy(r.original_recorded_by) + (r.nageleverd ? " (van papier)" : ""), r.gecorrigeerd ? sub(`Gecorrigeerd door ${recordedBy(r.effective_recorded_by)}, ${recordedAt(r.effective_recorded_at)}`) : null),
    ]), "compact deviations", measurementExport(rows, "Afwijkingen - " + String(context.find(([key]) => key === "Product")?.[1] ?? "Alle producten"), context, undefined,
      { headers: ["Recept", "Receptrevisie", "Stand", "Toelichting"], cells: (i) => [rows[i].recipe?.code ?? null, rows[i].recipe?.revision ?? null, deviationState(rows[i]), deviationNotes(rows[i]) || null] }));
}

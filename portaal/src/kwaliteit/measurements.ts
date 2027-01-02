// Metingen als bewijs: tabel met eigen kolommen voor de grenzen, de geschiedenis van één meting en de export (#56, D195, D207).
import { isBatchNumber } from "../../../gedeeld/nummers";
import { measurementText, readableUnit } from "../../../gedeeld/notatie";
import { h, laden } from "../../../gedeeld/ui";
import { markeringTekst, toonGetal } from "../../../gedeeld/markering";
import type { Markering } from "../../../gedeeld/types";
import { haal, qs } from "../basis";
import type { ExportCell } from "../excel";
import { datum, grenzen, kort, label, tabel, type TypedTableExport } from "./schermen";

export interface MeasurementEvidence {
  original_recorded_by?: string | null;
  original_recorded_at?: string | null;
  effective_recorded_by?: string | null;
  effective_recorded_at?: string | null;
}
export function recordedBy(name?: string | null) { return name?.trim() || "Onbekend"; }
export function recordedAt(moment?: string | null) { return moment ? datum(moment) : "Onbekend"; }

export interface MeasurementRow extends MeasurementEvidence {
  registration_id?: string;
  batch_of_lot: string; stap: string; stapnaam?: string; poging: number; herbewerking_reden: string | null; veld: string; veldnaam: string; eenheid: string | null;
  setting: number | null; gemeten: number; grens_min: number | null; grens_max: number | null; tolerantie: number | null; tolerantie_soort: string | null;
  markering: Markering; gecorrigeerd: boolean; operator: string; pc: string; afgerond_op: string | null; decimalen?: number | null;
  nageleverd?: boolean;
}

function recordedDate(value?: string | null): Date | null {
  if (!value) return null;
  const parsed = new Date(value);
  return Number.isFinite(parsed.getTime()) ? parsed : null;
}
export function measurementExport(rows: (MeasurementRow & { lotnummer?: string | null; product?: string | null })[],
  title: string, context: [string, ExportCell][], lotnummer?: string, extra?: { headers: string[]; cells: (index: number) => ExportCell[] }): TypedTableExport {
  return {
    title, context: [...context, ["Betekenis meettijd", "Vastgelegd invoermoment, niet noodzakelijk fysieke meettijd"]],
    headers: ["Batch of lot", "Lot", "Product", "Stap", "Poging", "Veld", "Veldnaam",
      "Instelling", "Gemeten", "Eenheid", "Ondergrens", "Bovengrens", "Tolerantie", "Tolerantiesoort", "Resultaat",
      "Oorspronkelijk ingevoerd door", "Oorspronkelijk invoermoment", "Gecorrigeerd", "Correctie door", "Correctiemoment", "Papier", ...(extra?.headers ?? []), "Registratie-ID"],
    rows: rows.map((r, index) => [r.batch_of_lot, r.lotnummer ?? lotnummer ?? null, r.product ?? null, r.stap, r.poging,
      r.veld, r.veldnaam, r.setting, r.gemeten, r.eenheid, r.grens_min, r.grens_max, r.tolerantie, r.tolerantie_soort, markeringTekst[r.markering],
      recordedBy(r.original_recorded_by), recordedDate(r.original_recorded_at), r.gecorrigeerd ? "Ja" : "Nee",
      r.gecorrigeerd ? recordedBy(r.effective_recorded_by) : null, r.gecorrigeerd ? recordedDate(r.effective_recorded_at) : null,
      r.nageleverd === undefined ? "Onbekend" : r.nageleverd ? "Ja" : "Nee", ...(extra?.cells(index) ?? []), r.registration_id ?? null])
  };
}


/** Het gemeten getal, rood buiten de grens en oranje buiten de tolerantie. Het woord staat in de kolom of de kop ernaast. */
export const measuredValue = (r: MeasurementRow) => h("strong", { class: `getal${r.markering === "ok" ? "" : ` label-${r.markering}`}` }, toonGetal(r.gemeten, r.decimalen));
/** Datum en tijd breken alleen tussen de twee af, ook op een smal blad papier. */
const moment = (value?: string | null) => h("span", { class: "moment" }, recordedAt(value).split(", ").flatMap((part, i, all) => [h("span", {}, i < all.length - 1 ? `${part},` : part), " "]));
const limitCell = (value: number | null, decimals?: number | null) => h("span", { class: "getal" }, value === null ? "" : toonGetal(value, decimals));
export const fieldText = (r: MeasurementRow) => `${measurementText(r.veldnaam, r.stapnaam, r.stap)}${r.eenheid ? ` (${readableUnit(r.eenheid)})` : ""}`;

/** Tabel met metingen. Kolommen die in deze lijst leeg zouden zijn, vallen weg (D203). Met een lotnummer klapt "Details" de meting open (#56). */
export function measurementTable(rows: MeasurementRow[], o: { batch: boolean; field?: boolean; lot?: string; selection: string; result?: boolean; compact?: boolean }) {
  const field = o.field ?? true, setting = field && rows.some((r) => r.setting !== null);
  const details = !!o.lot && rows.some((r) => r.markering !== "ok");
  const headers = [...(field ? ["Meting"] : []), ...(o.batch ? ["Batch of lot"] : []), ...(setting ? ["Instelling"] : []), "Ondergrens", "Gemeten", "Bovengrens",
    ...(o.result === false ? [] : ["Resultaat"]), ...(o.compact ? [] : ["Wanneer", "Wie"]), ...(details ? [""] : [])];
  return tabel(headers, rows.map((r) => [
    ...(field ? [h("span", {}, fieldText(r), r.poging > 1 ? h("span", { class: "sub sub-line" }, `${r.poging}e keer`) : null)] : []),
    ...(o.batch ? [h("span", {}, r.batch_of_lot, !field && r.poging > 1 ? h("span", { class: "sub sub-line" }, `${r.poging}e keer`) : null)] : []),
    ...(setting ? [limitCell(r.setting, r.decimalen)] : []),
    limitCell(r.grens_min, r.decimalen), measuredValue(r), limitCell(r.grens_max, r.decimalen),
    ...(o.result === false ? [] : [label(r.markering)]),
    ...(o.compact ? [] : [moment(r.original_recorded_at), h("span", {}, recordedBy(r.original_recorded_by) + (r.nageleverd ? " (van papier)" : ""),
      r.gecorrigeerd ? h("span", { class: "sub sub-line" }, `Gecorrigeerd door ${recordedBy(r.effective_recorded_by)}, ${recordedAt(r.effective_recorded_at)}`) : null)]),
    ...(details ? [r.markering !== "ok" ? historyButton(o.lot!, r, headers.length) : ""] : []),
  ]), "compact", measurementExport(rows, `${o.lot ?? rows[0]?.batch_of_lot ?? "Paspoort"} - ${o.selection}`, [
    ["Scherm", "Paspoort"], ["Lot", o.lot ?? null], ["Selectie", o.selection], ["Batch", o.batch ? null : rows[0]?.batch_of_lot ?? null],
  ], o.lot));
}

interface MeasurementHistory extends MeasurementEvidence {
  batch_of_lot: string; stap: string; stapnaam: string; poging: number; herbewerking_reden: string | null; veld: string; veldnaam: string; soort: string;
  eenheid: string | null; decimalen: number | null; operator: string; pc: string; gestart_op: string; afgerond_op: string | null; product: string | null;
  versies: { setting: number | null; gemeten: number; grens_min: number | null; grens_max: number | null; tolerantie: number | null; tolerantie_soort: string | null;
    markering: Markering; ingevoerd_op: string; door: string; correctie_reden: string | null; is_original?: boolean; is_effective?: boolean }[];
  besluiten: { besluit: string; reden: string; besloten_door: string; besloten_op: string }[];
  herbewerkingen: { stap: string; poging: number; reden: string | null; gestart_op: string }[];
}

/** Klapt onder de regel de meting open, met correcties en het besluit van Kwaliteit. */
function historyButton(lotnummer: string, r: MeasurementRow, kolommen: number): Node {
  const knop = h("button", { type: "button", class: "label-knop", "aria-expanded": "false", "aria-label": `${markeringTekst[r.markering]}: ${r.veld} van ${r.batch_of_lot} bekijken` },
    "Details", h("span", { class: "label-pijl", "aria-hidden": "true" }, "▸")) as HTMLButtonElement;
  knop.addEventListener("click", async () => {
    const row = knop.closest("tr")!;
    const open = row.nextElementSibling?.classList.contains("meting-detail") ? row.nextElementSibling : null;
    if (open) { open.remove(); knop.setAttribute("aria-expanded", "false"); return; }
    const vak = h("td", { colspan: String(kolommen) }, laden());
    row.after(h("tr", { class: "meting-detail" }, vak));
    knop.setAttribute("aria-expanded", "true");
    try {
      const m = await haal<MeasurementHistory>(`/lots/${encodeURIComponent(lotnummer)}/meting${qs({ nummer: r.batch_of_lot, stap: r.stap, poging: r.poging, veld: r.veld, registration_id: r.registration_id })}`);
      vak.replaceChildren(measurementHistory(m));
    } catch (e) { vak.replaceChildren(h("p", { class: "leeg" }, (e as Error).message)); }
  });
  return knop;
}

function measurementHistory(m: MeasurementHistory): Node {
  if (!m.versies.length) return h("p", { class: "leeg" }, "Geen meetversies beschikbaar.");
  const effective = m.versies.filter(v => v.is_effective === true);
  const roots = m.versies.filter(v => v.is_original === true);
  const nu = effective.length === 1 && roots.length === 1 ? effective[0] : null;
  const g = (n: number | null) => (n === null ? "" : toonGetal(n, m.decimalen));
  const unit = m.eenheid ? ` ${m.eenheid}` : "";
  const difference = nu && nu.setting !== null ? nu.gemeten - nu.setting : null;
  const isBatch = isBatchNumber(m.batch_of_lot);
  return h("div", { class: "meting-vak" },
    h("dl", { class: "feiten" },
      h("div", {}, h("dt", {}, "Meting"), h("dd", {}, `${m.veld} ${m.veldnaam}, ${m.stap} ${m.stapnaam}${m.poging > 1 ? ` (poging ${m.poging})` : ""}`)),
      h("div", {}, h("dt", {}, "Geldende meetwaarde"), h("dd", {}, nu ? `${g(nu.gemeten)}${unit}` : "Niet eenduidig vastgesteld",
        nu && nu.setting !== null ? ` bij instelling ${g(nu.setting)}${unit} (verschil ${difference! > 0 ? "+" : ""}${toonGetal(difference!, m.decimalen)}${unit})` : "")),
      h("div", {}, h("dt", {}, "Grenzen toen"), h("dd", {}, nu ? grenzen({ ...nu, eenheid: m.eenheid }) || "Geen" : "Onbekend")),
      h("div", {}, h("dt", {}, "Oorspronkelijke invoer"), h("dd", {}, `${recordedAt(m.original_recorded_at)} door ${recordedBy(m.original_recorded_by)}`)),
      h("div", {}, h("dt", {}, "Laatste vastlegging"), h("dd", {}, `${recordedAt(m.effective_recorded_at)} door ${recordedBy(m.effective_recorded_by)}`)),
      h("div", {}, h("dt", {}, "Stapregistratie"), h("dd", {}, `Gestart ${datum(m.gestart_op)} · afgerond ${datum(m.afgerond_op) || "nog niet"} · pc ${m.pc}${m.product ? ` · product ${m.product}` : ""}`))),
    m.versies.length > 1 || !nu
      ? h("div", {}, h("h3", {}, "Meetversies en correcties"),
          h("ol", { class: "meting-versies" }, m.versies.map(v =>
            h("li", {}, h("strong", {}, v.is_original === true ? "Oorspronkelijk" : v.is_original === false ? "Correctie" : "Versie"),
              v === nu ? " · Geldend" : "", ` · ${datum(v.ingevoerd_op)}: ${g(v.gemeten)}${unit} `, label(v.markering), ` door ${recordedBy(v.door === "?" ? null : v.door)}`,
              v.correctie_reden ? h("div", { class: "sub" }, `Reden: ${v.correctie_reden}`) : null))))
      : null,
    isBatch
      ? h("div", {}, h("h3", {}, "Beoordeling van de batch"),
          m.besluiten.length
            ? h("ul", { class: "meting-versies" }, m.besluiten.map((b) =>
                h("li", {}, h("strong", {}, decisionText[b.besluit] ?? b.besluit), ` op ${kort(b.besloten_op)} door ${b.besloten_door}`, h("div", { class: "sub" }, `Reden: ${b.reden}`))))
            : h("p", { class: "sub" }, "Deze batch is niet in beoordeling geweest; er is geen besluit."),
          h("p", {}, h("a", { href: `#/kwaliteit/batch/${m.batch_of_lot}` }, `Batch ${m.batch_of_lot} bekijken`)))
      : h("div", {}, h("h3", {}, "Herbewerking van het lot"),
          m.herbewerkingen.length
            ? h("ul", { class: "meting-versies" }, m.herbewerkingen.map((x) =>
                h("li", {}, h("strong", {}, `${x.stap} opnieuw (poging ${x.poging})`), ` vanaf ${kort(x.gestart_op)}`, x.reden ? h("div", { class: "sub" }, `Reden: ${x.reden}`) : null)))
            : h("p", { class: "sub" }, "Het lot is niet herbewerkt.")));
}
export const decisionText: Record<string, string> = { in_beoordeling: "In beoordeling gezet", vrijgegeven: "Vrijgegeven", afgekeurd: "Afgekeurd", herbewerken: "Terug voor herbewerking" };

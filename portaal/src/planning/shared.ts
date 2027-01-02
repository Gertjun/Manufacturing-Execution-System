// Portaal Planning: datums, wijzigen en de uitleg over de capaciteit die Weekplanning en Stappen plannen delen (D206).
import { h, melding } from "../../../gedeeld/ui";
import { heeftRecht } from "../basis";

/** Datum als JJJJ-MM-DD in de tijdzone van deze computer. */
export function isoDag(d = new Date()): string {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
}
export function plusDagen(dag: string, n: number): string { // naam-ok: bestaande naam, verplaatst
  const d = new Date(`${dag}T12:00:00`);
  d.setDate(d.getDate() + n);
  return isoDag(d);
}
export function maandagVan(dag: string): string {
  const d = new Date(`${dag}T12:00:00`);
  return plusDagen(dag, -((d.getDay() + 6) % 7));
}
export const dagNaam = (dag: string, lang = true) => // naam-ok: bestaande naam, verplaatst
  new Date(`${dag}T12:00:00`).toLocaleDateString("nl-NL", lang ? { weekday: "long", day: "numeric", month: "long" } : { weekday: "short", day: "numeric", month: "short" });
export const capital = (text: string) => text.replace(/^./, (c) => c.toUpperCase());
export const geldigeDag = (d?: string) => (d && /^\d{4}-\d{2}-\d{2}$/.test(d) ? d : undefined);

export const magPlannen = () => heeftRecht("planning.manage");

/** Voert een wijziging uit, meldt het resultaat en tekent het scherm opnieuw. */
export async function wijzig(actie: () => Promise<unknown>, gelukt: string, opnieuw: () => void) { // naam-ok: bestaande naam, verplaatst
  try {
    await actie();
    if (gelukt) melding(gelukt, "ok");
    opnieuw();
  } catch (e) {
    melding((e as Error).message, "fout");
  }
}

export interface StapCapaciteit { procent: number; dicht?: boolean; regels: { product: string | null; aantal: number; van_week: number; max: number | null; reden?: string | null }[] } // naam-ok: bestaande naam, verplaatst
export const isTooFull = (c: StapCapaciteit | null | undefined) => !!c && (c.procent > 100 || !!c.dicht);
const listed = (names: string[]) => names.length < 2 ? names.join("") : `${names.slice(0, -1).join(", ")} en ${names[names.length - 1]}`;

/** Hoe vol een stap op een dag is, en waarom: per product het deel van de dag, en wat nog niet meetelt (punten 90 en 94). */
export function capacityPanel(step: string, c: StapCapaciteit | null | undefined, unit: string, advice: string | null): HTMLElement {
  const missing = c?.regels.filter((r) => r.max === null) ?? [], known = c?.regels.filter((r) => r.max !== null) ?? [];
  const full = isTooFull(c), items = missing.reduce((n, r) => n + r.aantal, 0), atLeast = missing.length ? "minstens " : "";
  const share = (r: { aantal: number; max: number | null }) => r.max ? `${Math.round((100 * r.aantal) / r.max)}%` : "dicht";
  const closed = known.filter((r) => r.max === 0);
  const name = (p: string | null) => p ?? "Zonder product";
  return h("section", { class: `capacity-panel${full ? " too-full" : ""}`, "aria-label": `Capaciteit van ${step}` },
    h("h3", { class: full ? "te-vol-tekst" : undefined }, full ? h("span", { "aria-hidden": "true" }, "⚠ ") : null, full ? `Te vol: ${step}` : `Capaciteit van ${step}`),
    closed.length ? h("p", {}, `${step} is deze dag dicht voor ${listed(closed.map((r) => name(r.product) + (r.reden ? ` (${r.reden})` : "")))}. ${advice ?? ""}`) : null,
    known.some((r) => r.max)
      ? h("p", {}, known.length > 1 ? `Deze producten delen ${step} en vragen samen ` : `${name(known[0].product)} vraagt `, h("strong", {}, `${atLeast}${c!.procent}%`), " van de dag.",
          full && !closed.length && advice ? ` ${advice}` : "")
      : null,
    known.length
      ? h("table", { class: "tabel capacity-table" },
          h("thead", {}, h("tr", {}, h("th", { scope: "col" }, "Product"), ["Gepland", "Maximaal", "Van de dag"].map((k) => h("th", { scope: "col", class: "rechts" }, k)))),
          h("tbody", {}, known.map((r) => h("tr", {}, h("td", {}, h("strong", {}, name(r.product)), r.reden && r.max ? h("small", { class: "noot" }, ` ${r.reden}`) : null),
            h("td", { class: "rechts" }, r.aantal), h("td", { class: "rechts" }, r.max), h("td", { class: "rechts" }, share(r))))),
          known.length > 1 ? h("tfoot", {}, h("tr", {}, h("th", { scope: "row" }, "Samen"), h("td", { class: "rechts" }, known.reduce((n, r) => n + r.aantal, 0)), h("td", {}),
            h("td", { class: `rechts${full ? " te-vol-tekst" : ""}` }, `${c!.procent}%`))) : null)
      : null,
    missing.length
      ? h("p", {}, `${items} ${items === 1 ? unit : unit === "batch" ? "batches" : "lots"} ${items === 1 ? "telt" : "tellen"} nog niet mee, omdat de capaciteit van ${listed(missing.map((r) => name(r.product)))} ontbreekt. `,
          h("a", { href: `#/planning/capaciteit/${encodeURIComponent(missing[0].product ?? "")}` }, "Capaciteit invullen"))
      : null,
    !c?.regels.length ? h("p", { class: "sub" }, "Niets gepland.") : null);
}

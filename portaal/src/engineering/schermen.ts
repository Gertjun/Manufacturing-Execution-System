// Portaal Process Engineering: het overzicht en de weg naar de onderdelen.
import { h, laden, toon, vastHouden } from "../../../gedeeld/ui";
import { PORTALEN, zichtbareOnderdelen, rechten } from "../basis";
import { wordFor } from "../../../gedeeld/notatie";
import { materialen, eenheden } from "./stamdata";
import { recepten } from "./recepten";
import { beoordelingen, needsMe } from "./beoordelingen";
import { figureTiles, fout, kop, tabel } from "../kwaliteit/schermen";
import { latestRound, loadCatalog, nextStep, statusLabel } from "./catalog";
import { receptwijzigingen } from "../productie/receptwijzigingen";
import { regelkaarten } from "../kwaliteit/schermen";

/** Wat er met recepten moet gebeuren, niet nog eens het menu (punt 76, D208). */
async function overview(show: (part: string) => boolean) {
  const current = vastHouden();
  toon(kop("Process Engineering"), laden());
  try {
    const groups = await loadCatalog((p) => p.can_edit || p.can_review);
    if (!current()) return;
    const versions = groups.flatMap((g) => g.recipes.flatMap((r) => r.versions.map((v) => ({ product: g.product, code: r.code, revision: v.revision, name: v.name, status: v.lifecycle_status,
      round: latestRound(g.rounds, v), href: `#/engineering/recepten/${v.id}` }))));
    // Wie alleen beoordeelt, krijgt de recepten niet; de rondes wel.
    const reviews = groups.filter((g) => !g.product.can_edit).flatMap((g) => (g.rounds ?? []).filter((x) => !x.newer_round_no && !x.rejected_domains?.length).map((x) => ({ product: g.product, code: x.recipe_code,
      revision: x.revision, name: x.name, status: x.lifecycle_status, round: x, href: `#/engineering/beoordelingen/${x.round_id}` })));
    const all = [...versions, ...reviews].map((x) => ({ ...x, mine: !!x.round && x.product.can_review && needsMe(x.product.id, x.round) }));
    const open = all.filter((x) => ["draft", "in_review", "approved"].includes(x.status)).sort((a, b) => Number(b.mine) - Number(a.mine) || a.code.localeCompare(b.code, "nl", { numeric: true }) || b.revision - a.revision);
    const count = (status: string) => open.filter((x) => x.status === status).length;
    const mine = open.filter((x) => x.mine).length, drafts = count("draft"), review = count("in_review"), approved = count("approved");
    toon(kop("Process Engineering"),
      groups.length ? figureTiles([
        show("beoordelingen") ? { value: mine, text: "voor jou te beoordelen of vrij te geven", href: "#/engineering/beoordelingen", tone: mine ? "attention" : undefined } : null,
        show("recepten") ? { value: drafts, text: wordFor(drafts, "concept", "concepten"), href: "#/engineering/recepten" } : null,
        { value: review, text: "ter beoordeling" }, { value: approved, text: "goedgekeurd, nog vrij te geven" }]) : null,
      groups.length ? h("section", { class: "blok" }, h("h2", {}, "Recepten waar nog iets mee moet gebeuren"),
        open.length ? tabel(["Recept", "Revisie", "Naam", "Product", "Stand", "Wat nu"], open.map((x) => [h("a", { class: "sterk", href: x.mine && x.round ? `#/engineering/beoordelingen/${x.round.round_id}` : x.href }, x.code), String(x.revision), x.name, x.product.name,
          statusLabel(x.status), nextStep(x.status, x.round)])) : h("p", { class: "leeg" }, "Alle recepten zijn vrijgegeven."))
        : h("p", { class: "leeg" }, "Kies links een onderdeel."));
  } catch (e) { if (current()) fout(e); }
}
export function scherm(deel: string, arg?: string) {
  const parts = zichtbareOnderdelen(PORTALEN.find((x) => x.id === "engineering")!);
  if (!rechten()?.personal || !parts.some((x) => x.pad === deel)) return toon(h("p", { class: "leeg", role: "alert" }, "Je mag dit onderdeel niet openen."));
  switch (deel) {
    case "materialen": return materialen();
    case "eenheden": return eenheden();
    case "recepten": return recepten(arg);
    case "beoordelingen": return beoordelingen(arg);
    case "receptwijzigingen": return receptwijzigingen();
    case "regelkaarten": return regelkaarten(arg, "engineering");
    default: return overview((part) => parts.some((x) => x.pad === part));
  }
}

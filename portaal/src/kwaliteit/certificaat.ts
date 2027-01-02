// D101: concept raadplegen en historische certificaten herdrukken; geen nieuwe uitgifte.
import { wordFor } from "../../../gedeeld/notatie";
import { h, laden, toon, vastHouden } from "../../../gedeeld/ui";
import { toonGetal } from "../../../gedeeld/markering";
import { haal } from "../basis";
import { fout } from "./schermen";

interface Kenmerk {
  veld: string; naam: string; stap: string; niveau: string; eenheid: string | null; decimalen: number | null; spec_min: number | null; spec_max: number | null;
  resultaten: { nummer: string; waarde: number }[]; min: number | null; max: number | null; gemiddelde: number | null; voldoet: boolean | null;
}
interface Inhoud {
  lotnummer: string; status: string; gereed_op: string | null; producten: string[]; batches: string[];
  bedrijf: { naam: string; adres: string; verklaring: string };
  kenmerken: Kenmerk[]; grondstoffen: { grondstof: string; naam: string; partijen: string[] }[]; voldoet: boolean;
  specificaties?: { stap: string; stapnaam: string; versie: number; vastgesteld_op: string | null }[];
}
interface Uitgegeven { nummer: number; door: string; uitgegeven_op: string }

const dt = (iso: string) => new Date(iso).toLocaleDateString("nl-NL", { day: "numeric", month: "long", year: "numeric" });
const e = (k: Kenmerk) => (k.eenheid ? ` ${k.eenheid}` : "");
function spec(k: Kenmerk) {
  if (k.spec_min !== null && k.spec_max !== null) return `${toonGetal(k.spec_min, k.decimalen)} – ${toonGetal(k.spec_max, k.decimalen)}${e(k)}`;
  if (k.spec_max !== null) return `≤ ${toonGetal(k.spec_max, k.decimalen)}${e(k)}`;
  if (k.spec_min !== null) return `≥ ${toonGetal(k.spec_min, k.decimalen)}${e(k)}`;
  return "–";
}
function resultaat(k: Kenmerk, isConcept: boolean) {
  if (!k.resultaten.length) return "niet gemeten";
  if (k.resultaten.length === 1) return `${toonGetal(k.resultaten[0].waarde, k.decimalen)}${e(k)}`;
  // Only collapse exactly equal source numbers, not values that merely round to the same text.
  if (isConcept && k.min !== null && k.min === k.max && k.resultaten.every(r => r.waarde === k.min))
    return `${toonGetal(k.min, k.decimalen)}${e(k)} (${k.resultaten.length} metingen, alle gelijk)`;
  return `${toonGetal(k.min!, k.decimalen)} – ${toonGetal(k.max!, k.decimalen)}${e(k)} (gem. ${toonGetal(k.gemiddelde!, k.decimalen)}, ${k.resultaten.length} ${wordFor(k.resultaten.length, "batch", "batches")})`;
}

function document_(c: Inhoud, uit: Uitgegeven | null) {
  return h("article", { class: `certificaat${uit ? "" : " concept"}` },
    h("header", { class: "cert-kop" },
      h("div", {}, h("div", { class: "cert-bedrijf" }, c.bedrijf.naam), h("div", { class: "sub" }, c.bedrijf.adres)),
      h("div", { class: "cert-titel" }, h("div", { class: "cert-soort" }, "Analysecertificaat"),
        h("div", { class: "cert-nummer" }, uit ? `Nr. ${uit.nummer}` : "CONCEPT"))),
    h("dl", { class: "cert-feiten" },
      h("div", {}, h("dt", {}, "Lot"), h("dd", {}, c.lotnummer)),
      h("div", {}, h("dt", {}, "Product"), h("dd", {}, c.producten.join(", ") || "–")),
      h("div", {}, h("dt", {}, "Batches"), h("dd", {}, c.batches.join(", ") || "Zonder batches gemaakt")),
      h("div", {}, h("dt", {}, "Gereed op"), h("dd", {}, c.gereed_op ? dt(c.gereed_op) : "nog niet gereed"))),
    !uit ? h("p", { class: "cert-verklaring" }, c.bedrijf.verklaring) : null,
    !uit ? h("p", { class: "cert-klein" }, "Een productspecificatie is niet hetzelfde als een procesgrens uit het recept. De getoonde grens kan een actuele referentie zijn als geen vastgelegde specificatie beschikbaar is; de beoordeling hieronder volgt de opgeslagen meetmarkeringen, niet een nieuwe toets aan deze getoonde grenzen. Dit concept is geen vrijgave.") : null,
    h("table", { class: "cert-tabel" },
      h("thead", {}, h("tr", {}, (uit ? ["Kenmerk", "Specificatie", "Resultaat", "Voldoet"] : ["Kenmerk", "Getoonde grens / specificatie", "Resultaat", "Opgeslagen beoordeling"]).map((t) => h("th", { scope: "col" }, t)))),
      h("tbody", {}, c.kenmerken.map((k) => h("tr", {},
        h("td", {}, h("strong", {}, k.naam), h("span", { class: "cert-klein" }, ` ${k.veld}, ${k.stap}`)),
        h("td", {}, spec(k)),
        h("td", {}, resultaat(k, !uit)),
        h("td", { class: k.voldoet === false ? "cert-nee" : "" }, k.voldoet === null ? "–" : k.voldoet ? "✓ Ja" : "✗ Nee"))))),
    c.specificaties?.length
      ? h("p", { class: "cert-klein" }, "Getoetst aan: ", c.specificaties.map((x) =>
          `specificatie ${x.stapnaam} versie ${x.versie}${x.vastgesteld_op ? ` (vastgesteld ${new Date(x.vastgesteld_op).toLocaleDateString("nl-NL")})` : ""}`).join("; "))
      : null,
    c.grondstoffen.length
      ? h("p", { class: "cert-klein" }, "Grondstofpartijen: ", c.grondstoffen.map((g) => `${g.naam} ${g.partijen.join(", ")}`).join("; "))
      : null,
    uit ? h("p", { class: "cert-verklaring" }, c.bedrijf.verklaring) : null,
    h("footer", { class: "cert-voet" },
      uit
        ? h("div", {}, `Uitgegeven door ${uit.door} (Kwaliteit) op ${dt(uit.uitgegeven_op)}.`)
        : h("div", {}, "Concept — niet uitgegeven, niet geldig als vrijgavecertificaat. Nieuwe uitgifte is tijdelijk geblokkeerd."),
      uit ? h("div", { class: "cert-handtekening" }, "Handtekening") : null));
}

export async function certificaat(lotnummer: string, nummer?: string) {
  const actueel = vastHouden();
  toon(h("h1", {}, "Certificaat"), laden());
  let c: Inhoud, uit: Uitgegeven | null = null, lijst: Uitgegeven[] = [];
  try {
    if (nummer) {
      const r = await haal<Uitgegeven & { inhoud: Inhoud }>(`/certificaten/${encodeURIComponent(nummer)}`);
      c = r.inhoud; uit = r;
      lijst = (await haal<{ uitgegeven: Uitgegeven[] }>(`/certificaten/lots/${encodeURIComponent(lotnummer)}`)).uitgegeven;
    } else {
      const r = await haal<{ concept: Inhoud; uitgegeven: Uitgegeven[] }>(`/certificaten/lots/${encodeURIComponent(lotnummer)}`);
      c = r.concept; lijst = r.uitgegeven;
    }
  } catch (err) { return fout(err); }
  if (!actueel()) return;
  toon(
    h("div", { class: "kop geen-print" },
      h("div", {}, h("p", { class: "terug" }, h("a", { href: `#/kwaliteit/lotpaspoort/${lotnummer}` }, `Lotpaspoort ${lotnummer}`)),
        h("h1", {}, uit ? `Certificaat nr. ${uit.nummer}` : `Certificaat ${lotnummer} (concept)`),
        lijst.length ? h("p", { class: "sub" }, "Uitgegeven: ", lijst.flatMap((x, i) => [i ? ", " : "",
          h("a", { href: `#/kwaliteit/certificaat/${lotnummer}/${x.nummer}` }, `nr. ${x.nummer} (${dt(x.uitgegeven_op)})`)])) : null),
      h("div", { class: "knoppen-klein" },
        uit ? h("a", { class: "knop knop-stil", href: `#/kwaliteit/certificaat/${lotnummer}` }, "Concept") : null,
        h("button", { class: "knop", onclick: () => window.print() }, "Afdrukken of pdf"))),
    !uit ? h("p", { class: "melding-inline geen-print" }, "Dit is een concept. Een certificaat uitgeven kan nog niet; dat komt samen met de vrijgave van een lot door Kwaliteit.") : null,
    document_(c, uit),
  );
}

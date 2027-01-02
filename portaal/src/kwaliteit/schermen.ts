import { measurementText, readableUnit, wordFor } from "../../../gedeeld/notatie";
// Portaal Kwaliteit: gedeelde bouwstenen, overzicht en grondstoffen. Beoordelen, paspoorten, afwijkingen en regelkaarten
// staan in eigen bestanden in deze map.
import { tabelNaarExcel, xlsxBladen, downloadXlsx, vandaag, type ExportCell, type TypedSheet } from "../excel";
import { h, laden, melding, toon, vastHouden } from "../../../gedeeld/ui";
import { limitText, markeringTekst, toonGetal } from "../../../gedeeld/markering";
import type { Markering } from "../../../gedeeld/types";
import { gekozenProduct, haal, periode, PERIODES, producten, qs } from "../basis";
import { afwijkingenPerWeek, type Week } from "../grafiek";
import { filterKnop, maakSorteerbaar } from "../tabelsorteer";
import { aanvullen, perTekst, perWoord, resolutie, RESOLUTIES, volgende, type Per } from "../resolutie";
import { controlChartLink } from "./control-charts";
import { deviationTable, type Deviation } from "./deviations";
export { reviewPage as beoordelen, reworkPage as herbewerkingen } from "./review";
export { batchPage as batch, lotPassport as lotpaspoort } from "./passports";
export { deviationsPage as afwijkingen } from "./deviations";
export { controlCharts as regelkaarten } from "./control-charts";

// ---------- kleine bouwstenen ----------
export const label = (m: Markering) => h("span", { class: `label label-${m}` }, markeringTekst[m]);
export const datum = (iso: string | null) => (iso ? new Date(iso).toLocaleString("nl-NL", { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" }) : "");
/** Korte datum voor in tabellen: "4 okt 07:58". */
export const kort = (iso: string | null) => (iso ? new Date(iso).toLocaleString("nl-NL", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }) : "");

export function kop(titel: string, sub?: string | Node | null, ...rechts: (Node | null)[]) {
  return h("div", { class: "kop" }, h("div", {}, h("h1", {}, titel), sub ? h("p", { class: "sub" }, sub) : null), h("div", { class: "kop-rechts" }, ...rechts));
}

/** Periodekeuze; met een gekozen product (D55) staat dat erachter, zodat je ziet waarover de cijfers gaan. */
/** Filterrij boven een analyse: periode, bij grafieken met tijd ook per dag, week of maand (#58), en het gekozen product. */
export function periodeKeuze(opnieuw: () => void, metProduct = true, metPer = false) {
  const sel = h("select", { id: "periode", onchange: (e: Event) => { periode.id = (e.target as HTMLSelectElement).value; opnieuw(); } },
    PERIODES.map((p) => h("option", { value: p.id, selected: p.id === periode.id }, p.naam))) as HTMLSelectElement;
  const label = h("label", { for: "periode", class: "filter" }, "Periode", sel);
  const perSel = metPer
    ? h("label", { for: "per", class: "filter" }, "Groeperen",
        h("select", { id: "per", onchange: (e: Event) => { resolutie.per = (e.target as HTMLSelectElement).value as Per; opnieuw(); } },
          RESOLUTIES.map((r) => h("option", { value: r.id, selected: r.id === resolutie.per }, r.naam))))
    : null;
  const product = metProduct ? productKeuze(opnieuw) : null;
  if (!perSel && !product) return label;
  // 130: het product staat altijd als laatste, dus rechts.
  return h("div", { class: "filter-groep" }, perSel, label, product);
}

/** Productkeuze in de filterbalk (#93, D55), met een donkere rand zodat je ziet over welk product de cijfers gaan (D203).
 *  Onthouden op deze computer; met minder dan twee producten staat hij er niet. */
export function productKeuze(opnieuw: () => void): HTMLElement {
  let label: HTMLElement;
  const code = gekozenProduct.code;
  const sel = h("select", {
    id: "product-keuze",
    onchange: (e: Event) => {
      const nieuw = (e.target as HTMLSelectElement).value || null;
      gekozenProduct.code = nieuw;
      label.classList.toggle("gekozen", !!nieuw);
      label.dataset.product = nieuw ?? "";
      opnieuw();
    },
  }, h("option", { value: "" }, "Alle producten"), code ? h("option", { value: code, selected: true }, code) : null) as HTMLSelectElement;
  label = h("label", { for: "product-keuze", class: `filter filter-product${code ? " gekozen" : ""}`, "data-product": code ?? "" }, "Product", sel);
  producten().then((lijst) => {
    if (lijst.length < 2 && !gekozenProduct.code) { label.remove(); return; }
    sel.replaceChildren(h("option", { value: "" }, "Alle producten"),
      ...lijst.map((p) => h("option", { value: p.code, selected: p.code === gekozenProduct.code }, `${p.code} – ${p.naam}`)));
  }).catch(() => {});
  return label;
}

export interface TypedTableExport {
  title: string;
  sheetName?: string;
  headers: string[];
  rows: ExportCell[][];
  context: [string, ExportCell][];
}

export function tabel(koppen: string[], rijen: (Node | string | number | null)[][], klasse = "", typedExport?: TypedTableExport) {
  // Kolommen met alleen getallen (ook met eenheid of duur, zoals "3 u 15") staan rechts, kop en cellen (richtlijnen §2).
  const rechts = koppen.map((_, k) => {
    const gevuld = rijen.map((r) => r[k]).filter((c) => c !== null && c !== "" && !(c instanceof Node && !c.textContent?.trim()));
    return gevuld.length > 0 && gevuld.every(isGetal);
  });
  // Korte waarden (datum, batchnummer, veld, grenzen) breken niet over twee regels; lange tekst zoals een reden wel (0.42.1).
  const kort = koppen.map((_, k) => rijen.every((r) => {
    const c = r[k];
    if (c instanceof Element && c.querySelector("button, select, input")) return false;
    return ((c instanceof Node ? c.textContent : c === null ? "" : String(c)) ?? "").trim().length <= 13;
  }));
  const klas = (i: number) => [rechts[i] ? "rechts" : "", kort[i] ? "kort" : ""].filter(Boolean).join(" ") || undefined;
  // Op een telefoon wordt elke regel een kaartje met "kop: waarde" (D64). De rollen houden het voor een
  // schermlezer een tabel, ook als de CSS de regels als blokken toont.
  const t = h("table", { class: `tabel kaartjes ${klasse}`, role: "table" },
    h("thead", { role: "rowgroup" }, h("tr", { role: "row" }, koppen.map((k, i) => h("th", { scope: "col", role: "columnheader", class: rechts[i] ? "rechts" : undefined }, k)))),
    h("tbody", { role: "rowgroup" }, rijen.map((r) => h("tr", { role: "row" }, r.map((c, i) => h("td", { role: "cell", class: klas(i), "data-kop": koppen[i] || undefined }, c ?? "")))))) as HTMLTableElement;
  const sourceRows = new WeakMap<HTMLTableRowElement, ExportCell[]>();
  if (typedExport) {
    if (typedExport.rows.length !== rijen.length) throw Error("Export komt niet overeen met de tabel");
    Array.from(t.tBodies[0].rows).forEach((row, i) => sourceRows.set(row, typedExport.rows[i]));
  }
  // Elke tabel kan naar Excel; de naam komt van de dichtstbijzijnde kop (blok of pagina).
  const knop = h("button", {
    class: "knop knop-klein knop-stil excel-knop", type: "button",
    onclick: () => {
      const blok = knop.closest("section, .blok");
      const pageTitle = document.querySelector("#scherm h1")?.textContent?.trim();
      // Achter een uitklapper zegt het opschrift daarvan wat er in de tabel staat (D208).
      const part = knop.closest("details.mes-disclosure")?.querySelector("summary")?.textContent?.trim();
      const kopTekst = (part ? `${pageTitle ?? ""} ${part.charAt(0).toLocaleLowerCase("nl")}${part.slice(1)}` : blok?.querySelector("h2")?.textContent ?? pageTitle ?? "Tabel").trim();
      if (!typedExport) { tabelNaarExcel(t, kopTekst); return; }
      // Preserve current DOM sort/filter order but never read the measurement values from formatted text.
      const visible = Array.from(t.tBodies[0].rows).filter(row => !row.hidden && !row.classList.contains("meting-detail"));
      const rows = visible.map(row => sourceRows.get(row));
      if (rows.some(row => row === undefined)) { melding("Export niet mogelijk: tabel gewijzigd. Vernieuw het overzicht.", "fout"); return; }
      const filters: [string, ExportCell][] = Array.from(filterVak.querySelectorAll<HTMLInputElement | HTMLSelectElement>("input, select"))
        .filter(el => el.value.trim() !== "").map(el => [
          "Kolomfilter: " + (el.closest("label")?.firstChild?.textContent?.trim() || el.id), el.value]);
      const context: TypedSheet = { typed: true, naam: "Selectie", koppen: ["Kenmerk", "Waarde"], rijen: [
        ...typedExport.context, ...filters, ["Beschikbare regels", typedExport.rows.length], ["Geëxporteerde regels", visible.length],
        ["Tijden", "Nederlandse tijd, zoals op het scherm"], ["Geëxporteerd", new Date()]
      ] };
      const data: TypedSheet = { typed: true, naam: typedExport.sheetName ?? "Metingen", koppen: typedExport.headers, rijen: rows as ExportCell[][] };
      const name = typedExport.title.replace(/[\\/:*?"<>|]/g, " ").replace(/\s+/g, " ").trim();
      downloadXlsx(xlsxBladen([data, context]), `${name} ${vandaag()}.xlsx`);
    },
  }, "Naar Excel") as HTMLButtonElement;
  // Sorteren op elke kolom (klik op de kop) en filteren per kolom bij langere tabellen (#94, D83).
  maakSorteerbaar(t);
  const filterVak = h("div", { class: "tabel-filtervak" });
  const filter = filterKnop(t, filterVak);
  return h("div", { class: "tabel-met-acties" }, rijen.length ? h("div", { class: "tabel-acties" }, filter, knop) : null,
    filter ? filterVak : null, h("div", { class: "tabel-kader" }, t));
}

/** Een getal, of tekst die alleen uit cijfers en eenheden bestaat ("120,5 kg", "3 u 15", "99,8 %", "−2"). */
function isGetal(c: Node | string | number | null): boolean {
  if (typeof c === "number") return true;
  if (c instanceof Element && (c.classList.contains("getal") || c.querySelector(".getal"))) return true;
  const t = (c instanceof Node ? c.textContent : String(c))?.trim() ?? "";
  return /\d/.test(t) && /^[−+-]?[\d.,\s]*((u|min|kg|g|%|°C|bar|×)[\s\d.,]*)*$/.test(t);
}

/** Melding als een lijst op de maximale lengte zit: er is meer dan er getoond wordt (ook in de Excel-export). */
export function afgekapt(aantal: number, max: number, wat = "regels", hoe = "Kies een kortere periode of een filter om alles te zien.") {
  return aantal >= max
    ? h("p", { class: "afgekapt" }, `Er zijn meer dan ${max.toLocaleString("nl-NL")} ${wat}; hier staan alleen de ${max.toLocaleString("nl-NL")} nieuwste, ook in de Excel-export. ${hoe}`)
    : null;
}

export function grenzen(r: { grens_min: number | null; grens_max: number | null; tolerantie: number | null; tolerantie_soort: string | null; eenheid?: string | null }) {
  const limit = limitText(r.grens_min, r.grens_max), d: string[] = limit ? [limit] : [];
  if (r.tolerantie !== null) d.push(`±${toonGetal(r.tolerantie)}${r.tolerantie_soort === "procent" ? " %" : ""}`);
  return d.join(", ");
}

export function fout(e: unknown, titel = "Kon de gegevens niet laden") {
  toon(kop(titel), h("p", { class: "leeg" }, (e as Error).message));
}

/** Kerncijfers. Op een overzicht als tegels (wens van Geert, D207); op één regelkaart op één regel, zoals in het goedgekeurde voorbeeld. */
export interface Figure { value: number | string; text: string; href?: string; tone?: "alert" | "attention" }
const figure = (f: Figure, cls: string) => h(f.href ? "a" : "div", { class: cls, href: f.href }, h("span", { class: "tegel-getal" }, f.value), " ", h("span", { class: "tegel-tekst" }, f.text));
const present = (figures: (Figure | null | false)[]) => figures.filter((f): f is Figure => !!f);
export const figureStrip = (figures: (Figure | null | false)[]) => h("div", { class: "figure-strip" }, present(figures).map((f) => figure(f, `tegel${f.tone ? ` ${f.tone}` : ""}`)));
/** Een tegel met nadruk: hier wacht werk op iemand. */
export const figureTiles = (figures: (Figure | null | false)[]) => h("div", { class: "tegels" }, present(figures).map((f) => figure(f, `tegel kwaliteit-cijfer${f.tone ? " nadruk" : ""}`)));

// ---------- Overzicht ----------
interface Samenvatting {
  batches: number; lots: number; waarden: number; buiten_tolerantie: number; buiten_grens: number;
  herbewerkingen: number; afgekeurd: number; te_beoordelen: number; per_week: Week[];
  top_velden: { veld: string; veldnaam: string; stap: string; afwijkend: number; waarden: number }[];
}

export async function overzicht() {
  const actueel = vastHouden();
  toon(kop("Kwaliteit"), laden());
  let d: Samenvatting, stepNames: Map<string, string>;
  const per = resolutie.per;
  try {
    const [summary, steps] = await Promise.all([haal<Samenvatting>(`/analyse/samenvatting${qs({ ...periode.bereik(), per })}`), haal<{ code: string; naam: string }[]>("/config/stappen")]);
    d = summary; stepNames = new Map(steps.map((x) => [x.code, x.naam]));
  } catch (e) { return fout(e); }
  if (!actueel()) return;
  const groepen = aanvullen(d.per_week, per, periode.bereik().van, (week) => ({ week, waarden: 0, buiten_tolerantie: 0, buiten_grens: 0 }));
  const afwijkend = d.buiten_tolerantie + d.buiten_grens;
  const pct = d.waarden ? (afwijkend / d.waarden) * 100 : 0;
  // #59: klik op een week (of dag of maand) in de grafiek, dan staan de afwijkingen daarvan eronder.
  const weekLijst = h("section", { class: "blok week-lijst", "aria-live": "polite", hidden: true });
  const toonWeek = async (week: string) => {
    const bereik = periode.bereik();
    const totIso = volgende(week, per);
    const van = bereik.van && bereik.van > week ? bereik.van : week;
    weekLijst.hidden = false;
    weekLijst.replaceChildren(laden());
    let rijen: Deviation[];
    try { rijen = await haal<Deviation[]>(`/analyse/afwijkingen${qs({ van, tot: totIso, product: bereik.product })}`); } catch (e) {
      weekLijst.replaceChildren(h("p", { class: "leeg" }, `De lijst kon niet worden geladen: ${e instanceof Error ? e.message : String(e)}`)); return;
    }
    if (!actueel()) return;
    const titel = `Afwijkingen: ${perTekst(week, per, false)}`;
    weekLijst.replaceChildren(...([
      h("h2", {}, titel),
      afgekapt(rijen.length, 500, "afwijkende metingen"),
      rijen.length ? deviationTable(rijen, [["Scherm", titel], ["Van (inclusief)", van], ["Tot (exclusief)", totIso], ["Product", bereik.product ?? "Alle producten"], ["Limiet", 500]]) : h("p", { class: "leeg" }, "Geen afwijkingen in deze periode."),
    ] as (Node | null)[]).filter((x): x is Node => x !== null));
    weekLijst.scrollIntoView({ block: "nearest" });
  };
  toon(
    kop("Kwaliteit", null, periodeKeuze(overzicht, true, true)),
    figureTiles([
      { value: d.te_beoordelen, text: wordFor(d.te_beoordelen, "batch wacht op een besluit", "batches wachten op een besluit"), href: "#/kwaliteit/beoordelen", tone: d.te_beoordelen ? "attention" : undefined },
      { value: afwijkend, text: `${wordFor(afwijkend, "afwijkende meting", "afwijkende metingen")} (${pct.toLocaleString("nl-NL", { maximumFractionDigits: 1 })}%)`, href: "#/kwaliteit/afwijkingen" },
      { value: d.herbewerkingen, text: wordFor(d.herbewerkingen, "herbewerking", "herbewerkingen"), href: "#/kwaliteit/herbewerkingen" },
      { value: d.afgekeurd, text: wordFor(d.afgekeurd, "batch afgekeurd", "batches afgekeurd"), href: "#/kwaliteit/herbewerkingen" },
      { value: d.lots, text: wordFor(d.lots, "lot gemaakt", "lots gemaakt"), href: "#/kwaliteit/lotpaspoort" },
    ]),
    h("div", { class: "split-main" },
      h("section", { class: "blok" },
        h("h2", {}, `Afwijkingen ${perWoord(per)}`),
        groepen.some((w) => w.buiten_grens + w.buiten_tolerantie > 0)
          ? [h("p", { class: "sub" }, `Klik op een staaf voor de afwijkingen van die ${per}.`), afwijkingenPerWeek(groepen, (week) => void toonWeek(week), per)]
          : h("p", { class: "leeg" }, "Geen afwijkingen in deze periode.")),
      h("section", { class: "blok" },
        h("h2", {}, "Meeste afwijkingen"),
        d.top_velden.length
          ? tabel(["Meting", "Afwijkend", "Van"], d.top_velden.map((v) => [
              controlChartLink({ field: v.veld }, measurementText(v.veldnaam, stepNames.get(v.stap), v.stap)) || measurementText(v.veldnaam, stepNames.get(v.stap), v.stap),
              h("span", { class: "getal" }, v.afwijkend), h("span", { class: "getal" }, v.waarden)]))
          : h("p", { class: "leeg" }, "Geen afwijkingen in deze periode."))),
    weekLijst,
  );
}

// ---------- Grondstoffen terugzoeken ----------
export interface GsPaspoort { batch_of_lot: string; stap: string; grondstof: string; grondstofnaam: string; partij: string; hoeveelheid: number | null; eenheid: string | null; gecorrigeerd: boolean }
interface GsRegel {
  grondstof: string; grondstofnaam: string; partij: string; hoeveelheid: number | null; eenheid: string | null;
  batchnummer: string | null; batchstatus: string | null; lotnummer: string | null; lotstatus: string | null; stap: string; ingevoerd_op: string; gecorrigeerd: boolean;
}
interface Partij { grondstof: string; grondstofnaam: string; partij: string; batches: number; eerste: string; laatste: string }

export async function grondstoffen(partij?: string) {
  const actueel = vastHouden();
  const zoek = h("input", { id: "zoek-partij", type: "text", placeholder: "Partijnummer of een deel ervan", autocomplete: "off", value: partij ?? "" }) as HTMLInputElement;
  const uitkomst = h("div", {}, laden());
  let laatste = 0;
  const laad = async () => {
    const mijn = ++laatste;
    const t = zoek.value.trim();
    try {
      if (t.length < 2) {
        const p = await haal<Partij[]>("/analyse/partijen");
        if (!actueel() || mijn !== laatste) return;
        uitkomst.replaceChildren(h("h2", { class: "tussenkop" }, "Laatst gebruikte partijen"), p.length
          ? tabel(["Partij", "Grondstof", "Batches", "Gebruikt van", "tot"], p.slice(0, 60).map((x) => [
              h("a", { href: `#/kwaliteit/grondstoffen/${encodeURIComponent(x.partij)}`, class: "sterk" }, x.partij), `${x.grondstof} ${x.grondstofnaam}`,
              h("span", { class: "getal" }, x.batches), datum(x.eerste), datum(x.laatste)]), "compact")
          : h("p", { class: "leeg" }, "Er zijn nog geen grondstoffen ingevoerd."));
        return;
      }
      const r = await haal<GsRegel[]>(`/analyse/grondstoffen${qs({ partij: t })}`);
      if (!actueel() || mijn !== laatste) return;
      const teVeel = afgekapt(r.length, 1000, "gevonden regels", "Zoek op een langer stuk van het partijnummer.");
      const lots = [...new Set(r.map((x) => x.lotnummer).filter(Boolean))] as string[];
      const batches = [...new Set(r.map((x) => x.batchnummer).filter(Boolean))] as string[];
      uitkomst.replaceChildren(
        r.length
          ? h("div", {},
              teVeel,
              figureTiles([{ value: batches.length, text: wordFor(batches.length, "batch", "batches") }, { value: lots.length, text: wordFor(lots.length, "lot", "lots") },
                { value: new Set(r.map((x) => x.partij)).size, text: wordFor(new Set(r.map((x) => x.partij)).size, "partij gevonden", "partijen gevonden") }]),
              lots.length ? h("p", { class: "sub", style: "margin-top:12px" }, "Lots: ", lots.flatMap((l, i) => [i ? ", " : "", h("a", { href: `#/kwaliteit/lotpaspoort/${l}` }, l)])) : null,
              tabel(["Partij", "Grondstof", "Batch", "Stap", "Lot", "Ingevoerd", "Hoeveelheid"], r.map((x) => [
                h("span", { class: "sterk" }, x.partij, x.gecorrigeerd ? h("span", { class: "noot" }, " (gecorrigeerd)") : null), `${x.grondstof} ${x.grondstofnaam}`,
                x.batchnummer ? h("a", { href: `#/kwaliteit/batch/${x.batchnummer}` }, x.batchnummer) : "", x.stap,
                x.lotnummer ? h("a", { href: `#/kwaliteit/lotpaspoort/${x.lotnummer}` }, x.lotnummer) : h("span", { class: "sub" }, "nog geen lot"),
                datum(x.ingevoerd_op), x.hoeveelheid !== null ? `${toonGetal(x.hoeveelheid)}${x.eenheid ? ` ${readableUnit(x.eenheid)}` : ""}` : ""]), "compact"))
          : h("p", { class: "leeg" }, `Geen batches met een partijnummer dat "${t}" bevat.`));
    } catch (e) { uitkomst.replaceChildren(h("p", { class: "leeg" }, (e as Error).message)); }
  };
  let timer: number | undefined;
  zoek.addEventListener("input", () => { clearTimeout(timer); timer = window.setTimeout(laad, 250); });
  toon(
    kop("Grondstoffen terugzoeken", "Zoek op het partijnummer van een leverancier: in welke batches en lots zit die partij? Andersom staan de grondstoffen in elk lotpaspoort."),
    h("div", { class: "filters" }, h("label", { for: "zoek-partij", class: "filter breed" }, "Partijnummer", zoek)),
    uitkomst,
  );
  await laad();
  zoek.focus();
}

import { wordFor, readableUnit } from "../../../gedeeld/notatie";
import { lotDispatches, lotHoldButton, lotHoldText, lotSource, lotSteps, type DirectLot } from "../productie/direct-lot";
import { phaseDiffers } from "../../../gedeeld/input-case";
import { workContextText, type WorkContext } from "../../../gedeeld/work-context";
import { isBatchNumber } from "../../../gedeeld/nummers";
import { genealogyPanel, tables } from "../../../gedeeld/genealogy";
// Portaal Kwaliteit: overzicht, te beoordelen, lot- en batchpaspoort,
// afwijkingen, trend per veld, herbewerkingen en afkeur.
import { regelkaartGrafiek, type RkPunt } from "../grafiek";
import { tabelNaarExcel, xlsxBladen, downloadXlsx, vandaag, type ExportCell, type TypedSheet } from "../excel";
import { formatDateTime, h, laden, melding, tijd, toon, vastHouden, vraag } from "../../../gedeeld/ui";
import { limitText, markeringTekst, toonGetal } from "../../../gedeeld/markering";
import type { Markering, Stap } from "../../../gedeeld/types";
import { ApiFout, gekozenProduct, haal, periode, PERIODES, producten, qs, sessie, stuur, heeftRecht, rechten, magProcesregelkaarten, magProductregelkaarten } from "../basis";
import { afwijkingenPerWeek, type Week } from "../grafiek";
import { filterKnop, maakSorteerbaar } from "../tabelsorteer";
import { aanvullen, perTekst, perWoord, resolutie, RESOLUTIES, volgende, type Per } from "../resolutie";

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
  return h("div", { class: "filter-groep" }, label, perSel, product);
}

/** Productkeuze in de filterbalk (#93, D55), structuurblauw (D143) zodat je ziet over welk product de cijfers gaan.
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

interface TypedTableExport {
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
      const kopTekst = (blok?.querySelector("h2")?.textContent ?? document.querySelector("#scherm h1")?.textContent ?? "Tabel").trim();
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
        ["Tijdnotatie", "Datum/tijd in UTC"], ["Geëxporteerd (UTC)", new Date()]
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

const magKeuren = () => heeftRecht("inspection.batch.decide");
const magKeurHerbewerking = () => heeftRecht("inspection.rework.order");
const bevestigWachtwoord = { naam: "wachtwoord", label: "Bevestig met je eigen wachtwoord", type: "password" as const };

async function keur(batchnummer: string, besluit: "vrijgegeven" | "afgekeurd", daarna: () => void) {
  const ok = besluit === "vrijgegeven";
  const r = await vraag(`Keurresultaat ${ok ? "OK" : "NOK"} voor ${batchnummer}`, [{ naam: "reden", label: ok ? "Toelichting" : "Reden van afkeur" }, bevestigWachtwoord], ok ? "OK: vrijgeven" : "NOK: afkeuren");
  if (!r) return;
  try {
    await stuur("POST", `/batches/${batchnummer}/besluiten`, { besluit, reden: r.reden, wachtwoord: r.wachtwoord });
    melding(ok ? `${batchnummer} vrijgegeven` : `${batchnummer} afgekeurd`, ok ? "ok" : "info");
    daarna();
  } catch (e) {
    melding((e as Error).message, "fout");
  }
}

function keurKnoppen(batchnummer: string, daarna: () => void) {
  return h("div", { class: "knoppen-klein" },
    h("button", { class: "knop knop-klein", onclick: () => keur(batchnummer, "vrijgegeven", daarna) }, "OK"),
    h("button", { class: "knop knop-klein knop-gevaar", onclick: () => keur(batchnummer, "afgekeurd", daarna) }, "NOK"));
}

// ---------- Herbewerking (#61, D57) ----------
/** Kwaliteit en de productiemanager besluiten over een herbewerking. */
const magHerbewerken = () => heeftRecht("inspection.rework.order", "operations.rework.order");
const magHerbewerkingProduct = (product: string | null) => magHerbewerken() || !!product && !!rechten()?.products.some(p => p.product === product && ["inspection.rework.order","operations.rework.order"].includes(p.permission));
interface Herbewerking {
  id: string; soort: "batch" | "lot"; nummer: string; product: string | null; stap: string; stapnaam: string; reden: string;
  door: string | null; aangemaakt_op: string; gepland_op: string | null; gestart_op: string | null;
  stand: "te_plannen" | "gepland" | "bezig" | "klaar" | "gestopt" | "ingetrokken"; ingetrokken_reden: string | null; ingetrokken_door: string | null;
}
const STAND: Record<Herbewerking["stand"], string> = {
  te_plannen: "Nog te plannen", gepland: "Gepland", bezig: "Bezig", klaar: "Klaar", gestopt: "Gestopt (batch afgekeurd)", ingetrokken: "Ingetrokken",
};
function standLabel(h_: Herbewerking) {
  const tekst = h_.stand === "gepland" && h_.gepland_op ? `Gepland ${new Date(`${h_.gepland_op}T12:00:00`).toLocaleDateString("nl-NL", { weekday: "short", day: "numeric", month: "short" })}` : STAND[h_.stand];
  return h("span", { class: `label label-stand-${h_.stand}` }, tekst);
}

/** Knop "Herbewerking": terug naar een stap die al doorlopen is, met reden. Een batch in beoordeling: het keurresultaat herbewerken. */
function herbewerkingKnop(nummer: string, daarna: () => void, inBeoordeling = false) {
  const button = h("button", { class: "knop", type: "button", onclick: async () => {
    let stappen: { code: string; naam: string; application?: { revision_id: string; snapshot_id: string; registration_id: string } }[];
    try { stappen = await haal(`/herbewerkingen/stappen${qs({ nummer })}`); } catch (e) { return melding((e as Error).message, "fout"); }
    if (!stappen.length) return melding(`${nummer} heeft nog geen afgeronde stap om naar terug te gaan.`, "info");
    const r = await vraag(`Herbewerking ${nummer}`, [
      { naam: "stap", label: "Terug naar stap", opties: stappen.map((s) => [s.code, `${s.code} ${s.naam}`] as [string, string]), waarde: stappen[stappen.length - 1].code },
      { naam: "reden", label: "Reden" }, bevestigWachtwoord,
    ], "Herbewerking aanmaken",
      `${nummer} doet de gekozen stap opnieuw en daarna alle volgende stappen. De operator start hem in die stap; de planner kan hem inplannen.${inBeoordeling ? " Dit is het keurresultaat: herbewerken." : ""}`);
    if (!r) return;
    try {
      const application = stappen.find(step => step.code === r.stap)?.application;
      await stuur("POST", "/herbewerkingen", { nummer, stapcode: r.stap, application, reden: r.reden, wachtwoord: r.wachtwoord });
      melding(`Herbewerking ${nummer} naar ${r.stap} aangemaakt`, "ok");
      daarna();
    } catch (e) { melding((e as Error).message, "fout"); }
  } }, inBeoordeling ? "Herbewerken" : "Herbewerking") as HTMLButtonElement;
  // 106: zonder afgeronde stap kan er niets terug; dan staat de knop uit, met de reden ernaast.
  const wrap = h("span", { class: "button-with-reason" }, button);
  void haal<unknown[]>(`/herbewerkingen/stappen${qs({ nummer })}`).then((steps) => {
    if (steps.length) return;
    button.disabled = true;
    wrap.append(h("span", { class: "sub" }, "Nog geen afgeronde stap om naar terug te gaan"));
  }).catch(() => undefined);
  return wrap;
}

/** Tabel met herbewerkingen en hun stand; open opdrachten kunnen worden ingetrokken. */
function herbewerkingTabel(lijst: Herbewerking[], daarna: () => void, metNummer = true) {
  const intrekken = async (x: Herbewerking) => {
    const r = await vraag(`Herbewerking ${x.nummer} intrekken`, [{ naam: "reden", label: "Reden" }, bevestigWachtwoord], "Intrekken");
    if (!r) return;
    try { await stuur("POST", `/herbewerkingen/${x.id}/intrekken`, { reden: r.reden, wachtwoord: r.wachtwoord }); melding("Herbewerking ingetrokken", "ok"); daarna(); }
    catch (e) { melding((e as Error).message, "fout"); }
  };
  const nummerLink = (x: Herbewerking) => h("a", { href: x.soort === "lot" ? `#/kwaliteit/lotpaspoort/${x.nummer}` : `#/kwaliteit/batch/${x.nummer}`, class: "sterk" }, x.nummer);
  return tabel([...(metNummer ? ["Batch of lot"] : []), ...(metNummer && !gekozenProduct.code ? ["Product"] : []), "Terug naar stap", "Reden", "Aangemaakt", "Stand", ""],
    lijst.map((x) => [
      ...(metNummer ? [nummerLink(x)] : []), ...(metNummer && !gekozenProduct.code ? [x.product ?? ""] : []),
      `${x.stap} ${x.stapnaam}`,
      x.stand === "ingetrokken" && x.ingetrokken_reden ? h("span", {}, x.reden, h("br"), h("small", { class: "noot" }, `Ingetrokken door ${x.ingetrokken_door ?? "?"}: ${x.ingetrokken_reden}`)) : x.reden,
      h("span", {}, datum(x.aangemaakt_op), h("br"), h("small", { class: "noot" }, x.door ?? "zonder opdracht gestart")),
      standLabel(x),
      magHerbewerkingProduct(x.product) && (x.stand === "te_plannen" || x.stand === "gepland")
        ? h("button", { class: "knop knop-klein knop-gevaar", type: "button", onclick: () => intrekken(x) }, "Intrekken") : "",
    ]), "compact");
}

// ---------- Overzicht ----------
interface Samenvatting {
  batches: number; lots: number; waarden: number; buiten_tolerantie: number; buiten_grens: number;
  herbewerkingen: number; afgekeurd: number; te_beoordelen: number; per_week: Week[];
  top_velden: { veld: string; veldnaam: string; stap: string; afwijkend: number; waarden: number }[];
}

export async function overzicht() {
  const actueel = vastHouden();
  toon(kop("Kwaliteit"), laden());
  let d: Samenvatting;
  const per = resolutie.per;
  try { d = await haal<Samenvatting>(`/analyse/samenvatting${qs({ ...periode.bereik(), per })}`); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const groepen = aanvullen(d.per_week, per, periode.bereik().van, (week) => ({ week, waarden: 0, buiten_tolerantie: 0, buiten_grens: 0 }));
  const afwijkend = d.buiten_tolerantie + d.buiten_grens;
  const pct = d.waarden ? (afwijkend / d.waarden) * 100 : 0;
  // #59: klik op een week (of dag of maand) in de grafiek, dan staan de afwijkingen daarvan eronder.
  const weekLijst = h("div", { class: "week-lijst", "aria-live": "polite" });
  const toonWeek = async (week: string) => {
    const bereik = periode.bereik();
    const totIso = volgende(week, per);
    const van = bereik.van && bereik.van > week ? bereik.van : week;
    weekLijst.replaceChildren(laden());
    let rijen: Afwijking[];
    try { rijen = await haal<Afwijking[]>(`/analyse/afwijkingen${qs({ van, tot: totIso, product: bereik.product })}`); } catch (e) {
      weekLijst.replaceChildren(h("p", { class: "leeg" }, `De lijst kon niet worden geladen: ${e instanceof Error ? e.message : String(e)}`)); return;
    }
    if (!actueel()) return;
    const titel = `Afwijkingen: ${perTekst(week, per, false)}`;
    weekLijst.replaceChildren(...([
      h("h3", {}, titel),
      afgekapt(rijen.length, 500, "afwijkende metingen"),
      rijen.length ? afwijkingTabel(rijen, [["Scherm", titel], ["Van (inclusief)", van], ["Tot (exclusief)", totIso], ["Product", bereik.product ?? "Alle producten"], ["Limiet", 500]]) : h("p", { class: "leeg" }, "Geen afwijkingen in deze periode."),
    ] as (Node | null)[]).filter((x): x is Node => x !== null));
  };
  const tegel = (getal: number | string, tekst: string, link?: string, nadruk = false) =>
    h(link ? "a" : "div", { class: nadruk ? "tegel kwaliteit-cijfer nadruk" : "tegel kwaliteit-cijfer", href: link }, h("span", { class: "tegel-getal" }, getal), h("span", { class: "tegel-tekst" }, tekst));
  toon(
    kop("Kwaliteit", `Afwijkingen, beoordelingen en herbewerkingen, ${PERIODES.find((p) => p.id === periode.id)!.naam.toLowerCase()}.`, periodeKeuze(overzicht, true, true)),
    h("div", { class: "tegels" },
      tegel(d.te_beoordelen, d.te_beoordelen === 1 ? "batch wacht op keurresultaat" : "batches wachten op keurresultaat", "#/kwaliteit/beoordelen", d.te_beoordelen > 0),
      tegel(afwijkend, `${wordFor(afwijkend, "afwijkende meting", "afwijkende metingen")} (${pct.toLocaleString("nl-NL", { maximumFractionDigits: 1 })}%)`, "#/kwaliteit/afwijkingen"),
      tegel(d.herbewerkingen, wordFor(d.herbewerkingen, "herbewerking", "herbewerkingen"), "#/kwaliteit/herbewerkingen"),
      tegel(d.afgekeurd, wordFor(d.afgekeurd, "batch afgekeurd", "batches afgekeurd"), "#/kwaliteit/herbewerkingen"),
      tegel(d.lots, wordFor(d.lots, "lot gemaakt", "lots gemaakt"), "#/kwaliteit/lotpaspoort"),
    ),
    h("section", { class: "blok kwaliteit-kaart" },
      h("h2", {}, `Afwijkingen ${perWoord(per)}`),
      groepen.some((w) => w.buiten_grens + w.buiten_tolerantie > 0)
        ? [h("p", { class: "sub" }, `Klik op een staaf voor de afwijkingen van die ${per}.`), afwijkingenPerWeek(groepen, (week) => void toonWeek(week), per), weekLijst]
        : h("p", { class: "leeg" }, "Geen afwijkingen in deze periode.")),
    h("section", { class: "blok kwaliteit-kaart" },
      h("h2", {}, "Velden met de meeste afwijkingen"),
      d.top_velden.length
        ? tabel(["Veld", "Stap", "Afwijkend", "Van metingen", ""], d.top_velden.map((v) => [
            h("strong", {}, `${v.veld} ${v.veldnaam}`), v.stap, h("span", { class: "getal" }, v.afwijkend), h("span", { class: "getal" }, v.waarden),
            controlChartLink(v.veld, "Regelkaart bekijken"),
          ]))
        : h("p", { class: "leeg" }, "Geen afwijkingen in deze periode.")),
  );
}

// ---------- Te beoordelen ----------
interface TeBeoordelen { batchnummer: string; sinds: string; reden: string; door: string; laatst_afgeronde_stap: string | null; afwijkingen: number }

interface KeuringRij { id: string; registratie_id: string; soort: "batch" | "lot"; nummer: string; product: string | null; stap: string; stapnaam: string; sinds: string; te_meten: number; afwijkingen: number; recipe_phase?: { element_code: string; element_name: string } | null }

export async function beoordelen() {
  const actueel = vastHouden();
  toon(kop("Te beoordelen"), laden());
  let rijen: TeBeoordelen[], keuringen: KeuringRij[];
  try { [rijen, keuringen] = await Promise.all([haal<TeBeoordelen[]>("/analyse/te-beoordelen"), haal<KeuringRij[]>("/keuringen")]); } catch (e) { return fout(e); }
  if (!actueel()) return;
  // #64: stappen die op de metingen en de vrijgave van Kwaliteit wachten. Meten en beslissen gebeurt in het invoerscherm (lab-pc).
  const wachtOpKwaliteit = h("section", { class: `blok kwaliteit-kaart${keuringen.length ? " kwaliteit-open action-needed" : ""}` }, h("h2", {}, `Wacht op Kwaliteit (${keuringen.length})`),
    keuringen.length
      ? [h("p", { class: "sub" }, "Deze batches en lots zijn afgerond maar gaan pas verder na de vrijgave. Meten en vrijgeven doe je in het invoerscherm, op de lab-pc."),
         tabel(["Batch of lot", "Product", "Stap", "Afgerond", "Volgende taak", "Nog te meten", "Afwijkend"], keuringen.map((k) => [
           h("a", { href: k.soort === "lot" ? `#/kwaliteit/lotpaspoort/${k.nummer}` : `#/kwaliteit/batch/${k.nummer}`, class: "sterk" }, k.nummer),
           k.product ?? "", h("div", {}, `${k.stap} ${k.stapnaam}`,
             k.recipe_phase && phaseDiffers(k.recipe_phase, k.stap, k.stapnaam) ? h("div", { class: "sub" }, `Receptfase ${k.recipe_phase.element_code} — ${k.recipe_phase.element_name}`) : null), datum(k.sinds), k.te_meten > 0 ? "Meten" : "Besluit nemen", h("span", { class: "getal" }, k.te_meten), h("span", { class: "getal" }, k.afwijkingen)]), "compact")]
      : h("p", { class: "leeg goed" }, "Er wachten geen metingen of besluiten op Kwaliteit."));
  // 90: wie alleen meet, ziet het meetwerk bovenaan.
  const measuringFirst = !magKeuren() && heeftRecht("inspection.record");
  toon(
    kop("Te beoordelen", magKeuren()
      ? "Batches die in beoordeling staan. OK geeft de batch vrij voor de volgende stap, NOK keurt hem af, Herbewerken stuurt hem terug naar een eerdere stap."
      : "Metingen die op Kwaliteit wachten, en batches in beoordeling. Het keurresultaat voert de kwaliteitsbeoordelaar in."),
    measuringFirst ? wachtOpKwaliteit : null,
    h("section", { class: `blok kwaliteit-kaart${rijen.length ? " action-needed" : ""}` }, h("h2", {}, `Batches in beoordeling (${rijen.length})`), rijen.length
      ? tabel(["Batch", "In beoordeling sinds", "Reden", "Door", "Laatst afgerond", "Afwijkingen", magKeuren() || magKeurHerbewerking() ? "Keurresultaat" : ""],
          rijen.map((r) => [
            h("a", { href: `#/kwaliteit/batch/${r.batchnummer}`, class: "sterk" }, r.batchnummer), datum(r.sinds), r.reden, r.door,
            r.laatst_afgeronde_stap ?? "Nog geen stap", h("span", { class: "getal" }, r.afwijkingen),
            magKeuren() || magKeurHerbewerking() ? h("div", { class: "knoppen-klein" }, magKeuren() ? keurKnoppen(r.batchnummer, beoordelen) : null, magKeurHerbewerking() ? herbewerkingKnop(r.batchnummer, beoordelen, true) : null) : "",
          ]))
      : h("p", { class: "leeg" }, "Er staan geen batches in beoordeling.")),
    measuringFirst ? null : wachtOpKwaliteit,
  );
}

// ---------- Paspoorten ----------
interface MeasurementEvidence {
  original_recorded_by?: string | null;
  original_recorded_at?: string | null;
  effective_recorded_by?: string | null;
  effective_recorded_at?: string | null;
}
function recordedBy(name?: string | null) { return name?.trim() || "Onbekend"; }
function recordedAt(moment?: string | null) { return moment ? datum(moment) : "Onbekend"; }

interface Regel extends MeasurementEvidence {
  registration_id?: string;
  batch_of_lot: string; stap: string; poging: number; herbewerking_reden: string | null; veld: string; veldnaam: string; eenheid: string | null;
  setting: number | null; gemeten: number; grens_min: number | null; grens_max: number | null; tolerantie: number | null; tolerantie_soort: string | null;
  markering: Markering; gecorrigeerd: boolean; operator: string; pc: string; afgerond_op: string | null; decimalen?: number | null;
  nageleverd?: boolean;
}

function recordedDate(value?: string | null): Date | null {
  if (!value) return null;
  const parsed = new Date(value);
  return Number.isFinite(parsed.getTime()) ? parsed : null;
}
function measurementExport(regels: (Regel & { lotnummer?: string | null; product?: string | null })[],
  title: string, context: [string, ExportCell][], lotnummer?: string, extra?: { headers: string[]; cells: (index: number) => ExportCell[] }): TypedTableExport {
  return {
    title, context: [...context, ["Betekenis meettijd", "Vastgelegd invoermoment, niet noodzakelijk fysieke meettijd"]],
    headers: ["Batch of lot", "Lot", "Product", "Stap", "Poging", "Registratie-ID", "Veld", "Veldnaam",
      "Instelling", "Gemeten", "Eenheid", "Ondergrens", "Bovengrens", "Tolerantie", "Tolerantiesoort", "Resultaat",
      "Oorspronkelijk ingevoerd door", "Oorspronkelijk invoermoment (UTC)", "Gecorrigeerd", "Correctie door", "Correctiemoment (UTC)", "Papier", ...(extra?.headers ?? [])],
    rows: regels.map((r, index) => [r.batch_of_lot, r.lotnummer ?? lotnummer ?? null, r.product ?? null, r.stap, r.poging, r.registration_id ?? null,
      r.veld, r.veldnaam, r.setting, r.gemeten, r.eenheid, r.grens_min, r.grens_max, r.tolerantie, r.tolerantie_soort, markeringTekst[r.markering],
      recordedBy(r.original_recorded_by), recordedDate(r.original_recorded_at), r.gecorrigeerd ? "Ja" : "Nee",
      r.gecorrigeerd ? recordedBy(r.effective_recorded_by) : null, r.gecorrigeerd ? recordedDate(r.effective_recorded_at) : null,
      r.nageleverd === undefined ? "Onbekend" : r.nageleverd ? "Ja" : "Nee", ...(extra?.cells(index) ?? [])])
  };
}

/** Tabel met metingen. Met een lotnummer is het resultaat van een afwijking een knop die de meting openklapt (#56). */
function regelsTabel(regels: Regel[], metBatch: boolean, lotnummer?: string, selection = "Alle metingen", detailLot = lotnummer) {
  const koppen = ["Stap", ...(metBatch ? ["Batch of lot"] : []), "Veld", "Instelling", "Gemeten", "Grenzen", "Resultaat", "Oorspronkelijk ingevoerd door", "Oorspronkelijk invoermoment", "Correctie door", "Correctiemoment"];
  return tabel(
    koppen,
    regels.map((r) => [
      `${r.stap}${r.poging > 1 ? ` (poging ${r.poging})` : ""}`,
      ...(metBatch ? [r.batch_of_lot] : []),
      `${r.veld} ${r.veldnaam}`,
      h("span", { class: "getal" }, r.setting !== null ? toonGetal(r.setting, r.decimalen) : ""),
      h("span", { class: "getal" }, `${toonGetal(r.gemeten, r.decimalen)}${r.eenheid ? ` ${readableUnit(r.eenheid)}` : ""}`, r.gecorrigeerd ? h("span", { class: "noot" }, " gecorrigeerd") : ""),
      grenzen(r), detailLot && r.markering !== "ok" ? metingKnop(detailLot, r, koppen.length) : label(r.markering), recordedBy(r.original_recorded_by) + (r.nageleverd ? " (papier)" : ""), recordedAt(r.original_recorded_at),
      r.gecorrigeerd ? recordedBy(r.effective_recorded_by) : "", r.gecorrigeerd ? recordedAt(r.effective_recorded_at) : "",
    ]),
    "compact", measurementExport(regels, `${lotnummer ?? regels[0]?.batch_of_lot ?? "Paspoort"} - ${selection}`, [
      ["Scherm", "Paspoort"], ["Lot", lotnummer ?? null], ["Selectie", selection], ["Batch", metBatch ? null : regels[0]?.batch_of_lot ?? null]
    ], lotnummer),
  );
}

interface MetingDetail extends MeasurementEvidence {
  batch_of_lot: string; stap: string; stapnaam: string; poging: number; herbewerking_reden: string | null; veld: string; veldnaam: string; soort: string;
  eenheid: string | null; decimalen: number | null; operator: string; pc: string; gestart_op: string; afgerond_op: string | null; product: string | null;
  versies: { setting: number | null; gemeten: number; grens_min: number | null; grens_max: number | null; tolerantie: number | null; tolerantie_soort: string | null;
    markering: Markering; ingevoerd_op: string; door: string; correctie_reden: string | null; is_original?: boolean; is_effective?: boolean }[];
  besluiten: { besluit: string; reden: string; besloten_door: string; besloten_op: string }[];
  herbewerkingen: { stap: string; poging: number; reden: string | null; gestart_op: string }[];
}

/** Knop op het resultaat: klapt onder de regel de meting open, met correcties en het keurresultaat. */
function metingKnop(lotnummer: string, r: Regel, kolommen: number): Node {
  const knop = h("button", { type: "button", class: "label-knop", "aria-expanded": "false", "aria-label": `${markeringTekst[r.markering]}: ${r.veld} van ${r.batch_of_lot} bekijken` },
    label(r.markering), h("span", { class: "label-pijl", "aria-hidden": "true" }, "▸")) as HTMLButtonElement;
  knop.addEventListener("click", async () => {
    const rij = knop.closest("tr")!;
    const open = rij.nextElementSibling?.classList.contains("meting-detail") ? rij.nextElementSibling : null;
    if (open) { open.remove(); knop.setAttribute("aria-expanded", "false"); return; }
    const vak = h("td", { colspan: String(kolommen) }, laden());
    rij.after(h("tr", { class: "meting-detail" }, vak));
    knop.setAttribute("aria-expanded", "true");
    try {
      const m = await haal<MetingDetail>(`/lots/${encodeURIComponent(lotnummer)}/meting${qs({ nummer: r.batch_of_lot, stap: r.stap, poging: r.poging, veld: r.veld, registration_id: r.registration_id })}`);
      vak.replaceChildren(metingDetail(m));
    } catch (e) { vak.replaceChildren(h("p", { class: "leeg" }, (e as Error).message)); }
  });
  return knop;
}

function metingDetail(m: MetingDetail): Node {
  if (!m.versies.length) return h("p", { class: "leeg" }, "Geen meetversies beschikbaar.");
  const effective = m.versies.filter(v => v.is_effective === true);
  const roots = m.versies.filter(v => v.is_original === true);
  const nu = effective.length === 1 && roots.length === 1 ? effective[0] : null;
  const g = (n: number | null) => (n === null ? "" : toonGetal(n, m.decimalen));
  const eenheid = m.eenheid ? ` ${m.eenheid}` : "";
  const verschil = nu && nu.setting !== null ? nu.gemeten - nu.setting : null;
  const isBatch = isBatchNumber(m.batch_of_lot);
  return h("div", { class: "meting-vak" },
    h("dl", { class: "feiten" },
      h("div", {}, h("dt", {}, "Meting"), h("dd", {}, `${m.veld} ${m.veldnaam}, ${m.stap} ${m.stapnaam}${m.poging > 1 ? ` (poging ${m.poging})` : ""}`)),
      h("div", {}, h("dt", {}, "Geldende meetwaarde"), h("dd", {}, nu ? `${g(nu.gemeten)}${eenheid}` : "Niet eenduidig vastgesteld",
        nu && nu.setting !== null ? ` bij instelling ${g(nu.setting)}${eenheid} (verschil ${verschil! > 0 ? "+" : ""}${toonGetal(verschil!, m.decimalen)}${eenheid})` : "")),
      h("div", {}, h("dt", {}, "Grenzen toen"), h("dd", {}, nu ? grenzen({ ...nu, eenheid: m.eenheid }) || "Geen" : "Onbekend")),
      h("div", {}, h("dt", {}, "Oorspronkelijke invoer"), h("dd", {}, `${recordedAt(m.original_recorded_at)} door ${recordedBy(m.original_recorded_by)}`)),
      h("div", {}, h("dt", {}, "Laatste vastlegging"), h("dd", {}, `${recordedAt(m.effective_recorded_at)} door ${recordedBy(m.effective_recorded_by)}`)),
      h("div", {}, h("dt", {}, "Stapregistratie"), h("dd", {}, `Gestart ${datum(m.gestart_op)} · afgerond ${datum(m.afgerond_op) || "nog niet"} · pc ${m.pc}${m.product ? ` · product ${m.product}` : ""}`))),
    m.versies.length > 1 || !nu
      ? h("div", {}, h("h3", {}, "Meetversies en correcties"),
          h("ol", { class: "meting-versies" }, m.versies.map(v =>
            h("li", {}, h("strong", {}, v.is_original === true ? "Oorspronkelijk" : v.is_original === false ? "Correctie" : "Versie"),
              v === nu ? " · Geldend" : "", ` · ${datum(v.ingevoerd_op)}: ${g(v.gemeten)}${eenheid} `, label(v.markering), ` door ${recordedBy(v.door === "?" ? null : v.door)}`,
              v.correctie_reden ? h("div", { class: "sub" }, `Reden: ${v.correctie_reden}`) : null))))
      : null,
    isBatch
      ? h("div", {}, h("h3", {}, "Beoordeling van de batch"),
          m.besluiten.length
            ? h("ul", { class: "meting-versies" }, m.besluiten.map((b) =>
                h("li", {}, h("strong", {}, besluitTekst[b.besluit] ?? b.besluit), ` op ${kort(b.besloten_op)} door ${b.besloten_door}`, h("div", { class: "sub" }, `Reden: ${b.reden}`))))
            : h("p", { class: "sub" }, "Deze batch is niet in beoordeling geweest; er is geen keurresultaat."),
          h("p", {}, h("a", { href: `#/kwaliteit/batch/${m.batch_of_lot}` }, `Batch ${m.batch_of_lot} bekijken`)))
      : h("div", {}, h("h3", {}, "Herbewerking van het lot"),
          m.herbewerkingen.length
            ? h("ul", { class: "meting-versies" }, m.herbewerkingen.map((x) =>
                h("li", {}, h("strong", {}, `${x.stap} opnieuw (poging ${x.poging})`), ` vanaf ${kort(x.gestart_op)}`, x.reden ? h("div", { class: "sub" }, `Reden: ${x.reden}`) : null)))
            : h("p", { class: "sub" }, "Het lot is niet herbewerkt.")));
}

interface Lot { lotnummer: string; status: string; aangemaakt_op: string; batches: string[]; direct_lot?: boolean; product?: string | null; afwijkingen?: number; herbewerkingen?: number }
const lotStatus: Record<string, string> = { in_productie: "In productie", gereed: "Gereed", geblokkeerd: "Geblokkeerd", vervallen: "Vervallen" };

export async function lotpaspoort(nummer?: string) {
  if (nummer) return toonLotpaspoort(nummer);
  const actueel = vastHouden();
  const zoek = h("input", { id: "zoek-lot", type: "text", placeholder: "Lot- of batchnummer, of een deel ervan", autocomplete: "off" }) as HTMLInputElement;
  const lijst = h("div", {}, laden());
  // Alleen het antwoord op de laatste zoekopdracht tonen; een trager eerder antwoord mag dat niet overschrijven.
  let laatste = 0;
  const laad = async () => {
    const mijn = ++laatste;
    try {
      const lots = await haal<Lot[]>(`/lots${qs({ zoek: zoek.value.trim(), product: gekozenProduct.code ?? "", limiet: 30 })}`);
      if (!actueel() || mijn !== laatste) return;
      lijst.replaceChildren(lots.length
        ? tabel(["Lot", "Product", "Status", "Gemaakt", "Batches", "Afwijkingen", "Herbewerkingen"], lots.map((l) => [
            h("a", { href: `#/kwaliteit/lotpaspoort/${l.lotnummer}`, class: "sterk" }, l.lotnummer), l.product ?? "", lotStatus[l.status] ?? l.status, datum(l.aangemaakt_op),
            l.direct_lot ? "Zonder batches" : l.batches.join(", "), h("span", { class: l.afwijkingen ? "getal let-op" : "getal" }, l.afwijkingen ?? 0), h("span", { class: "getal" }, l.herbewerkingen ?? 0),
          ]))
        : h("p", { class: "leeg" }, "Geen lots gevonden."));
    } catch (e) { if (actueel() && mijn === laatste) lijst.replaceChildren(h("p", { class: "leeg" }, (e as Error).message)); }
  };
  let timer: number | undefined;
  zoek.addEventListener("input", () => { clearTimeout(timer); timer = window.setTimeout(laad, 250); });
  toon(
    kop("Lotpaspoort", "Alles over één lot en zijn batches. Zoek op lotnummer of op een batch die erin zit."),
    h("div", { class: "filters" }, h("label", { for: "zoek-lot", class: "filter breed" }, "Zoeken", zoek), productKeuze(() => void laad())),
    lijst,
  );
  await laad();
  zoek.focus();
}

function formationSection(number: string, active: () => boolean) {
  return genealogyPanel({
    number, active, token: () => sessie.token, scope: rechten,
    fetch: signal => stuur("GET", `/lots/${encodeURIComponent(number)}/genealogy`, undefined, undefined, signal),
    excel(data) {
      const selection: TypedSheet = { naam: "Selectie", typed: true, koppen: ["Kenmerk", "Waarde"], rijen: [
        ["Lot", data.lot.number], ["Lot-ID", data.lot.id], ["Schemaversie", data.schema_version],
        ["Gelezen op (UTC)", data.read_at], ["Gelezen op (Excel UTC)", new Date(data.read_at)],
        ["Filter", "Alle registraties van dit lot en zijn batches"],
      ] };
      // B1-F06: exact ISO text stays next to a typed Excel date for every time field (also a standalone
      // Besluitmoment); counts numeric, identifiers text. Types come from the source field, not the label.
      const sheets = tables(data).map(({ title, rows, headers, status, kinds }): TypedSheet => {
        selection.rijen.push([title, status]);
        const times = headers.filter(key => kinds[key] === "time");
        return { naam: title, typed: true, koppen: ["Sectiestatus", ...headers, ...times.map(key => key + " (Excel UTC)")],
          rijen: rows.length ? rows.map(row => [status, ...headers.map(key => row[key] ?? null),
            ...times.map(key => typeof row[key] === "string" && Number.isFinite(Date.parse(String(row[key]))) ? new Date(String(row[key])) : null)]) : [[status]] };
      });
      downloadXlsx(xlsxBladen([selection, ...sheets]), number + "-genealogie.xlsx");
    },
  });
}

async function toonLotpaspoort(nummer: string) {
  const actueel = vastHouden();
  toon(kop(`Lot ${nummer}`), laden());
  let lot: Lot, pas: { aantal_afwijkingen: number; regels: Regel[]; grondstoffen?: GsPaspoort[] }, herb: Herbewerking[];
  try {
    [lot, pas, herb] = await Promise.all([haal<Lot>(`/lots/${nummer}`),
      haal<{ aantal_afwijkingen: number; regels: Regel[]; grondstoffen?: GsPaspoort[] }>(`/lots/${nummer}/paspoort`),
      haal<Herbewerking[]>(`/herbewerkingen${qs({ nummer })}`)]);
  } catch (e) { return fout(e, `Lot ${nummer}`); }
  if (!actueel()) return;
  // D199: een lot zonder batches heeft geen samenstelling, wel een uitgifte en een vastgezet recept.
  let direct: DirectLot | null = null;
  if (lot.direct_lot) {
    try { direct = await haal<DirectLot | null>(`/lots/${encodeURIComponent(nummer)}/direct`); } catch (e) { return fout(e, `Lot ${nummer}`); }
    if (!actueel()) return;
  }
  const afw = pas.regels.filter((r) => r.markering !== "ok");
  const opnieuw = () => toonLotpaspoort(nummer);
  const openHerb = herb.some((x) => x.stand === "te_plannen" || x.stand === "gepland");
  toon(
    h("p", { class: "terug" }, h("a", { href: "#/kwaliteit/lotpaspoort" }, "Alle lots")),
    kop(`Lotpaspoort ${lot.lotnummer}`,
      `${lotStatus[lot.status] ?? lot.status}, gemaakt ${datum(lot.aangemaakt_op)}`,
      h("div", { class: "knoppen-klein" },
        h("a", { class: "knop knop-stil", href: `#/etiketten/printer/${encodeURIComponent(lot.lotnummer)}` }, "Etiket"),
        h("a", { class: "knop knop-stil", href: `#/kwaliteit/certificaat/${encodeURIComponent(lot.lotnummer)}` }, "Certificaat"),
        magHerbewerkingProduct(lot.product ?? null) && ["in_productie", "gereed"].includes(lot.status) && !openHerb ? herbewerkingKnop(lot.lotnummer, opnieuw) : null,
        h("button", { class: "knop", onclick: () => window.print() }, "Afdrukken"))),
    h("dl", { class: "feiten" },
      h("div", {}, h("dt", {}, "Batches"), h("dd", {}, lot.direct_lot ? "Zonder batches gemaakt" : lot.batches.flatMap((b, i) => [i ? ", " : "", h("a", { href: `#/kwaliteit/batch/${b}` }, b)]))),
      h("div", {}, h("dt", {}, "Afwijkingen"), h("dd", {}, pas.aantal_afwijkingen === 0 ? "Geen" : String(pas.aantal_afwijkingen))),
      h("div", {}, h("dt", {}, "Herbewerkingen"), h("dd", {}, herb.length ? herb.map((r) => `${r.stap}: ${r.reden} (${STAND[r.stand].toLowerCase()})`).join("; ") : "Geen")),
      h("div", {}, h("dt", {}, "Metingen"), h("dd", {}, String(pas.regels.length))),
    ),
    h("p", { class: "sub" }, "De invoermomenten komen uit de meetregistraties, niet uit de afronding of keuring. Bij papieren nainvoer is de vastgelegde tijd niet noodzakelijk de fysieke meettijd."),
    h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Afwijkingen"),
      afw.length ? [h("p", { class: "sub" }, "Klik op een resultaat voor de meting, correcties en het keurresultaat."), regelsTabel(afw, true, lot.lotnummer, "Afwijkingen")]
        : h("p", { class: "leeg goed" }, lot.direct_lot ? "Geen afwijkingen in dit lot." : "Geen afwijkingen in dit lot en zijn batches.")),
    // #161: afwijkingen blijven bovenaan het lotpaspoort; de genealogie (H3a) volgt direct daaronder.
    !lot.direct_lot ? formationSection(nummer, actueel) : direct ? h("section", { class: "blok kwaliteit-kaart", id: "direct-lot" },
      h("div", { class: "blok-kop" }, h("h2", {}, "Recept en uitvoering"), lotHoldButton(direct, opnieuw, actueel)),
      h("p", {}, lotSource(direct)), direct.external_reference ? h("p", { class: "sub" }, `Externe referentie ${direct.external_reference}`) : null,
      lotHoldText(direct), lotSteps(direct, tabel as never), h("h3", {}, "Werkuitgifte"), lotDispatches(direct, tabel as never)) : null,
    herb.length ? h("section", { class: "blok kwaliteit-kaart geen-print" }, h("h2", {}, "Herbewerkingen"), herbewerkingTabel(herb, opnieuw, false)) : null,
    pas.grondstoffen?.length
      ? h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Grondstoffen"),
          tabel(["Stap", "Batch of lot", "Grondstof", "Partij", "Hoeveelheid"], pas.grondstoffen.map((g) => [
            g.stap, g.batch_of_lot, `${g.grondstof} ${g.grondstofnaam}`,
            h("span", {}, h("a", { href: `#/kwaliteit/grondstoffen/${encodeURIComponent(g.partij)}`, class: "sterk" }, g.partij), g.gecorrigeerd ? " (gecorrigeerd)" : ""),
            g.hoeveelheid !== null ? `${toonGetal(g.hoeveelheid)}${g.eenheid ? ` ${readableUnit(g.eenheid)}` : ""}` : h("span", { class: "sub" }, "Niet vastgelegd")]), "compact"))
      : null,
    h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Metingen binnen grenzen"),
      h("details", { class: "meer" }, h("summary", {}, pas.regels.length - afw.length === 1 ? "Eén meting binnen de grenzen tonen" : `Alle ${pas.regels.length - afw.length} metingen binnen de grenzen tonen`),
        regelsTabel(pas.regels.filter((r) => r.markering === "ok").sort((a, b) => a.stap.localeCompare(b.stap, "nl", { numeric: true }) || a.batch_of_lot.localeCompare(b.batch_of_lot)), true, lot.lotnummer, "Metingen binnen grenzen"))),
    h("p", { class: "afdruk-voet" }, `Afgedrukt ${formatDateTime(new Date().toISOString())} door ${sessie.naam}. Fictieve gegevens.`),
  );
}

interface BatchPaspoort {
  work_context?: WorkContext; inspections?: { registration_id: string; step: string; step_name: string; attempt: number; status: string; decided_by: string | null; decided_at: string | null; reason: string | null }[];
  batchnummer: string; status: string; lotnummer: string | null; aantal_afwijkingen: number;
  besluiten: { besluit: string; reden: string; besloten_door: string; besloten_op: string }[]; regels: Regel[];
}
const batchStatus: Record<string, string> = { gepland: "Gepland", in_productie: "In productie", in_beoordeling: "In beoordeling", in_lot: "In een lot", afgekeurd: "Afgekeurd" };
const inspectionText: Record<string, string> = { open: "Wacht op Kwaliteit", vrijgegeven: "Vrijgegeven", afgekeurd: "Afgekeurd", herbewerken: "Herbewerken" };
const besluitTekst: Record<string, string> = { in_beoordeling: "In beoordeling gezet", vrijgegeven: "Keurresultaat OK, vrijgegeven", afgekeurd: "Keurresultaat NOK, afgekeurd", herbewerken: "Keurresultaat herbewerken" };

export async function batch(nummer: string) {
  const actueel = vastHouden();
  toon(kop(`Batch ${nummer}`), laden());
  let b: BatchPaspoort, herb: Herbewerking[];
  try {
    [b, herb] = await Promise.all([haal<BatchPaspoort>(`/batches/${nummer}/paspoort`), haal<Herbewerking[]>(`/herbewerkingen${qs({ nummer })}`)]);
  } catch (e) { return fout(e, `Batch ${nummer}`); }
  if (!actueel()) return;
  const opnieuw = () => batch(nummer);
  const openHerb = herb.some((x) => x.stand === "te_plannen" || x.stand === "gepland");
  toon(
    kop(`Batch ${b.batchnummer}`,
      h("span", {}, b.lotnummer ? ["In lot ", h("a", { href: `#/kwaliteit/lotpaspoort/${b.lotnummer}` }, b.lotnummer)] : batchStatus[b.status] ?? b.status,
        workContextText(b.work_context, { product: true }) ? ` · ${workContextText(b.work_context, { product: true })}` : null),
      h("div", { class: "knoppen-klein" },
      b.status === "in_beoordeling" && magKeuren() ? keurKnoppen(b.batchnummer, opnieuw) : null,
      b.status === "in_beoordeling" && magKeurHerbewerking() ? herbewerkingKnop(b.batchnummer, opnieuw, true) : null,
      b.status === "in_productie" && magHerbewerken() && !openHerb ? herbewerkingKnop(b.batchnummer, opnieuw) : null,
      b.status === "in_productie" && heeftRecht("execution.hold", "inspection.hold")
        ? h("button", { class: "knop", onclick: async () => {
            const r = await vraag(`${b.batchnummer} in beoordeling zetten`, [{ naam: "reden", label: "Reden" }], "In beoordeling zetten");
            if (!r) return;
            try { await stuur("POST", `/batches/${b.batchnummer}/besluiten`, { besluit: "in_beoordeling", reden: r.reden }); opnieuw(); }
            catch (e) { melding((e as Error).message, "fout"); }
          } }, "In beoordeling zetten")
        : null)),
    herb.length ? h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Herbewerkingen"), herbewerkingTabel(herb, opnieuw, false)) : null,
    b.status === "in_lot" && b.lotnummer && magHerbewerken() ? h("p", { class: "sub" }, "Deze batch zit in een lot. Herbewerken gaat vanaf nu via het ", h("a", { href: `#/kwaliteit/lotpaspoort/${b.lotnummer}` }, "lotpaspoort"), ".") : null,
    b.inspections?.length
      ? h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Keuringen"),
          tabel(["Stap", "Uitkomst", "Door", "Wanneer", "Reden"], b.inspections.map((k) => [`${k.step} ${k.step_name}${k.attempt > 1 ? ` (poging ${k.attempt})` : ""}`,
            inspectionText[k.status] ?? k.status, k.decided_by ?? "", datum(k.decided_at), k.reason ?? ""]), "compact"))
      : null,
    b.besluiten.length
      ? h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Besluiten"),
          h("ol", { class: "tijdlijn" }, b.besluiten.map((d) => h("li", {}, h("strong", {}, besluitTekst[d.besluit] ?? d.besluit), h("span", {}, `${d.reden}, ${d.besloten_door}, ${datum(d.besloten_op)}`)))))
      : null,
    h("p", { class: "sub" }, "Oorspronkelijke invoer en eventuele correctie staan apart. Een stapafronding of kwaliteitsbesluit geldt niet als meettijd. Bij papieren nainvoer is de fysieke meettijd niet afzonderlijk bewezen."),
    h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, b.aantal_afwijkingen ? `Metingen (${b.aantal_afwijkingen} afwijkend, bovenaan)` : "Metingen"),
      b.regels.length ? regelsTabel(b.regels, false, undefined, "Alle metingen") : h("p", { class: "leeg" }, "Nog geen metingen.")),
  );
}

// ---------- Afwijkingen ----------
interface Afwijking extends Regel { lotnummer: string | null; ingevoerd_op: string; product?: string | null; registration_id?: string;
  recipe?: { code: string; revision: number } | null; notes?: { id: string; note: string; written_by: string; written_at: string; current: boolean }[]; correction_open?: boolean;
  inspection?: { status: string; decided_by: string | null; decided_at: string | null } | null; subject_status?: string | null }
/** D193 (95): hoe ver de beoordeling van de meting is. */
function deviationState(r: Afwijking): string {
  if (r.correction_open) return "Tikfout gemeld, wacht op beoordeling";
  if (r.subject_status === "in_beoordeling") return "Batch in beoordeling";
  if (r.inspection) {
    const by = r.inspection.decided_by ? ` door ${r.inspection.decided_by}` : "";
    return ({ open: "Wacht op besluit", vrijgegeven: `Stap vrijgegeven${by}`, afgekeurd: `Afgekeurd${by}`, herbewerken: `Herbewerken${by}` } as Record<string, string>)[r.inspection.status] ?? r.inspection.status;
  }
  return r.subject_status === "afgekeurd" ? "Batch afgekeurd" : r.subject_status === "geblokkeerd" ? "Lot geblokkeerd" : "Geen keuring in deze stap";
}
const deviationNotes = (r: Afwijking) => (r.notes ?? []).map((n) => `${n.note} (${n.written_by}, ${kort(n.written_at)}${n.current ? "" : "; bij de vorige waarde"})`).join("; ");
let filterStap = "", filterSoort = "";

export async function afwijkingen() {
  const actueel = vastHouden();
  toon(kop("Afwijkingen"), laden());
  let rijen: Afwijking[], stappen: Stap[];
  const query = { ...periode.bereik(), stapcode: filterStap, markering: filterSoort };
  try {
    [rijen, stappen] = await Promise.all([
      haal<Afwijking[]>(`/analyse/afwijkingen${qs(query)}`),
      haal<Stap[]>("/config/stappen"),
    ]);
  } catch (e) { return fout(e); }
  if (!actueel()) return;
  const stapSel = h("select", { id: "f-stap", onchange: (e: Event) => { filterStap = (e.target as HTMLSelectElement).value; afwijkingen(); } },
    h("option", { value: "" }, "Alle stappen"), stappen.map((s) => h("option", { value: s.code, selected: s.code === filterStap }, s.naam)));
  const soortSel = h("select", { id: "f-soort", onchange: (e: Event) => { filterSoort = (e.target as HTMLSelectElement).value; afwijkingen(); } },
    h("option", { value: "" }, "Beide"), h("option", { value: "buiten_tolerantie", selected: filterSoort === "buiten_tolerantie" }, "Buiten tolerantie"),
    h("option", { value: "buiten_grens", selected: filterSoort === "buiten_grens" }, "Buiten grens"));
  toon(
    kop("Afwijkingen", "Metingen buiten tolerantie of buiten grens, nieuwste eerst."),
    h("div", { class: "filters" }, periodeKeuze(afwijkingen), h("label", { for: "f-stap", class: "filter" }, "Stap", stapSel), h("label", { for: "f-soort", class: "filter" }, "Soort", soortSel),
      h("span", { class: "sub" }, `${rijen.length} ${rijen.length === 1 ? "meting" : "metingen"}`)),
    afgekapt(rijen.length, 500, "afwijkende metingen"),
    rijen.length
      ? afwijkingTabel(rijen, [["Scherm", "Afwijkingen"], ["Van (inclusief)", query.van ?? "Geen ondergrens"], ["Tot (exclusief)", "Geen bovengrens"], ["Product", query.product ?? "Alle producten"], ["Stap", query.stapcode || "Alle stappen"], ["Resultaat", query.markering || "Beide"], ["Limiet", 500]])
      : h("p", { class: "leeg goed" }, "Geen afwijkingen met deze filters."),
  );
}

/** Tabel met afwijkende metingen (scherm Afwijkingen en de weeklijst in het overzicht). */
function afwijkingTabel(rijen: Afwijking[], context: [string, ExportCell][]) {
  return tabel(["Laatste vastlegging", "Batch of lot", "Lot", gekozenProduct.code ? "Recept" : "Product en recept", "Stap", "Veld", "Instelling", "Gemeten", "Grenzen", "Resultaat", "Stand en toelichting", "Oorspronkelijk ingevoerd door", "Oorspronkelijk invoermoment", "Correctie door", ""],
          rijen.map((r) => [
            recordedAt(r.effective_recorded_at),
            h("a", { href: !isBatchNumber(r.batch_of_lot) ? `#/kwaliteit/lotpaspoort/${r.batch_of_lot}` : `#/kwaliteit/batch/${r.batch_of_lot}` }, r.batch_of_lot),
            r.lotnummer ? h("a", { href: `#/kwaliteit/lotpaspoort/${r.lotnummer}` }, r.lotnummer) : "",
            h("span", {}, gekozenProduct.code ? null : r.product ?? "", r.recipe ? h("span", { class: "sub" }, ` ${r.recipe.code} · revisie ${r.recipe.revision}`) : null),
            `${r.stap}${r.poging > 1 ? ` (${r.poging})` : ""}`, `${r.veld} ${r.veldnaam}`,
            h("span", { class: "getal" }, r.setting !== null ? toonGetal(r.setting, r.decimalen) : ""),
            h("span", { class: "getal" }, `${toonGetal(r.gemeten, r.decimalen)}${r.eenheid ? ` ${readableUnit(r.eenheid)}` : ""}`),
            grenzen(r), label(r.markering), h("span", { class: "deviation-state" }, deviationState(r), deviationNotes(r) ? h("span", { class: "sub" }, `. Toelichting: ${deviationNotes(r)}`) : null), recordedBy(r.original_recorded_by) + (r.nageleverd ? " (papier)" : ""), recordedAt(r.original_recorded_at),
            r.gecorrigeerd ? recordedBy(r.effective_recorded_by) : "", controlChartLink(r.veld, "Regelkaart"),
          ]), "compact", measurementExport(rijen, "Afwijkingen - " + String(context.find(([key]) => key === "Product")?.[1] ?? "Alle producten"), context, undefined,
            { headers: ["Recept", "Receptrevisie", "Stand", "Toelichting"], cells: (i) => [rijen[i].recipe?.code ?? null, rijen[i].recipe?.revision ?? null, deviationState(rijen[i]), deviationNotes(rijen[i]) || null] }));
}

/** Voorstel 8 (W46-12, D154): de regelkaart vervangt "Trend per veld". De link opent in Kwaliteit;
 *  een procesmeting gaat daar door naar Process Engineering. Zonder leesrecht op regelkaarten geen link. */
function controlChartLink(veld: string, tekst: string): Node | string {
  if (!(magProcesregelkaarten() || magProductregelkaarten())) return "";
  return h("a", { href: `#/kwaliteit/regelkaarten/${veld}` }, tekst);
}

// ---------- Herbewerkingen en afkeur ----------
export async function herbewerkingen() {
  const actueel = vastHouden();
  toon(kop("Herbewerkingen en afkeur"), laden());
  type Afk = { batchnummer: string; reden: string; door: string; afgekeurd_op: string; in_beoordeling_reden: string | null; laatst_afgeronde_stap: string | null };
  let herb: Herbewerking[], afk: Afk[];
  try {
    [herb, afk] = await Promise.all([haal<Herbewerking[]>(`/herbewerkingen${qs(periode.bereik())}`), haal<Afk[]>(`/analyse/afkeur${qs(periode.bereik())}`)]);
  } catch (e) { return fout(e); }
  if (!actueel()) return;
  const perReden = (lijst: { reden: string }[]) => {
    const m = new Map<string, number>();
    lijst.forEach((x) => m.set(x.reden, (m.get(x.reden) ?? 0) + 1));
    return [...m.entries()].sort((a, b) => b[1] - a[1]).map(([r, n]) => `${r} (${n})`).join(", ");
  };
  // #61: wat nog niet klaar is staat er altijd (ook van voor de periode); de rest als hij in de periode is aangemaakt.
  const lopend = herb.filter((x) => ["te_plannen", "gepland", "bezig"].includes(x.stand));
  const afgerond = herb.filter((x) => !lopend.includes(x));
  const telStand = (st: Herbewerking["stand"]) => herb.filter((x) => x.stand === st).length;
  toon(
    kop("Herbewerkingen en afkeur",
      magHerbewerken() ? "Een herbewerking maak je aan bij de batch of in het lotpaspoort, of als keurresultaat bij Te beoordelen." : "Kwaliteit en de productiemanager maken herbewerkingen aan.",
      periodeKeuze(herbewerkingen)),
    h("div", { class: "tegels" },
      ...([["te_plannen", "nog te plannen"], ["gepland", "gepland"], ["bezig", "bezig"]] as [Herbewerking["stand"], string][])
        .map(([st, t]) => h("div", { class: `tegel kwaliteit-cijfer${st === "te_plannen" && telStand(st) ? " let-op" : ""}` }, h("span", { class: "tegel-getal" }, telStand(st)), h("span", { class: "tegel-tekst" }, `${wordFor(telStand(st), "herbewerking", "herbewerkingen")} ${t}`)))),
    h("section", { class: `blok kwaliteit-kaart${lopend.length ? " action-needed" : ""}` }, h("h2", {}, `Lopende herbewerkingen (${lopend.length})`),
      lopend.length ? herbewerkingTabel(lopend, herbewerkingen) : h("p", { class: "leeg goed" }, "Er loopt geen herbewerking.")),
    h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, `Afgeronde en ingetrokken herbewerkingen (${afgerond.length})`),
      afgerond.length ? [h("p", { class: "sub" }, `Redenen: ${perReden(afgerond)}`), herbewerkingTabel(afgerond, herbewerkingen)]
        : h("p", { class: "leeg goed" }, "Geen afgeronde herbewerkingen in deze periode.")),
    h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, `Afgekeurde batches (${afk.length})`),
      afk.length ? [h("p", { class: "sub" }, `Redenen: ${perReden(afk)}`),
        tabel(["Afgekeurd", "Batch", "Reden", "Door", "In beoordeling gezet om", "Laatst afgeronde stap"], afk.map((r) => [datum(r.afgekeurd_op),
          h("a", { href: `#/kwaliteit/batch/${r.batchnummer}`, class: "sterk" }, r.batchnummer), r.reden, r.door, r.in_beoordeling_reden ?? "", r.laatst_afgeronde_stap ?? ""]))]
        : h("p", { class: "leeg goed" }, "Geen afgekeurde batches in deze periode.")),
  );
}

// ---------- Grondstoffen terugzoeken ----------
interface GsPaspoort { batch_of_lot: string; stap: string; grondstof: string; grondstofnaam: string; partij: string; hoeveelheid: number | null; eenheid: string | null; gecorrigeerd: boolean }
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
              h("div", { class: "tegels" },
                h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, batches.length), h("span", { class: "tegel-tekst" }, batches.length === 1 ? "batch" : "batches")),
                h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, lots.length), h("span", { class: "tegel-tekst" }, lots.length === 1 ? "lot" : "lots")),
                h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, new Set(r.map((x) => x.partij)).size), h("span", { class: "tegel-tekst" }, wordFor(new Set(r.map((x) => x.partij)).size, "partij gevonden", "partijen gevonden")))),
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

// ---------- Regelkaarten ----------
type SpcPurpose = "process" | "product";
type SpcPortal = "kwaliteit" | "engineering";
interface RkOverzicht { veld: string; naam: string; stap: string; soort: string; eenheid: string | null; purpose?: SpcPurpose; n: number; voorlopig: boolean; signalen: number; laatste_signaal: string | null; cpk: number | null; limits?: string; grenzen_per_product?: boolean }
interface RkDetail {
  veld: { code: string; naam: string; stap: string; soort: string; eenheid: string | null; purpose?: SpcPurpose; grens_min: number | null; grens_max: number | null; decimalen: number | null; grenzen_per_product?: boolean };
  getekend: "gemeten" | "afwijking_van_setting";
  punten: RkPunt[]; gemiddelde: number | null; sigma: number | null; bovengrens: number | null; ondergrens: number | null;
  mr_gemiddeld: number | null; mr_bovengrens: number | null; cpk: number | null; limits?: "none" | "same" | "different"; voorlopig: boolean; min_metingen: number; regels: Record<string, string>;
}
function cpkLabel(c: number | null) {
  if (c === null) return h("span", { class: "sub" }, "–");
  const klasse = c >= 1.33 ? "label-ok" : c >= 1 ? "label-tol" : "label-grens";
  const tekst = c >= 1.33 ? "ruim" : c >= 1 ? "krap" : "te krap";
  return h("span", { class: `label ${klasse}` }, `${toonGetal(c)} ${tekst}`);
}

/** Uitleg bij de regelkaarten, op het scherm zelf (#57). De regels zelf staan in de API (REGELS); dit is de uitleg erbij. */
function regelkaartUitleg(): Node {
  return h("details", { class: "meer uitleg" },
    h("summary", {}, "Wat is een meting, een regelgrens en een signaal?"),
    h("dl", { class: "uitleg-lijst" },
      h("dt", {}, "Meting"),
      h("dd", {}, "Eén ingevulde waarde van een veld bij één batch of lot. Elk punt op de kaart is één meting, in de volgorde waarin ze zijn ingevoerd. Bij een procesparameter is het punt het verschil tussen gemeten en instelling, omdat de instelling per batch anders kan zijn."),
      h("dt", {}, "Specificatiegrens"),
      h("dd", {}, "Wat het product mag: de onder- en bovengrens van het veld (of van het product). Een meting daarbuiten is een afwijking: \"Buiten grens\". Op de kaart een rode stippellijn."),
      h("dt", {}, "Regelgrens"),
      h("dd", {}, "Wat het proces normaal doet: het gemiddelde plus en min 3 keer de spreiding (sigma), berekend uit de metingen zelf. Dit zegt niets over goed of fout, alleen over gewoon of ongewoon."),
      h("dt", {}, "Signaal"),
      h("dd", {}, "Een patroon dat bij een stabiel proces bijna nooit toevallig voorkomt. Het wijst op een verandering: een andere grondstof, slijtage, een andere instelling. Een statistisch signaal is niet hetzelfde als een geregistreerde afwijking; beide kunnen tegelijk voorkomen. Het is een reden om te kijken, vóórdat er afwijkingen komen.")),
    h("p", {}, h("strong", {}, "De vier regels")),
    h("ol", { class: "uitleg-regels" },
      h("li", {}, h("strong", {}, "Eén punt buiten de regelgrens. "), "Er was iets ongewoons bij die ene batch of dat lot."),
      h("li", {}, h("strong", {}, "2 van 3 punten ver aan dezelfde kant "), "(buiten 2 sigma). Een plotselinge verschuiving."),
      h("li", {}, h("strong", {}, "4 van 5 punten aan dezelfde kant buiten 1 sigma. "), "Een kleinere, maar blijvende verschuiving."),
      h("li", {}, h("strong", {}, "8 punten op rij aan dezelfde kant van het gemiddelde. "), "Het proces is langzaam weggelopen, ook al is elke meting op zich normaal.")),
    h("p", { class: "sub" }, "Onder 20 metingen zijn de regelgrenzen nog onzeker: dan is de kaart voorlopig."));
}

// W46-12-A (D147, herzien in D154): procesregelkaarten staan alleen in Process Engineering, productregelkaarten
// alleen in Kwaliteit. Er is geen keuze "Soort" meer; wie beide mag lezen, gaat via de link naar het andere portaal.
const SPC_DEFAULT: Record<SpcPortal, SpcPurpose> = { kwaliteit: "product", engineering: "process" };
const SPC_TITLE: Record<SpcPurpose, string> = { process: "Procesregelkaarten", product: "Productregelkaarten" };
const SPC_PORTAL: Record<SpcPurpose, SpcPortal> = { process: "engineering", product: "kwaliteit" };
const spcAllowed = (d: SpcPurpose) => (d === "process" ? magProcesregelkaarten() : magProductregelkaarten());
function otherSpcLink(purpose: SpcPurpose): HTMLElement | null {
  const other: SpcPurpose = purpose === "process" ? "product" : "process";
  if (!spcAllowed(other)) return null;
  return h("p", { class: "sub" }, other === "process" ? "De procesregelkaarten staan in Process Engineering: " : "De productregelkaarten staan in Kwaliteit: ",
    h("a", { href: `#/${SPC_PORTAL[other]}/regelkaarten` }, SPC_TITLE[other]), ".");
}

export async function regelkaarten(veld?: string, portal: SpcPortal = "kwaliteit") {
  if (veld) return regelkaartDetail(veld, portal);
  const actueel = vastHouden();
  const purpose = SPC_DEFAULT[portal];
  const title = SPC_TITLE[purpose];
  if (!spcAllowed(purpose)) {
    return toon(kop(title), h("p", { class: "leeg" }, `Je hebt geen leesrecht op ${title.toLowerCase()}.`), otherSpcLink(purpose));
  }
  toon(kop(title), laden());
  let o: RkOverzicht[];
  try { o = await haal<RkOverzicht[]>(`/analyse/regelkaarten${qs({ ...periode.bereik(), purpose: purpose })}`); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const met = o.filter((x) => x.signalen > 0);
  const reload = () => regelkaarten(undefined, portal);
  // 103: bij een gekozen product alleen de velden waarvoor in deze periode is gemeten; de rest hoort vaak niet bij zijn route.
  const shown = gekozenProduct.code ? o.filter((x) => x.n > 0) : o;
  const hidden = o.length - shown.length;
  toon(
    kop(title, purpose === "process"
      ? "Procesmetingen sturen het proces. Een regelkaart laat zien of het proces verandert, ook als de waarden nog binnen de grenzen vallen. Een signaal is een reden om te kijken, nog vóórdat er een afwijking is."
      : "Productmetingen beoordelen het product. Een regelkaart laat zien of het product verandert, ook als de waarden nog binnen de specificatie vallen. Een signaal is een reden om te kijken, nog vóórdat er een afwijking is.",
      periodeKeuze(reload)),
    otherSpcLink(purpose),
    h("div", { class: "tegels" },
      h("div", { class: `tegel kwaliteit-cijfer${met.length ? " let-op" : ""}` }, h("span", { class: "tegel-getal" }, met.length), h("span", { class: "tegel-tekst" }, met.length === 1 ? "veld met signalen" : "velden met signalen")),
      h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, o.filter((x) => x.cpk !== null && x.cpk < 1).length), h("span", { class: "tegel-tekst" }, "velden met Cpk onder 1 (te krap)"))),
    shown.length
      ? tabel(["Veld", "Stap", "Metingen", "Signalen", "Laatste signaal", "Procesvermogen (Cpk)"], shown.map((x) => [
          h("a", { class: "sterk", href: `#/${portal}/regelkaarten/${x.veld}` }, `${x.veld} ${x.naam}`), x.stap,
          h("span", { class: "getal" }, x.n), h("span", { class: x.signalen ? "getal let-op" : "getal" }, x.signalen),
          x.laatste_signaal ? kort(x.laatste_signaal) : "",
          x.soort === "procesparameter" ? h("span", { class: "sub" }, "niet van toepassing")
            : x.voorlopig && x.n >= 2 ? h("span", { class: "sub" }, "nog te weinig metingen")
            : x.limits === "different" ? h("span", { class: "sub" }, x.grenzen_per_product && !gekozenProduct.code ? "grenzen per product: kies een product" : "grenzen verschillen")
            : cpkLabel(x.cpk)]), "compact")
      : h("p", { class: "leeg" }, hidden ? "Voor dit product is in deze periode niets gemeten. Kies een langere periode." : purpose === "process" ? "Er zijn geen actieve velden voor procesmetingen." : "Er zijn geen actieve velden voor productmetingen."),
    hidden && shown.length ? h("p", { class: "sub" }, `${hidden} ${hidden === 1 ? "veld" : "velden"} zonder meting voor dit product in deze periode ${hidden === 1 ? "staat" : "staan"} niet in de lijst.`) : null,
    h("p", { class: "sub" }, "Cpk: hoe ver het gemiddelde van de dichtstbijzijnde vastgelegde grens ligt, gedeeld door 3 keer de spreiding. Vanaf 1,33 is er ruim marge. Bij een procesparameter staat geen Cpk: daar tekent de kaart het verschil met de setting. Onder 20 metingen is een regelkaart voorlopig en staat er geen Cpk. Of een veld een proces- of productmeting is, stel je in bij Beheer, Stappen en velden."),
    regelkaartUitleg(),
  );
}

// Voorstel 8 (W46-12): bij een procesparameter wisselen tussen het verschil met de instelling (de regelkaart)
// en de gemeten waarde. De keuze blijft staan zolang het portaal open is.
let rkView: "verschil" | "gemeten" = "verschil";

async function regelkaartDetail(code: string, portal: SpcPortal) {
  const actueel = vastHouden();
  toon(kop("Regelkaart"), laden());
  let r: RkDetail;
  try { r = await haal<RkDetail>(`/analyse/regelkaart${qs({ ...periode.bereik(), veld: code })}`); } catch (e) {
    if (e instanceof ApiFout && e.status === 403)
      return toon(kop(`Regelkaart ${code}`), h("p", { class: "leeg" }, `Je mag deze regelkaart niet bekijken: ${e.message}.`));
    if (e instanceof ApiFout && e.status === 404) return fout(new Error(`Veld ${code} bestaat niet.`), "Regelkaart");
    return fout(e);
  }
  if (!actueel()) return;
  const v = r.veld;
  // Een regelkaart opent in het portaal van zijn soort (D154); bijvoorbeeld vanuit Afwijkingen.
  if (v.purpose && SPC_PORTAL[v.purpose] !== portal && spcAllowed(v.purpose)) {
    location.replace(`#/${SPC_PORTAL[v.purpose]}/regelkaarten/${encodeURIComponent(code)}`);
    return;
  }
  const e = v.eenheid ? ` ${v.eenheid}` : "";
  const signalen = r.punten.filter((p) => p.signaal);
  const processChart = v.purpose === "process";
  const storedDeviations = r.punten.filter(p => p.markering === "buiten_grens" || p.markering === "buiten_tolerantie");
  const unknownAssessments = r.punten.filter(p => p.markering !== "ok" && p.markering !== "buiten_grens" && p.markering !== "buiten_tolerantie").length;
  // Gemiddelde en spreiding met één decimaal meer dan het veld (gangbaar bij regelkaarten).
  const statD = v.decimalen === null || v.decimalen === undefined ? null : v.decimalen + 1;
  const isDifference = r.getekend === "afwijking_van_setting";
  const canSwitch = isDifference && r.punten.length >= 2 && r.punten.every((p) => typeof p.gemeten === "number");
  const measuredView = canSwitch && rkView === "gemeten";
  const viewSelect = canSwitch
    ? h("label", { for: "rk-weergave", class: "filter" }, "Weergave",
        h("select", { id: "rk-weergave", onchange: (ev: Event) => { rkView = (ev.target as HTMLSelectElement).value as typeof rkView; regelkaartDetail(code, portal); } },
          h("option", { value: "verschil", selected: !measuredView }, "Verschil met instelling"),
          h("option", { value: "gemeten", selected: measuredView }, "Gemeten waarde")))
    : null;
  // D194: de grenzen komen uit de metingen zelf, niet uit de instelling van nu. In "verschil" gaat de instelling eraf.
  const recorded = (difference: boolean) => r.punten.map((p) => {
    const shift = (x: number | null | undefined) => x === null || x === undefined ? null : difference && typeof p.setting === "number" ? x - p.setting : x;
    return { min: shift(p.limit_min), max: shift(p.limit_max) };
  });
  const limitText = r.limits === "same" ? "De grens op de kaart is de grens die bij deze metingen is vastgelegd."
    : r.limits === "different" ? `De vastgelegde grenzen verschillen binnen deze metingen${v.grenzen_per_product && !gekozenProduct.code ? "; kies bovenin een product" : ", bijvoorbeeld door een ander recept of een andere batchgrootte"}. Daarom staat er geen Cpk.`
    : "Bij deze metingen is geen grens vastgelegd.";
  const grafiek = () => {
    if (measuredView) {
      const punten = r.punten.map((p) => ({ ...p, waarde: p.gemeten!, signaal: null }));
      const gem = punten.reduce((a, p) => a + p.waarde, 0) / punten.length;
      return [
        regelkaartGrafiek(punten, { gemiddelde: gem, sigma: null, bovengrens: null, ondergrens: null }, e, recorded(false), `Gemeten waarde ${v.code}`, { middenLabel: "gem. gemeten", storedAssessment: processChart, measuredOnly: true }),
        h("p", { class: "sub" }, "Hier staat de gemeten waarde zelf. " + limitText + " Regelgrenzen en signalen gelden alleen voor het verschil met de instelling: de instelling kan per batch anders zijn. Kies \"Verschil met instelling\" voor de regelkaart."),
      ];
    }
    return [
      regelkaartGrafiek(r.punten, r, e, recorded(isDifference),
        `Regelkaart ${v.code}`, { middenLabel: isDifference ? "gem. verschil" : undefined, storedAssessment: processChart }),
      isDifference ? h("p", { class: "sub" }, "Elk punt is gemeten min instelling. 0 betekent: precies op de instelling. Een signaal zegt dat het proces verandert; dat is iets anders dan een meting buiten de grenzen (die staat bij Afwijkingen).") : null,
      h("p", { class: "sub" }, limitText),
    ];
  };
  toon(
    h("p", { class: "terug" }, h("a", { href: `#/${portal}/regelkaarten` }, v.purpose === "process" ? "Alle procesregelkaarten" : v.purpose === "product" ? "Alle productregelkaarten" : "Alle regelkaarten")),
    kop(`Regelkaart ${v.code} ${v.naam}`,
      isDifference ? `${v.stap}. Getekend: gemeten min instelling (de instelling kan per batch anders zijn).` : `${v.stap}. Getekend: de gemeten waarde${r.limits === "same" ? ", met de vastgelegde grens erbij." : r.limits === "different" ? ". De grenzen verschillen per meting." : ". Er is geen grens vastgelegd."}`,
      viewSelect ? h("div", { class: "filter-groep" }, viewSelect, periodeKeuze(() => regelkaartDetail(code, portal))) : periodeKeuze(() => regelkaartDetail(code, portal))),
    processChart ? h("section", { class: "blok kwaliteit-kaart stored-assessments" },
      h("h2", {}, "Vastgelegde meetbeoordelingen"),
      h("p", { class: "sub" }, "De beoordeling die bij elke meting is vastgelegd blijft leidend, ook zonder statistisch signaal. Er wordt niet opnieuw beoordeeld met de instellingen van nu."),
      h("p", {}, `${storedDeviations.length} afwijkende ${storedDeviations.length === 1 ? "meting" : "metingen"} · ${unknownAssessments} zonder bekende beoordeling`),
      storedDeviations.length ? tabel(["Wanneer", "Batch of lot", "Gemeten", "Vastgelegde beoordeling", "Statistisch signaal"], storedDeviations.slice(-50).reverse().map(p => [
        kort(p.tijd), p.nummer, typeof p.gemeten === "number" ? `${toonGetal(p.gemeten, v.decimalen)}${e}` : "—",
        label(p.markering === "buiten_grens" ? "buiten_grens" : "buiten_tolerantie"), p.signaal ? `Regel ${p.signaal}` : "Geen"]), "compact") : h("p", { class: "sub" }, "Geen vastgelegde afwijking in deze meetreeks."),
      storedDeviations.length > 50 ? h("p", { class: "sub" }, "De 50 recentste afwijkingen zijn getoond. Verkort de periode voor de overige metingen.") : null) : null,
    r.punten.length < 2
      ? r.punten.length === 1
        ? h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Metingen"),
            h("p", { class: "sub" }, "Er is één meting in deze periode. Regelgrenzen en signalen kunnen pas vanaf twee metingen."),
            regelkaartGrafiek(r.punten, { gemiddelde: null, sigma: null, bovengrens: null, ondergrens: null }, e, undefined, `Meting ${v.code}`, { storedAssessment: processChart, measuredOnly: true }))
        : h("p", { class: "leeg" }, "Geen metingen in deze periode voor een regelkaart.")
      : h("div", {},
          h("div", { class: "tegels" },
            h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, r.punten.length), h("span", { class: "tegel-tekst" }, wordFor(r.punten.length, "meting", "metingen"))),
            h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, toonGetal(r.gemiddelde!, statD)), h("span", { class: "tegel-tekst" }, isDifference ? `gemiddeld verschil met instelling${e}` : `gemiddelde${e}`)),
            h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, toonGetal(r.sigma ?? 0, statD)), h("span", { class: "tegel-tekst" }, `spreiding (sigma)${e}`)),
            h("div", { class: `tegel kwaliteit-cijfer${signalen.length ? " let-op" : ""}` }, h("span", { class: "tegel-getal" }, signalen.length), h("span", { class: "tegel-tekst" }, wordFor(signalen.length, "signaal", "signalen"))),
            r.cpk !== null ? h("div", { class: "tegel kwaliteit-cijfer" }, h("span", { class: "tegel-getal" }, toonGetal(r.cpk)), h("span", { class: "tegel-tekst" }, "Cpk")) : null),
          r.voorlopig
            ? h("p", { class: "blok let-op-blok voorlopig" }, `Voorlopig: nog maar ${r.punten.length} ${wordFor(r.punten.length, "meting", "metingen")} in deze periode. Vanaf ${r.min_metingen} metingen vervalt de voorlopige aanduiding; tot die tijd zijn signalen een eerste indruk en staat er geen Cpk. Kies eventueel een langere periode.`)
            : null,
          h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Metingen"), ...grafiek()),
          signalen.length
            ? h("section", { class: "blok kwaliteit-kaart" }, h("h2", {}, "Signalen"),
                tabel(["Wanneer", "Batch of lot", isDifference ? "Verschil met instelling" : "Waarde", ...(isDifference ? ["Gemeten"] : []), "Regel"], signalen.slice(-50).reverse().map((p) => [
                  kort(p.tijd), p.nummer, `${toonGetal(p.waarde, v.decimalen)}${e}`,
                  ...(isDifference ? [typeof p.gemeten === "number" ? `${toonGetal(p.gemeten, v.decimalen)}${e}` : ""] : []),
                  `${p.signaal}: ${r.regels[String(p.signaal)]}`]), "compact"))
            : h("p", { class: r.voorlopig ? "leeg" : "leeg goed" }, r.voorlopig ? "Geen statistische signalen in deze metingen; met zo weinig metingen zegt dat nog niet veel." : "Geen statistische signalen in deze periode. Dit bewijst niet dat alle metingen binnen hun grenzen liggen of dat het proces stabiel is."),
          regelkaartUitleg()),
  );
}

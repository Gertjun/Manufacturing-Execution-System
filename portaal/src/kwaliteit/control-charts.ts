// Regelkaarten (D114, D154, D203): lijst per soort en de kaart van één meting. Procesmetingen staan in Process Engineering,
// productmetingen in Kwaliteit.
import { measurementText, readableUnit, wordFor } from "../../../gedeeld/notatie";
import { disclosure, h, laden, toon, vastHouden } from "../../../gedeeld/ui";
import { toonGetal } from "../../../gedeeld/markering";
import { ApiFout, gekozenProduct, haal, heeftRecht, magProcesregelkaarten, magProductregelkaarten, periode, PERIODES, producten, qs } from "../basis";
import type { ExportCell } from "../excel";
import { isBatchNumber } from "../../../gedeeld/nummers";
import { regelkaartGrafiek, type RkPunt } from "../grafiek";
import { figureStrip, figureTiles, fout, kop, kort, periodeKeuze, tabel } from "./schermen";

type SpcPurpose = "process" | "product";
type SpcPortal = "kwaliteit" | "engineering";
interface ChartSummary { veld: string; naam: string; stap: string; stapnaam?: string; soort: string; eenheid: string | null; purpose?: SpcPurpose; n: number; voorlopig: boolean; signalen: number; laatste_signaal: string | null; cpk: number | null; limits?: string; grenzen_per_product?: boolean }
interface ChartDetail {
  veld: { code: string; naam: string; stap: string; stapnaam?: string; soort: string; eenheid: string | null; purpose?: SpcPurpose; grens_min: number | null; grens_max: number | null; decimalen: number | null; grenzen_per_product?: boolean };
  getekend: "gemeten" | "afwijking_van_setting";
  punten: RkPunt[]; gemiddelde: number | null; sigma: number | null; bovengrens: number | null; ondergrens: number | null;
  mr_gemiddeld: number | null; mr_bovengrens: number | null; cpk: number | null; limits?: "none" | "same" | "different"; voorlopig: boolean; min_metingen: number; regels: Record<string, string>;
}
function cpkLabel(c: number | null) {
  if (c === null) return h("span", { class: "sub" }, "–");
  const klasse = c >= 1.33 ? "label-ok" : "label-tol";
  const text = c >= 1.33 ? "ruim" : c >= 1 ? "krap" : "te krap";
  return h("span", { class: `label ${klasse}` }, `${toonGetal(c)} ${text}`);
}


/** Uitleg bij de regelkaarten, op het scherm zelf (#57). De regels zelf staan in de API (REGELS); dit is de uitleg erbij. */
function chartExplanation(): Node {
  return disclosure("Wat is een meting, een regelgrens en een signaal?",
    h("dl", { class: "uitleg-lijst" },
      h("dt", {}, "Meting"),
      h("dd", {}, "Eén ingevulde waarde van een veld bij één batch of lot. Elk punt op de kaart is één meting, in de volgorde waarin ze zijn ingevoerd. Bij een procesparameter is het punt het verschil tussen gemeten en instelling, omdat de instelling per batch anders kan zijn."),
      h("dt", {}, "Specificatiegrens"),
      h("dd", {}, "Wat het product mag: de onder- en bovengrens van het veld (of van het product). Een meting daarbuiten is een afwijking: \"Buiten grens\". Op de kaart een rode lijn, en de meting is dan een rode stip."),
      h("dt", {}, "Regelgrens"),
      h("dd", {}, "Wat het proces normaal doet: het gemiddelde plus en min 3 keer de spreiding (sigma), berekend uit de metingen zelf. Op de kaart het grijze vlak tussen de stippellijnen. Dit zegt niets over goed of fout, alleen over gewoon of ongewoon."),
      h("dt", {}, "Signaal"),
      h("dd", {}, "Op de kaart een ruit. Een patroon dat bij een stabiel proces bijna nooit toevallig voorkomt. Het wijst op een verandering: een andere grondstof, slijtage, een andere instelling. Een statistisch signaal is niet hetzelfde als een geregistreerde afwijking; beide kunnen tegelijk voorkomen. Het is een reden om te kijken, vóórdat er afwijkingen komen.")),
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

/** Voorstel 8 (W46-12, D154): elke soort meting heeft haar kaart in haar eigen portaal. Met een product en een meting opent
 *  de kaart daarop (126). Zonder leesrecht op regelkaarten geen link. */
export interface ChartTarget { field: string; product?: string | null; registration?: string | null; purpose?: string | null }
export function controlChartLink(target: ChartTarget, text: string): Node | string {
  if (!(magProcesregelkaarten() || magProductregelkaarten())) return "";
  const portal = target.purpose === "process" && magProcesregelkaarten() ? "engineering" : "kwaliteit";
  const tail = target.registration ? `/${encodeURIComponent(target.product || "-")}/${target.registration}` : "";
  return h("a", { href: `#/${portal}/regelkaarten/${target.field}${tail}`, onclick: () => { cameFrom = target.registration ? pageName() : null; } }, text);
}
/** Waar je vandaan kwam, voor de weg terug. */
let cameFrom: { href: string; text: string } | null = null;
function pageName() {
  const [, , part, number] = location.hash.split("/");
  return { href: location.hash, text: number && part === "lotpaspoort" ? `Lot ${decodeURIComponent(number)}` : number && part === "batch" ? `Batch ${decodeURIComponent(number)}` : "Afwijkingen" };
}

export async function controlCharts(veld?: string, portal: SpcPortal = "kwaliteit") {
  if (veld) return chartDetail(veld, portal);
  const isCurrent = vastHouden();
  const purpose = SPC_DEFAULT[portal];
  const title = SPC_TITLE[purpose];
  if (!spcAllowed(purpose)) {
    return toon(kop(title), h("p", { class: "leeg" }, `Je hebt geen leesrecht op ${title.toLowerCase()}.`), otherSpcLink(purpose));
  }
  toon(kop(title), laden());
  let o: ChartSummary[];
  try { o = await haal<ChartSummary[]>(`/analyse/regelkaarten${qs({ ...periode.bereik(), purpose: purpose })}`); } catch (e) { return fout(e); }
  if (!isCurrent()) return;
  const met = o.filter((x) => x.signalen > 0);
  const reload = () => controlCharts(undefined, portal);
  // 103: bij een gekozen product alleen de velden waarvoor in deze periode is gemeten; de rest hoort vaak niet bij zijn route.
  const shown = gekozenProduct.code ? o.filter((x) => x.n > 0) : o;
  const hidden = o.length - shown.length;
  toon(
    kop(title, purpose === "process" ? "Verandert het proces, ook als alles nog binnen de grens ligt?" : "Verandert het product, ook als alles nog binnen de grens ligt?", periodeKeuze(reload)),
    figureTiles([
      { value: met.length, text: met.length === 1 ? "meting met signalen" : "metingen met signalen", tone: met.length ? "attention" : undefined },
      { value: o.filter((x) => x.cpk !== null && x.cpk < 1).length, text: "met te weinig marge (Cpk onder 1)" }]),
    shown.length
      ? tabel(["Meting", "Aantal", "Signalen", "Laatste signaal", "Marge (Cpk)"], shown.map((x) => [
          h("span", {}, h("a", { href: `#/${portal}/regelkaarten/${x.veld}` }, measurementText(x.naam, x.stapnaam, x.stap)), " ", h("span", { class: "sub" }, x.veld)),
          h("span", { class: "getal" }, x.n), h("span", { class: x.signalen ? "getal attention-text" : "getal" }, x.signalen),
          x.laatste_signaal ? kort(x.laatste_signaal) : "",
          x.soort === "procesparameter" ? h("span", { class: "sub" }, "niet van toepassing")
            : x.voorlopig && x.n >= 2 ? h("span", { class: "sub" }, "nog te weinig metingen")
            : x.limits === "different" ? h("span", { class: "sub" }, x.grenzen_per_product && !gekozenProduct.code ? "grenzen per product: kies een product" : "grenzen verschillen")
            : cpkLabel(x.cpk)]), "compact")
      : h("p", { class: "leeg" }, hidden ? "Voor dit product is in deze periode niets gemeten. Kies een langere periode." : purpose === "process" ? "Er zijn geen actieve velden voor procesmetingen." : "Er zijn geen actieve velden voor productmetingen."),
    hidden && shown.length ? h("p", { class: "sub" }, `${hidden} ${hidden === 1 ? "veld" : "velden"} zonder meting voor dit product in deze periode ${hidden === 1 ? "staat" : "staan"} niet in de lijst.`) : null,
    otherSpcLink(purpose),
    h("section", { class: "blok" }, chartExplanation(),
      disclosure("Wat is Cpk?", h("p", {}, "Cpk zegt hoeveel ruimte er is tussen de metingen en de dichtstbijzijnde grens. Vanaf 1,33 is er ruim marge; onder 1 is het te krap. Bij een meting met een instelling staat geen Cpk: daar gaat het om het verschil met de instelling. Ook onder 20 metingen staat er nog geen Cpk."))),
  );
}

// Voorstel 8 (W46-12): bij een procesparameter wisselen tussen het verschil met de instelling (de regelkaart)
// en de gemeten waarde. De keuze blijft staan zolang het portaal open is.
let rkView: "verschil" | "gemeten" = "verschil";
/** Het adres waarvan product en periode al zijn overgenomen; daarna kiest de gebruiker zelf. */
let appliedAddress = "";

async function chartDetail(code: string, portal: SpcPortal) {
  const isCurrent = vastHouden(), address = location.hash;
  const [, , , , productPart, originPart] = address.split("/").map(decodeURIComponent);
  const origin = originPart || null, first = !!origin && appliedAddress !== address;
  if (first) { gekozenProduct.code = productPart && productPart !== "-" ? productPart : null; if (cameFrom === null) cameFrom = { href: "#/kwaliteit/afwijkingen", text: "Afwijkingen" }; }
  toon(kop("Regelkaart"), laden());
  let r: ChartDetail;
  try {
    const load = () => haal<ChartDetail>(`/analyse/regelkaart${qs({ ...periode.bereik(), veld: code })}`);
    r = await load();
    // 126: ligt de meting vóór de gekozen periode, dan wordt de periode langer tot zij erop staat.
    const chosen = periode.id;
    for (let i = PERIODES.findIndex((p) => p.id === periode.id) + 1; first && i < PERIODES.length && !r.punten.some((p) => p.registration_id === origin); i++) {
      periode.id = PERIODES[i].id; r = await load();
      if (!isCurrent()) return;
      if (i === PERIODES.length - 1 && !r.punten.some((p) => p.registration_id === origin)) { periode.id = chosen; r = await load(); }
    }
  } catch (e) {
    if (e instanceof ApiFout && e.status === 403)
      return toon(kop(`Regelkaart ${code}`), h("p", { class: "leeg" }, `Je mag deze regelkaart niet bekijken: ${e.message}.`));
    if (e instanceof ApiFout && e.status === 404) return fout(new Error(`Veld ${code} bestaat niet.`), "Regelkaart");
    return fout(e);
  }
  if (!isCurrent()) return;
  const v = r.veld;
  // Een regelkaart opent in het portaal van zijn soort (D154); bijvoorbeeld vanuit Afwijkingen.
  if (v.purpose && SPC_PORTAL[v.purpose] !== portal && spcAllowed(v.purpose)) {
    location.replace(address.replace(/^#\/[^/]+/, `#/${SPC_PORTAL[v.purpose]}`));
    return;
  }
  appliedAddress = address;
  const products = await producten().catch(() => []);
  if (!isCurrent()) return;
  const again = () => chartDetail(code, portal);
  const unit = v.eenheid ? ` ${readableUnit(v.eenheid)}` : "";
  const n = r.punten.length, signals = r.punten.filter((p) => p.signaal), out = r.punten.filter((p) => p.markering === "buiten_grens"), tol = r.punten.filter((p) => p.markering === "buiten_tolerantie");
  // Gemiddelde en spreiding met één decimaal meer dan het veld (gangbaar bij regelkaarten).
  const statD = v.decimalen === null || v.decimalen === undefined ? null : v.decimalen + 1;
  const isDifference = r.getekend === "afwijking_van_setting";
  const canSwitch = isDifference && n >= 2 && r.punten.every((p) => typeof p.gemeten === "number");
  const measuredView = canSwitch && rkView === "gemeten";
  const viewSelect = canSwitch
    ? h("label", { for: "rk-weergave", class: "filter" }, "Weergave",
        h("select", { id: "rk-weergave", onchange: (ev: Event) => { rkView = (ev.target as HTMLSelectElement).value as typeof rkView; again(); } },
          h("option", { value: "verschil", selected: !measuredView }, "Verschil met instelling"),
          h("option", { value: "gemeten", selected: measuredView }, "Gemeten waarde")))
    : null;
  // D194: de grenzen komen uit de metingen zelf, niet uit de instelling van nu. In "verschil" gaat de instelling eraf.
  const difference = isDifference && !measuredView;
  const recorded = r.punten.map((p) => {
    const shift = (x: number | null | undefined) => x === null || x === undefined ? null : difference && typeof p.setting === "number" ? x - p.setting : x;
    return { min: shift(p.limit_min), max: shift(p.limit_max) };
  });
  const points = measuredView ? r.punten.map((p) => ({ ...p, waarde: p.gemeten!, signaal: null })) : r.punten;
  const mean = measuredView ? points.reduce((a, p) => a + p.waarde, 0) / n : r.gemiddelde;
  const stats = measuredView || n < 2 ? { gemiddelde: n < 2 ? null : mean, sigma: null, bovengrens: null, ondergrens: null } : r;
  const chart = () => regelkaartGrafiek(points, stats, recorded, { title: `${measuredView ? "Gemeten waarde" : n < 2 ? "Meting" : "Regelkaart"} ${v.code}`, unit, signed: difference, measuredOnly: measuredView || n < 2, origin });
  const amount = (x: number | null) => x === null ? "–" : `${toonGetal(Math.abs(x), statD)}${unit}`;
  const signed = (x: number) => `${x > 0 ? "+" : x < 0 ? "−" : ""}${amount(x)}`;
  const limitNote = r.limits === "same" ? null
    : r.limits === "different" ? !gekozenProduct.code ? `De grenzen verschillen per product. Kies rechtsboven een product om de grens${isDifference ? "" : " en de Cpk"} te zien.` : isDifference ? null : "De grens verschilt per meting, bijvoorbeeld door een ander recept. Daarom staat er geen Cpk."
    : "Bij deze metingen is geen grens vastgelegd.";
  const mayOpen = heeftRecht("inspection.read", "analysis.execution.read");
  const subject = (p: RkPunt) => mayOpen ? h("a", { class: "sterk", href: `#/kwaliteit/${isBatchNumber(p.nummer) ? "batch" : "lotpaspoort"}/${p.nummer}` }, p.nummer) : p.nummer;
  const pointTable = (list: RkPunt[], name: string, withRule = false) => {
    const newest = [...list].reverse();
    const t = tabel(["Batch", "Wanneer", `Gemeten`, withRule ? "Waarom" : "Signaal"], newest.map((p) => [subject(p), kort(p.tijd),
      h("strong", { class: "getal" }, typeof p.gemeten === "number" ? toonGetal(p.gemeten, v.decimalen) : toonGetal(p.waarde, v.decimalen)),
      withRule ? r.regels[String(p.signaal)] ?? `Regel ${p.signaal}` : p.signaal ? "Ja" : ""]), "compact", {
      title: `${v.code} ${v.naam} - ${name}`, context: [["Scherm", "Regelkaart"], ["Meting", `${v.code} ${v.naam}`], ["Selectie", name], ["Product", gekozenProduct.code ?? "Alle producten"]] as [string, ExportCell][],
      headers: ["Batch of lot", "Wanneer", "Gemeten", "Instelling", "Eenheid", "Ondergrens", "Bovengrens", "Signaal"],
      rows: newest.map((p) => [p.nummer, new Date(p.tijd), p.gemeten ?? p.waarde, p.setting ?? null, v.eenheid, p.limit_min ?? null, p.limit_max ?? null, p.signaal ? r.regels[String(p.signaal)] ?? String(p.signaal) : null]),
    });
    Array.from(t.querySelectorAll("tbody tr")).forEach((row, i) => { if (origin && newest[i].registration_id === origin) row.classList.add("chosen-row"); });
    return t;
  };
  const LIST = 8;
  const outBlock = h("section", { class: `blok chart-list${out.length > LIST ? " first-rows" : ""}` }, h("h2", {}, `Buiten de grens (${out.length})`),
    out.length ? pointTable(out, "Buiten de grens") : h("p", { class: "leeg goed" }, r.limits === "none" ? "Er is geen grens vastgelegd." : "Geen metingen buiten de grens."),
    out.length > LIST ? h("button", { type: "button", class: "link-button", onclick: (e: Event) => { outBlock.classList.remove("first-rows"); (e.currentTarget as HTMLElement).remove(); } }, `Alle ${out.length} tonen`) : null,
    tol.length ? disclosure(`Buiten de tolerantie (${tol.length})`, pointTable(tol, "Buiten de tolerantie")) : null,
    signals.length ? disclosure(`Signalen (${signals.length})`, pointTable(signals, "Signalen", true)) : null);
  const productName = products.find((p) => p.code === gekozenProduct.code)?.naam ?? gekozenProduct.code;
  const back = origin && cameFrom ? cameFrom : { href: `#/${portal}/regelkaarten`, text: v.purpose === "process" ? "Alle procesregelkaarten" : v.purpose === "product" ? "Alle productregelkaarten" : "Alle regelkaarten" };
  const title = kop(`${measurementText(v.naam, v.stapnaam, v.stap)} · ${productName ?? "alle producten"}`, null, h("div", { class: "filter-groep" }, viewSelect, periodeKeuze(again)));
  title.dataset.field = v.code;
  toon(
    h("p", { class: "terug" }, h("a", { href: back.href }, back.text)),
    title,
    !n ? h("p", { class: "leeg" }, "Geen metingen in deze periode voor een regelkaart.") : null,
    n >= 2 ? figureStrip([
      { value: out.length, text: `van ${n} metingen buiten de grens`, tone: out.length ? "alert" : undefined },
      tol.length ? { value: tol.length, text: "buiten de tolerantie", tone: "attention" } : null,
      isDifference ? { value: signed(r.gemiddelde!), text: `gemiddeld ${r.gemiddelde! > 0 ? "boven" : r.gemiddelde! < 0 ? "onder" : "gelijk aan"} de instelling` } : { value: `${toonGetal(r.gemiddelde!, statD)}${unit}`, text: "gemiddeld" },
      { value: signals.length, text: wordFor(signals.length, "signaal", "signalen"), tone: signals.length ? "attention" : undefined },
      { value: amount(r.sigma ?? 0), text: "spreiding" },
      r.cpk !== null ? { value: toonGetal(r.cpk), text: `Cpk (${r.cpk >= 1.33 ? "ruim" : r.cpk >= 1 ? "krap" : "te krap"})`, tone: r.cpk < 1 ? "attention" : undefined } : null]) : null,
    n ? h("div", { class: "split-main" },
      h("section", { class: "blok" }, h("h2", {}, `${difference ? "Verschil met de instelling" : "Gemeten waarde"}${unit ? ` (${unit.trim()})` : ""}`),
        r.voorlopig ? h("p", { class: "sub" }, n < 2 ? "Er is één meting in deze periode. Regelgrenzen en signalen kunnen pas vanaf twee metingen."
          : `Voorlopig: nog maar ${n} metingen in deze periode. Vanaf ${r.min_metingen} zijn de regelgrenzen betrouwbaar en staat er een Cpk.`) : null,
        chart(),
        origin && !r.punten.some((p) => p.registration_id === origin) ? h("p", { class: "sub" }, "De meting waar je vandaan kwam staat niet op deze kaart: de stap is nog niet afgerond, of zij hoort bij een ander product of een andere periode.") : null,
        measuredView ? h("p", { class: "sub" }, "Regelgrenzen en signalen gelden alleen voor het verschil met de instelling, omdat de instelling per batch anders kan zijn.") : null,
        limitNote ? h("p", { class: "sub" }, limitNote) : null),
      outBlock) : null,
    h("section", { class: "blok" }, chartExplanation()),
  );
}

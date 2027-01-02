// Portaal Planning → Weekplanning (D203, D206): de week in één rij, één dag open, en waarom een dag te vol is.
import { wordFor } from "../../../gedeeld/notatie";
import { h, laden, melding, toon, vastHouden, vraag } from "../../../gedeeld/ui";
import { haal, magWerkplanning, sessie, stuur } from "../basis";
import { fout, kop } from "../kwaliteit/schermen";
import { etikettenLink } from "../etiketten";
import { capacityPanel, capital, dagNaam, geldigeDag, isoDag, isTooFull, maandagVan, magPlannen, plusDagen, wijzig, type StapCapaciteit } from "./shared"; // naam-ok: bestaande namen, verplaatst

interface BatchPlan {
  batchnummer: string; status: string; gepland: boolean; dag: string | null; volgorde: number | null;
  product_id: string | null; product: string | null; opmerking: string | null; vervallen_reden: string | null;
  laatste_stap: string | null; open_step?: string | null; lotnummer: string | null;
}
export interface Afwijking { id: string; van: string; tot: string; stap: string | null; product: string | null; procent: number; reden: string } // naam-ok: bestaande naam, verplaatst
interface Dag { dag: string; batches: BatchPlan[]; bezet: number; afwijkingen: Afwijking[]; load?: { stap: string; naam: string; capaciteit: StapCapaciteit }[] }
interface Week { dagen: Dag[]; achterstand: BatchPlan[] }

/** "PRD-B, alle stappen: geen productie (onderhoud lijn 2)" (D69). */
const afwijkingTekst = (a: Afwijking) => // naam-ok: bestaande naam, verplaatst
  `${a.product ?? "Alle producten"}, ${a.stap ?? "alle stappen"}: ${a.procent === 0 ? "geen productie" : `${a.procent}%`} (${a.reden})`;

const waiting = (b: BatchPlan) => b.gepland && b.status === "gepland";
/** Wat er nu met de batch gebeurt; `attention`: iemand moet er iets mee. */
function stateOf(b: BatchPlan): { text: string; tone: "" | "sub" | "te-vol-tekst" } {
  switch (b.status) {
    case "gepland": return { text: "Nog niet gestart", tone: "sub" };
    case "in_beoordeling": return { text: "In beoordeling", tone: "te-vol-tekst" };
    case "in_productie": return { text: b.open_step ? `Bezig, ${b.open_step}` : b.laatste_stap ? `Klaar t/m ${b.laatste_stap}` : "Bezig", tone: "" };
    case "in_lot": return { text: `In lot ${b.lotnummer ?? ""}`.trim(), tone: "" };
    case "afgekeurd": return { text: "Afgekeurd", tone: "te-vol-tekst" };
    case "vervallen": return { text: `Vervallen: ${b.vervallen_reden ?? ""}`, tone: "sub" };
    default: return { text: b.status, tone: "" };
  }
}
const productText = (b: BatchPlan) => (b.product ?? "Zonder product").replace(" – ", " ");

/** Gekozen batches om te verplaatsen; geldt voor één dag. */
const chosen = { day: "", numbers: new Set<string>() };
/** De laatst getoonde week, zodat een andere dag openen meteen gaat; het scherm haalt daarna de nieuwste stand op. */
let last: { key: string; week: Week } | null = null;
const OVERDUE = "achterstand";

export async function week(van?: string, open?: string) {
  const actueel = vastHouden(), today = isoDag(); // naam-ok: bestaande naam, verplaatst
  const asked = geldigeDag(van), monday = maandagVan(asked ?? today), key = `${sessie.token}|${monday}`;
  const day = asked ?? today;
  const load = () => haal<Week>(`/planning/week?van=${monday}&dagen=7`);
  let shown = "";
  const show = (w: Week) => {
    last = { key, week: w };
    const text = JSON.stringify(w);
    if (text === shown) return;
    shown = text;
    draw(w, monday, day, open, async () => { try { const fresh = await load(); if (actueel()) show(fresh); } catch (e) { melding((e as Error).message, "fout"); } });
  };
  if (last?.key === key) show(last.week); else toon(kop("Weekplanning"), laden());
  try { const w = await load(); if (actueel()) show(w); } catch (e) { if (actueel()) fout(e); }
}

function draw(w: Week, monday: string, day: string, open: string | undefined, again: () => void) {
  const today = isoDag(), overdue = open === OVERDUE;
  const d = w.dagen.find((x) => x.dag === day) ?? w.dagen[0];
  const batches = overdue ? w.achterstand : d.batches;
  const group = overdue ? OVERDUE : d.dag;
  if (chosen.day !== group) { chosen.day = group; chosen.numbers.clear(); }
  for (const n of chosen.numbers) if (!batches.some((b) => b.batchnummer === n && waiting(b))) chosen.numbers.delete(n);
  const dayLink = (dag: string, extra = "") => `#/planning/week/${dag}${extra ? `/${encodeURIComponent(extra)}` : ""}`;
  const selected = batches.find((b) => b.batchnummer === open);

  // ---------- Week in één rij ----------
  const card = (x: Dag) => {
    const top = x.load?.[0]?.capaciteit, known = !!top && top.regels.some((r) => r.max !== null), full = isTooFull(top);
    const missing = x.load?.some((l) => l.capaciteit.regels.some((r) => r.max === null)) ?? false;
    const state = !x.bezet && !x.load?.length ? "Ruimte vrij" : !known ? "Capaciteit onbekend" : top.dicht ? "Dicht" : full ? `Te vol: ${top.procent}%` : `${missing ? "Minstens " : ""}${top.procent}% vol`;
    return h("a", { class: `week-day${full ? " too-full" : ""}${x.dag < today ? " past" : ""}`, href: dayLink(x.dag), "aria-current": !overdue && x.dag === d.dag ? "date" : undefined, "data-day": x.dag },
      h("span", { class: "week-day-name" }, h("strong", {}, capital(dagNaam(x.dag, false))), x.dag === today ? h("span", {}, "vandaag") : null),
      h("span", { class: `week-day-count${x.bezet ? "" : " empty"}` }, x.bezet ? `${x.bezet} ${wordFor(x.bezet, "batch", "batches")}` : "Leeg"),
      h("span", { class: "bezetbalk", "aria-hidden": "true" }, h("span", { style: `width:${known ? Math.min(100, top.dicht ? 100 : top.procent) : 0}%` })),
      h("span", { class: `week-day-state${full ? " te-vol-tekst" : ""}` }, full ? h("span", { "aria-hidden": "true" }, "⚠ ") : null, state));
  };

  // ---------- Verplaatsen en wijzigen ----------
  const move = async () => {
    const numbers = batches.filter((b) => chosen.numbers.has(b.batchnummer)).map((b) => b.batchnummer);
    if (!numbers.length) return;
    const r = await vraag(numbers.length === 1 ? `${numbers[0]} naar een andere dag` : `${numbers.length} batches naar een andere dag`,
      [{ naam: "dag", label: "Nieuwe dag", type: "date", waarde: plusDagen(overdue || d.dag < today ? today : d.dag, overdue || d.dag < today ? 0 : 1),
        controle: (v) => (v < today ? "Kies vandaag of een latere dag" : v === d.dag && !overdue ? "Kies een andere dag" : null) }],
      "Verplaatsen", `${numbers.length > 1 ? `${numbers.join(", ")}. Ze komen` : "De batch komt"} achteraan op de nieuwe dag.`);
    if (!r) return;
    const moved: string[] = [];
    let problem = "";
    for (const n of numbers) {
      try { await stuur("PATCH", `/planning/batches/${n}`, { dag: r.dag }); moved.push(n); chosen.numbers.delete(n); } catch (e) { problem = `${n} is niet verplaatst: ${(e as Error).message}`; break; }
    }
    const target = moved.length ? await haal<Week>(`/planning/week?van=${r.dag}&dagen=1`).then((x) => x.dagen[0].load?.[0]?.capaciteit).catch(() => null) : null;
    const done = moved.length ? `${moved.length === 1 ? moved[0] : `${moved.length} batches`} naar ${dagNaam(r.dag)}` : "";
    if (problem) melding([done, problem].filter(Boolean).join(". "), "fout");
    else melding(`${done}${isTooFull(target) ? `. Let op: die dag is nu te vol${target!.dicht ? "" : ` (${target!.procent}%)`}` : ""}`, isTooFull(target) ? "info" : "ok");
    again();
  };
  const change = async (b: BatchPlan) => {
    const started = b.status !== "gepland";
    let products: [string, string][] = [];
    if (!started) {
      try { products = [["", "Geen product"], ...(await haal<{ id: string; code: string; naam: string }[]>("/planning/producten")).map((x): [string, string] => [x.id, `${x.code} – ${x.naam}`])]; }
      catch (e) { return melding((e as Error).message, "fout"); }
    }
    const r = await vraag(`${b.batchnummer} wijzigen`, [
      ...(started ? [] : [
        { naam: "dag", label: "Dag", type: "date", waarde: b.dag ?? undefined },
        { naam: "product", label: "Product", opties: products, waarde: b.product_id ?? "", optioneel: true },
      ]),
      { naam: "opmerking", label: "Opmerking", waarde: b.opmerking ?? "", optioneel: true },
    ], "Opslaan", started ? "Deze batch is gestart: dag en product liggen vast. Alleen de opmerking kun je nog aanpassen." : "Kies je een andere dag, dan komt de batch daar achteraan.");
    if (!r) return;
    const body: Record<string, unknown> = { opmerking: r.opmerking || null };
    if (!started) { body.dag = r.dag; body.productId = r.product || null; }
    await wijzig(() => stuur("PATCH", `/planning/batches/${b.batchnummer}`, body), `${b.batchnummer} opgeslagen`, again);
  };
  const cancel = async (b: BatchPlan) => {
    const r = await vraag(`${b.batchnummer} laten vervallen?`, [{ naam: "reden", label: "Reden", controle: (v) => (v.length < 3 ? "Geef een korte reden" : null) }],
      "Laten vervallen", "De batch wordt niet gemaakt. Het nummer blijft bewaard en wordt niet opnieuw gebruikt.");
    if (!r) return;
    await wijzig(() => stuur("POST", `/planning/batches/${b.batchnummer}/vervallen`, { reden: r.reden }), `${b.batchnummer} vervallen`, again);
  };
  const shift = (b: BatchPlan, richting: "eerder" | "later") =>
    wijzig(() => stuur("POST", `/planning/batches/${b.batchnummer}/volgorde`, { richting }), `${b.batchnummer} ${richting}`, again);

  // ---------- De open dag ----------
  const movable = magPlannen() && batches.some(waiting);
  const moveButton = h("button", { class: "knop knop-hoofd week-move", onclick: move }, "") as HTMLButtonElement;
  const count = () => {
    const n = chosen.numbers.size;
    moveButton.disabled = n === 0;
    moveButton.textContent = n ? `${n} ${wordFor(n, "batch", "batches")} naar een andere dag` : "Naar een andere dag";
    moveButton.title = n ? "" : "Vink eerst een of meer batches aan";
  };
  const row = (b: BatchPlan) => {
    const state = stateOf(b);
    const tr = h("tr", { class: `${chosen.numbers.has(b.batchnummer) ? "chosen " : ""}${b.status === "vervallen" ? "cancelled " : ""}${b === selected ? "open" : ""}`, "data-batch": b.batchnummer },
      movable ? h("td", { class: "week-choose", "data-kop": "Kies" }, waiting(b) ? h("input", { type: "checkbox", "aria-label": `Kies ${b.batchnummer}`, checked: chosen.numbers.has(b.batchnummer),
        onchange: (e: Event) => { const on = (e.target as HTMLInputElement).checked; on ? chosen.numbers.add(b.batchnummer) : chosen.numbers.delete(b.batchnummer); tr.classList.toggle("chosen", on); count(); } }) : null) : null,
      h("td", { "data-kop": "Batch" }, h("a", { class: "sterk", href: dayLink(d.dag, b.batchnummer), "aria-current": b === selected ? "true" : undefined }, b.batchnummer)),
      h("td", { "data-kop": "Product" }, productText(b), b.opmerking && !/^Werkuitgifte JO-/.test(b.opmerking) ? h("small", { class: "noot week-note" }, b.opmerking) : null),
      h("td", { "data-kop": "Stand" }, h("span", { class: state.tone || undefined }, overdue ? `Gepland voor ${dagNaam(b.dag!, false)}` : state.text), b.gepland ? null : h("small", { class: "noot week-note" }, "Niet gepland")));
    return tr;
  };
  const printable = batches.filter((b) => b.gepland && b.status !== "vervallen").map((b) => b.batchnummer);
  count();

  const detail = (b: BatchPlan) => {
    const order = batches.filter(waiting), at = order.indexOf(b), state = stateOf(b);
    const editable = magPlannen() && b.gepland && ["gepland", "in_productie", "in_beoordeling"].includes(b.status);
    return h("section", { class: "week-detail", "aria-label": `Batch ${b.batchnummer}` },
      h("h3", {}, b.batchnummer),
      h("dl", { class: "facts" }, h("dt", {}, "Product"), h("dd", {}, productText(b)), h("dt", {}, "Stand"), h("dd", {}, state.text),
        overdue ? [h("dt", {}, "Gepland voor"), h("dd", {}, dagNaam(b.dag!))] : null, h("dt", {}, "Opmerking"), h("dd", {}, b.opmerking || "Geen")),
      h("p", {}, h("a", { href: `#/productie/batch/${b.batchnummer}` }, "Naar de batchpagina")),
      editable
        ? h("div", { class: "stacked-buttons" },
            h("button", { class: "knop", onclick: () => change(b) }, "Wijzigen"),
            waiting(b) && !overdue ? [
              h("button", { class: "knop", "aria-label": `${b.batchnummer} eerder`, disabled: at <= 0, onclick: () => shift(b, "eerder") }, "Eerder op de dag"),
              h("button", { class: "knop", "aria-label": `${b.batchnummer} later`, disabled: at < 0 || at === order.length - 1, onclick: () => shift(b, "later") }, "Later op de dag")] : null,
            waiting(b) ? h("button", { class: "knop knop-gevaar", onclick: () => cancel(b) }, "Laten vervallen") : null)
        : null,
      h("p", {}, h("a", { href: overdue ? dayLink(d.dag, OVERDUE) : dayLink(d.dag) }, "Terug naar de dag")));
  };
  const capacity = () => {
    const [top, ...others] = d.load ?? [], alsoFull = others.filter((x) => isTooFull(x.capaciteit));
    return h("div", {},
      top ? capacityPanel(top.stap, top.capaciteit, "batch", "Verplaats batches naar een andere dag.") : null,
      alsoFull.length ? h("p", { class: "te-vol-tekst" }, "Ook te vol: ", alsoFull.flatMap((x, i) => [i ? ", " : "", h("a", { href: `#/planning/dag/${d.dag}/${x.stap}` }, x.capaciteit.dicht ? `${x.stap} dicht` : `${x.stap} ${x.capaciteit.procent}%`)])) : null,
      d.afwijkingen.length ? h("p", { class: "afwijking-tekst" }, h("strong", {}, "Afwijkende dag: "), d.afwijkingen.map(afwijkingTekst).join("; ")) : null,
      top ? h("p", {}, h("a", { href: `#/planning/dag/${d.dag}/${top.stap}` }, "Stappen van deze dag plannen")) : null);
  };
  const side = selected ? detail(selected) : overdue
    ? h("section", {}, h("h3", {}, "Wat moet je doen?"), h("p", {}, "Deze batches zijn op hun geplande dag niet gestart. Ze staan nog wel klaar in de eerste stap. Zet ze op een nieuwe dag of laat ze vervallen."))
    : capacity();

  toon(
    kop(`Week van ${new Date(`${monday}T12:00:00`).toLocaleDateString("nl-NL", { day: "numeric", month: "long", year: "numeric" })}`, null,
      h("div", { class: "knoppen-klein" },
        h("a", { class: "knop", href: dayLink(plusDagen(monday, -7)) }, "Vorige week"),
        monday === maandagVan(today) ? null : h("a", { class: "knop", href: "#/planning/week" }, "Deze week"),
        h("a", { class: "knop", href: dayLink(plusDagen(monday, 7)) }, "Volgende week"))),
    h("nav", { class: "week-days", "aria-label": "Dagen van de week" }, w.dagen.map(card)),
    w.achterstand.length && !overdue
      ? h("p", { class: "mes-waarschuwing week-overdue" }, h("a", { href: dayLink(d.dag, OVERDUE) }, `${w.achterstand.length} ${wordFor(w.achterstand.length, "batch", "batches")} van eerdere dagen ${w.achterstand.length === 1 ? "is" : "zijn"} nog niet gestart`))
      : null,
    h("section", { class: "blok week-open" },
      h("div", { class: "week-main" },
        h("div", { class: "kop" }, h("h2", {}, overdue ? "Nog niet gestart van eerdere dagen" : capital(dagNaam(d.dag))),
          h("div", { class: "knoppen-klein" }, printable.length && !overdue ? h("a", { class: "knop", href: etikettenLink(printable) }, "Etiketten") : null, movable ? moveButton : null,
            overdue ? h("a", { class: "knop", href: dayLink(d.dag) }, "Terug naar de week") : null)),
        batches.length
          ? h("table", { class: "tabel kaartjes week-table" },
              h("thead", {}, h("tr", {}, movable ? h("th", { scope: "col" }, "Kies") : null, ["Batch", "Product", "Stand"].map((x) => h("th", { scope: "col" }, x)))),
              h("tbody", {}, batches.map(row)))
          : h("p", { class: "sub" }, "Niets gepland. ", magWerkplanning() ? ["Een nieuwe batch ontstaat bij ", h("a", { href: "#/planning/werkvrijgave" }, "Productieorders en werkuitgifte"), "."] : null)),
      h("aside", { class: "week-side" }, side)),
  );
}

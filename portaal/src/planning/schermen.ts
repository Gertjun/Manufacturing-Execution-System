// Portaal Planning: bestaande batches per dag (nieuwe batches ontstaan bij de werkvrijgave, D130/L4),
// per stap vastleggen wat er die dag gebeurt, en producten.
// Operators zien de planning in het invoerscherm; daar mogen ze afwijken.
import { wordFor } from "../../../gedeeld/notatie";
import { bevestig, h, laden, melding, moreMenu, toon, vastHouden, vraag } from "../../../gedeeld/ui";
import { gekozenProduct, haal, heeftRecht, stuur } from "../basis";
import { fout, kop, tabel } from "../kwaliteit/schermen";
import { capacityPanel, capital, dagNaam, geldigeDag, isoDag, isTooFull, magPlannen, plusDagen, wijzig, type StapCapaciteit } from "./shared";
import type { Afwijking } from "./week";
export { week } from "./week";
export { isoDag } from "./shared";

const magProductBeheren = () => heeftRecht("engineering.product.manage");

interface Product { id: string; code: string; naam: string; actief: boolean; route?: string[] | null }
/** Naar een dag springen met de kalender van de browser (#97). */
function dagKiezer(d: string, naar: (dag: string) => string) {
  return h("label", { class: "dag-kiezer" }, h("span", { class: "verborgen-label" }, "Naar dag"),
    h("input", { type: "date", value: d, "aria-label": "Naar dag", title: "Kies een dag in de kalender",
      onchange: (e: Event) => { const v = (e.target as HTMLInputElement).value; if (/^\d{4}-\d{2}-\d{2}$/.test(v)) location.hash = naar(v); } }));
}

// ---------- Dag per stap ----------
interface PlanItem { id: string; soort: "batch" | "lot"; nummer: string; volgorde: number; opmerking: string | null; status: "gepland" | "bezig" | "gedaan"; batches: string[]; vorige?: Vorige | null }
interface StapPlan { code: string; naam: string; niveau: string; is_lot_stap: boolean; items: PlanItem[]; capaciteit?: StapCapaciteit | null;
  /** Batches die hier volgens de Weekplanning beginnen en niet apart staan (D206). */ week_starts?: { nummer: string; product: string | null; status: PlanItem["status"] }[] }

interface Kandidaat { soort: string; nummer: string; klaar: boolean; toelichting: string | null; vorige?: Vorige | null }

// ---------- Stand van de vorige stap (D52) ----------
// De database zegt hoe de vorige stap ervoor staat; het scherm waarschuwt, maar weigert niets (D29).
interface Vorige { stand: "eerste" | "klaar" | "bezig" | "vandaag" | "eerder" | "achter" | "later" | "niet_gepland" | "niet_klaar" | "niet_in_route"; stap: string | null; dag: string | null; nr: number | null }
const NIET_OP_TIJD = new Set<Vorige["stand"]>(["achter", "later", "niet_gepland", "niet_klaar", "niet_in_route"]);
const korteDag = (dag: string) => new Date(`${dag}T12:00:00`).toLocaleDateString("nl-NL", { weekday: "short", day: "numeric", month: "numeric" });
function vorigeTekst(v: Vorige | null | undefined): string {
  if (!v || !v.stap) return "";
  switch (v.stand) {
    case "klaar": return `${v.stap} is klaar`;
    case "bezig": return `${v.stap} is bezig`;
    case "vandaag": return `${v.stap} staat dezelfde dag gepland${v.nr ? ` (nr. ${v.nr})` : ""}`;
    case "eerder": return `${v.stap} staat gepland op ${korteDag(v.dag!)}`;
    case "achter": return `${v.stap} stond op ${korteDag(v.dag!)} en is nog niet klaar`;
    case "later": return `${v.stap} is pas gepland op ${korteDag(v.dag!)}`;
    case "niet_gepland": return `${v.stap} is nog niet gepland`;
    case "niet_klaar": return `Nog niet alle batches hebben ${v.stap} afgerond`;
    case "niet_in_route": return `Deze stap hoort niet bij de route van ${v.stap}`;
    default: return "";
  }
}
const nietOpTijd = (v: Vorige | null | undefined) => !!v && NIET_OP_TIJD.has(v.stand);
/** ⚠ met uitleg, voor een gepland item waarvan de vorige stap niet op tijd is. */
const waarschuwing = (tekst: string) => h("span", { class: "plan-waarschuwing" }, h("span", { "aria-hidden": "true" }, "⚠ "), tekst);

const STAND: Record<PlanItem["status"], string> = { gepland: "Gepland", bezig: "Bezig", gedaan: "Gedaan" };
const itemNaam = (i: { soort: string; nummer: string }) => i.nummer;

export async function dag(datum?: string, stapcode?: string) {
  const actueel = vastHouden();
  const d = geldigeDag(datum) ?? isoDag();
  toon(kop("Stappen plannen"), laden());
  let stappen: StapPlan[];
  try { stappen = await haal<StapPlan[]>(`/planning/stappen?dag=${d}`); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const hasWork = (x: StapPlan) => x.items.length + (x.week_starts?.length ?? 0) > 0;
  const s = stappen.find((x) => x.code === stapcode) ?? stappen.find((x) => isTooFull(x.capaciteit)) ?? stappen.find(hasWork) ?? stappen[0];
  const opnieuw = () => dag(d, s.code);
  const kanWijzigen = magPlannen() && d >= isoDag();

  const bewaar = (items: { nummer: string; opmerking: string | null }[], gelukt: string) =>
    wijzig(() => stuur("PUT", "/planning/stappen", { dag: d, stap: s.code, items }), gelukt, opnieuw);
  const huidig = () => s.items.map((i) => ({ nummer: i.nummer, opmerking: i.opmerking }));

  const toevoegen = async () => {
    let k: Kandidaat[];
    try { k = await haal<Kandidaat[]>(`/planning/kandidaten?stap=${s.code}&dag=${d}`); } catch (e) { return melding((e as Error).message, "fout"); }
    const al = new Set(s.items.map((i) => i.nummer));
    k = k.filter((x) => !al.has(x.nummer));
    if (!k.length) return melding("Er is niets meer om in deze stap te plannen.", "info");
    // Drie groepen: klaar, komt op tijd klaar, en vorige stap niet op tijd (D52).
    const groep = (x: Kandidaat) =>
      nietOpTijd(x.vorige) ? 2 : x.klaar || !x.vorige || x.vorige.stand === "klaar" || x.vorige.stand === "eerste" ? 0 : 1;
    const GROEPEN = ["Staat klaar", `Komt op tijd klaar voor ${dagNaam(d)}`, "Vorige stap niet op tijd"];
    k = [...k].sort((a, b) => groep(a) - groep(b));
    const gekozen = await kiesUit(`Toevoegen aan ${s.code} ${s.naam}`,
      "Je kunt alles plannen, ook als de vorige stap nog niet klaar is. Dan zie je een waarschuwing.",
      k.map((x) => ({ waarde: x.nummer, tekst: itemNaam(x), groep: GROEPEN[groep(x)], waarschuwing: groep(x) === 2,
        let_op: groep(x) === 2 ? vorigeTekst(x.vorige) : undefined,
        uitleg: [groep(x) === 2 ? null : x.klaar ? "Staat nu in de werkvoorraad" : vorigeTekst(x.vorige), x.toelichting].filter(Boolean).join(". ") })));
    if (!gekozen?.length) return;
    const metWaarschuwing = k.filter((x) => gekozen.includes(x.nummer) && groep(x) === 2).length;
    await bewaar([...huidig(), ...gekozen.map((nummer) => ({ nummer, opmerking: null }))],
      (gekozen.length === 1 ? `${itemNaam({ soort: k[0].soort, nummer: gekozen[0] })} toegevoegd` : `${gekozen.length} toegevoegd`) +
      (metWaarschuwing ? `; let op: bij ${metWaarschuwing === 1 ? "één" : metWaarschuwing} is de vorige stap niet op tijd` : ""));
  };
  const verplaats = (i: number, n: number) => {
    const lijst = huidig();
    const [x] = lijst.splice(i, 1);
    lijst.splice(i + n, 0, x);
    return bewaar(lijst, "Volgorde opgeslagen");
  };
  const haalWeg = (i: number) => {
    const lijst = huidig();
    lijst.splice(i, 1);
    return bewaar(lijst, `${itemNaam(s.items[i])} uit de planning gehaald`);
  };
  const opmerking = async (i: number) => {
    const r = await vraag(`Opmerking bij ${itemNaam(s.items[i])}`, [{ naam: "opmerking", label: "Opmerking voor de operator", waarde: s.items[i].opmerking ?? "", optioneel: true }], "Opslaan");
    if (!r) return;
    const lijst = huidig();
    lijst[i].opmerking = r.opmerking || null;
    return bewaar(lijst, "Opmerking opgeslagen");
  };

  const metWaarschuwingIn = (x: StapPlan) => x.items.filter((i) => i.status === "gepland" && nietOpTijd(i.vorige)).length;
  const lijstLink = (x: StapPlan) => {
    const work = x.items.length + (x.week_starts?.length ?? 0), full = isTooFull(x.capaciteit);
    return h("a", { href: `#/planning/dag/${d}/${x.code}`, "aria-current": x.code === s.code ? "page" : undefined },
      h("span", { class: "code" }, x.code), h("span", { class: "groei" }, x.naam),
      metWaarschuwingIn(x) ? h("span", { class: "plan-waarschuwing", title: "Vorige stap niet op tijd", "aria-label": `${metWaarschuwingIn(x)} met waarschuwing` }, "⚠") : null,
      full ? h("span", { class: "plan-waarschuwing", title: "Boven de capaciteit", "aria-label": x.capaciteit!.dicht ? "dicht" : `${x.capaciteit!.procent}% van de capaciteit` }, x.capaciteit!.dicht ? "dicht" : `${x.capaciteit!.procent}%`) : null,
      work ? h("span", { class: "teller-licht", title: "Aantal op deze dag" }, work) : null);
  };
  const starts = s.week_starts ?? [];
  const unit = s.niveau === "lot" ? "lot" : "batch";
  const stateCell = (status: PlanItem["status"]) => h("span", { class: `stand stand-${status}` }, STAND[status]);

  toon(
    kop(capital(dagNaam(d)), null,
      h("div", { class: "knoppen-klein" },
        h("a", { class: "knop", href: `#/planning/dag/${plusDagen(d, -1)}/${s.code}` }, "Vorige dag"),
        d === isoDag() ? null : h("a", { class: "knop", href: `#/planning/dag/${isoDag()}/${s.code}` }, "Vandaag"),
        h("a", { class: "knop", href: `#/planning/dag/${plusDagen(d, 1)}/${s.code}` }, "Volgende dag"),
        dagKiezer(d, (dag) => `#/planning/dag/${dag}/${s.code}`))),
    h("div", { class: "beheer-indeling step-planning" },
      h("nav", { class: "stappenlijst", "aria-label": "Stappen" },
        h("div", { class: "lijstkop" }, "Per batch"), stappen.filter((x) => x.niveau === "batch").map(lijstLink),
        h("div", { class: "lijstkop" }, "Per lot"), stappen.filter((x) => x.niveau === "lot").map(lijstLink)),
      h("section", { class: "blok week-open", style: "margin-top:0" },
        h("div", { class: "week-main" },
          h("div", { class: "kop" },
            h("div", {}, h("h2", { style: "margin:0" }, `${s.code} ${s.naam}`),
              s.is_lot_stap ? h("p", { class: "sub" }, "Hier worden batches één lot. Welke batches bij elkaar horen, kies je bij Productieorders en werkuitgifte.") : null),
            kanWijzigen && !s.is_lot_stap ? h("button", { class: "knop knop-hoofd", onclick: toevoegen }, "Toevoegen") : null),
          starts.length
            ? h("div", { class: "week-starts" }, h("h3", {}, "Begint hier volgens de Weekplanning"),
                h("table", { class: "tabel kaartjes week-start-table" }, h("thead", {}, h("tr", {}, ["Batch", "Product", "Stand"].map((x) => h("th", { scope: "col" }, x)))),
                  h("tbody", {}, starts.map((x) => h("tr", {},
                    h("td", { "data-kop": "Batch" }, h("a", { class: "sterk", href: `#/planning/week/${d}/${x.nummer}` }, x.nummer)),
                    h("td", { "data-kop": "Product" }, (x.product ?? "Zonder product").replace(" – ", " ")), h("td", { "data-kop": "Stand" }, stateCell(x.status)))))))
            : null,
          s.items.length
            ? h("div", {}, starts.length ? h("h3", {}, "Apart gepland") : null, tabel(["", s.items.every((i) => i.soort === "lot") ? "Lot" : s.items.every((i) => i.soort === "batch") ? "Batch" : "Batch of lot", "Stand", "Opmerking", ""], s.items.map((i, n) => [
                h("span", { class: "getal sub" }, n + 1),
                h("span", {}, h("strong", {}, itemNaam(i)), i.batches.length ? h("div", { class: "sub" }, i.batches.join(", ")) : null),
                h("span", {}, stateCell(i.status),
                  i.status === "gepland" && nietOpTijd(i.vorige) ? h("div", {}, waarschuwing(vorigeTekst(i.vorige))) : null),
                i.opmerking ?? "",
                kanWijzigen
                  ? h("div", { class: "knoppen-klein" },
                      h("button", { class: "knop knop-klein", "aria-label": `${itemNaam(i)} eerder`, disabled: n === 0, onclick: () => verplaats(n, -1) }, "↑"),
                      h("button", { class: "knop knop-klein", "aria-label": `${itemNaam(i)} later`, disabled: n === s.items.length - 1, onclick: () => verplaats(n, 1) }, "↓"),
                      h("button", { class: "knop knop-klein", onclick: () => opmerking(n) }, "Opmerking"),
                      h("button", { class: "knop knop-klein", onclick: () => haalWeg(n) }, "Weghalen"))
                  : null]), "compact"))
            : starts.length ? null : h("p", { class: "sub" }, kanWijzigen && !s.is_lot_stap ? "Voor deze stap is op deze dag niets gepland. Kies Toevoegen." : "Voor deze stap is op deze dag niets gepland.")),
        h("aside", { class: "week-side capaciteit-stap" }, capacityPanel(s.code, s.capaciteit, unit, starts.length ? "Verplaats batches naar een andere dag in de Weekplanning." : "Plan een deel op een andere dag.")))),
  );
}

// ---------- Dagoverzicht en Batchroute (D52) ----------
// Twee overzichten; Geert houdt ze allebei (#48, D74).

export async function overzicht(datum?: string) {
  const actueel = vastHouden();
  const d = geldigeDag(datum) ?? isoDag();
  toon(kop("Dagoverzicht"), laden());
  let stappen: StapPlan[];
  try { stappen = await haal<StapPlan[]>(`/planning/stappen?dag=${d}`); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const letOp = (i: PlanItem) => i.status === "gepland" && nietOpTijd(i.vorige);
  const busy = stappen.filter((s) => s.items.length || s.week_starts?.length), idle = stappen.filter((s) => !busy.includes(s));
  const metWaarschuwing = stappen.reduce((n, s) => n + s.items.filter(letOp).length, 0);
  const load = (s: StapPlan) => {
    const c = s.capaciteit;
    if (!c?.regels.length || c.regels.every((r) => r.max === null)) return h("span", { class: "sub" }, "Capaciteit onbekend");
    const full = isTooFull(c), least = c.regels.some((r) => r.max === null) ? "minstens " : "";
    return h("span", { class: full ? "te-vol-tekst" : undefined }, full ? h("span", { "aria-hidden": "true" }, "⚠ ") : null, c.dicht ? "Dicht voor wat er gepland is" : `${full ? "Te vol: " : ""}${least}${c.procent}%`);
  };
  const work = (nummer: string, status: PlanItem["status"], warning?: string) => h("li", {}, h("strong", {}, nummer), " ", h("span", { class: `stand stand-${status}` }, STAND[status]), warning ? h("div", {}, waarschuwing(warning)) : null);
  toon(
    kop(capital(dagNaam(d)), null,
      h("div", { class: "knoppen-klein" },
        h("a", { class: "knop", href: `#/planning/overzicht/${plusDagen(d, -1)}` }, "Vorige dag"),
        d === isoDag() ? null : h("a", { class: "knop", href: `#/planning/overzicht/${isoDag()}` }, "Vandaag"),
        h("a", { class: "knop", href: `#/planning/overzicht/${plusDagen(d, 1)}` }, "Volgende dag"),
        dagKiezer(d, (dag) => `#/planning/overzicht/${dag}`))),
    metWaarschuwing ? h("p", {}, waarschuwing(`${metWaarschuwing} gepland met een vorige stap die niet op tijd is`)) : null,
    h("section", { class: "blok planning-kaart" },
      busy.length
        ? h("table", { class: "tabel kaartjes dagoverzicht" },
            h("thead", {}, h("tr", {}, ["Stap", "Capaciteit", "Werk op deze dag, in volgorde"].map((x) => h("th", { scope: "col" }, x)))),
            h("tbody", {}, busy.map((s) => h("tr", {},
              h("th", { scope: "row" }, h("a", { href: `#/planning/dag/${d}/${s.code}` }, s.code, " ", s.naam)),
              h("td", { "data-kop": "Capaciteit" }, load(s)),
              h("td", { "data-kop": "Werk" }, h("ol", { class: "dag-items" }, (s.week_starts ?? []).map((x) => work(x.nummer, x.status)), s.items.map((i) => work(itemNaam(i), i.status, letOp(i) ? vorigeTekst(i.vorige) : undefined))))))))
        : h("p", { class: "sub" }, "Op deze dag is niets gepland."),
      idle.length ? h("p", { class: "idle-steps" }, h("span", { class: "sub" }, busy.length ? "Niets gepland in: " : "Stappen: "), idle.map((s) => h("a", { href: `#/planning/dag/${d}/${s.code}`, title: s.naam }, s.code))) : null),
  );
}

interface RouteCel { stap: string; stand: "klaar" | "bezig" | "gepland" | "niet_in_route" | null; dag: string | null; waarschuwing: string | null }
interface Route {
  stappen: { code: string; naam: string; is_lot_stap: boolean }[];
  batches: { batchnummer: string; status: string; product: string | null; startdag: string | null; cellen: RouteCel[] }[];
}

export async function route(filter?: string) {
  const actueel = vastHouden();
  toon(kop("Batchroute"), laden());
  let r: Route;
  try { r = await haal<Route>("/planning/route"); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const alleenLetOp = filter === "let-op";
  const letOp = r.batches.filter((b) => b.cellen.some((c) => c.waarschuwing));
  const batches = alleenLetOp ? letOp : r.batches;
  const cellDay = (dag: string) => new Date(`${dag}T12:00:00`).toLocaleDateString("nl-NL", { day: "numeric", month: "numeric" });
  const cel = (c: RouteCel) => {
    if (!c.stand) return h("td", { class: "route-leeg" }, h("span", { "aria-hidden": "true" }, "–"), h("span", { class: "verborgen" }, "niet gepland"));
    if (c.stand === "niet_in_route") return h("td", { class: "route-buiten" }, h("span", { class: "verborgen" }, "hoort niet bij de route"));
    if (c.stand === "klaar") return h("td", { class: "route-klaar" }, h("span", { "aria-hidden": "true" }, "✓ "), c.dag ? cellDay(c.dag) : "klaar", h("span", { class: "verborgen" }, " klaar"));
    if (c.stand === "bezig") return h("td", { class: "route-bezig" }, h("span", { "aria-hidden": "true" }, "▶ "), "bezig");
    return h("td", { class: c.waarschuwing ? "route-let-op" : "route-gepland", title: c.waarschuwing ?? undefined },
      h("a", { href: `#/planning/dag/${c.dag}/${c.stap}` },
        c.waarschuwing ? h("span", { "aria-hidden": "true" }, "⚠ ") : null, cellDay(c.dag!),
        h("span", { class: "verborgen" }, c.waarschuwing ? ` gepland, let op: ${c.waarschuwing}` : " gepland")));
  };
  const batchStappen = r.stappen.filter((s) => !s.is_lot_stap);
  toon(
    kop("Batchroute", "Batches die nog niet in een lot zitten. Klik op een geplande dag om die stap te wijzigen.",
      h("div", { class: "knoppen-klein" },
      h("a", { class: `knop${alleenLetOp ? "" : " knop-chosen"}`, href: "#/planning/route", "aria-current": alleenLetOp ? undefined : "page" }, `Alle batches (${r.batches.length})`),
      h("a", { class: `knop${alleenLetOp ? " knop-chosen" : ""}`, href: "#/planning/route/let-op", "aria-current": alleenLetOp ? "page" : undefined }, `Met waarschuwing (${letOp.length})`))),
    h("p", { class: "legenda route-legenda" },
      h("span", {}, "✓ klaar"), h("span", {}, "▶ bezig"), h("span", {}, "23-11 gepland"),
      h("span", { class: "plan-waarschuwing" }, "⚠ vorige stap niet op tijd"), h("span", {}, "– niet gepland"),
      h("span", {}, h("span", { class: "route-buiten route-buiten-staal", "aria-hidden": "true" }), " niet in de route van het product")),
    batches.length
      ? h("div", { class: "route-scroll", tabindex: "0", role: "region", "aria-label": "Batchroute, schuift opzij" },
          h("table", { class: "tabel route-tabel" },
            h("thead", {}, h("tr", {},
              h("th", { scope: "col" }, "Batch"),
              batchStappen.map((s) => h("th", { scope: "col", title: s.naam }, s.code)))),
            h("tbody", {}, batches.map((b) =>
              h("tr", {},
                h("th", { scope: "row" }, h("a", { href: `#/productie/batch/${b.batchnummer}` }, b.batchnummer), h("span", { class: "sub" }, ` ${[b.product, b.status === "gepland" && b.startdag ? `start ${cellDay(b.startdag)}` : null].filter(Boolean).join(" · ")}`)),
                batchStappen.map((s) => cel(b.cellen.find((c) => c.stap === s.code) ?? { stap: s.code, stand: null, dag: null, waarschuwing: null })))))))
      : h("p", { class: "leeg" }, alleenLetOp ? "Geen batches met een waarschuwing." : "Er zijn geen batches die nog niet in een lot zitten."),
  );
}

/** Venster met vinkjes; geeft de gekozen waarden terug, of null. */
function kiesUit(titel: string, uitleg: string, opties: { waarde: string; tekst: string; uitleg?: string; groep?: string; waarschuwing?: boolean; let_op?: string }[], precies?: number, gekozen: string[] = []) {
  return new Promise<string[] | null>((ok) => {
    const vinken = opties.map((o) => h("input", { type: "checkbox", value: o.waarde, checked: gekozen.includes(o.waarde) }) as HTMLInputElement);
    const teller = h("p", { class: "sub", "aria-live": "polite" });
    const knop = h("button", { class: "knop knop-hoofd", onclick: () => d.close("ja") }, "Kiezen") as HTMLButtonElement;
    const tel = () => {
      const n = vinken.filter((v) => v.checked).length;
      teller.textContent = precies ? `${n} van ${precies} gekozen` : `${n} gekozen`;
      knop.disabled = precies ? n !== precies : n === 0;
    };
    vinken.forEach((v) => v.addEventListener("change", tel));
    const d = h("dialog", { class: "venster venster-breed" },
      h("h2", {}, titel),
      h("p", { class: "sub" }, uitleg),
      h("div", { class: "keuzelijst" }, opties.flatMap((o, i) => [
        o.groep && o.groep !== opties[i - 1]?.groep
          ? h("div", { class: `keuzegroep${o.waarschuwing ? " keuzegroep-let-op" : ""}` }, o.waarschuwing ? h("span", { "aria-hidden": "true" }, "⚠ ") : null, o.groep)
          : null,
        h("label", {}, vinken[i], h("span", {}, h("strong", {}, o.tekst),
          o.let_op ? h("span", { class: "plan-waarschuwing" }, ` ${o.let_op}.`) : null,
          o.uitleg ? h("span", { class: "sub" }, ` ${o.uitleg}`) : null)),
      ])),
      teller,
      h("div", { class: "knoppen" }, h("button", { class: "knop knop-stil", onclick: () => d.close("nee") }, "Terug"), knop));
    d.addEventListener("close", () => {
      ok(d.returnValue === "ja" ? vinken.filter((v) => v.checked).map((v) => v.value) : null);
      d.remove();
    });
    tel();
    document.body.append(d);
    (d as HTMLDialogElement).showModal();
  });
}

// ---------- Producten en hun route (D55) ----------
interface StapKort { code: string; naam: string; volgorde: number; niveau: "batch" | "lot"; is_lot_stap: boolean; soort?: "proces" | "keuring" }

/** Korte beschrijving van een route ten opzichte van alle processtappen: "Alle stappen" of
 *  "15 stappen, zonder PS6 en PS14, met keuringen TK1 en EK". Keuringsstappen (#80) staan apart. */
function routeSamenvatting(route: string[] | null | undefined, alle: StapKort[]): string {
  // Punt 86: ook de standaardroute staat uitgeschreven.
  route ??= alle.filter((s) => s.soort !== "keuring").map((s) => s.code);
  // Bevinding 114: de stappen die het product wél doorloopt, in de echte volgorde. Wat in de gewone volgorde op elkaar volgt, staat als "t/m".
  const natural = alle.filter((s) => s.soort !== "keuring").map((s) => s.code);
  const runs: string[][] = [];
  for (const code of route) {
    const last = runs[runs.length - 1], at = natural.indexOf(code);
    if (last && at > 0 && natural[at - 1] === last[last.length - 1]) last.push(code); else runs.push([code]);
  }
  return `${route.length} ${wordFor(route.length, "stap", "stappen")}: ` + runs.map((r) => r.length > 2 ? `${r[0]} t/m ${r[r.length - 1]}` : r.join(" → ")).join(" → ");
}

interface LotNumbering { product_id: string; prefix: string; digits: number; next_number: number; change_no: number; example: string; issued?: number }
export async function producten(code?: string) {
  if (code) return routeBewerken(code);
  const actueel = vastHouden();
  toon(kop("Producten"), laden());
  let p: Product[], alle: StapKort[], numbering: LotNumbering[];
  try { [p, alle, numbering] = await Promise.all([haal<Product[]>("/planning/producten?ookInactief=true"), haal<StapKort[]>("/config/stappen"),
    haal<LotNumbering[]>("/planning/producten/lotnummering")]); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const toevoegen = async () => {
    const r = await vraag("Product toevoegen", [
      { naam: "code", label: "Code", hint: "Kort, zonder spaties. Bijvoorbeeld PRD-D", controle: (v) => (/^[A-Za-z0-9._-]{1,20}$/.test(v) ? null : "Alleen letters, cijfers, punt, streepje of liggend streepje; hoogstens 20 tekens") },
      { naam: "naam", label: "Naam" },
    ], "Toevoegen", "De code ligt daarna vast; de naam kun je later wijzigen. Een nieuw product doorloopt alle stappen tot je een eigen route kiest.");
    if (!r) return;
    await wijzig(() => stuur("POST", "/planning/producten", r), `${r.code} toegevoegd`, producten);
  };
  const hernoem = async (x: Product) => {
    const r = await vraag(`Naam van ${x.code}`, [{ naam: "naam", label: "Naam", waarde: x.naam }], "Opslaan");
    if (!r) return;
    await wijzig(() => stuur("PATCH", `/planning/producten/${x.id}`, { naam: r.naam }), "Naam opgeslagen", producten);
  };
  // D189: de vorm van de lotnummers is een instelling per product en staat los van de productcode.
  const setNumbering = async (x: Product) => {
    const now = numbering.find((n) => n.product_id === x.id);
    const waiting = now ? 0 : (await haal<Record<string, number>>("/planning/producten/lotnummering/zonder-nummer").catch(() => ({} as Record<string, number>)))[x.id] ?? 0;
    const whole = (min: number, max: number) => (v: string) => (/^\d+$/.test(v.trim()) && Number(v) >= min && Number(v) <= max ? null : `Vul een heel getal in van ${min} tot ${max}`);
    const answer = vraag(`Lotnummers van ${x.code}`, [
      { naam: "prefix", label: "Beginletters", waarde: now?.prefix, hint: "Bijvoorbeeld XTZ. Eindig niet op een cijfer.",
        controle: (v) => (/^[A-Z]([A-Z0-9-]{0,10}[A-Z-])?$/.test(v.trim().toUpperCase()) ? null : "Hoogstens 12 letters, cijfers of streepjes; begin met een letter en eindig niet op een cijfer") },
      { naam: "digits", label: "Aantal cijfers", waarde: String(now?.digits ?? 6), controle: whole(3, 10) },
      { naam: "next", label: "Volgend nummer", waarde: String(now?.next_number ?? 1), controle: whole(1, 9999999999) },
    ], "Opslaan", now ? `Het volgende lot krijgt nu ${now.example}. ${now.issued ?? 0} ${wordFor(now.issued ?? 0, "lot heeft", "lots hebben")} al een nummer; dat blijft zo. Een wijziging geldt alleen voor nieuwe lots.`
      : `Elk nieuw lot krijgt dan bij het aanmaken een nummer.${waiting ? ` ${waiting} open ${wordFor(waiting, "lot", "lots")} zonder nummer ${waiting === 1 ? "krijgt" : "krijgen"} er meteen een.` : ""}`);
    // Punt 87: tijdens het invullen staat het voorbeeld er al.
    const form = document.querySelector<HTMLElement>("dialog[open] form.vraag");
    if (form) {
      const preview = h("p", { class: "number-preview", "aria-live": "polite" });
      const value = (id: string) => (form.querySelector<HTMLInputElement>(`#v-${id}`)?.value ?? "").trim();
      const update = () => {
        const digits = Number(value("digits")), next = value("next"), prefix = value("prefix").toUpperCase();
        const ok = /^[A-Z][A-Z0-9-]*$/.test(prefix) && digits >= 3 && digits <= 10 && /^[1-9][0-9]*$/.test(next) && next.length <= digits;
        preview.replaceChildren(ok ? "Het volgende lot wordt dan " : "Vul alles in om het volgende lotnummer te zien.", ok ? h("strong", {}, prefix + next.padStart(digits, "0")) : "");
      };
      form.addEventListener("input", update);
      form.append(preview);
      update();
    }
    const r = await answer;
    if (!r) return;
    await wijzig(() => stuur("PUT", `/planning/producten/${x.id}/lotnummering`, { expected_change_no: now?.change_no ?? null, prefix: r.prefix.trim().toUpperCase(),
      digits: Number(r.digits), next_number: Number(r.next) }), "Lotnummers opgeslagen", producten);
  };
  const zetActief = (x: Product, actief: boolean) =>
    wijzig(() => stuur("PATCH", `/planning/producten/${x.id}`, { actief }), actief ? `${x.code} weer actief` : `${x.code} uitgezet`, producten);
  toon(
    kop("Producten", "De stappen staan in de echte volgorde. Hoe een product precies wordt gemaakt, staat in het recept.",
      magProductBeheren() ? h("button", { class: "knop knop-hoofd", onclick: toevoegen }, "Product toevoegen") : null),
    p.length
      ? tabel(["Code", "Naam", "Route", "Volgend lotnummer", ""], p.map((x) => [
          h("strong", { class: x.actief ? "" : "inactief" }, x.code),
          h("span", { class: x.actief ? "" : "inactief" }, x.naam, x.actief ? "" : " (uit)"),
          h("span", { class: "product-route", title: x.route ? x.route.join(" → ") : undefined }, routeSamenvatting(x.route, alle)),
          numbering.find((n) => n.product_id === x.id)?.example ?? h("span", { class: "sub" }, "Niet ingesteld"),
          h("div", { class: "knoppen-klein" },
            x.actief ? h("a", { class: "knop knop-klein", href: `#/planning/producten/${encodeURIComponent(x.code)}` }, magProductBeheren() ? "Route wijzigen" : "Route bekijken") : null,
            magProductBeheren() ? moreMenu(x.code, [
              x.actief && h("button", { class: "knop", onclick: () => hernoem(x) }, "Naam wijzigen"),
              x.actief && h("button", { class: "knop", onclick: () => setNumbering(x) }, "Lotnummers"),
              h("button", { class: "knop", onclick: () => zetActief(x, !x.actief) }, x.actief ? "Uitzetten" : "Weer aanzetten")]) : null)]), "compact")
      : h("p", { class: "leeg" }, "Nog geen producten. Voeg er een toe."),
  );
}

/** Route van één product: stappen erin of eruit, en de volgorde. Eerst batchstappen, dan de lotstap, dan lotstappen. */
async function routeBewerken(code: string) {
  const actueel = vastHouden();
  toon(kop(`Route van ${code}`), laden());
  let p: Product[], alle: StapKort[];
  try { [p, alle] = await Promise.all([haal<Product[]>("/planning/producten"), haal<StapKort[]>("/config/stappen")]); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const product = p.find((x) => x.code === code);
  if (!product) return fout(new Error(`Product ${code} bestaat niet of staat uit`));
  const bewerken = magProductBeheren();
  const lotstap = alle.find((s) => s.is_lot_stap);
  const stap = new Map(alle.map((s) => [s.code, s]));
  // De standaardroute: alle processtappen, zonder keuringsstappen (#80); die voeg je per product toe.
  let route = (product.route ?? alle.filter((s) => s.soort !== "keuring").map((s) => s.code)).filter((c) => stap.has(c));
  let gewijzigd = false;
  const groep = (c: string) => (stap.get(c)!.niveau === "batch" ? 0 : stap.get(c)!.is_lot_stap ? 1 : 2);
  const verplaats = (c: string, richting: -1 | 1) => {
    const i = route.indexOf(c), j = i + richting;
    if (j < 0 || j >= route.length || groep(route[j]) !== groep(c)) return;
    [route[i], route[j]] = [route[j], route[i]];
    gewijzigd = true;
    teken(`${c} ${richting < 0 ? "eerder" : "later"}`, [`${c} ${richting < 0 ? "eerder" : "later"}`, `${c} ${richting < 0 ? "later" : "eerder"}`]);
  };
  const weg = (c: string) => { route = route.filter((x) => x !== c); gewijzigd = true; teken(`${c} weggehaald`, [`${c} toevoegen aan de route`]); };
  const erbij = (c: string) => {
    // Op de natuurlijke plek: na de laatste gekozen stap van hetzelfde niveau met een lager stapnummer.
    const s = stap.get(c)!;
    let plek = route.findIndex((x) => groep(x) > groep(c) || (groep(x) === groep(c) && stap.get(x)!.volgorde > s.volgorde));
    if (plek < 0) plek = route.length;
    route.splice(plek, 0, c);
    gewijzigd = true;
    teken(`${c} toegevoegd`, [`${c} weghalen uit de route`]);
  };
  const standaard = () => alle.filter((s) => s.soort !== "keuring").map((s) => s.code);
  const isStandaard = () => route.length === standaard().length && route.every((c, i) => c === standaard()[i]);
  const status = h("p", { class: "verborgen", "aria-live": "polite" });

  const rij = (c: string, nr: number) => {
    const s = stap.get(c)!;
    const i = route.indexOf(c);
    const eerderKan = i > 0 && groep(route[i - 1]) === groep(c);
    const laterKan = i < route.length - 1 && groep(route[i + 1]) === groep(c);
    return h("li", { class: "route-rij" },
      h("span", { class: "route-nr", "aria-hidden": "true" }, String(nr)),
      h("span", { class: "route-stap" }, h("strong", {}, s.code), ` ${s.naam}`),
      bewerken && !s.is_lot_stap
        ? h("span", { class: "knoppen-klein" },
            h("button", { class: "knop knop-klein knop-stil", disabled: !eerderKan, "aria-label": `${s.code} eerder`, onclick: () => verplaats(c, -1) }, h("span", { "aria-hidden": "true" }, "↑ "), "Eerder"),
            h("button", { class: "knop knop-klein knop-stil", disabled: !laterKan, "aria-label": `${s.code} later`, onclick: () => verplaats(c, 1) }, h("span", { "aria-hidden": "true" }, "↓ "), "Later"),
            h("button", { class: "knop knop-klein knop-stil", "aria-label": `${s.code} weghalen uit de route`, onclick: () => weg(c) }, "Weghalen"))
        : s.is_lot_stap ? h("span", { class: "sub" }, "Altijd in de route: hier worden batches één lot (aantal volgens het recept)") : null);
  };

  const opslaan = async () => {
    const stappen = isStandaard() ? null : route;
    try {
      await stuur("PUT", `/planning/producten/${product.id}/route`, { stappen });
      melding(`Route van ${code} opgeslagen`, "ok");
      location.hash = "#/planning/producten";
    } catch (e) {
      melding((e as Error).message, "fout");
    }
  };

  /** Tekent het scherm opnieuw; zet de focus op de eerste knop uit `focus` die werkt, zodat toetsenbordgebruikers hun plek houden. */
  function teken(gemeld?: string, focus: string[] = []) {
    const batch = route.filter((c) => groep(c) === 0);
    const lot = route.filter((c) => groep(c) === 2);
    const buiten = alle.filter((s) => !route.includes(s.code));
    toon(
      kop(`Route van ${code}`,
        `${product!.naam}. Een batch met een recept volgt de stappen van dat recept; deze route geldt voor de planning en voor oudere batches zonder recept.`,
        h("a", { class: "knop knop-stil", href: "#/planning/producten" }, "Terug naar producten")),
      h("p", { class: "sub route-now" }, isStandaard() ? "Nu: alle processtappen (de standaardroute), zonder keuringen." : `Nu: ${routeSamenvatting(route, alle)}.`),
      h("div", { class: "route-columns" },
      h("section", { class: "blok planning-definitie" }, h("h2", {}, `Batchstappen (${batch.length})`),
        batch.length ? h("ol", { class: "routelijst" }, batch.map((c, i) => rij(c, i + 1))) : h("p", { class: "leeg" }, "Kies minstens één batchstap.")),
      h("div", {}, h("section", { class: "blok planning-definitie" }, h("h2", {}, "Lot samenstellen"),
        h("ol", { class: "routelijst", start: batch.length + 1 }, route.filter((c) => groep(c) === 1).map((c) => rij(c, batch.length + 1)))),
      h("section", { class: "blok planning-definitie" }, h("h2", {}, `Lotstappen (${lot.length})`),
        lot.length ? h("ol", { class: "routelijst", start: batch.length + 2 }, lot.map((c, i) => rij(c, batch.length + 2 + i))) : h("p", { class: "leeg" }, "Geen lotstappen na het samenstellen.")),
      buiten.length
        ? h("section", { class: "blok planning-definitie" }, h("h2", {}, `Niet in de route (${buiten.length})`),
            h("ul", { class: "routelijst routelijst-buiten" }, buiten.map((s) => h("li", { class: "route-rij" },
              h("span", { class: "route-stap" }, h("strong", {}, s.code), ` ${s.naam}`,
                s.soort === "keuring" ? h("span", { class: "sub" }, " · keuring door Kwaliteit; komt achteraan, zet hem met Eerder op zijn plek") : null),
              bewerken ? h("button", { class: "knop knop-klein", "aria-label": `${s.code} toevoegen aan de route`, onclick: () => erbij(s.code) }, "Toevoegen") : null))))
        : null)),
      bewerken
        ? h("div", { class: "knoppen knoppen-links" },
            h("button", { class: "knop knop-hoofd", disabled: !gewijzigd, onclick: opslaan }, "Route opslaan"),
            !isStandaard() ? h("button", { class: "knop knop-stil", onclick: () => { route = standaard(); gewijzigd = true; teken("Alle processtappen gekozen"); } }, "Alle stappen kiezen") : null,
            h("a", { class: "knop knop-stil", href: "#/planning/producten" }, "Annuleren"))
        : null,
      status,
    );
    if (gemeld) status.textContent = gemeld;
    for (const label of focus) {
      const knop = [...document.querySelectorAll<HTMLButtonElement>("main button[aria-label]")].find((b) => b.getAttribute("aria-label") === label && !b.disabled);
      if (knop) { knop.focus(); break; }
    }
  }
  teken();
}

// ---------- Capaciteit ----------
interface CapRegel {
  product: string; productnaam: string; stap: string; stapnaam: string; niveau: string; max_per_dag: number | null;
  /** Sinds 0.57.0 (#90, D80): capaciteit in kg per dag, een oude regel in stuks, en het gewicht van één batch of lot. */
  kg_per_dag?: number | null; stuks_per_dag?: number | null; gewicht?: number | null;
}
interface CapProduct { id: string; code: string; naam: string; batchgewicht_kg: number | null; lot_batches?: number }
interface Capaciteit {
  per_stap: CapRegel[];
  nog_invullen: number;
  afwijkingen: Afwijking[];
  uren_per_dag?: number;
  dagen_per_maand?: number;
  producten?: CapProduct[];
}

export async function capaciteit(productCode = "") {
  const actueel = vastHouden();
  toon(kop("Capaciteit"), laden());
  let c: Capaciteit;
  try { c = await haal<Capaciteit>("/planning/capaciteit"); } catch (e) { return fout(e); }
  if (!actueel()) return;
  const producten = c.producten ?? [];
  const missing = (code: string) => c.per_stap.filter((x) => x.product === code && x.max_per_dag === null).length;
  const chosen = producten.find((p) => p.code === productCode)?.code ?? producten.find((p) => p.code === gekozenProduct.code)?.code ?? producten.find((p) => missing(p.code))?.code ?? producten[0]?.code;
  if (!chosen) return toon(kop("Capaciteit"), h("p", { class: "leeg" }, "Geen actieve producten."));
  const regels = c.per_stap.filter((x) => x.product === chosen), stappen = new Set(regels.map((x) => x.stap));
  const refresh = () => capaciteit(chosen);
  // Punt 93: per product staat er hoeveel stappen nog een capaciteit missen, in plaats van één los getal in het menu.
  toon(
    kop("Capaciteit", "Hulpmiddel bij het plannen: het waarschuwt als een dag te vol is en houdt geen werk tegen."),
    h("div", { class: "beheer-indeling capacity-layout" },
      h("nav", { class: "stappenlijst", "aria-label": "Producten" }, producten.map((p) => {
        const n = missing(p.code);
        return h("a", { href: `#/planning/capaciteit/${encodeURIComponent(p.code)}`, "aria-current": p.code === chosen ? "page" : undefined },
          h("span", { class: "groei" }, h("strong", {}, p.code), h("small", { class: "list-note" }, n ? `${n} ${wordFor(n, "stap", "stappen")} nog invullen` : "Alles ingevuld")));
      })),
      h("div", {}, ...capaciteitPerStap(regels, c.uren_per_dag ?? 24, c.dagen_per_maand ?? 365 / 12, producten.filter((p) => p.code === chosen), refresh).filter((n): n is Node => n !== null),
        afwijkendeDagen(c.afwijkingen.filter((a) => (a.product === null || a.product === chosen) && (a.stap === null || stappen.has(a.stap))), chosen, refresh))),
  );
}

/** Afwijkende dagen (D69): in een periode kan een product en/of stap minder aan, als percentage; 0 % = geen productie. */
function afwijkendeDagen(lijst: Afwijking[], gekozen: string, refresh: () => void) {
  const toevoegen = async () => {
    let stappen: StapKort[], prod: Product[];
    try { [stappen, prod] = await Promise.all([haal<StapKort[]>("/config/stappen"), haal<Product[]>("/planning/producten")]); } catch (e) { return melding((e as Error).message, "fout"); }
    const r = await vraag("Afwijkende capaciteit", [
      { naam: "van", label: "Van", type: "date", waarde: isoDag() },
      { naam: "tot", label: "Tot en met", type: "date", optioneel: true, hint: "Leeg = alleen de dag hierboven" },
      { naam: "product", label: "Product", waarde: gekozen, opties: [["*", "Alle producten"] as [string, string], ...prod.map((x): [string, string] => [x.code, `${x.code} – ${x.naam}`])] },
      { naam: "stap", label: "Stap", opties: [["*", "Alle stappen"] as [string, string], ...stappen.map((x): [string, string] => [x.code, `${x.code} ${x.naam}`])] },
      { naam: "procent", label: "Capaciteit (%)", type: "number", waarde: "0", hint: "Deel van de gewone capaciteit. 0 = geen productie, 50 = de helft",
        controle: (v: string) => (/^\d+$/.test(v) && +v <= 100 ? null : "Een heel getal van 0 tot 100") },
      { naam: "reden", label: "Reden", hint: "Bijvoorbeeld feestdag, onderhoud lijn 2 of korte dag",
        controle: (v: string) => (v.trim().length < 2 ? "Geef een reden" : v.length > 200 ? "Hoogstens 200 tekens" : null) },
    ], "Opslaan", "Gelden er op een dag meer afwijkingen voor dezelfde stap en hetzelfde product, dan telt het laagste percentage.");
    if (!r) return;
    if (r.tot && r.tot < r.van) return melding("Tot en met ligt vóór Van", "fout");
    await wijzig(() => stuur("POST", "/planning/capaciteit/afwijkingen", {
      van: r.van, tot: r.tot || undefined, product: r.product === "*" ? null : r.product, stap: r.stap === "*" ? null : r.stap, procent: Number(r.procent), reden: r.reden.trim(),
    }), "Afwijking opgeslagen", refresh);
  };
  const periode = (a: Afwijking) => (a.van === a.tot ? dagNaam(a.van, false) : `${dagNaam(a.van, false)} t/m ${dagNaam(a.tot, false)}`);
  return h("section", { class: "blok planning-kaart" },
    h("div", { class: "kop" },
      h("div", {}, h("h2", { style: "margin:0" }, "Afwijkende dagen"),
        h("p", { class: "sub" }, "Feestdagen, onderhoud of een korte dag: voor alle producten of één product, voor alle stappen of één stap.")),
      magPlannen() ? h("button", { class: "knop", onclick: toevoegen }, "Afwijking toevoegen") : null),
    lijst.length
      ? tabel(["Periode", "Product", "Stap", "Capaciteit", "Reden", ""], lijst.map((a) => [
          periode(a), a.product ?? "Alle producten", a.stap ?? "Alle stappen",
          h("span", { class: "getal" }, a.procent === 0 ? "Geen productie" : `${a.procent} %`), a.reden,
          magPlannen() ? h("button", { class: "knop knop-klein knop-stil", "aria-label": `Afwijking ${periode(a)} ${a.reden} weghalen`, onclick: () =>
            wijzig(() => stuur("POST", `/planning/capaciteit/afwijkingen/${a.id}/weghalen`), "Weggehaald", refresh) }, "Weghalen") : null]), "compact")
      : h("p", { class: "leeg" }, "Geen afwijkende dagen."));
}

/** Kilogram met punt voor duizendtallen en hoogstens zoveel decimalen (nl-NL). */
const kgGetal = (n: number, dec = 0) => n.toLocaleString("nl-NL", { maximumFractionDigits: dec });
const kgTekst = (n: number, dec = 0) => `${kgGetal(n, dec)} kg`;
/** Getal uit een invoerveld, met komma of punt als decimaalteken; punten als duizendtallen weg als er ook een komma is. */
const leesKg = (v: string) => { const t = v.trim().replace(/\s/g, ""); const n = Number(t.includes(",") ? t.replace(/\./g, "").replace(",", ".") : t); return Number.isFinite(n) && n > 0 ? n : null; };

/**
 * Capaciteit per product in kilogram (D55, D71, D80): elke stap van de route vanzelf in de lijst; ontbreekt de
 * capaciteit, dan "nog invullen" (#81). Per uur, dag en maand naast elkaar, plus hoeveel batches of lots per dag dat zijn.
 */
function capaciteitPerStap(regels: CapRegel[], uren: number, dagenPerMaand: number, producten: CapProduct[], refresh: () => void): (Node | null)[] {
  const per = { uur: 1 / uren, dag: 1, maand: dagenPerMaand };
  const kgCheck = (v: string) => (leesKg(v) !== null ? null : "Vul een aantal kilogram in, groter dan 0");
  const opslaan = (x: CapRegel, kg: number | null, eenheid: "uur" | "dag" | "maand" = "dag") =>
    stuur("PUT", `/planning/capaciteit/stappen/${x.stap}`, { product: x.product, kg, per: eenheid });
  const zet = async (x: CapRegel) => {
    const r = await vraag(`Capaciteit ${x.stap} voor ${x.product}`, [
      { naam: "kg", label: "Capaciteit (kg)", type: "getal", waarde: x.kg_per_dag ? kgGetal(x.kg_per_dag, 3).replace(/\./g, "") : "", controle: kgCheck },
      { naam: "per", label: "Per", opties: [["dag", "Per dag"], ["uur", "Per uur"], ["maand", "Per maand"]], waarde: "dag" },
    ], "Opslaan", `De andere twee rekent het systeem uit: ${kgGetal(uren)} productie-uren per dag en ${kgGetal(dagenPerMaand, 1)} dagen per maand. Draaien er producten door elkaar, dan telt elk item voor zijn deel: 6 van A (max 8) en 1 van B (max 3) is 108 %.`);
    if (!r) return;
    await wijzig(() => opslaan(x, leesKg(r.kg), r.per as "uur" | "dag" | "maand"), "Capaciteit opgeslagen", refresh);
  };
  /** Alle open stappen van één product in één venster, in kg per dag; wat leeg blijft, blijft op "nog invullen". */
  const vulIn = async (product: string, open: CapRegel[]) => {
    const r = await vraag(`Capaciteit invullen voor ${product}`, open.map((x) => ({
      naam: x.stap, label: `${x.stap} ${x.stapnaam}`, type: "getal", optioneel: true, hint: "kg per dag", controle: kgCheck,
    })), "Opslaan", "Vul in wat je weet, in kg per dag; wat leeg blijft, staat daarna nog op \"nog invullen\". Per uur of per maand kan bij Wijzigen.");
    if (!r) return;
    const ingevuld = open.filter((x) => r[x.stap]);
    if (!ingevuld.length) return;
    await wijzig(async () => { for (const x of ingevuld) await opslaan(x, leesKg(r[x.stap])); },
      `${ingevuld.length === 1 ? "1 stap" : `${ingevuld.length} stappen`} opgeslagen`, refresh);
  };
  const gewichtZetten = async (p: CapProduct) => {
    const r = await vraag(`Gewicht per batch van ${p.code}`, [
      { naam: "kg", label: "Gewicht per batch (kg)", type: "getal", waarde: p.batchgewicht_kg ? kgGetal(p.batchgewicht_kg, 3).replace(/\./g, "") : "", controle: kgCheck },
    ], "Opslaan", "Hiermee rekent het systeem de kilogrammen om naar batches en lots per dag. Het aantal batches per lot komt uit het recept; zonder recept telt een lot als 4 batches. Maakt het recept een lot zonder batches, vul dan het gewicht per lot in. Voor de pilot een vast gewicht per product.");
    if (r) await wijzig(() => stuur("PATCH", `/planning/producten/${p.id}`, { batchgewicht_kg: leesKg(r.kg) }), "Gewicht opgeslagen", refresh);
  };
  const weg = (x: CapRegel) => wijzig(() => opslaan(x, null), "Weggehaald", refresh);
  const stuks = (n: number, niveau: string) => `${n} ${niveau === "lot" ? (n === 1 ? "lot" : "lots") : (n === 1 ? "batch" : "batches")}`;
  const codes = [...new Set(regels.map((x) => x.product))];
  // Eén blok per product, zodat "Naar Excel" en "Invullen" in de kopregel van dat product staan (D63).
  return [
    ...(codes.length
      ? codes.map((code) => {
          const rijen = regels.filter((x) => x.product === code);
          const p = producten.find((x) => x.code === code);
          const open = rijen.filter((x) => x.max_per_dag === null && !x.kg_per_dag);
          const zonderGewicht = !!p && p.batchgewicht_kg === null;
          return h("section", { class: "blok cap-product planning-definitie" },
            h("div", { class: "kop" },
              h("div", {}, h("h2", { style: "margin:0" }, `${code} – ${rijen[0].productnaam}`),
                zonderGewicht
                  ? h("p", { class: "label-nog-invullen" }, "Gewicht per batch nog invullen")
                  : p ? h("p", { class: "sub" }, p.lot_batches === 1 ? `Gewicht per batch of lot ${kgTekst(p.batchgewicht_kg!, 3)} (schatting)`
                    : `Gewicht per batch ${kgTekst(p.batchgewicht_kg!, 3)}, een lot van ${p.lot_batches ?? 4} batches ${kgTekst(p.batchgewicht_kg! * (p.lot_batches ?? 4), 3)} (schatting)`) : null,
                h("p", { class: open.length ? "label-nog-invullen" : "sub" }, open.length ? `${open.length === 1 ? "1 stap" : `${open.length} stappen`} nog invullen; zolang dat ontbreekt, waarschuwt de planning daar niet` : "Alle stappen van de route ingevuld")),
              (magPlannen() || magProductBeheren())
                ? h("div", { class: "knoppen-klein" },
                    p && magProductBeheren() ? h("button", { class: "knop", onclick: () => gewichtZetten(p) }, zonderGewicht ? "Gewicht invullen" : "Gewicht per batch") : null,
                    magPlannen() && open.length ? h("button", { class: "knop", onclick: () => vulIn(code, open) }, `Invullen voor ${code}`) : null)
                : null),
            tabel(["Stap", "Per uur", "Per dag", "Per maand", "Batches of lots per dag", ""], rijen.map((x) => {
              const kg = x.kg_per_dag ?? null;
              const nogInvullen = h("span", { class: "getal label-nog-invullen" }, "Nog invullen");
              return [
                h("span", {}, h("strong", {}, x.stap), ` ${x.stapnaam}`),
                kg ? h("span", { class: "getal" }, kgTekst(kg * per.uur, 1)) : "",
                kg ? h("span", { class: "getal" }, kgTekst(kg)) : x.stuks_per_dag ? h("span", { class: "plan-waarschuwing" }, `${stuks(x.stuks_per_dag, x.niveau)} (oud, vul in in kg)`) : nogInvullen,
                kg ? h("span", { class: "getal" }, kgTekst(kg * per.maand)) : "",
                x.max_per_dag !== null ? h("span", { class: "getal" }, kg ? `≈ ${stuks(x.max_per_dag, x.niveau)}` : stuks(x.max_per_dag, x.niveau))
                  : kg ? h("span", { class: "label-nog-invullen" }, "gewicht nog invullen") : "",
                magPlannen()
                  ? h("div", { class: "knoppen-klein" },
                      h("button", { class: "knop knop-klein", "aria-label": `Capaciteit ${x.stap} ${x.product} ${kg || x.stuks_per_dag ? "wijzigen" : "invullen"}`, onclick: () => zet(x) },
                        kg || x.stuks_per_dag ? "Wijzigen" : "Invullen"),
                      kg || x.stuks_per_dag
                        ? h("button", { class: "knop knop-klein knop-stil", "aria-label": `Capaciteit ${x.stap} ${x.product} weghalen`, onclick: () => weg(x) }, "Weghalen")
                        : null)
                  : null];
            }), "compact"));
        })
      : [h("p", { class: "blok leeg" }, "Geen processtappen in de route van dit product.")]),
  ];
}

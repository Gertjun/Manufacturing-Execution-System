// Te beoordelen, en herbewerkingen met afkeur (#61, #64, D207).
import { phaseDiffers } from "../../../gedeeld/input-case";
import { stepText } from "../../../gedeeld/notatie";
import { disclosure, h, laden, toon, vastHouden } from "../../../gedeeld/ui";
import { haal, heeftRecht, magInvoer, periode, qs } from "../basis";
import { decisionButtons, reworkTable, mayOrderRework, mayDecide, mayDecideRework, type Rework } from "./quality-decisions";
import { datum, figureTiles, fout, kop, kort, periodeKeuze, tabel } from "./schermen";

interface ReviewRow { batchnummer: string; sinds: string; reden: string; door: string; laatst_afgeronde_stap: string | null; afwijkingen: number; product?: string | null; product_name?: string | null }
interface InspectionRow { id: string; registratie_id: string; soort: "batch" | "lot"; nummer: string; product: string | null; product_name?: string | null; stap: string; stapnaam: string; sinds: string; te_meten: number; afwijkingen: number; recipe_phase?: { element_code: string; element_name: string } | null }

export async function reviewPage() {
  const isCurrent = vastHouden();
  toon(kop("Te beoordelen"), laden());
  let batches: ReviewRow[], inspections: InspectionRow[], steps: Map<string, string>;
  try {
    const [a, b, c] = await Promise.all([haal<ReviewRow[]>("/analyse/te-beoordelen"), haal<InspectionRow[]>("/keuringen"), haal<{ code: string; naam: string }[]>("/config/stappen")]);
    batches = a; inspections = b; steps = new Map(c.map((s) => [s.code, s.naam]));
  } catch (e) { return fout(e); }
  if (!isCurrent()) return;
  const sub = (text: string) => h("span", { class: "sub sub-line" }, text);
  const task = (k: InspectionRow) => k.te_meten > 0 ? `${k.te_meten} ${k.te_meten === 1 ? "meting" : "metingen"} invullen` : "Besluit nemen";
  // 30: een batch in beoordeling met een open keuring is één zaak en staat er één keer, bij het besluit over de batch.
  const inReview = new Map(batches.map((r) => [r.batchnummer, inspections.filter((k) => k.nummer === r.batchnummer)]));
  const waiting = inspections.filter((k) => !inReview.has(k.nummer));
  // #64: stappen die op de metingen en de vrijgave van Kwaliteit wachten. Meten en beslissen gebeurt in het invoerscherm (lab-pc).
  const waitingBlock = h("section", { class: "blok", id: "waiting-inspections" }, h("h2", {}, `Meten en keuren (${waiting.length})`),
    waiting.length
      ? [h("p", { class: "sub" }, "Deze batches en lots gaan pas verder na de vrijgave. Meten en vrijgeven doe je in het invoerscherm, op de lab-pc. ",
           magInvoer() ? h("a", { href: "../invoer/index.html#/overstap" }, "Naar het invoerscherm") : null),
         tabel(["Batch of lot", "Nu te doen", "Keuring", "Wacht sinds", "Afwijkingen"], waiting.map((k) => [
           h("span", {}, h("a", { href: k.soort === "lot" ? `#/kwaliteit/lotpaspoort/${k.nummer}` : `#/kwaliteit/batch/${k.nummer}`, class: "sterk" }, k.nummer), sub(k.product_name ?? k.product ?? "")),
           h("strong", {}, task(k)),
           h("div", {}, k.stapnaam, k.recipe_phase && phaseDiffers(k.recipe_phase, k.stap, k.stapnaam) ? sub(`${k.recipe_phase.element_code} ${k.recipe_phase.element_name}`) : null),
           kort(k.sinds), h("span", { class: "getal" }, k.afwijkingen)]))]
      : h("p", { class: "leeg goed" }, "Er wachten geen metingen of besluiten op Kwaliteit."));
  // 90: wie alleen meet, ziet het meetwerk bovenaan.
  const measuringFirst = !mayDecide() && heeftRecht("inspection.record");
  const may = mayDecide() || mayDecideRework();
  toon(
    kop("Te beoordelen"),
    measuringFirst ? waitingBlock : null,
    h("section", { class: "blok", id: "batches-in-review" }, h("h2", {}, `Batches in beoordeling (${batches.length})`), batches.length
      ? [may ? null : h("p", { class: "sub" }, "Het besluit over deze batches neemt de kwaliteitsbeoordelaar."),
        tabel(["Batch", "Waarom", "Wacht sinds", "Laatst afgerond", "Afwijkingen", may ? "Besluit" : ""],
          batches.map((r) => [
            h("span", {}, h("a", { href: `#/kwaliteit/batch/${r.batchnummer}`, class: "sterk" }, r.batchnummer), sub(r.product_name ?? r.product ?? "")),
            h("span", {}, r.reden, sub(`Door ${r.door}`), ...(inReview.get(r.batchnummer) ?? []).map((k) => sub(`Ook ${stepText(k.stapnaam, k.stap)} staat nog open: ${task(k).toLocaleLowerCase("nl")} in het invoerscherm`))),
            kort(r.sinds), r.laatst_afgeronde_stap ? stepText(steps.get(r.laatst_afgeronde_stap), r.laatst_afgeronde_stap) : "Nog geen stap", h("span", { class: "getal" }, r.afwijkingen),
            decisionButtons(r.batchnummer, reviewPage) ?? "",
          ]))]
      : h("p", { class: "leeg" }, "Er staan geen batches in beoordeling.")),
    measuringFirst ? null : waitingBlock,
  );
}

// ---------- Herbewerkingen en afkeur ----------
export async function reworkPage() {
  const isCurrent = vastHouden();
  toon(kop("Herbewerkingen en afkeur"), laden());
  type Afk = { batchnummer: string; reden: string; door: string; afgekeurd_op: string; in_beoordeling_reden: string | null; laatst_afgeronde_stap: string | null };
  let rework: Rework[], rejected: Afk[];
  try {
    [rework, rejected] = await Promise.all([haal<Rework[]>(`/herbewerkingen${qs(periode.bereik())}`), haal<Afk[]>(`/analyse/afkeur${qs(periode.bereik())}`)]);
  } catch (e) { return fout(e); }
  if (!isCurrent()) return;
  const byReason = (lijst: { reden: string }[]) => {
    const m = new Map<string, number>();
    lijst.forEach((x) => m.set(x.reden, (m.get(x.reden) ?? 0) + 1));
    return [...m.entries()].sort((a, b) => b[1] - a[1]).map(([r, n]) => `${r} (${n})`).join(", ");
  };
  // #61: wat nog niet klaar is staat er altijd (ook van voor de periode); de rest als hij in de periode is aangemaakt.
  const running = rework.filter((x) => ["te_plannen", "gepland", "bezig"].includes(x.stand));
  const finished = rework.filter((x) => !running.includes(x));
  const countState = (st: Rework["stand"]) => rework.filter((x) => x.stand === st).length;
  toon(
    kop("Herbewerkingen en afkeur",
      mayOrderRework() ? "Een herbewerking maak je aan bij de batch of in het lotpaspoort, of als besluit bij Te beoordelen." : "Kwaliteit en de productiemanager maken herbewerkingen aan.",
      periodeKeuze(reworkPage)),
    figureTiles([
      { value: countState("te_plannen"), text: "nog te plannen", tone: countState("te_plannen") ? "attention" : undefined },
      { value: countState("gepland"), text: "gepland" }, { value: countState("bezig"), text: "bezig" },
      { value: rejected.length, text: rejected.length === 1 ? "batch afgekeurd" : "batches afgekeurd" }]),
    h("section", { class: "blok" }, h("h2", {}, `Lopende herbewerkingen (${running.length})`),
      running.length ? reworkTable(running, reworkPage) : h("p", { class: "leeg goed" }, "Er loopt geen herbewerking.")),
    h("section", { class: "blok" }, finished.length
      ? disclosure(`Afgeronde en ingetrokken herbewerkingen (${finished.length})`, h("p", { class: "sub" }, `Redenen: ${byReason(finished)}`), reworkTable(finished, reworkPage))
      : h("p", { class: "leeg goed" }, "Geen afgeronde herbewerkingen in deze periode."),
    rejected.length
      ? disclosure(`Afgekeurde batches (${rejected.length})`, h("p", { class: "sub" }, `Redenen: ${byReason(rejected)}`),
        tabel(["Afgekeurd", "Batch", "Reden", "Door", "Waarom in beoordeling", "Laatst afgeronde stap"], rejected.map((r) => [datum(r.afgekeurd_op),
          h("a", { href: `#/kwaliteit/batch/${r.batchnummer}`, class: "sterk" }, r.batchnummer), r.reden, r.door, r.in_beoordeling_reden ?? "", r.laatst_afgeronde_stap ?? ""])))
      : h("p", { class: "leeg goed" }, "Geen afgekeurde batches in deze periode.")),
  );
}

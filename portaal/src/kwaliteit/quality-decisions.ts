// Besluiten van Kwaliteit over een batch, en herbewerkingen (#61, D57). D203: de knoppen heten Vrijgeven en Afkeuren.
import { h, melding, vraag } from "../../../gedeeld/ui";
import { gekozenProduct, haal, heeftRecht, qs, rechten, stuur } from "../basis";
import { datum, kort, tabel } from "./schermen";

export const mayDecide = () => heeftRecht("inspection.batch.decide");
export const mayDecideRework = () => heeftRecht("inspection.rework.order");
const confirmPassword = { naam: "wachtwoord", label: "Bevestig met je eigen wachtwoord", type: "password" as const };

async function decide(batchnummer: string, besluit: "vrijgegeven" | "afgekeurd", daarna: () => void) {
  const ok = besluit === "vrijgegeven";
  const r = await vraag(`${batchnummer} ${ok ? "vrijgeven" : "afkeuren"}`, [{ naam: "reden", label: ok ? "Toelichting" : "Reden van afkeur" }, confirmPassword], ok ? "Vrijgeven" : "Afkeuren",
    ok ? "De batch mag daarna verder met de volgende stap." : "De batch wordt afgevoerd. Dit kan niet worden teruggedraaid.");
  if (!r) return;
  try {
    await stuur("POST", `/batches/${batchnummer}/besluiten`, { besluit, reden: r.reden, wachtwoord: r.wachtwoord });
    melding(ok ? `${batchnummer} vrijgegeven` : `${batchnummer} afgekeurd`, ok ? "ok" : "info");
    daarna();
  } catch (e) {
    melding((e as Error).message, "fout");
  }
}

/** Afkeuren, herbewerken of vrijgeven: de drie uitkomsten naast elkaar, even breed. */
export function decisionButtons(batchnummer: string, daarna: () => void) {
  if (!mayDecide() && !mayDecideRework()) return null;
  return h("div", { class: "knoppen-klein decision-buttons" },
    mayDecide() ? h("button", { class: "knop knop-klein knop-gevaar", type: "button", onclick: () => decide(batchnummer, "afgekeurd", daarna) }, "Afkeuren") : null,
    mayDecideRework() ? reworkButton(batchnummer, daarna, true) : null,
    mayDecide() ? h("button", { class: "knop knop-klein", type: "button", onclick: () => decide(batchnummer, "vrijgegeven", daarna) }, "Vrijgeven") : null);
}

// ---------- Herbewerking (#61, D57) ----------
/** Kwaliteit en de productiemanager besluiten over een herbewerking. */
export const mayOrderRework = () => heeftRecht("inspection.rework.order", "operations.rework.order");
export const mayReworkProduct = (product: string | null) => mayOrderRework() || !!product && !!rechten()?.products.some(p => p.product === product && ["inspection.rework.order","operations.rework.order"].includes(p.permission));
export interface Rework {
  id: string; soort: "batch" | "lot"; nummer: string; product: string | null; stap: string; stapnaam: string; reden: string;
  door: string | null; aangemaakt_op: string; gepland_op: string | null; gestart_op: string | null;
  stand: "te_plannen" | "gepland" | "bezig" | "klaar" | "gestopt" | "ingetrokken"; ingetrokken_reden: string | null; ingetrokken_door: string | null;
}
export const REWORK_STATE: Record<Rework["stand"], string> = {
  te_plannen: "Nog te plannen", gepland: "Gepland", bezig: "Bezig", klaar: "Klaar", gestopt: "Gestopt (batch afgekeurd)", ingetrokken: "Ingetrokken",
};
function stateLabel(h_: Rework) {
  const text = h_.stand === "gepland" && h_.gepland_op ? `Gepland ${new Date(`${h_.gepland_op}T12:00:00`).toLocaleDateString("nl-NL", { weekday: "short", day: "numeric", month: "short" })}` : REWORK_STATE[h_.stand];
  return h("span", { class: `label label-stand-${h_.stand}` }, text);
}

/** Knop "Herbewerking": terug naar een stap die al doorlopen is, met reden. `blocked` zegt waarom het nu niet kan; de knop blijft dan zichtbaar (55). */
export function reworkButton(nummer: string, daarna: () => void, inBeoordeling = false, blocked: string | null = null) {
  const button = h("button", { class: inBeoordeling ? "knop knop-klein" : "knop", type: "button", onclick: async () => {
    let steps: { code: string; naam: string; application?: { revision_id: string; snapshot_id: string; registration_id: string } }[];
    try { steps = await haal(`/herbewerkingen/stappen${qs({ nummer })}`); } catch (e) { return melding((e as Error).message, "fout"); }
    if (!steps.length) return melding(`${nummer} heeft nog geen afgeronde stap om naar terug te gaan.`, "info");
    const r = await vraag(`Herbewerking ${nummer}`, [
      { naam: "stap", label: "Terug naar stap", opties: steps.map((s) => [s.code, `${s.code} ${s.naam}`] as [string, string]), waarde: steps[steps.length - 1].code },
      { naam: "reden", label: "Reden" }, confirmPassword,
    ], "Herbewerking aanmaken",
      `${nummer} doet de gekozen stap opnieuw en daarna alle volgende stappen. De operator start hem in die stap; de planner kan hem inplannen.${inBeoordeling ? " Dit is dan het besluit van Kwaliteit." : ""}`);
    if (!r) return;
    try {
      const application = steps.find(step => step.code === r.stap)?.application;
      await stuur("POST", "/herbewerkingen", { nummer, stapcode: r.stap, application, reden: r.reden, wachtwoord: r.wachtwoord });
      melding(`Herbewerking ${nummer} naar ${r.stap} aangemaakt`, "ok");
      daarna();
    } catch (e) { melding((e as Error).message, "fout"); }
  } }, inBeoordeling ? "Herbewerken" : "Herbewerking") as HTMLButtonElement;
  // 106: zonder afgeronde stap kan er niets terug; dan staat de knop uit, met de reden ernaast.
  const wrap = h("span", { class: "button-with-reason" }, button);
  if (blocked) { button.disabled = true; wrap.append(h("span", { class: "sub" }, blocked)); return wrap; }
  void haal<unknown[]>(`/herbewerkingen/stappen${qs({ nummer })}`).then((steps) => {
    if (steps.length) return;
    button.disabled = true;
    wrap.append(h("span", { class: "sub" }, "Nog geen afgeronde stap om naar terug te gaan"));
  }).catch(() => undefined);
  return wrap;
}

/** Tabel met herbewerkingen en hun stand; open opdrachten kunnen worden ingetrokken. */
export function reworkTable(lijst: Rework[], daarna: () => void, metNummer = true) {
  const withdraw = async (x: Rework) => {
    const r = await vraag(`Herbewerking ${x.nummer} intrekken`, [{ naam: "reden", label: "Reden" }, confirmPassword], "Intrekken");
    if (!r) return;
    try { await stuur("POST", `/herbewerkingen/${x.id}/intrekken`, { reden: r.reden, wachtwoord: r.wachtwoord }); melding("Herbewerking ingetrokken", "ok"); daarna(); }
    catch (e) { melding((e as Error).message, "fout"); }
  };
  const numberLink = (x: Rework) => h("a", { href: x.soort === "lot" ? `#/kwaliteit/lotpaspoort/${x.nummer}` : `#/kwaliteit/batch/${x.nummer}`, class: "sterk" }, x.nummer);
  return tabel([...(metNummer ? ["Batch of lot"] : []), ...(metNummer && !gekozenProduct.code ? ["Product"] : []), "Terug naar stap", "Reden", "Aangemaakt", "Stand", ""],
    lijst.map((x) => [
      ...(metNummer ? [numberLink(x)] : []), ...(metNummer && !gekozenProduct.code ? [x.product ?? ""] : []),
      `${x.stap} ${x.stapnaam}`,
      x.stand === "ingetrokken" && x.ingetrokken_reden ? h("span", {}, x.reden, h("br"), h("small", { class: "noot" }, `Ingetrokken door ${x.ingetrokken_door ?? "?"}: ${x.ingetrokken_reden}`)) : x.reden,
      h("span", {}, datum(x.aangemaakt_op), h("br"), h("small", { class: "noot" }, x.door ?? "zonder opdracht gestart")),
      stateLabel(x),
      mayReworkProduct(x.product) && (x.stand === "te_plannen" || x.stand === "gepland")
        ? h("button", { class: "knop knop-klein knop-gevaar", type: "button", onclick: () => withdraw(x) }, "Intrekken") : "",
    ]), "compact");
}

/** 55, 56: de herbewerking die nog moet beginnen, met de stap. */
export const openRework = (list: Rework[]) => list.find((x) => x.stand === "te_plannen" || x.stand === "gepland") ?? null;
export const reworkBlocked = (x: Rework | null) => x ? `Er staat al een herbewerking open (terug naar ${x.stap}, sinds ${kort(x.aangemaakt_op)})` : null;

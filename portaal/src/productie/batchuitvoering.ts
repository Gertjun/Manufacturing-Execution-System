import { formatDateTime, h, toon, vastHouden, melding, vraag, laden } from "../../../gedeeld/ui";
import { haal, stuur } from "../basis";
import { tabel } from "../kwaliteit/schermen";
import { workContextText, type WorkContext } from "../../../gedeeld/work-context";
import { lotCard, type DirectLot } from "./direct-lot";
import { reworkText, type Rework } from "../../../gedeeld/rework";

// #121 (D128): uitvoeringsstatus per batch met Control Recipe (ISA-88: klaar voor start, actief, vastgehouden,
// voltooid, afgebroken) en vasthouden door de ploegleider. Vasthouden staat los van de kwaliteitsbeoordeling:
// geen nieuwe stap tot vrijgeven, lopende stappen mogen worden afgerond. Regels in de database;
// docs/mes/CONTROL-RECIPE-EXECUTION.md §19.

interface Vasthouden { id: string; reason: string; held_at: string; held_by_name: string;
  release_reason?: string | null; released_at?: string | null; released_by_name?: string | null }
interface Fase { element_code: string; element_name: string; required: boolean; processtap_code: string | null; processtap_naam: string | null;
  progress_state?: string | null; status: "open" | "running" | "done" | "not_bound"; blocked_equipment: string[] | null }
interface Uitvoering { batch_id: string; batchnummer: string; batch_status: string; job_order_code: string; job_status: string;
  control_recipe_code: string; revision: number; state: string; hold: Vasthouden | null; holds: Vasthouden[]; phases: Fase[]; may_hold: boolean; work_context?: WorkContext; rework?: Rework | null }

const tijd = (t: string | null | undefined) => formatDateTime(t);
export const TOESTAND: Record<string, string> = { ready: "Klaar voor start", running: "Actief", held: "Vastgehouden", complete: "Voltooid", rework: "Herbewerking open",
  aborted: "Afgebroken", cancelled: "Geannuleerd", not_released: "Niet vrijgegeven" };
const FASE: Record<Fase["status"], string> = { open: "Nog te doen", running: "Bezig", done: "Afgerond", not_bound: "Niet gekoppeld" };

const PROGRESS: Record<string, string> = { unresolved: "Uitvoeringsbewijs onduidelijk", not_completed: "Niet voltooid",
  quality_blocked: "Geblokkeerd door keuring", rework_invalidated: "Opnieuw vereist na herbewerking" };

function phaseSummary(b: Uitvoering): string {
  const running = b.phases.find(f => f.status === "running");
  const next = b.phases.find(f => f.status === "open" && f.required);
  const done = b.phases.filter(f => f.status === "done").length;
  const now = running ? `Bezig: ${running.element_code}` : next ? `Volgende: ${next.element_code}` : "Alle verplichte fasen afgerond";
  return `${now} · ${done} van ${b.phases.length} fasen afgerond`;
}

// D157: met een batchnummer (doorklik vanaf het invoerscherm) alleen die batch, met de fasen open.
export async function batchuitvoering(batchnummer?: string): Promise<void> {
  const actueel = vastHouden();
  const kop = h("div", { class: "kop" }, h("h1", {}, "Batchuitvoering"));
  toon(kop, laden());
  try {
    const [lijst, lots] = await Promise.all([haal<Uitvoering[]>("/control-recipe-changes/execution"),
      batchnummer ? Promise.resolve([] as DirectLot[]) : haal<DirectLot[]>("/control-recipe-changes/lot-execution").catch(() => [] as DirectLot[])]);
    if (!actueel()) return;
    const opnieuw = () => actueel() ? batchuitvoering(batchnummer) : undefined;
    const fout = (e: unknown) => { if (actueel()) melding((e as Error).message, "fout"); };

    const vasthouden = async (b: Uitvoering) => {
      const r = await vraag(`${b.batchnummer} vasthouden`, [
        { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000 },
        { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], "Vasthouden",
        "Er start geen nieuwe stap tot je vrijgeeft. Een stap die al loopt, mag worden afgerond. Dit is geen kwaliteitsbeoordeling.");
      if (!r) return;
      try {
        await stuur("POST", "/control-recipe-changes/holds", { id: crypto.randomUUID(), batch_id: b.batch_id, reason: r.reden, password: r.wachtwoord });
        melding(`${b.batchnummer} wordt vastgehouden`, "ok");
        await opnieuw();
      } catch (e) { fout(e); }
    };
    const vrijgeven = async (b: Uitvoering) => {
      if (!b.hold) return;
      const r = await vraag(`${b.batchnummer} vrijgeven`, [
        { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000 },
        { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], "Vrijgeven",
        `Vastgehouden door ${b.hold.held_by_name}: ${b.hold.reason}`);
      if (!r) return;
      try {
        await stuur("POST", `/control-recipe-changes/holds/${b.hold.id}/release`, { request_id: crypto.randomUUID(), reason: r.reden, password: r.wachtwoord });
        melding(`${b.batchnummer} vrijgegeven; de volgende stap kan starten`, "ok");
        await opnieuw();
      } catch (e) { fout(e); }
    };

    const kaart = (b: Uitvoering) => h("section", { class: "blok mes-kaart-uitvoering batchuitvoering", "data-batch": b.batchnummer },
      h("div", { class: "blok-kop" },
        h("h2", {}, `${b.batchnummer} `, h("span", { class: `label label-uitvoering-${b.state}` }, TOESTAND[b.state] ?? b.state)),
        b.may_hold && (b.state === "running" || b.state === "rework") ? h("button", { class: "knop", onclick: () => vasthouden(b) }, "Vasthouden") : null,
        b.may_hold && b.state === "held" ? h("button", { class: "knop knop-hoofd", onclick: () => vrijgeven(b) }, "Vrijgeven") : null),
      workContextText(b.work_context, { product: true, lot: true }) ? h("p", { class: "work-context" }, workContextText(b.work_context, { product: true, lot: true })) : null,
      h("p", { class: "sub" }, `Opdracht ${b.job_order_code} · Control Recipe ${b.control_recipe_code} revisie ${b.revision}`),
      // #181 (D176): een batch met een open herbewerking is niet voltooid, ook niet na een eerder kwaliteitsbesluit.
      b.rework ? h("p", { class: "waarschuwing" }, reworkText(b.rework)) : null,
      b.hold ? h("p", { class: "waarschuwing" }, `Vastgehouden door ${b.hold.held_by_name} op ${tijd(b.hold.held_at)}: ${b.hold.reason}`) : null,
      // Windows-hertest 6.1, bevinding 32: één regel per batch; de fasen pas bij openklappen.
      h("p", {}, phaseSummary(b)),
      h("details", { class: "engineering-details batchuitvoering-fasen", open: !!batchnummer }, h("summary", {}, `Receptfasen (${b.phases.filter(f => f.status === "done").length} van ${b.phases.length} afgerond)`),
      tabel(["Receptfase", "Processtap", "Verplicht", "Stand", "Middel"], b.phases.map(f => [
        `${f.element_code} ${f.element_name}`,
        f.processtap_code ? `${f.processtap_code} ${f.processtap_naam ?? ""}` : "–",
        f.required ? "Ja" : "Nee",
        (f.progress_state ? PROGRESS[f.progress_state] : undefined) ?? FASE[f.status] ?? f.status,
        f.blocked_equipment?.length ? h("span", { class: "label label-buiten_grens" }, `Geblokkeerd: ${f.blocked_equipment.join(", ")}`) : ""]))),
      b.holds.some(x => x.released_at) ? h("details", { class: "engineering-details" }, h("summary", {}, "Eerder vastgehouden"),
        h("ul", {}, b.holds.filter(x => x.released_at).map(x => h("li", {},
          `${tijd(x.held_at)} door ${x.held_by_name}: ${x.reason} · vrijgegeven ${tijd(x.released_at)} door ${x.released_by_name ?? ""}: ${x.release_reason ?? ""}`)))) : null);

    const stateFilter = h("select", { "aria-label": "Toon batches" }, h("option", { value: "" }, "Alle batches"),
      ...["held", "rework", "running", "ready"].map(t => h("option", { value: t }, TOESTAND[t] ?? t)));
    const cards = h("div", {});
    const render = () => {
      const shown = lijst.filter(b => (!batchnummer || b.batchnummer === batchnummer) && (!stateFilter.value || b.state === stateFilter.value));
      cards.replaceChildren(...(shown.length ? shown.map(kaart) : [h("p", { class: "leeg" }, batchnummer ? `Batch ${batchnummer} staat niet (meer) in de uitvoering binnen je bevoegdheid.` : "Geen batches met deze toestand.")]));
    };
    stateFilter.addEventListener("change", render);
    toon(h("div", { class: "kop" }, h("div", {}, h("h1", {}, "Batchuitvoering"),
        h("p", { class: "sub" }, "Vrijgegeven en lopende batches met Control Recipe. Na de laatste verplichte receptfase is de batch voltooid; bij een herbewerking pas als alles opnieuw is gedaan en gekeurd."))),
      batchnummer ? h("p", { class: "sub" }, `Alleen batch ${batchnummer}. `, h("a", { href: "#/productie/uitvoering" }, "Alle batches tonen")) : null,
      lijst.length && !batchnummer ? h("div", { class: "filters" }, h("label", {}, "Toon ", stateFilter)) : null,
      lijst.length ? cards : h("p", { class: "leeg" }, "Geen vrijgegeven of lopende batches met Control Recipe binnen je bevoegdheid."),
      // D199: lots die zonder batches worden gemaakt, met dezelfde handeling voor de ploegleider.
      lots.length ? h("div", { class: "direct-lots" }, h("h2", {}, "Lots zonder batches"), lots.map(l => lotCard(l, tabel as never, () => opnieuw(), actueel))) : null);
    if (lijst.length) render();
  } catch (e) {
    if (actueel()) toon(kop, h("p", { class: "foutmelding", role: "alert" }, (e as Error).message));
  }
}

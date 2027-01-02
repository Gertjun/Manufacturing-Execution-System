// Portaal Kwaliteit → Wachttijd keuringen (D205): na hoeveel tijd een meting te laat is, per product en keuring.
import { h, laden, melding, toon, vastHouden, vraag } from "../../../gedeeld/ui";
import { ApiFout, gekozenProduct, haal, stuur } from "../basis";
import { fout, kop, tabel } from "./schermen";

interface WaitLimit { product_id: string; product: string; product_name: string; step_id: string; step: string; step_name: string; inspection_step: boolean;
  wait_minutes: number; change_no: number | null; can_change: boolean }
const UNITS: [string, string, number][] = [["minutes", "minuten", 1], ["hours", "uur", 60], ["days", "dagen", 1440]];
const unitOf = (minutes: number) => [...UNITS].reverse().find(([, , size]) => minutes % size === 0)!;
const waitText = (minutes: number) => { const [, name, size] = unitOf(minutes); const n = minutes / size; return `${n} ${name === "dagen" && n === 1 ? "dag" : name}`; };

async function change(row: WaitLimit) {
  const [unit, , size] = unitOf(row.wait_minutes);
  const answer = await vraag(`${row.product}: ${row.step} ${row.step_name}`, [
    { naam: "amount", label: "Te laat na", type: "getal", waarde: String(row.wait_minutes / size), controle: (v) => /^[1-9][0-9]{0,4}$/.test(v.trim()) ? null : "Vul een heel getal in" },
    { naam: "unit", label: "Eenheid", opties: UNITS.map(([code, name]) => [code, name] as [string, string]), waarde: unit },
  ], "Opslaan", "Van 5 minuten tot 7 dagen. Na deze tijd krijgt Kwaliteit een dringende melding.");
  if (!answer) return;
  const minutes = Number(answer.amount.trim()) * UNITS.find(([code]) => code === answer.unit)![2];
  if (minutes < 5 || minutes > 10080) return melding("Kies een tijd van 5 minuten tot 7 dagen.", "fout");
  try {
    await stuur("PUT", `/keuringen/wachttijden/${row.product_id}/${row.step_id}`, { expected_change_no: row.change_no, wait_minutes: minutes });
    melding(`${row.product} ${row.step}: te laat na ${waitText(minutes)}`);
  } catch (e) {
    melding(e instanceof ApiFout ? e.message : "Opslaan is niet gelukt.", "fout");
  }
  if (location.hash === "#/kwaliteit/wachttijden") await inspectionWaitTimes();
}

export async function inspectionWaitTimes() {
  const current = vastHouden();
  toon(kop("Wachttijd keuringen"), laden());
  let rows: WaitLimit[];
  try { rows = await haal<WaitLimit[]>("/keuringen/wachttijden"); } catch (e) { return fout(e); }
  if (!current()) return;
  if (gekozenProduct.code) rows = rows.filter((r) => r.product === gekozenProduct.code);
  const editable = rows.some((r) => r.can_change);
  toon(
    kop("Wachttijd keuringen", "Duurt een meting langer dan deze tijd, dan krijgt Kwaliteit een dringende melding. Zonder eigen instelling is dat 1 uur."),
    rows.length
      ? h("section", { class: "blok" }, tabel(["Product", "Keuring", "Te laat na", ...(editable ? [""] : [])], rows.map((r) => [
          h("span", {}, h("strong", {}, r.product), ` ${r.product_name}`),
          h("span", {}, h("strong", {}, r.step), ` ${r.step_name}`, r.inspection_step ? null : h("small", { class: "noot" }, " meting na de productiestap")),
          h("span", {}, waitText(r.wait_minutes), r.change_no === null ? h("small", { class: "noot" }, " standaard") : null),
          ...(editable ? [r.can_change ? h("button", { class: "knop knop-klein", "aria-label": `Wachttijd wijzigen voor ${r.product} ${r.step}`, onclick: () => void change(r) }, "Wijzigen") : ""] : []),
        ])))
      : h("p", { class: "blok leeg" }, "Geen keuringen voor dit product."),
  );
}

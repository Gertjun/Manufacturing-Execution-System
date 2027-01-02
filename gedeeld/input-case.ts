import { isBatchNumber, isLotNumber } from "./nummers";
// #160/54 (D175): waar een zaak met geweigerde invoer over gaat, in woorden van de werkvloer. Het technische pad staat alleen
// nog bij de technische details.
export interface InputCaseContext { kind: "batch" | "lot" | null; number: string | null; step_code: string | null; step_name: string | null;
  recipe_phase: { element_code: string; element_name: string; repeat_no?: number; repeat_count?: number } | null }
interface InputCase { source_path: string; batchnummer: string | null; stapcode: string | null; context?: InputCaseContext | null }

const ACTIONS: [RegExp, string][] = [
  [/^\/registraties$/, "Stap starten"],
  [/^\/registraties\/[^/]+\/waarden$/, "Metingen"],
  [/^\/registraties\/[^/]+\/grondstoffen$/, "Grondstoffen"],
  [/^\/registraties\/[^/]+\/instructies$/, "Instructie bevestigen"],
  [/^\/registraties\/[^/]+\/afronden$/, "Stap afronden"],
  [/^\/registraties\/[^/]+\/middelen/, "Middel"],
  [/^\/lots$/, "Lot vormen"],
  [/^\/batches$/, "Batch aanmaken"],
  [/^\/stilstand\/[^/]+\/einde$/, "Stilstand beëindigen"],
  [/^\/stilstand/, "Stilstand melden"],
  [/^\/overdracht/, "Overdracht"],
];
/** Wat de medewerker deed. */
export const caseAction = (c: InputCase): string => ACTIONS.find(([path]) => path.test(c.source_path))?.[1] ?? "Andere invoer";

export const phaseText = (p: { element_code: string; element_name: string; repeat_no?: number; repeat_count?: number }): string =>
  `Receptfase ${p.element_code} — ${p.element_name}${(p.repeat_count ?? 1) > 1 ? ` (${p.repeat_no}e van ${p.repeat_count})` : ""}`;

/** Batch of lot, stap en receptfase; onbekend blijft zichtbaar onbekend. */
export function caseSubject(c: InputCase): string {
  const x = c.context;
  const number = x?.number ?? c.batchnummer;
  const kind = x?.kind ?? (!number ? null : isBatchNumber(number) ? "batch" : isLotNumber(number) ? "lot" : null);
  const step = x?.step_code ?? c.stapcode;
  const parts = [number ? `${kind === "lot" ? "Lot " : kind === "batch" ? "Batch " : ""}${number}` : null,
    step ? `${step}${x?.step_name ? ` ${x.step_name}` : ""}` : null, x?.recipe_phase ? phaseText(x.recipe_phase) : null].filter(Boolean);
  return parts.length ? parts.join(" · ") : "Batch, lot en stap onbekend";
}

/** 68/90: de receptfase alleen noemen als hij iets anders zegt dan de stap zelf. */
export const phaseDiffers = (phase: { element_code: string; element_name: string }, step: string, stepName: string): boolean =>
  phase.element_code !== step || phase.element_name !== stepName;

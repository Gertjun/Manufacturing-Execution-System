// Windows-hertest 6.1, bevinding 24/26/33/37: één plek voor de notatie van getallen en tijdsduur.
// Exacte decimalen van de server blijven tekst (geen afronding via een kommagetal): alleen het
// scheidingsteken en overbodige nullen veranderen. De taal is nu altijd Nederlands; de parameter
// maakt een latere vertaalslag mogelijk (bevinding 42, na de pilot).
export type NotationLanguage = "nl" | "en";

const DECIMAL = /^([+-]?)(\d+)(?:\.(\d+))?$/;

/** "40.000000000000000000" → "40", "84.900000" → "84,9", "-1.25" → "−1,25". Onbekende tekst blijft ongewijzigd. */
export function formatExactDecimal(value: string | number | null | undefined, language: NotationLanguage = "nl"): string {
  if (value === null || value === undefined || value === "") return "—";
  const text = String(value).trim();
  const match = DECIMAL.exec(text);
  if (!match) return text;
  const [, sign, whole, fraction = ""] = match;
  const trimmed = fraction.replace(/0+$/, "");
  const separator = language === "nl" ? "," : ".";
  const groupedWhole = whole.replace(/^0+(?=\d)/, "").replace(/\B(?=(\d{3})+(?!\d))/g, language === "nl" ? "." : ",");
  const negative = sign === "-" && /[1-9]/.test(whole + trimmed);
  return (negative ? "−" : "") + groupedWhole + (trimmed ? separator + trimmed : "");
}

/** Minuten als leesbare duur: "45 min", "3 u 05 min", "7 d 2 u", "10 d 2 u 7 min" (bevinding 37/113: geen restminuten weglaten). */
export function formatDurationMinutes(minutes: number | null | undefined, language: NotationLanguage = "nl"): string {
  if (minutes === null || minutes === undefined || !Number.isFinite(minutes)) return "—";
  const total = Math.max(0, Math.round(minutes));
  const [d, u, m] = language === "nl" ? ["d", "u", "min"] : ["d", "h", "min"];
  if (total < 60) return `${total} ${m}`;
  const days = Math.floor(total / 1440), hours = Math.floor((total % 1440) / 60), rest = total % 60;
  if (days > 0) return [`${days} ${d}`, hours ? `${hours} ${u}` : "", rest ? `${rest} ${m}` : ""].filter(Boolean).join(" ");
  return `${hours} ${u} ${String(rest).padStart(2, "0")} ${m}`;
}

/** Een eenheid zoals mensen haar lezen (bevinding 76): liter is L. Alleen weergave; de opgeslagen eenheid verandert niet. */
export const readableUnit = (unit: string | null | undefined): string => (unit ?? "").replace(/(^|\/)l$/, "$1L");

/** Het juiste woord bij een aantal (bevinding 112): 1 batch, 2 batches. */
export const wordFor = (n: number | null | undefined, one: string, many: string): string => (n === 1 ? one : many);

/** Herleiding mag identieke invoerfeiten éénmaal tonen. Verschillende bronrevisies of conversies blijven afzonderlijk.
 * Uitsluitend weergave: behoud tokenvolgorde, originele audit en alle opgeslagen waarden. */
export function distinctCalculationInputs<T extends object>(inputs: readonly T[]): T[] {
  const canonical = (value: unknown): string => {
    if (Array.isArray(value)) return "[" + value.map(canonical).join(",") + "]";
    if (value !== null && typeof value === "object") {
      const record = value as Record<string, unknown>;
      return "{" + Object.keys(record).sort().map(key => JSON.stringify(key) + ":" + canonical(record[key])).join(",") + "}";
    }
    return JSON.stringify(value) ?? "undefined";
  };
  const seen = new Set<string>();
  return inputs.filter(input => { const key = canonical(input); if (seen.has(key)) return false; seen.add(key); return true; });
}

/** Een stap in gewone woorden: "Processtap 5" wordt "stap 5", "Eindkeuring" wordt "eindkeuring" (D207). */
export function stepText(name: string | null | undefined, code = ""): string {
  const n = /^Processtap (\d+)$/.exec(name ?? "");
  return n ? `stap ${n[1]}` : name ? name[0].toLocaleLowerCase("nl") + name.slice(1) : code;
}
/** "Temperatuur in stap 5" of "Vochtgehalte bij eindkeuring". */
export const measurementText = (field: string, name: string | null | undefined, code = ""): string =>
  `${field} ${/^Processtap /.test(name ?? "") || !name ? "in" : "bij"} ${stepText(name, code)}`;

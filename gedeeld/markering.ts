// Dezelfde berekening als bereken_markering() in de database, zodat de
// operator al tijdens het typen ziet of een waarde afwijkt.
import type { Markering, Recept } from "./types";

export function berekenMarkering(
  setting: number | null,
  gemeten: number,
  grensMin: number | null,
  grensMax: number | null,
  tolerantie: number | null,
  tolerantieSoort: string,
): Markering {
  if ((grensMin !== null && gemeten < grensMin) || (grensMax !== null && gemeten > grensMax)) return "buiten_grens";
  if (tolerantie !== null && setting !== null) {
    const toegestaan = tolerantieSoort === "procent" ? (Math.abs(setting) * tolerantie) / 100 : tolerantie;
    if (Math.abs(gemeten - setting) > toegestaan) return "buiten_tolerantie";
  }
  return "ok";
}

/** Markering van een veld: met receptwaarden dezelfde regel als control_recipe_markering() in de database (#120.7):
 *  buiten procesgrens of specificatiegrens = buiten grens, buiten bedieningstolerantie = buiten tolerantie. */
export function markeringVoorVeld(
  v: { grens_min: number | null; grens_max: number | null; tolerantie: number | null; tolerantie_soort: string; recept?: Recept },
  setting: number | null,
  gemeten: number,
): Markering {
  const r = v.recept;
  if (!r) return berekenMarkering(setting, gemeten, v.grens_min, v.grens_max, v.tolerantie, v.tolerantie_soort);
  const buiten = (min: number | null, max: number | null) => (min !== null && gemeten < min) || (max !== null && gemeten > max);
  if (buiten(r.procesgrens_min, r.procesgrens_max) || buiten(r.specificatie_min, r.specificatie_max)) return "buiten_grens";
  if (buiten(r.bediening_min, r.bediening_max)) return "buiten_tolerantie";
  return "ok";
}

export const markeringTekst: Record<Markering, string> = {
  ok: "Binnen grenzen",
  buiten_tolerantie: "Buiten tolerantie",
  buiten_grens: "Buiten grens",
};

/** Leest "82,5" en "82.5"; geeft null bij lege of ongeldige invoer. */
export function leesGetal(tekst: string): number | null {
  const t = tekst.trim().replace(/\s/g, "").replace(",", ".");
  if (t === "" || !/^-?\d+(\.\d+)?$/.test(t)) return null;
  return Number(t);
}

/**
 * Getal in Nederlandse notatie. Met `decimalen` (instelling per veld, sinds 0.23.0) precies zoveel
 * decimalen; zonder: tot 3 decimalen, zonder nullen achteraan.
 */
export function toonGetal(n: number | null, decimalen?: number | null): string {
  if (n === null) return "–";
  if (decimalen !== null && decimalen !== undefined) return n.toLocaleString("nl-NL", { minimumFractionDigits: decimalen, maximumFractionDigits: decimalen });
  return n.toLocaleString("nl-NL", { maximumFractionDigits: 3 });
}

/** Bevinding 99: een grens schrijven alle schermen hetzelfde: "150 tot 350", "maximaal 4" of "minimaal 5". Het certificaat houdt de gebruikelijke tekens. */
export function limitText(min: number | null, max: number | null, unit: string | null = null): string {
  const u = unit ? ` ${unit}` : "";
  return min !== null && max !== null ? `${toonGetal(min)} tot ${toonGetal(max)}${u}` : max !== null ? `maximaal ${toonGetal(max)}${u}` : min !== null ? `minimaal ${toonGetal(min)}${u}` : "";
}

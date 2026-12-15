import { opslag } from "./opslag";
import { sessie } from "./sessie";
import type { Registratie } from "./types";

export function registratieIdentiteit(): string {
  const i = sessie.inhoud();
  if (!sessie.geldig() || !i?.sub || !i.operatorId) throw new Error("Persoonlijke sessie vereist");
  return i.sub + ":" + i.operatorId;
}
export const registratieSleutel = (id: string, identiteit: string) => "registratie:v2:" + identiteit + ":" + id;
// Oude gedeelde kopieën blijven ongemoeid; nieuwe kopieën krijgen een eigen sleutel.
export async function bewaarEigenRegistratie(reg: Registratie, identiteit: string) {
  // G-161-B5 R01: een lokale (optimistische) opslag mag de ongeldig-markering na een afgewezen wijziging niet wissen;
  // alleen een nieuwe serverversie (lokaal=false) doet dat.
  const key = registratieSleutel(reg.id, identiteit);
  if (reg.lokaal && (await opslag.haal<StaleMark>("cache", key))?.staleAfterRejection) reg = { ...reg, staleAfterRejection: true } as Registratie;
  await opslag.zet("cache", reg, key);
}
type StaleMark = Registratie & { staleAfterRejection?: boolean };
export const STALE_COPY_MESSAGE = "Eerdere invoer op deze registratie is centraal afgewezen of afgehandeld. Open de registratie opnieuw met verbinding.";
export async function isLocalCopyStale(id: string, identiteit: string): Promise<boolean> {
  return !!(await opslag.haal<StaleMark>("cache", registratieSleutel(id, identiteit)))?.staleAfterRejection;
}
/** G-161-B5 R01: geen nieuwe optimistische invoer op een ongeldige lokale kopie (ook niet vanuit een open formulier). */
export async function assertLocalCopyUsable(id: string) {
  if (await isLocalCopyStale(id, registratieIdentiteit())) throw new Error(STALE_COPY_MESSAGE);
}
export async function leesEigenRegistratie(id: string, identiteit: string) {
  return opslag.haal<Registratie>("cache", registratieSleutel(id, identiteit));
}

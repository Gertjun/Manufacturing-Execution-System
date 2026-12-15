import { opslag } from "./opslag";
import { sessie } from "./sessie";
import type { Registratie } from "./types";

export function registratieIdentiteit(): string {
  const i = sessie.inhoud();
  if (!sessie.geldig() || !i?.sub || !i.operatorId) throw new Error("Persoonlijke sessie vereist");
  return i.sub + ":" + i.operatorId;
}
// G-161-B6 S05: registratie-ID's in de sleutel altijd in kleine letters; een oudere schrijfwijze blijft leesbaar.
export const registratieSleutel = (id: string, identiteit: string) => "registratie:v2:" + identiteit + ":" + id.toLowerCase();
export const legacyRegistrationCacheKey = (id: string, identiteit: string) =>
  id === id.toLowerCase() ? undefined : "registratie:v2:" + identiteit + ":" + id;
type CachedCopy = Registratie & { staleAfterRejection?: boolean; cacheRevision?: string };
const newRevision = () => (typeof crypto !== "undefined" && "randomUUID" in crypto ? crypto.randomUUID() : String(Date.now()) + Math.random());
// Oude gedeelde kopieën blijven ongemoeid; nieuwe kopieën krijgen een eigen sleutel.
/**
 * Een serverversie (lokaal=false) wist de ongeldig-markering; een lokale opslag neemt een bestaande markering over
 * (G-161-B5 R01). Elke opslag krijgt een nieuwe versie (G-161-B6 S02).
 */
export async function bewaarEigenRegistratie(reg: Registratie, identiteit: string): Promise<Registratie> {
  const key = registratieSleutel(reg.id, identiteit);
  const current = await leesEigenRegistratie(reg.id, identiteit);
  const stale = reg.lokaal && !!current?.staleAfterRejection;
  const next: CachedCopy = { ...(reg as CachedCopy), cacheRevision: newRevision() };
  if (stale) next.staleAfterRejection = true; else delete next.staleAfterRejection;
  await opslag.zet("cache", next, key);
  return next;
}
export async function leesEigenRegistratie(id: string, identiteit: string): Promise<CachedCopy | undefined> {
  const current = await opslag.haal<CachedCopy>("cache", registratieSleutel(id, identiteit));
  const legacy = legacyRegistrationCacheKey(id, identiteit);
  return current ?? (legacy ? opslag.haal<CachedCopy>("cache", legacy) : undefined);
}
export const STALE_COPY_MESSAGE = "Eerdere invoer op deze registratie is centraal afgewezen of afgehandeld. Open de registratie opnieuw met verbinding.";
export async function isLocalCopyStale(id: string, identiteit: string): Promise<boolean> {
  return !!(await leesEigenRegistratie(id, identiteit))?.staleAfterRejection;
}
/** G-161-B5 R01: geen nieuwe optimistische invoer op een ongeldige lokale kopie (vroege, gebruiksvriendelijke controle). */
export async function assertLocalCopyUsable(id: string) {
  if (await isLocalCopyStale(id, registratieIdentiteit())) throw new Error(STALE_COPY_MESSAGE);
}
/** Een nieuwe versie-aanduiding voor een optimistische opslag. */
export const nextCacheRevision = newRevision;
export type { CachedCopy };

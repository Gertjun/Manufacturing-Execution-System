import { opslag } from "./opslag";
import { sessie } from "./sessie";
import type { Registratie } from "./types";

export function registratieIdentiteit(): string {
  const i = sessie.inhoud();
  if (!sessie.geldig() || !i?.sub || !i.operatorId) throw new Error("Persoonlijke sessie vereist");
  return i.sub + ":" + i.operatorId;
}
// Registratie-ID's in de sleutel altijd in kleine letters; één sleutel per registratie en persoon. Andere schrijfwijzen
// worden bewust niet ondersteund (D164 na G-161-B9, D97).
export const registrationCachePrefix = (identiteit: string) => "registratie:v2:" + identiteit + ":";
export const registratieSleutel = (id: string, identiteit: string) => registrationCachePrefix(identiteit) + id.toLowerCase();
type CachedCopy = Registratie & { staleAfterRejection?: boolean; cacheRevision?: string };
const newRevision = () => (typeof crypto !== "undefined" && "randomUUID" in crypto ? crypto.randomUUID() : String(Date.now()) + Math.random());
// Oude gedeelde kopieën blijven ongemoeid; nieuwe kopieën krijgen een eigen sleutel.
/**
 * Een serverversie (lokaal=false) wist de ongeldig-markering; een lokale opslag neemt een bestaande markering over
 * (G-161-B5 R01). Elke opslag krijgt een nieuwe versie.
 */
export async function bewaarEigenRegistratie(reg: Registratie, identiteit: string): Promise<Registratie> {
  return opslag.putRegistrationCopy(registrationCachePrefix(identiteit), reg.id.toLowerCase(), (current) => {
    const stale = reg.lokaal && !!(current as CachedCopy | undefined)?.staleAfterRejection;
    const next: CachedCopy = { ...(reg as CachedCopy), cacheRevision: newRevision() };
    if (stale) next.staleAfterRejection = true; else delete next.staleAfterRejection;
    return next;
  }) as Promise<Registratie>;
}
export async function leesEigenRegistratie(id: string, identiteit: string): Promise<CachedCopy | undefined> {
  return (await opslag.registrationSnapshot(registrationCachePrefix(identiteit), id.toLowerCase())).copy as CachedCopy | undefined;
}
/** Kopie en wachtrij als één momentopname (G-161-B7 T01). */
export async function registrationSnapshot(id: string, identiteit: string): Promise<{ copy: CachedCopy | undefined; queue: unknown[] }> {
  const snap = await opslag.registrationSnapshot(registrationCachePrefix(identiteit), id.toLowerCase());
  return { copy: snap.copy as CachedCopy | undefined, queue: snap.queue };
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

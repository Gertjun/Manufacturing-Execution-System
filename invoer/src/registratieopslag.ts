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
type CachedCopy = Registratie & { staleAfterRejection?: boolean; cacheRevision?: string; equipmentRevision?: string };
const newRevision = () => (typeof crypto !== "undefined" && "randomUUID" in crypto ? crypto.randomUUID() : String(Date.now()) + Math.random());
// Oude gedeelde kopieën blijven ongemoeid; nieuwe kopieën krijgen een eigen sleutel.
const chosenEquipment = (copy: CachedCopy | undefined) => JSON.stringify((copy?.control_recipe?.middelkeuze ?? []).map((k) => [k.eis, k.gekozen]));
/**
 * Bevestigde middelen in een serverantwoord tegenover de kopie (G-163-B1 V03, G-163-B2 N03, G-163-B3 V01).
 * `equipmentRevision` verandert alleen als de bevestigde keuzes veranderen. Is hij gelijk aan die van vóór het verzoek
 * (`baseRevision`), dan is het antwoord leidend, ook als er een keuze uit verdwijnt (teruggezette back-up). Is hij
 * intussen gewijzigd, dan is niet te zeggen welk van beide nieuwer is: de middelen van de kopie blijven dan staan. Bij
 * het volgende openen van de stap haalt de pc de stand opnieuw op, en dan is de server weer leidend.
 * `own`: de keuze die precies dit antwoord bevestigt; voor die eis geldt het antwoord altijd.
 */
function mergeConfirmedEquipment(next: CachedCopy, current: CachedCopy | undefined, baseRevision: string | undefined, own?: string): CachedCopy {
  const merged = keepNewerEquipment(next, current, baseRevision, own);
  return { ...merged, equipmentRevision: current && chosenEquipment(merged) === chosenEquipment(current) ? current.equipmentRevision : newRevision() };
}
function keepNewerEquipment(next: CachedCopy, current: CachedCopy | undefined, baseRevision: string | undefined, own?: string): CachedCopy {
  const known = current?.control_recipe, answered = next.control_recipe;
  if (!known?.middelkeuze || !answered?.middelkeuze || current?.equipmentRevision === baseRevision) return next;
  const fromAnswer = (eis: string) => eis === own || !known.middelkeuze!.some((k) => k.eis === eis);
  const middelkeuze = answered.middelkeuze.map((choice) => fromAnswer(choice.eis) ? choice : known.middelkeuze!.find((k) => k.eis === choice.eis)!);
  const middelen = [...(answered.middelen ?? []).filter((m) => fromAnswer(m.eis)), ...(known.middelen ?? []).filter((m) => !fromAnswer(m.eis))];
  return { ...next, control_recipe: { ...answered, middelkeuze, middelen } };
}
/**
 * Een serverversie (lokaal=false) wist de ongeldig-markering; een lokale opslag neemt een bestaande markering over
 * (G-161-B5 R01). Elke opslag krijgt een nieuwe versie. `baseRevision`: `copyRevision` van vóór het
 * serververzoek; verplicht, zodat geen antwoordpad hem stil kan vergeten (G-163-B2 N03).
 */
export async function bewaarEigenRegistratie(reg: Registratie, identiteit: string, baseRevision: string | undefined): Promise<Registratie> {
  return opslag.putRegistrationCopy(registrationCachePrefix(identiteit), reg.id.toLowerCase(), (value) => {
    const current = value as CachedCopy | undefined;
    const stale = reg.lokaal && !!current?.staleAfterRejection;
    const next: CachedCopy = { ...mergeConfirmedEquipment(reg as CachedCopy, current, baseRevision), cacheRevision: newRevision() };
    if (stale) next.staleAfterRejection = true; else delete next.staleAfterRejection;
    return next;
  }) as Promise<Registratie>;
}
/** De versie van de bevestigde middelen in de eigen kopie; vóór een serververzoek lezen en bij het bewaren meegeven. */
export async function copyRevision(id: string, identiteit: string): Promise<string | undefined> {
  return (await leesEigenRegistratie(id, identiteit))?.equipmentRevision;
}
/**
 * #163 (D165): een door de server bevestigde middelkeuze bewaren (`own`: de eis van die keuze). Van een bestaande, geldige kopie veranderen alleen de
 * middelen; nog niet verstuurde of intussen nieuwere invoer blijft dus staan. Anders geldt de hele serverversie.
 */
export async function storeEquipmentChoice(answer: Registratie, identiteit: string, baseRevision: string | undefined, own?: string): Promise<Registratie> {
  return opslag.putRegistrationCopy(registrationCachePrefix(identiteit), answer.id.toLowerCase(), (current) => {
    const copy = current as CachedCopy | undefined;
    const confirmed = mergeConfirmedEquipment(answer as CachedCopy, copy, baseRevision, own);
    const next: CachedCopy = copy?.control_recipe && confirmed.control_recipe && !copy.staleAfterRejection
      ? { ...copy, control_recipe: { ...copy.control_recipe, middelkeuze: confirmed.control_recipe.middelkeuze, middelen: confirmed.control_recipe.middelen } }
      : { ...confirmed, lokaal: false };
    return { ...next, equipmentRevision: confirmed.equipmentRevision, cacheRevision: newRevision() };
  }) as Promise<Registratie>;
}

/**
 * G-163-B1 V01/V02: een verstuurde middelkeuze zonder definitief antwoord. Staat vóór het versturen vast in de opslag van
 * deze pc, per persoon en registratie, zodat ook een ander tabblad, een nieuw token en herladen hem kennen. Geen
 * wachtrijregel: hij wordt nooit vanzelf verstuurd.
 */
export interface EquipmentRequest { id: string; eis: string; middel: string; attempts?: number }
const equipmentRequestKey = (id: string, identiteit: string) => "equipment-request:v1:" + identiteit + ":" + id.toLowerCase();
export const readEquipmentRequest = (id: string, identiteit: string) => opslag.haal<EquipmentRequest>("cache", equipmentRequestKey(id, identiteit));
/**
 * Het serialisatiepunt van een middelkeuze (G-163-B2 N01, N04). In één opslagtransactie: staat er al een verzoek open voor
 * dezelfde keuze, dan telt dit als volgende poging; voor een andere keuze verandert er niets en komt dat verzoek terug.
 * Anders toetst `gate` de wachtrij van dat moment (gooit een fout als eerdere invoer nog niet verstuurd is) en staat het
 * nieuwe verzoek vast. Invoer die daarna wordt opgeslagen, is later dan de keuze.
 */
export async function claimEquipmentRequest(id: string, identiteit: string, request: EquipmentRequest, gate: (queue: unknown[]) => void): Promise<EquipmentRequest> {
  return (await opslag.updateCacheEntry<EquipmentRequest>(equipmentRequestKey(id, identiteit), (current, queue) => {
    if (current) return current.eis === request.eis && current.middel === request.middel ? { ...current, attempts: (current.attempts ?? 1) + 1 } : null;
    gate(queue);
    return { ...request, attempts: 1 };
  }))!;
}
/** Wist alleen precies dit verzoek. */
export async function clearEquipmentRequest(id: string, identiteit: string, request: EquipmentRequest): Promise<void> {
  await opslag.updateCacheEntry<EquipmentRequest>(equipmentRequestKey(id, identiteit), (current) => current?.id === request.id ? "delete" : null);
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

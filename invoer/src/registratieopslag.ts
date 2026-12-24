import { stuur } from "./api";
import { opslag } from "./opslag";
import { sessie } from "./sessie";
import type { Registratie } from "./types";

export function registratieIdentiteit(): string {
  const i = sessie.inhoud();
  if (!sessie.geldig() || !i?.sub || !i.operatorId) throw new Error(sessie.geldig() ? "Log eerst in met je eigen account." : "Je bent op deze pc niet meer ingelogd. Log opnieuw in met je eigen account.");
  return i.sub + ":" + i.operatorId;
}
// Registratie-ID's in de sleutel altijd in kleine letters; één sleutel per registratie en persoon. Andere schrijfwijzen
// worden bewust niet ondersteund (D164 na G-161-B9, D97).
export const registrationCachePrefix = (identiteit: string) => "registratie:v2:" + identiteit + ":";
export const registratieSleutel = (id: string, identiteit: string) => registrationCachePrefix(identiteit) + id.toLowerCase();
type CachedCopy = Registratie & { staleAfterRejection?: boolean; cacheRevision?: string; equipmentRevision?: string; equipmentRefresh?: boolean };
const newRevision = () => (typeof crypto !== "undefined" && "randomUUID" in crypto ? crypto.randomUUID() : String(Date.now()) + Math.random());
// Oude gedeelde kopieën blijven ongemoeid; nieuwe kopieën krijgen een eigen sleutel.
/**
 * Bevestigde middelen in een serverantwoord tegenover de kopie (G-163-B1 V03, G-163-B2 N03, G-163-B3 V01, G-163-B4 R01).
 * Elk serverantwoord dat de middelen bepaalt, geeft een nieuwe `equipmentRevision`, ook als de waarden gelijk blijven;
 * gewone lokale invoer verandert hem niet. Is hij nog gelijk aan die van vóór het verzoek (`baseRevision`), dan is het
 * antwoord leidend, ook als er een keuze uit verdwijnt (teruggezette back-up). Anders is niet te zeggen welk antwoord
 * nieuwer is: dan blijven de middelen van de kopie ongewijzigd staan en krijgt de kopie de markering `equipmentRefresh`,
 * met ook dan een nieuwe `equipmentRevision`. Zo ziet een opvraag die al liep dat er intussen iets is veranderd en kan zij
 * de markering niet wissen (G-163-B7 X01). Er wordt nooit samengevoegd. Opslaan doet nooit zelf een servervraag (G-163-B5 T01, T02); een scherm dat een antwoord
 * toont, haalt de middelen daarna buiten elk slot opnieuw op (`settleServerCopy`).
 */
function mergeConfirmedEquipment(next: CachedCopy, current: CachedCopy | undefined, baseRevision: string | undefined): { copy: CachedCopy; conflict: boolean } {
  const known = current?.control_recipe, answered = next.control_recipe;
  if (!known?.middelkeuze || !answered?.middelkeuze || current?.equipmentRevision === baseRevision)
    return { copy: { ...next, equipmentRevision: newRevision(), equipmentRefresh: undefined }, conflict: false };
  return { copy: { ...next, control_recipe: { ...answered, middelkeuze: known.middelkeuze, middelen: known.middelen }, equipmentRevision: newRevision(),
    equipmentRefresh: true }, conflict: true };
}
const REFRESH_ATTEMPTS = 3;
const REFRESH_TIMEOUT_MS = 5_000;
const currentIdentity = () => { try { return registratieIdentiteit(); } catch { return undefined; } };
/**
 * Verse middelen van de server overnemen in een gemarkeerde kopie (G-163-B4 R01, G-163-B6 U01, U02). Alles gebeurt in één
 * opslagtransactie: alleen als de sessie en persoon nog dezelfde zijn, de kopie nog gemarkeerd is en haar middelenrevisie
 * nog die van vóór de opvraag is. Alleen middelen, revisie en markering veranderen; andere velden, de ongeldig-markering en
 * de wachtrij blijven ongemoeid. Geeft aan of de middelen zijn overgenomen.
 */
export async function applyFreshEquipment(id: string, identiteit: string, fresh: Registratie, baseRevision: string | undefined, token: string | null | undefined): Promise<boolean> {
  if (fresh?.id?.toLowerCase() !== id.toLowerCase() || !fresh.control_recipe) return false;
  let applied = false;
  await opslag.putRegistrationCopy(registrationCachePrefix(identiteit), id.toLowerCase(), (value) => {
    const current = value as CachedCopy | undefined;
    if (!token || token !== sessie.token || currentIdentity() !== identiteit || !current?.equipmentRefresh || !current.control_recipe ||
        current.equipmentRevision !== baseRevision) return current;
    applied = true;
    const { equipmentRefresh: _done, ...rest } = current;
    return { ...rest, control_recipe: { ...current.control_recipe, middelkeuze: fresh.control_recipe!.middelkeuze, middelen: fresh.control_recipe!.middelen },
      equipmentRevision: newRevision(), cacheRevision: newRevision() };
  });
  return applied;
}
/**
 * G-163-B7 W01 (na X01): een geldig GET-antwoord bij het openen terwijl er eigen gewone invoer open staat of geweigerd is.
 * In één opslagtransactie, met sessie, persoon en revisie in de schrijfbeslissing zelf. Geldt de revisie van vóór de
 * opvraag nog, dan worden de middelen overgenomen, met of zonder markering. Is de revisie intussen veranderd, dan blijven
 * de middelen staan en krijgt de kopie de markering en een nieuwe revisie, zoals bij elk ander conflict (X01). In beide
 * gevallen veranderen alleen middelen, revisie en markering; andere velden, de ongeldig-markering en de wachtrij niet.
 */
export async function applyServerEquipment(id: string, identiteit: string, fresh: Registratie, baseRevision: string | undefined,
    token: string | null | undefined): Promise<"applied" | "conflict" | "unchanged"> {
  if (fresh?.id?.toLowerCase() !== id.toLowerCase() || !fresh.control_recipe) return "unchanged";
  let outcome: "applied" | "conflict" | "unchanged" = "unchanged";
  await opslag.putRegistrationCopy(registrationCachePrefix(identiteit), id.toLowerCase(), (value) => {
    const current = value as CachedCopy | undefined;
    if (!token || token !== sessie.token || currentIdentity() !== identiteit || !current?.control_recipe) return current;
    if (current.equipmentRevision !== baseRevision) {
      outcome = "conflict";
      return { ...current, equipmentRefresh: true, equipmentRevision: newRevision(), cacheRevision: newRevision() };
    }
    outcome = "applied";
    const { equipmentRefresh: _done, ...rest } = current;
    return { ...rest, control_recipe: { ...current.control_recipe, middelkeuze: fresh.control_recipe!.middelkeuze, middelen: fresh.control_recipe!.middelen },
      equipmentRevision: newRevision(), cacheRevision: newRevision() };
  });
  return outcome;
}
/**
 * Na een conflict de middelen opnieuw bij de server ophalen. Een opvraag die pas begint nadat de kopie is bewaard, is
 * minstens zo nieuw als alles wat al in de kopie staat. Elke poging heeft een tijdslimiet, ook voor de inhoud (G-163-B5
 * T01); maximaal drie. Zonder verbinding, na een fout of na een sessiewissel stopt hij. Gooit nooit. Wat het scherm
 * daarna toont, bepaalt de aanroeper met een eigen eindlezing (G-163-B6 U01).
 */
export async function refreshEquipment(id: string, identiteit: string, token: string | null | undefined): Promise<void> {
  try {
    for (let attempt = 0; attempt < REFRESH_ATTEMPTS; attempt++) {
      if (typeof navigator !== "undefined" && !navigator.onLine) return;
      if (!token || token !== sessie.token || currentIdentity() !== identiteit) return;
      const before = await leesEigenRegistratie(id, identiteit) as CachedCopy | undefined;
      if (!before?.equipmentRefresh) return;
      const fresh = await stuur<Registratie>("GET", `/registraties/${id}`, undefined, undefined, AbortSignal.timeout(REFRESH_TIMEOUT_MS));
      if (await applyFreshEquipment(id, identiteit, fresh, before.equipmentRevision, token)) return;
    }
  } catch { /* alleen bijwerken; de uitkomst van het verzoek staat al vast */ }
}
/** Staat er voor deze kopie nog een nieuwe opvraag van de middelen open? */
export const needsEquipmentRefresh = (copy: Registratie | undefined) => !!(copy as CachedCopy | undefined)?.equipmentRefresh;
/**
 * Een serverversie (lokaal=false) wist de ongeldig-markering; een lokale opslag neemt een bestaande markering over
 * (G-161-B5 R01). Elke opslag krijgt een nieuwe versie. `baseRevision`: `copyRevision` van vóór het
 * serververzoek; verplicht, zodat geen antwoordpad hem stil kan vergeten (G-163-B2 N03).
 * #165 (D175): `keep` toetst in dezelfde transactie de wachtrij. Staat er dan nog invoer open, dan blijft de kopie met die
 * invoer staan en komt zij terug; het antwoord op die invoer brengt later de serverstand.
 */
export async function bewaarEigenRegistratie(reg: Registratie, identiteit: string, baseRevision: string | undefined,
    keep?: (queue: unknown[]) => boolean): Promise<Registratie> {
  const stored = await opslag.putRegistrationCopy(registrationCachePrefix(identiteit), reg.id.toLowerCase(), (value) => {
    const current = value as CachedCopy | undefined;
    const stale = reg.lokaal && !!current?.staleAfterRejection;
    const merged = mergeConfirmedEquipment(reg as CachedCopy, current, baseRevision);
    const next: CachedCopy = { ...merged.copy, cacheRevision: newRevision() };
    if (!next.equipmentRefresh) delete next.equipmentRefresh;
    if (stale) next.staleAfterRejection = true; else delete next.staleAfterRejection;
    return next;
  }, keep) as Registratie;
  return stored;
}
/** De versie van de bevestigde middelen in de eigen kopie; vóór een serververzoek lezen en bij het bewaren meegeven. */
export async function copyRevision(id: string, identiteit: string): Promise<string | undefined> {
  return (await leesEigenRegistratie(id, identiteit))?.equipmentRevision;
}
/**
 * #163 (D165): een door de server bevestigde middelkeuze bewaren. Van een bestaande, geldige kopie veranderen alleen de
 * middelen; nog niet verstuurde of intussen nieuwere invoer blijft dus staan. Anders geldt de hele serverversie.
 */
export async function storeEquipmentChoice(answer: Registratie, identiteit: string, baseRevision: string | undefined): Promise<Registratie> {
  const stored = await opslag.putRegistrationCopy(registrationCachePrefix(identiteit), answer.id.toLowerCase(), (current) => {
    const copy = current as CachedCopy | undefined;
    const merged = mergeConfirmedEquipment(answer as CachedCopy, copy, baseRevision);
    const confirmed = merged.copy;
    const next: CachedCopy = copy?.control_recipe && confirmed.control_recipe && !copy.staleAfterRejection
      ? { ...copy, control_recipe: { ...copy.control_recipe, middelkeuze: confirmed.control_recipe.middelkeuze, middelen: confirmed.control_recipe.middelen } }
      : { ...confirmed, lokaal: false };
    const result: CachedCopy = { ...next, equipmentRevision: confirmed.equipmentRevision, equipmentRefresh: confirmed.equipmentRefresh, cacheRevision: newRevision() };
    if (!result.equipmentRefresh) delete result.equipmentRefresh;
    return result;
  }) as Registratie;
  return stored;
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
export const CONTEXT_PENDING_MESSAGE = "De receptgegevens van deze lotstap zijn nog niet opgehaald. Invoeren kan zodra de server je start heeft bevestigd.";
/** G-161-B5 R01: geen nieuwe optimistische invoer op een ongeldige lokale kopie (vroege, gebruiksvriendelijke controle). */
export async function assertLocalCopyUsable(id: string) {
  const copy = await leesEigenRegistratie(id, registratieIdentiteit());
  if (copy?.staleAfterRejection) throw new Error(STALE_COPY_MESSAGE);
  // #160/128 (D175): geen invoer zonder het bevroren lotcontract.
  if (copy?.contextPending) throw new Error(CONTEXT_PENDING_MESSAGE);
}
/** Een nieuwe versie-aanduiding voor een optimistische opslag. */
export const nextCacheRevision = newRevision;
export type { CachedCopy };

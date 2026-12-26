// Offline wachtrij. Elke invoer wordt eerst lokaal bewaard en daarna, op
// volgorde, naar de server gestuurd. Alles krijgt een id van dit apparaat,
// dus opnieuw versturen na een haperende verbinding maakt nooit dubbele records.
import { ApiFout, GeenVerbinding, OnzekereUitkomst, nieuwId, stuur } from "./api";
import { opslag } from "./opslag";
import { assertScreenOwner, assertStillPerson, isSamePerson, notRecordedMessage, onLoginElsewhere, sessie } from "./sessie";
import type { Registratie } from "./types";
import { bewaarEigenRegistratie, CONTEXT_PENDING_MESSAGE, copyRevision, nextCacheRevision, registrationCachePrefix, registratieIdentiteit, STALE_COPY_MESSAGE, type CachedCopy } from "./registratieopslag";
import { ensureRights, rechten, heeftProductRecht } from "./rechten";
import { rememberConfirmedWork } from "./werkpakket";

export interface Actie {
  volgnr?: number;
  omschrijving: string;
  methode: "POST";
  pad: string;
  body?: unknown;
  /** Registratie waar deze actie bij hoort (voor de lokale kopie). */
  registratieId?: string;
  status: "wacht" | "fout" | "beoordeling";
  fout?: string;
  /** Moment van invoer op dit apparaat; gaat mee naar de server (D43). */
  aangemaakt: string;
  /** Operator die de actie invoerde. Acties van vóór 0.20.0 hebben dit niet. */
  userId?: string;
  operatorId?: string;
  operatornaam?: string;
  /** #161 (D164): eigen verzoeksleutel van deze pc (UUID), gaat mee als x-batchgui-request-key. Oudere acties hebben die niet. */
  requestKey?: string;
  /** #161 (D164): de server weigerde deze actie (een centrale zaak is pas zeker na bevestiging). */
  serverRejected?: boolean;
  /** #161 (D164): door de server bevestigde eigen centrale zaak voor exact dit verzoek. */
  caseId?: string;
  /**
   * #161 (D164): laatst bevestigde status van die zaak. "handled"/"rejected": gearchiveerd op deze pc (nooit
   * verstuurd, nooit automatisch gewist). "missing": eerder gekoppeld, nu niet meer bevestigd (rood, niet te verwijderen).
   */
  caseStatus?: "open" | "handled" | "rejected" | "missing";
  /** #195 (D201): invoer op een geweigerde start, gearchiveerd samen met die start; het nummer van de centrale zaak van die start. */
  archivedWithStart?: string;
  /** #163 (D166): door de server vastgelegde uitzondering van een ploegleider; deze regel houdt de middelkeuze niet meer tegen. */
  equipmentExceptionId?: string;
  /** #169 pakket 2 (D171): registratie-ID van een nieuwe start die onderweg is of een onzekere uitkomst had (zelfde ID bij opnieuw proberen). */
  restartId?: string;
  /** G-169-B5 Q01: hoe vaak dat ID is verstuurd. Alleen na precies één verzending telt een weigering als zeker (zoals D165). */
  restartAttempts?: number;
  /** #169 pakket 2 (D171): deze geweigerde start is opnieuw gestart als deze registratie; zij zelf blijft geblokkeerd. */
  restartedAs?: string;
}

export interface Status {
  verbonden: boolean;
  wacht: number;
  /** Geweigerd of lokaal tegengehouden, zonder bevestigde centrale zaak: aandacht nodig. */
  fout: number;
  /** #161 (D164): centraal bevestigd en open ter beoordeling. */
  beoordeling: number;
  /** #161 (D164): centraal afgewezen of afgehandeld; bewaard op deze pc, telt niet meer mee. */
  archived: number;
  inloggenNodig: boolean;
  /** G-161-B2/B3 (D164): deze browser kan niet veilig verzenden (geen Web Locks); niets wordt verstuurd. */
  unsupported: boolean;
  /** #171 (D168): bewaren op deze pc mislukte; wat de server al aannam, is daarmee niet geweigerd. */
  opslagProbleem: boolean;
  /** #174 (D174): in een ander tabblad is een andere (nieuwere) versie van het invoerscherm geladen; dit tabblad verstuurt niets. */
  verouderd: boolean;
}

let status: Status = { verbonden: navigator.onLine, wacht: 0, fout: 0, beoordeling: 0, archived: 0, inloggenNodig: false, unsupported: false, opslagProbleem: false, verouderd: false };
const luisteraars = new Set<(s: Status) => void>();
let bezig = false;
let opnieuw: number | undefined;

/** De laatst bekende status (voor schermen die er een vaste tekst bij tonen). */
export const queueStatus = (): Status => status;

export function opStatus(fn: (s: Status) => void) {
  luisteraars.add(fn);
  fn(status);
  return () => luisteraars.delete(fn);
}

// #166 (D175): voor welke aanmelding "Opnieuw inloggen nodig" geldt. Meldt iemand zich in een ander tabblad aan, dan is dat
// token een ander en vervalt de melding hier ook.
let loginNeededFor: string | null = null;
function clearLoginNeededAfterNewLogin() {
  if (status.inloggenNodig && sessie.token !== loginNeededFor && sessie.geldig()) meld({ inloggenNodig: false });
}

function meld(wijziging: Partial<Status>) {
  if (wijziging.inloggenNodig) loginNeededFor = sessie.token;
  status = { ...status, ...wijziging };
  luisteraars.forEach((fn) => fn(status));
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const linkedCase = (a: Actie) => a.status !== "wacht" && typeof a.caseId === "string" && UUID.test(a.caseId);

/** #161 (D164): door de server bevestigde, nog open eigen zaak (rustig, niet te verwijderen). */
export function hasConfirmedCase(a: Actie): boolean {
  return linkedCase(a) && a.caseStatus === "open";
}
/** #161 (D164): centraal afgewezen of afgehandeld; blijft op deze pc als bewijs en blokkade. */
export function isArchived(a: Actie): boolean {
  return linkedCase(a) && (a.caseStatus === "handled" || a.caseStatus === "rejected") || archivedWithStart(a);
}
/** #195 (D201): nooit verstuurde invoer op een geweigerde start waarvan de zaak is afgehandeld; mee gearchiveerd. */
export function archivedWithStart(a: Actie): boolean {
  return a.status !== "wacht" && !hasCaseLink(a) && typeof a.archivedWithStart === "string" && UUID.test(a.archivedWithStart);
}
/** #161 (D164): ooit aan een centrale zaak gekoppeld; dan nooit lokaal te verwijderen. */
export function hasCaseLink(a: Actie): boolean {
  return typeof a.caseId === "string" && a.caseId.length > 0;
}

/** Reden bij invoer die de pc tegenhield omdat haar start is geweigerd; ook het kenmerk voor #195. */
const START_NOT_CONFIRMED = "Startregistratie niet bevestigd; afhankelijke invoer bewaard voor gecontroleerde beoordeling";

/** Acties die op deze pc een registratie aanmaken: een start of een lotvorming (G-161-B2 N07). */
export const createsRegistration = (a: Actie) => a.pad === "/registraties" || a.pad === "/lots";
const FOLLOW_UP = /^\/registraties\/([0-9a-f-]{36})\//i;
/** Bij welke registratie hoort deze actie? Ook voor oudere regels zonder registratieId (G-161-B3 P03). */
export function registrationOf(a: Actie): string | undefined {
  const b = a.body as { id?: unknown; registratieId?: unknown } | undefined;
  const raw = a.registratieId ??
    (a.pad === "/registraties" && typeof b?.id === "string" ? b.id
      : a.pad === "/lots" && typeof b?.registratieId === "string" ? b.registratieId
      : FOLLOW_UP.exec(a.pad)?.[1]);
  // UUID's vergelijken we altijd in kleine letters (G-161-B4 Q03).
  return raw?.toLowerCase();
}
/**
 * Een geweigerde (ook gearchiveerde) start of lotvorming blokkeert alle verdere invoer op die registratie, op de
 * hele pc en voor elke operator (G-161-B3 P03).
 */
export function refusedStart(queue: Actie[], registrationId: string): Actie | undefined {
  const wanted = registrationId.toLowerCase();
  const found = queue.find((action) => createsRegistration(action) && isRefusedStart(action) && registrationOf(action) === wanted);
  // G-172-B1 V01: een weigering die de pc nog niet kon wegschrijven, telt al als geweigerd, met de tekst van de server.
  const pending = found && found.status === "wacht" ? rejectedOutcome(found) : undefined;
  return pending && found ? { ...found, status: pending.status, fout: pending.fout, serverRejected: true } : found;
}
/** Is dit een start die niet (meer) wacht: verwerkt, of door de server geweigerd maar nog niet weggeschreven (#172)? */
const isRefusedStart = (a: Actie) => a.status !== "wacht" || !!rejectedOutcome(a);
export async function blockedRegistration(registrationId: string): Promise<Actie | undefined> {
  return refusedStart(await opslag.alle<Actie>("wachtrij"), registrationId);
}
export function startRefusalMessage(action: Actie): string {
  // Van een andere operator tonen we geen inhoud of reden.
  if (!eigenActie(action)) return "Startregistratie niet bevestigd op deze pc. Laat de geweigerde start gecontroleerd beoordelen.";
  return "Startregistratie niet bevestigd. " + (action.fout ?? "Laat de geweigerde start beoordelen via Verzenden.");
}

/**
 * #169 pakket 2 (D171): een eigen geweigerde start van een stap die de operator zelf opnieuw mag starten. Alleen wat de
 * server weigerde (ook als de pc die weigering nog niet kon wegschrijven, #172); geen regel met onbevestigde herkomst,
 * geen gearchiveerde start (die verbergt de batch al niet meer) en geen start die al opnieuw is gestart.
 */
export const isRestartableStart = (a: Actie) => a.pad === "/registraties" && eigenActie(a) && !isArchived(a) && !a.restartedAs &&
  (a.status === "wacht" ? !!rejectedOutcome(a) : !!a.serverRejected);
export async function restartableStarts(): Promise<Actie[]> {
  return (await opslag.alle<Actie>("wachtrij")).filter(isRestartableStart);
}
/**
 * Reserveert het registratie-ID voor de nieuwe start op de geweigerde start zelf, in één opslagtransactie. Een eerder
 * gereserveerd ID (onzekere uitkomst) blijft: de server neemt een start met hetzelfde ID maar één keer aan.
 */
export async function claimRestart(start: Actie): Promise<{ id: string; attempts: number }> {
  assertCurrentTab(); // #174 (D174)
  const token = sessie.token;
  const identity = sessie.inhoud();
  if (!token || !sessie.geldig() || !identity?.operatorId || identity.gedeeld) throw new Error("Log eerst in met je eigen account");
  const { sub, operatorId } = identity as { sub: string; operatorId: string };
  let claim: { id: string; attempts: number } | undefined;
  await opslag.updateQueueEntry<Actie>(start.volgnr!, (current) => {
    if (!current || !stillPerson(sub, operatorId) || !sameAction(current, start) || !isRestartableStart(current)) return null;
    // G-169-B5 Q01: elke verzending telt mee, in dezelfde transactie als het reserveren. Een onbekend aantal bij een al
    // gereserveerd ID (van vóór deze teller) telt als meer dan één.
    const attempts = current.restartId ? (current.restartAttempts ?? 1) + 1 : 1;
    claim = { id: current.restartId ?? crypto.randomUUID(), attempts };
    return { ...current, restartId: claim.id, restartAttempts: attempts };
  });
  if (!claim) { assertStillPerson(token); throw new Error("Deze start is intussen gewijzigd. Open de stap opnieuw."); }
  return claim;
}
/**
 * Legt de uitkomst van de nieuwe start vast op de geweigerde start: gestart (blijft geblokkeerd) of geweigerd (ID vrij).
 * G-169-B6 S04: een weigering geeft het ID alleen vrij als er intussen geen andere poging is gereserveerd (zelfde teller,
 * getoetst in dezelfde opslagtransactie); anders blijft het ID staan.
 */
export async function finishRestart(start: Actie, id: string, outcome: "started" | "refused", attempts?: number) {
  await opslag.updateQueueEntry<Actie>(start.volgnr!, (current) => {
    if (!current || current.volgnr !== start.volgnr || current.pad !== "/registraties" || current.aangemaakt !== start.aangemaakt ||
        current.userId !== start.userId || current.restartId !== id) return null;
    if (outcome === "refused" && (current.restartAttempts ?? 1) !== attempts) return null;
    const { restartId: _id, restartAttempts: _attempts, ...rest } = current;
    return outcome === "started" ? { ...rest, restartedAs: id } : rest;
  });
  announceQueueChange(true);
}
/**
 * De meetwaarden die op een eigen geweigerde start wachtten, voor de nieuwe registratie die haar opnieuw startte. Alleen om
 * klaar te zetten in het formulier; ze worden niet verstuurd (D171). Per veld de laatst ingevoerde waarde.
 */
export async function earlierValues(registrationId: string): Promise<Map<string, { setting: number | null; gemeten: number }>> {
  const result = new Map<string, { setting: number | null; gemeten: number }>();
  const wanted = registrationId.toLowerCase();
  const queue = await opslag.alle<Actie>("wachtrij");
  const old = queue.find((a) => a.pad === "/registraties" && eigenActie(a) && a.restartedAs?.toLowerCase() === wanted);
  const oldId = old && registrationOf(old);
  if (!oldId) return result;
  const rows = queue.filter((a) => eigenActie(a) && registrationOf(a) === oldId && /\/waarden$/.test(a.pad))
    .sort((x, y) => (x.volgnr ?? 0) - (y.volgnr ?? 0));
  for (const row of rows) {
    const list = (row.body as { waarden?: unknown } | undefined)?.waarden;
    if (!Array.isArray(list)) continue;
    for (const w of list as { veldcode?: unknown; setting?: unknown; gemeten?: unknown }[]) {
      if (typeof w?.veldcode !== "string" || typeof w.gemeten !== "number" || !Number.isFinite(w.gemeten)) continue;
      result.set(w.veldcode, { gemeten: w.gemeten, setting: typeof w.setting === "number" && Number.isFinite(w.setting) ? w.setting : null });
    }
  }
  return result;
}

/** Tellers opnieuw lezen (bijvoorbeeld bij terugkeer naar het venster zonder melding tussen tabbladen). */
export async function refreshQueueStatus() { await tel(); }

async function tel() {
  const acties = await opslag.alle<Actie>("wachtrij");
  const open = acties.filter(hasConfirmedCase).length;
  const archived = acties.filter(isArchived).length;
  meld({ wacht: acties.filter((a) => a.status === "wacht").length,
    fout: acties.filter((a) => a.status !== "wacht").length - open - archived, beoordeling: open, archived });
}

// #161 (D164): verwerken en opruimen nooit tegelijk, ook niet over tabbladen heen (Web Locks waar beschikbaar).
const queueLocks = () => (globalThis.navigator as (Navigator & { locks?: LockManager }) | undefined)?.locks;
/**
 * Alle verzending en alle zaakbijwerking lopen onder één slot voor de hele pc (alle tabbladen), ook tijdens de
 * servervraag zelf; zo kan geen verouderd antwoord een nieuwere stand overschrijven (G-161-B3 P01). Zonder Web Locks
 * gebeurt er niets (P02): de aanroeper toont dan dat deze browser niet veilig kan verzenden.
 */
export async function withQueueLock<T>(fn: () => Promise<T>): Promise<T | undefined> {
  const locks = queueLocks();
  // #174 (D174): ook wie al op het slot wachtte, doet niets meer zodra er een andere versie is geladen.
  return locks?.request ? locks.request("batchgui-wachtrij", () => isStaleTab() ? undefined : fn()) as Promise<T | undefined> : undefined;
}

/**
 * #174 (D174): na een update kan er nog een tabblad openstaan met de vorige code, die nieuwere afspraken over de wachtrij
 * niet kent (zoals de markering van #171). Elk tabblad schrijft bij het laden zijn versie en een oplopend volgnummer in
 * `localStorage` (gedeeld door alle tabbladen van deze pc). Ziet een tabblad daar een andere versie met een hoger
 * volgnummer, dan is het verouderd: het verstuurt niets meer (wachtrij, afstemming, middelkeuze, achtergebleven invoer,
 * opnieuw starten) en vraagt om herladen. Lokaal kan het de wachtrij nog wel wijzigen (een regel verwijderen, nieuwe invoer
 * bewaren); dat verstuurt het tabblad met de nieuwe versie. Het laatst geladen tabblad bepaalt de versie, ook als dat een
 * oudere bouw is; herladen brengt een tabblad op de versie van de server. Een volgnummer en geen klok, zodat een verzette
 * klok niets uitmaakt. Werkt `localStorage` niet (of is het vol), dan kan een nieuwe versie zich niet aanmelden en is er
 * geen controle (zoals vóór #174) (G-170-B1 V06).
 */
declare const __INPUT_BUILD_ID__: string | undefined;
const OWN_BUILD = typeof __INPUT_BUILD_ID__ === "string" && __INPUT_BUILD_ID__ ? __INPUT_BUILD_ID__ : "onbekend";
const BUILD_STORAGE_KEY = "batchgui:invoer:bouw:v1";
export const STALE_TAB_MESSAGE = "Er is een nieuwere versie van het invoerscherm geopend. Dit tabblad verstuurt niets meer: herlaad het scherm (F5). Je invoer blijft op deze pc bewaard.";
let ownLoadSeq = 0;
let staleTab = false;
function storedBuild(): { build: string; seq: number } | undefined {
  try {
    const v = JSON.parse(globalThis.localStorage?.getItem(BUILD_STORAGE_KEY) ?? "null") as { build?: unknown; seq?: unknown } | null;
    return v && typeof v.build === "string" && typeof v.seq === "number" && Number.isSafeInteger(v.seq) && v.seq > 0 ? { build: v.build, seq: v.seq } : undefined;
  } catch { return undefined; }
}
/** Meld dit tabblad aan met zijn versie (bij het laden van de module). */
function announceBuild() {
  ownLoadSeq = (storedBuild()?.seq ?? 0) + 1;
  try { globalThis.localStorage?.setItem(BUILD_STORAGE_KEY, JSON.stringify({ build: OWN_BUILD, seq: ownLoadSeq })); } catch { /* geen controle */ }
}
/** Is in een ander tabblad later een andere versie geladen? Eenmaal verouderd, blijft dit tabblad dat tot herladen. */
export function isStaleTab(): boolean {
  if (staleTab) return true;
  const now = storedBuild();
  if (now && now.build !== OWN_BUILD && now.seq > ownLoadSeq) {
    staleTab = true;
    meld({ verouderd: true });
  }
  return staleTab;
}
/** Voor handelingen die de wachtrij wijzigen of versturen: in een verouderd tabblad met een duidelijke melding weigeren. */
export function assertCurrentTab() {
  if (isStaleTab()) throw new Error(STALE_TAB_MESSAGE);
}
/** Alleen voor tests: dit tabblad opnieuw aanmelden alsof het net geladen is. */
export function announceBuildForTest() { staleTab = false; meld({ verouderd: false }); announceBuild(); }
announceBuild();
globalThis.addEventListener?.("storage", (event: StorageEvent) => { if (event.key === BUILD_STORAGE_KEY) isStaleTab(); });

// #161 (D164): andere tabbladen horen dat de wachtrij veranderde en tonen dan de actuele stand.
const queueChannel = typeof BroadcastChannel !== "undefined" ? new BroadcastChannel("batchgui-wachtrij") : null;
(queueChannel as unknown as { unref?: () => void } | null)?.unref?.();
// Een luisteraar mag zich tijdens een melding opnieuw aanmelden; daarom altijd over een kopie lopen (geen eindeloze lus).
const queueListeners = new Set<() => void>();
let queueVersion = 0;
/** Telt elke bekende wijziging; een scherm vergelijkt dit vóór en na het lezen. */
export const currentQueueVersion = () => queueVersion;
if (queueChannel) queueChannel.onmessage = (event: MessageEvent) => {
  // #171 (G-171-B1 V01): een ander tabblad meldt een regel die de server al aannam; ook hier nooit nog eens versturen.
  const accepted = (event?.data as { accepted?: unknown } | null)?.accepted;
  if (typeof accepted === "string") acceptedNotRemoved.add(accepted);
  // #172 (D169): idem voor een weigering die dat tabblad niet kon wegschrijven.
  const rejected = validRejected((event?.data as { rejected?: unknown } | null)?.rejected);
  if (rejected) rejectedNotStored.set(rejected.key, rejected);
  queueVersion++; void tel(); [...queueListeners].forEach((fn) => fn());
};
export function onQueueChanged(fn: () => void): () => void {
  queueListeners.add(fn);
  return () => { queueListeners.delete(fn); };
}
function announceQueueChange(includeThisTab: boolean) {
  queueVersion++;
  queueChannel?.postMessage("changed");
  if (includeThisTab) [...queueListeners].forEach((fn) => fn());
}
const queueSignature = (queue: Actie[]) => JSON.stringify(queue.map((a) => [a.volgnr, a.status, a.caseId ?? null]));

/** Dezelfde sleutel als de server (api/src/app.ts): id van de inhoud, anders de eigen verzoeksleutel, anders sha256. */
async function requestKey(a: Actie): Promise<string> {
  const id = (a.body as { id?: unknown } | undefined)?.id;
  if (typeof id === "string") return id;
  if (a.requestKey) return a.requestKey.toLowerCase();
  const data = new TextEncoder().encode(JSON.stringify([a.userId ?? null, a.pad, a.aangemaakt, a.body ?? {}]));
  return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", data)), (b) => b.toString(16).padStart(2, "0")).join("");
}

interface CaseState { path: string; request_key: string; registered_at?: string; case_id: string; status: string; payload?: unknown }
const CASE_STATES = new Set(["open", "handled", "rejected"]);
const sameAction = (x: Actie, y: Actie) => x.volgnr === y.volgnr && x.userId === y.userId && x.operatorId === y.operatorId &&
  x.pad === y.pad && x.aangemaakt === y.aangemaakt && x.requestKey === y.requestKey && x.registratieId === y.registratieId &&
  x.status === y.status && x.caseId === y.caseId && x.caseStatus === y.caseStatus &&
  JSON.stringify(x.body ?? null) === JSON.stringify(y.body ?? null);
/** Geldt dezelfde persoonlijke sessie nog, op het moment van schrijven? */
function sameSession(token: string, sub: string, operatorId: string): boolean {
  const now = sessie.inhoud();
  return sessie.token === token && sessie.geldig() && !!now && !now.gedeeld && now.sub === sub && now.operatorId === operatorId;
}
/** G-H1-B2-02 (D178): voor wat iemand zelf bevestigt telt de persoon; opnieuw inloggen onderbreekt zijn handeling niet. */
function stillPerson(sub: string, operatorId: string): boolean {
  const now = sessie.inhoud();
  return sessie.geldig() && !!now && !now.gedeeld && now.sub === sub && now.operatorId === operatorId;
}
/** Zelfde verzoek als de server het ziet: zelfde eigenaar, pad, moment en sleutel (id, eigen sleutel of inhoud). */
function sameRequest(x: Actie, y: Actie): boolean {
  const keyOf = (a: Actie) => {
    const id = (a.body as { id?: unknown } | undefined)?.id;
    return typeof id === "string" ? "id:" + id : a.requestKey ? "key:" + a.requestKey.toLowerCase() : "body:" + JSON.stringify(a.body ?? {});
  };
  return x.userId === y.userId && x.pad === y.pad && x.aangemaakt === y.aangemaakt && keyOf(x) === keyOf(y);
}
/** Inhoudelijk gelijk, ongeacht de volgorde van velden (G-161-B3 P07). */
function sameContent(x: unknown, y: unknown): boolean {
  if (x === y) return true;
  if (Array.isArray(x) || Array.isArray(y)) return Array.isArray(x) && Array.isArray(y) && x.length === y.length && x.every((v, i) => sameContent(v, y[i]));
  if (!x || !y || typeof x !== "object" || typeof y !== "object") return false;
  const kx = Object.keys(x).sort(), ky = Object.keys(y).sort();
  return kx.length === ky.length && kx.every((k, i) => k === ky[i] && sameContent((x as Record<string, unknown>)[k], (y as Record<string, unknown>)[k]));
}
/**
 * #170 (D174): de server bewaart van geweigerde invoer alleen de velden die de route kent. De bewaarde inhoud is dan de
 * eigen inhoud zonder onbekende velden: elk veld dat de server teruggeeft, moet hier precies zo staan; lijsten even lang.
 */
function knownSubset(server: unknown, own: unknown): boolean {
  if (sameContent(server, own)) return true;
  if (Array.isArray(server) || Array.isArray(own)) return Array.isArray(server) && Array.isArray(own) && server.length === own.length && server.every((v, i) => knownSubset(v, own[i]));
  if (!server || !own || typeof server !== "object" || typeof own !== "object") return false;
  return Object.keys(server).every((k) => Object.prototype.hasOwnProperty.call(own, k) &&
    knownSubset((server as Record<string, unknown>)[k], (own as Record<string, unknown>)[k]));
}
/** Een geldig ISO-tijdstip dat precies zo terugkomt (geen 31 februari, G-161-B3 P08). */
const validMoment = (m: string) => { const t = Date.parse(m); return Number.isFinite(t) && new Date(t).toISOString() === m; };
let lookupCursor = 0;
/** Elke servervraag onder het wachtrijslot is begrensd, inclusief het lezen van het antwoord (G-161-B4 Q09). */
let queueRequestTimeoutMs = 20000;
/** Alleen voor tests: de termijn tijdelijk korter zetten. */
export function setQueueRequestTimeout(ms: number) { queueRequestTimeoutMs = ms; }
async function withTimeout<T>(run: (signal: AbortSignal) => Promise<T>): Promise<T> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), queueRequestTimeoutMs);
  try { return await run(controller.signal); } finally { clearTimeout(timer); }
}

/**
 * #161 (D164, keuze A voor alle wachtrijpaden; archiveren, nooit automatisch wissen). De pc vraagt per eigen,
 * geweigerde actie of er een eigen centrale zaak bestaat voor exact dat verzoek (pad, sleutel, moment en inhoud).
 * Open: rustig "ter beoordeling". Afgewezen of afgehandeld: gearchiveerd en daarna definitief. Eerder gekoppeld en nu
 * niet meer bevestigd: rood ("missing"). De hele ronde (lezen, servervraag, schrijven) loopt onder het wachtrijslot.
 * Elke schrijfbeslissing controleert opnieuw de sessie en de ongewijzigde regel. Geeft terug of er iets veranderde.
 */
export async function reconcileInputCases(): Promise<boolean> {
  const token = sessie.token;
  const identity = sessie.inhoud();
  if (isStaleTab() || !token || !sessie.geldig() || !identity || identity.gedeeld || !identity.operatorId) return false;
  const { sub, operatorId } = identity as { sub: string; operatorId: string };
  const changed = await withQueueLock(async () => {
    if (!sameSession(token, sub, operatorId)) return false;
    const eligible = (await opslag.alle<Actie>("wachtrij")).filter((a) => a.status !== "wacht" && a.volgnr !== undefined &&
      !isArchived(a) && a.userId === sub && a.operatorId === operatorId && validMoment(a.aangemaakt)).sort((x, y) => x.volgnr! - y.volgnr!);
    const keyedAll = (await Promise.all(eligible.map(async (a) => ({ action: a, key: await requestKey(a) }))))
      .filter(({ key }) => key.length > 0 && key.length <= 200);
    if (!keyedAll.length) return false;
    const combo = (path: string, key: string, at: unknown) => JSON.stringify([path, key, at]);
    // Dubbele lokale verzoeken tellen over de hele wachtrij, vóór het opdelen in groepen (G-161-B4 Q07).
    const occurrences = new Map<string, number>();
    for (const a of (await opslag.alle<Actie>("wachtrij"))) {
      // Alle eigen exemplaren tellen, ook wachtende (G-161-B5 R02).
      if (a.userId !== sub) continue;
      const c = combo(a.pad, await requestKey(a), a.aangemaakt);
      occurrences.set(c, (occurrences.get(c) ?? 0) + 1);
    }
    const unique = keyedAll.filter(({ action, key }) => occurrences.get(combo(action.pad, key, action.aangemaakt)) === 1);
    if (!unique.length) return false;
    // Doorschuiven in groepen van hoogstens 100, zodat ook regel 101 en verder aan de beurt komen.
    const offset = lookupCursor % unique.length;
    const keyed = [...unique.slice(offset), ...unique.slice(0, offset)].slice(0, 100);
    lookupCursor = offset + keyed.length;
    const asked = new Set<string>(keyed.map(({ action, key }) => combo(action.pad, key, action.aangemaakt)));
    let answer: CaseState[];
    try {
      answer = await withTimeout((signal) => stuur<CaseState[]>("POST", "/conflicten/offline-invoer/status", { requests: [...asked].map((c) => {
        const [path, request_key, registered_at] = JSON.parse(c) as [string, string, string];
        return { path, request_key, registered_at };
      }) }, { authorization: `Bearer ${token}` }, signal));
    } catch {
      return false;
    }
    // Een ongevraagd of onleesbaar antwoord: de hele ronde niets doen (G-161-B3 P06).
    if (!Array.isArray(answer) || !sameSession(token, sub, operatorId) ||
        answer.some((c) => !c || typeof c !== "object" || !asked.has(combo(c.path, c.request_key, c.registered_at)))) return false;
    let any = false;
    for (const { action, key } of keyed) {
      const c = combo(action.pad, key, action.aangemaakt);
      const matches = answer.filter((x) => combo(x.path, x.request_key, x.registered_at) === c);
      const match = matches.length === 1 && typeof matches[0].case_id === "string" && UUID.test(matches[0].case_id) &&
        CASE_STATES.has(matches[0].status) && knownSubset(matches[0].payload, action.body ?? {}) ? matches[0] : null;
      if (matches.length && !match) continue; // afwijkend antwoord of andere inhoud: niets doen
      // G-161-B6 S04: archiveren en de optimistische kopie ongeldig maken in één transactie; geen koppeling = kopie ongemoeid.
      const registrationForCopy = registrationOf(action);
      const identity = sub + ":" + operatorId;
      const cacheEffect = registrationForCopy && !createsRegistration(action) ? {
        prefix: registrationCachePrefix(identity),
        id: registrationForCopy,
        when: (decision: Actie) => isArchived(decision),
        // Alleen een kopie met optimistische invoer (lokaal) kan de afgewezen waarde bevatten (G-161-B5 R03).
        apply: (value: unknown) => {
          const copy = value as CachedCopy;
          return copy.lokaal && !copy.staleAfterRejection ? { ...copy, staleAfterRejection: true, cacheRevision: nextCacheRevision() } : null;
        },
      } : undefined;
      const outcome = await opslag.updateQueueEntry<Actie>(action.volgnr!, (current, queue) => {
        if (!sameSession(token, sub, operatorId) || !current || current.status === "wacht" || isArchived(current) || !sameAction(current, action)) return null;
        // Een zaak hoort bij hoogstens één lokale regel (G-161-B4 Q07), en een gelijk verzoek mag er niet bijgekomen zijn (R02).
        if (match && queue.some((o) => o.volgnr !== current.volgnr && (o.caseId === match.case_id || sameRequest(o, current)))) return null;
        if (!match) {
          // Geldige opvraag zonder bevestiging: een eerdere koppeling is niet meer zeker (rood, niet te verwijderen).
          return hasCaseLink(current) && current.caseStatus !== "missing" ? { ...current, caseStatus: "missing" } : null;
        }
        if (hasCaseLink(current) && current.caseId !== match.case_id) return null; // nooit een andere zaak overnemen
        const next = match.status as "open" | "handled" | "rejected";
        return current.caseId === match.case_id && current.caseStatus === next ? null : { ...current, caseId: match.case_id, caseStatus: next };
      }, cacheEffect);
      if (outcome !== "unchanged") any = true;
    }
    return any;
  }) ?? false;
  // #177 (D174): daarna de status van zaken van collega's op deze pc.
  const othersChanged = await reconcileCasesOfOthers(token, sub, operatorId).catch(() => false);
  const dependentsChanged = await archiveWithClosedStart(token, sub, operatorId).catch(() => false);
  if (changed || othersChanged || dependentsChanged) {
    await tel();
    announceQueueChange(true);
  }
  return changed || othersChanged || dependentsChanged;
}

/**
 * #195 (D201): is de zaak van een geweigerde start afgehandeld of afgewezen, dan gaat de invoer die op die start wachtte mee naar
 * Afgehandeld op de server. Alleen invoer die deze pc zelf tegenhield en die nooit is verstuurd. Zij blijft leesbaar en wordt nooit
 * verstuurd: de start blijft de registratie blokkeren. Geen gegevens van een ander tonen, alleen de status zetten.
 */
async function archiveWithClosedStart(token: string, sub: string, operatorId: string): Promise<boolean> {
  return await withQueueLock(async () => {
    if (!sameSession(token, sub, operatorId)) return false;
    const queue = await opslag.alle<Actie>("wachtrij");
    const closed = new Map(queue.filter((a) => createsRegistration(a) && linkedCase(a) && isArchived(a) && registrationOf(a)).map((a) => [registrationOf(a)!, a.caseId!]));
    if (!closed.size) return false;
    let any = false;
    for (const row of queue) {
      const startCase = closed.get(registrationOf(row) ?? "");
      if (!startCase || row.volgnr === undefined || createsRegistration(row) || !waitsForRefusedStart(row)) continue;
      const outcome = await opslag.updateQueueEntry<Actie>(row.volgnr, (current) =>
        current && sameSession(token, sub, operatorId) && sameAction(current, row) && waitsForRefusedStart(current) ? { ...current, archivedWithStart: startCase } : null);
      if (outcome !== "unchanged") any = true;
    }
    return any;
  }) ?? false;
}
const waitsForRefusedStart = (a: Actie) => a.status === "beoordeling" && !hasCaseLink(a) && !a.serverRejected && !isArchived(a) && a.fout === START_NOT_CONFIRMED;

let othersCursor = 0;
/**
 * #177 (D174): een regel van een collega met een centrale zaak (doorgestuurd door een ploegleider, of eerder door die
 * collega zelf bevestigd) bleef "open" tot die collega weer op deze pc inlogde, en hield zo onder meer het keuringsbesluit
 * tegen. De pc vraagt nu met de sessie van wie er is alleen de status van die zaken (zaken van deze pc, geen inhoud).
 * Afgehandeld of afgewezen: de regel wordt gearchiveerd, zoals bij een eigen zaak, en de optimistische kopie van die
 * collega wordt ongeldig. Open of niet gevonden: niets veranderen; een open zaak houdt het besluit dus tegen.
 */
async function reconcileCasesOfOthers(token: string, sub: string, operatorId: string): Promise<boolean> {
  return await withQueueLock(async () => {
    if (!sameSession(token, sub, operatorId)) return false;
    const rows = (await opslag.alle<Actie>("wachtrij")).filter((a) => a.volgnr !== undefined && !(a.userId === sub && a.operatorId === operatorId) &&
      linkedCase(a) && !isArchived(a)).sort((x, y) => x.volgnr! - y.volgnr!);
    const ids = [...new Set(rows.map((a) => a.caseId!.toLowerCase()))];
    if (!ids.length) return false;
    const offset = othersCursor % ids.length;
    const asked = [...ids.slice(offset), ...ids.slice(0, offset)].slice(0, 100);
    othersCursor = offset + asked.length;
    let answer: { case_id: string; status: string }[];
    try {
      answer = await withTimeout((signal) => stuur<{ case_id: string; status: string }[]>("POST", "/conflicten/offline-invoer/zaakstatus",
        { cases: asked }, { authorization: `Bearer ${token}` }, signal));
    } catch { return false; }
    // Een ongevraagd of onleesbaar antwoord: niets doen.
    if (!Array.isArray(answer) || !sameSession(token, sub, operatorId) || answer.some((c) => !c || typeof c !== "object" ||
        typeof c.case_id !== "string" || !asked.includes(c.case_id.toLowerCase()) || !CASE_STATES.has(c.status))) return false;
    let any = false;
    for (const row of rows) {
      const found = answer.filter((c) => c.case_id.toLowerCase() === row.caseId!.toLowerCase());
      if (found.length !== 1 || (found[0].status !== "handled" && found[0].status !== "rejected")) continue;
      const next = found[0].status as "handled" | "rejected";
      const registration = registrationOf(row);
      const cacheEffect = registration && !createsRegistration(row) && row.userId && row.operatorId ? {
        prefix: registrationCachePrefix(row.userId + ":" + row.operatorId),
        id: registration,
        when: (decision: Actie) => isArchived(decision),
        apply: (value: unknown) => {
          const copy = value as CachedCopy;
          return copy.lokaal && !copy.staleAfterRejection ? { ...copy, staleAfterRejection: true, cacheRevision: nextCacheRevision() } : null;
        },
      } : undefined;
      const outcome = await opslag.updateQueueEntry<Actie>(row.volgnr!, (current) => {
        if (!sameSession(token, sub, operatorId) || !current || !sameAction(current, row) || isArchived(current)) return null;
        return { ...current, caseStatus: next };
      }, cacheEffect);
      if (outcome !== "unchanged") any = true;
    }
    return any;
  }) ?? false;
}

// UI krijgt uitsluitend de eigen, aantoonbaar persoonlijk herleidbare acties.
export function eigenActie(a: Actie): boolean {
  const i = sessie.inhoud();
  return !!i && sessie.geldig() && !!i.operatorId && !!a.userId &&
    a.userId === i.sub && a.operatorId === i.operatorId;
}
/**
 * Eigen, actuele acties. Gearchiveerde regels (D164) horen hier nooit bij: ze tellen in geen enkel scherm mee als
 * lopende of geschreven wijziging (G-161-B4 Q05, Q06). Alleen het wachtrijscherm toont ze, via archivedActions().
 */
export async function acties(): Promise<Actie[]> {
  const token = sessie.token;
  const alle = await opslag.alle<Actie>("wachtrij");
  return isSamePerson(token) ? alle.filter((a) => eigenActie(a) && !isArchived(a)) : [];
}
/** Eigen gearchiveerde regels, uitsluitend voor het wachtrijscherm. */
export async function archivedActions(): Promise<Actie[]> {
  const token = sessie.token;
  const alle = await opslag.alle<Actie>("wachtrij");
  return isSamePerson(token) ? alle.filter((a) => eigenActie(a) && isArchived(a)) : [];
}
// Andere/onbekende herkomst: uitsluitend een aantal, geen inhoud of namen.
export async function afgeschermdeActies(): Promise<number> {
  const alle = await opslag.alle<Actie>("wachtrij");
  // G-169-B1 V07: een regel met een centrale zaak hoeft niet meer beoordeeld te worden vanaf deze pc.
  return alle.filter(a => !eigenActie(a) && !isArchived(a) && !hasCaseLink(a)).length;
}

/**
 * #169 pakket 1 (D167): achtergebleven invoer. Een regel die een andere sessie op deze pc vond, komt op "Persoonlijke
 * herkomst niet bevestigd" te staan en gaat nooit vanzelf verder (D94). Hieronder de twee uitwegen.
 */
export const UNCONFIRMED_ORIGIN = "Persoonlijke herkomst niet bevestigd";
const isUnconfirmedOrigin = (a: Actie) => a.status === "beoordeling" && !hasCaseLink(a) && !a.serverRejected &&
  !!a.fout?.startsWith(UNCONFIRMED_ORIGIN);
/** Nooit verstuurd en nog niet doorgestuurd: alleen zulke regels kunnen naar Invoer ter beoordeling. */
const isLeftover = (a: Actie) => !hasCaseLink(a) && !a.serverRejected && !isArchived(a) && toegestaanOffline(a.pad) && !bevatGeheim(a.body) &&
  // G-169-B1 V01: wat de server al aannam of weigerde (#171, #172), is geen achtergebleven invoer.
  !hasSettledOutcome(a) && (a.status === "wacht" || isUnconfirmedOrigin(a));
/** Eigen achtergebleven invoer van een eerdere sessie, die de persoon zelf kan bevestigen. */
export async function ownLeftoverInput(): Promise<Actie[]> {
  return (await acties()).filter(isUnconfirmedOrigin);
}
/**
 * De oorspronkelijke persoon bevestigt met zijn wachtwoord dat deze invoer van hem is. Daarna wacht ze weer en gaat ze op
 * zijn eigen naam naar de server, die elk verzoek gewoon toetst. Alleen met verbinding; per regel in één opslagtransactie,
 * met dezelfde sessie en de ongewijzigde regel. Geeft het aantal regels terug.
 */
export async function confirmOwnLeftover(wachtwoord: string): Promise<number> {
  assertCurrentTab(); // #174 (D174)
  assertScreenOwner();
  const token = sessie.token;
  await ensureRights();
  assertStillPerson(token);
  const identity = sessie.inhoud();
  if (!token || !sessie.geldig() || !identity?.operatorId || identity.gedeeld) throw new Error("Log eerst in met je eigen account");
  if (!navigator.onLine) throw new Error("Bevestigen kan alleen met verbinding.");
  const { sub, operatorId } = identity as { sub: string; operatorId: string };
  const rows = await ownLeftoverInput();
  assertStillPerson(token); // eerst de persoon: anders lijkt "niets gevonden" een uitkomst (G-H1-B7-05, D183)
  if (!rows.length) return 0;
  await stuur("POST", "/conflicten/offline-invoer/eigen-bevestigen", { wachtwoord });
  if (!stillPerson(sub, operatorId)) throw new Error(notRecordedMessage());
  let released = 0;
  for (const row of rows) {
    const outcome = await opslag.updateQueueEntry<Actie>(row.volgnr!, (current) => {
      if (!current || !stillPerson(sub, operatorId) || !sameAction(current, row) || !isUnconfirmedOrigin(current) ||
          current.userId !== sub || current.operatorId !== operatorId) return null;
      const { fout: _fout, ...rest } = current;
      return { ...rest, status: "wacht" };
    });
    if (outcome !== "unchanged") released++;
  }
  await tel();
  announceQueueChange(true);
  void verwerk();
  return released;
}
/**
 * Mag deze gebruiker achtergebleven invoer van een ander zien en doorsturen (ploegleider, D167)? Op de pc is het product
 * van zo'n regel niet betrouwbaar bekend, dus alleen met een bevoegdheid voor alle producten (G-169-B1 V04). De server
 * toetst het opnieuw.
 */
export const mayForwardLeftover = () => !!rechten()?.personal && !!rechten()?.global.includes("execution.correct");
/**
 * Achtergebleven invoer van collega's op deze pc, alleen voor een ploegleider: hij mag hiervoor de inhoud en de naam zien
 * (D167, wijziging op D94 en D166). Een ander ziet alleen een aantal (afgeschermdeActies).
 */
export async function leftoverOfOthers(): Promise<Actie[]> {
  if (!mayForwardLeftover()) return [];
  const token = sessie.token;
  const alle = await opslag.alle<Actie>("wachtrij");
  return isSamePerson(token) && mayForwardLeftover() ? alle.filter((a) => !eigenActie(a) && isLeftover(a)) : [];
}
/**
 * De ploegleider stuurt achtergebleven invoer van een collega met reden en wachtwoord naar Invoer ter beoordeling. De
 * regels blijven op deze pc, worden nooit verstuurd en komen nooit op een andere naam; ze krijgen de koppeling met hun
 * zaak. Alleen met verbinding. Geeft het aantal doorgestuurde regels terug.
 */
export async function forwardLeftover(rows: Actie[], reden: string, wachtwoord: string): Promise<number> {
  assertCurrentTab(); // #174 (D174)
  assertScreenOwner();
  const token = sessie.token;
  await ensureRights();
  assertStillPerson(token);
  const identity = sessie.inhoud();
  if (!token || !sessie.geldig() || !identity?.operatorId || identity.gedeeld) throw new Error("Log eerst in met je eigen account");
  if (!mayForwardLeftover()) throw new Error("Alleen een ploegleider kan achtergebleven invoer doorsturen");
  if (!navigator.onLine) throw new Error("Doorsturen kan alleen met verbinding.");
  const { sub, operatorId } = identity as { sub: string; operatorId: string };
  const wanted = rows.filter((a) => !eigenActie(a) && isLeftover(a));
  if (!wanted.length) return 0;
  const requestRows = await Promise.all(wanted.map(async (a) => ({
    path: a.pad, request_key: await requestKey(a), registered_at: a.aangemaakt, payload: a.body ?? {},
    user_id: a.userId && UUID.test(a.userId) ? a.userId : null, operator_id: a.operatorId && UUID.test(a.operatorId) ? a.operatorId : null,
  })));
  assertStillPerson(token);
  const answer = await stuur<{ status: string; cases?: { path: string; request_key: string; case_id: string; case_status?: string }[] }>(
    "POST", "/conflicten/offline-invoer/achtergebleven", { reden, wachtwoord, regels: requestRows });
  if (answer?.status !== "recorded" || !Array.isArray(answer.cases)) throw new Error("Onverwacht antwoord van de server; probeer het opnieuw");
  let linked = 0;
  for (let i = 0; i < wanted.length; i++) {
    const row = wanted[i], requestRow = requestRows[i];
    const found = answer.cases.find((c) => c.path === requestRow.path && c.request_key === requestRow.request_key);
    if (!found || !UUID.test(found.case_id)) continue;
    const outcome = await opslag.updateQueueEntry<Actie>(row.volgnr!, (current) => {
      if (!current || !stillPerson(sub, operatorId) || !sameAction(current, row) || !isLeftover(current)) return null;
      // De status van de zaak zoals de server die geeft; een eerder afgesloten zaak blijft afgesloten (G-169-B1 V09).
      const caseStatus = found.case_status === "handled" || found.case_status === "rejected" ? found.case_status : "open";
      return { ...current, status: "beoordeling", caseId: found.case_id, caseStatus,
        fout: "Door een ploegleider naar Invoer ter beoordeling gestuurd; wordt niet verstuurd" };
    });
    if (outcome !== "unchanged") linked++;
  }
  await tel();
  announceQueueChange(true);
  return linked;
}

// Alleen de expliciet behouden, reguliere offline acties. Geen besluiten,
// correcties, middelkeuzes (#163, D165), feedback of wachtwoorden via de wachtrij.
function toegestaanOffline(pad: string): boolean {
  return ["/registraties","/batches","/lots","/stilstand","/overdracht"].includes(pad)
    || /^\/registraties\/[0-9a-f-]{36}\/(waarden|grondstoffen|instructies|afronden|middelen\/gemeld)$/i.test(pad)
    || /^\/stilstand\/[0-9a-f-]{36}\/einde$/i.test(pad);
}
function bevatGeheim(body: unknown): boolean {
  if (!body || typeof body !== "object") return false;
  return Object.entries(body).some(([k,v]) => /wachtwoord|password|passphrase|authorization|token|sessionproof/i.test(k) || bevatGeheim(v));
}
function zonderGeheim(body: unknown): unknown {
  if (Array.isArray(body)) return body.map(zonderGeheim);
  if (!body || typeof body !== "object") return body;
  return Object.fromEntries(Object.entries(body).filter(([k]) => !/wachtwoord|password|passphrase|authorization|token|sessionproof/i.test(k)).map(([k,v]) => [k,zonderGeheim(v)]));
}

type NieuweActie = Omit<Actie, "status" | "aangemaakt" | "operatorId" | "operatornaam" | "userId">;
type Context = {
  registratie: Registratie;
  startRecht?: "execution.start" | "inspection.start";
  /** G-161-B6: past alleen deze wijziging toe op de actuele lokale kopie, binnen de opslagtransactie. */
  applyTo?: (base: Registratie) => Registratie;
  /** Na afloop: de werkelijk opgeslagen kopie. */
  stored?: Registratie;
};

export function controleerOfflineActie(actie: NieuweActie, context?: Context): void {
  if (!sessie.geldig() || !sessie.inhoud()?.operatorId || !rechten()?.personal || !rechten()?.linkedPerson)
    throw new Error("Persoonlijke sessie met MES-bevoegdheden vereist voor offline invoer");
  if (!toegestaanOffline(actie.pad) || bevatGeheim(actie.body))
    throw new Error("Deze handeling mag niet in de offline wachtrij");
  const vereisten: string[] = [];
  let product: string | null | undefined;
  if (actie.pad === "/batches") vereisten.push("execution.batch.create");
  else if (actie.pad === "/overdracht") vereisten.push("handover.record");
  else if (actie.pad === "/stilstand" || actie.pad.endsWith("/einde")) vereisten.push("downtime.record");
  else {
    const reg = context?.registratie;
    // UUID's in kleine letters vergelijken, zonder pad- of eigenaarscontrole te verruimen (G-161-B8 U03).
    const regId = reg?.id.toLowerCase();
    if (!reg || actie.registratieId?.toLowerCase() !== regId ||
        (actie.pad.startsWith("/registraties/") && !actie.pad.toLowerCase().startsWith("/registraties/" + regId + "/")))
      throw new Error("Registratiecontext ontbreekt");
    product = reg.product;
    if (actie.pad === "/lots") vereisten.push("execution.lot.create");
    else if (actie.pad === "/registraties" && context?.startRecht) vereisten.push(context.startRecht);
    else if (actie.pad.endsWith("/grondstoffen") || actie.pad.endsWith("/instructies") || actie.pad.endsWith("/middelen/gemeld")) vereisten.push("execution.record");
    else if (actie.pad.endsWith("/afronden")) vereisten.push("execution.complete");
    else if (actie.pad.endsWith("/waarden")) {
      const waarden = (actie.body as { waarden?: { veldcode: string }[] } | undefined)?.waarden;
      if (!waarden?.length) throw new Error("Geen meetwaarden");
      for (const w of waarden) {
        const veld = reg.velden?.find(v => v.code === w.veldcode);
        if (!veld) throw new Error("Onbekend meetveld");
        vereisten.push(veld.gemeten_door === "kwaliteit" ? "inspection.record" : "execution.record");
      }
    }
  }
  if (!vereisten.length || !vereisten.every(code => heeftProductRecht(product, code)))
    throw new Error("Geen MES-bevoegdheid voor deze handeling");
}

// Context is uitsluitend lokaal voor de UI-controle; nooit autorisatiebewijs voor de server.
export async function voegActiesToe(nieuweActies: NieuweActie[], context?: Context, token = sessie.token) {
  assertScreenOwner();
  await ensureRights();
  const identiteit = registratieIdentiteit();
  const i = sessie.inhoud()!;
  let toStore: Registratie | undefined;
  const controleer = (queue?: unknown[], currentCopy?: unknown) => {
    assertScreenOwner();
    if (!isSamePerson(token) || identiteit !== registratieIdentiteit()) throw new Error(`Sessie gewijzigd. ${notRecordedMessage()}`);
    for (const actie of nieuweActies) controleerOfflineActie(actie, context);
    if (queue && context) {
      const refusal = refusedStart(queue as Actie[], context.registratie.id);
      if (refusal) throw new Error(startRefusalMessage(refusal));
      // G-161-B6 S03: markering in dezelfde transactie; S02: nooit het oude formulier als geheel wegschrijven.
      const current = currentCopy as CachedCopy | undefined;
      if (current?.staleAfterRejection) throw new Error(STALE_COPY_MESSAGE);
      if (current?.contextPending) throw new Error(CONTEXT_PENDING_MESSAGE);
      const next = current && context.applyTo ? context.applyTo(current) : context.registratie;
      // G-161-B7 T03: rechten en offline-toelating opnieuw op de actuele kopie (product, stap) toetsen.
      if (next !== context.registratie) for (const actie of nieuweActies) controleerOfflineActie(actie, { ...context, registratie: next });
      toStore = { ...(next as CachedCopy), cacheRevision: nextCacheRevision() } as Registratie;
      delete (toStore as CachedCopy).staleAfterRejection;
      return toStore;
    }
    return undefined;
  };
  controleer();
  await opslag.voegActiesToe(nieuweActies.map(actie => ({
    ...actie, status: "wacht", aangemaakt: new Date().toISOString(),
    userId: i.sub, operatorId: i.operatorId, operatornaam: sessie.operatornaam ?? undefined, requestKey: nieuwId(),
  })), context ? { prefix: registrationCachePrefix(identiteit), id: context.registratie.id.toLowerCase(), waarde: context.registratie } : undefined, controleer);
  if (context && toStore) context.stored = toStore;
  await tel();
  announceQueueChange(true);
  void verwerk();
}

export async function voegToe(actie: NieuweActie, context?: Context, token = sessie.token) {
  await voegActiesToe([actie], context, token);
}

/**
 * Een eigen, door de server geweigerde actie zonder centrale koppeling lokaal verwijderen. Beslist in één
 * opslagtransactie op de actuele regel (G-161-B2 N01): nooit bij een (eerdere) zaakkoppeling, een aanmaakactie,
 * een andere sessie of een regel die intussen is gewijzigd.
 */
export async function verwijder(volgnr: number, expected?: Actie) {
  assertScreenOwner();
  const token = sessie.token;
  const identity = sessie.inhoud();
  if (!token || !identity?.operatorId) return;
  const { sub, operatorId } = identity as { sub: string; operatorId: string };
  const outcome = await opslag.updateQueueEntry<Actie>(volgnr, (current) => {
    if (!current || !stillPerson(sub, operatorId) || (expected && !sameAction(current, expected))) return null;
    if (current.status !== "fout" || hasCaseLink(current) || createsRegistration(current) || current.userId !== sub ||
        current.operatorId !== operatorId || current.fout?.startsWith("Persoonlijke herkomst")) return null;
    return "delete";
  });
  if (outcome === "deleted") {
    await tel();
    announceQueueChange(true);
  }
}

/** Heeft deze registratie nog acties in de wachtrij (behalve `behalve`)? */
export async function heeftWachtende(registratieId: string, behalve?: number): Promise<boolean> {
  return pendingFor(registratieId, behalve)(await opslag.alle<Actie>("wachtrij"));
}
/** Dezelfde toets op een al gelezen wachtrij, ook binnen een opslagtransactie (#165, D175). */
export const pendingFor = (registratieId: string, behalve?: number) => (queue: unknown[]): boolean => {
  // Gearchiveerde regels zijn geen lopende wijziging (G-161-B3 P04); de start-/lotblokkade loopt via refusedStart.
  const wanted = registratieId.toLowerCase();
  return (queue as Actie[]).some((a) => registrationOf(a) === wanted && a.volgnr !== behalve && !isArchived(a));
};
/** #165 (D175): eigen invoer die nog wacht (of geweigerd is), voor een rechtstreeks antwoord van de server. */
export const ownPendingFor = (registratieId: string, statuses: Actie["status"][] = ["wacht"]) => (queue: unknown[]): boolean => {
  const wanted = registratieId.toLowerCase();
  return (queue as Actie[]).some((a) => eigenActie(a) && registrationOf(a) === wanted && statuses.includes(a.status) && !isArchived(a));
};

/**
 * #177 (D174): wacht deze registratie alleen nog op zaken die open ter beoordeling liggen (eigen of van een collega)?
 * Dan is er niets meer te versturen; het besluit wacht op de ploegleider.
 */
export async function waitingOnlyForReview(registratieId: string): Promise<boolean> {
  const wanted = registratieId.toLowerCase();
  const rows = (await opslag.alle<Actie>("wachtrij")).filter((a) => registrationOf(a) === wanted && !isArchived(a));
  return rows.length > 0 && rows.every(hasConfirmedCase);
}

/** Nooit naar de server gegaan en op deze pc tegengehouden; wat de server weigerde of al behandelt, hoort hier niet bij. */
const isHeldUnsent = (a: Actie) => a.status === "beoordeling" && !a.serverRejected && !hasCaseLink(a);
/**
 * Tegengehouden, nooit verzonden invoer voor deze registratie, van wie ook, die de middelkeuze nog tegenhoudt
 * (G-163-B1 V04). Na een uitzondering van een ploegleider telt een regel niet meer mee (D166). Alleen voor intern
 * gebruik: aan een ander nooit inhoud of naam tonen.
 */
export async function heldInput(registrationId: string): Promise<Actie[]> {
  return unsentInput(await opslag.alle<Actie>("wachtrij"), registrationId).held;
}
/** De hele wachtrij, alleen voor interne toetsen; aan een ander nooit inhoud of naam tonen. */
export const queuedActions = () => opslag.alle<Actie>("wachtrij");
/** Eerdere invoer voor deze registratie die de server nog niet heeft, in één gegeven stand van de wachtrij. */
export function unsentInput(queue: Actie[], registrationId: string): { waiting: Actie[]; held: Actie[]; exceptions: string[] } {
  const wanted = registrationId.toLowerCase();
  const rows = queue.filter((a) => registrationOf(a) === wanted);
  const held = rows.filter(isHeldUnsent);
  return {
    waiting: rows.filter((a) => a.status === "wacht"),
    held: held.filter((a) => !a.equipmentExceptionId),
    exceptions: [...new Set(held.flatMap((a) => a.equipmentExceptionId ? [a.equipmentExceptionId] : []))],
  };
}
/** G-163-B2 N06: de server kent deze uitzonderingen niet (meer); de regels houden de middelkeuze weer tegen. */
export async function dropEquipmentExceptions(registrationId: string, missing: string[]): Promise<void> {
  const wanted = registrationId.toLowerCase();
  for (const row of await opslag.alle<Actie>("wachtrij")) {
    if (registrationOf(row) !== wanted || !row.equipmentExceptionId || !missing.includes(row.equipmentExceptionId)) continue;
    await opslag.updateQueueEntry<Actie>(row.volgnr!, (current) => {
      if (!current?.equipmentExceptionId || !missing.includes(current.equipmentExceptionId)) return null;
      const { equipmentExceptionId: _dropped, ...rest } = current;
      return rest;
    });
  }
  announceQueueChange(true);
}
/** Vermeld de uitzondering bij precies deze regels; inhoud, eigenaar en status blijven gelijk (D166). */
export async function markEquipmentException(rows: Actie[], exceptionId: string): Promise<void> {
  for (const row of rows) {
    await opslag.updateQueueEntry<Actie>(row.volgnr!, (current) =>
      current && sameAction(current, row) && isHeldUnsent(current) ? { ...current, equipmentExceptionId: exceptionId } : null);
  }
  announceQueueChange(true);
}

/** Bewaar wat de server teruggaf, tenzij er nog lokale wijzigingen onderweg zijn. */
async function bewaarAntwoord(antwoord: unknown, volgnr: number, identiteit: string, baseRevision: string | undefined) {
  const a = antwoord as { id?: string; stapcode?: string; registratie?: Registratie } | null;
  const reg = a?.registratie ?? (a?.id && a?.stapcode ? (a as Registratie) : null);
  // #165 (D175): de toets op nieuwere invoer en het schrijven in één opslagtransactie. Komt er tijdens het antwoord nieuwe
  // invoer bij, dan blijft die staan; het antwoord op de laatste invoer brengt de volledige serverstand.
  if (reg) await bewaarEigenRegistratie({ ...reg, lokaal: false }, identiteit, baseRevision, pendingFor(reg.id, volgnr));
  if (reg) await rememberConfirmedWork(reg); // #184
}

/** Wie en wanneer: het moment van invoer en van versturen (zelfde klok), en de operator. */
function koppen(a: Actie): Record<string, string> {
  const k: Record<string, string> = { "x-batchgui-moment": a.aangemaakt, "x-batchgui-verzonden": new Date().toISOString() };
  if (a.operatorId) k["x-batchgui-operator"] = a.operatorId;
  if (a.requestKey && UUID.test(a.requestKey)) k["x-batchgui-request-key"] = a.requestKey;
  return k;
}

/** Vraag de browser de wachtrij niet op te ruimen bij weinig schijfruimte. */
export async function vasteOpslag(): Promise<boolean> {
  try {
    return (await navigator.storage?.persisted?.()) || ((await navigator.storage?.persist?.()) ?? false);
  } catch {
    return false;
  }
}

/** Schrijf alleen als de regel nog precies zo is als bij het lezen (G-161-B3 P02); geeft terug of het lukte. */
async function writeIfCurrent(snapshot: Actie, next: Actie | "delete"): Promise<boolean> {
  return (await opslag.updateQueueEntry<Actie>(snapshot.volgnr!, (current) =>
    current && sameAction(current, snapshot) ? next : null)) !== "unchanged";
}

/**
 * #171 (D168, G-171-B1 V01): regels die de server al heeft aangenomen, maar die deze pc daarna niet kon weghalen. Ze gaan
 * nooit nog eens naar de server (geen blinde herhaling) en worden nooit als geweigerd getoond, ook niet vanuit een ander
 * tabblad of na herladen. Daarom staat de markering op drie plekken: in dit tabblad, in `localStorage` (gedeeld door
 * alle tabbladen van deze pc en bewaard na herladen; los van de wachtrijopslag) en in een bericht aan de andere
 * tabbladen. Werkt de opslag weer, dan haalt de volgende ronde zo'n regel alsnog weg, zonder te versturen.
 */
const acceptedNotRemoved = new Set<string>();
const ACCEPTED_STORAGE_KEY = "batchgui:wachtrij:aangenomen:v1";
const acceptedKey = (a: Actie) => JSON.stringify([a.volgnr ?? null, a.userId ?? null, a.operatorId ?? null, a.pad, a.aangemaakt, a.requestKey ?? null]);
function storedAccepted(): string[] {
  try {
    const value = JSON.parse(globalThis.localStorage?.getItem(ACCEPTED_STORAGE_KEY) ?? "[]");
    return Array.isArray(value) ? value.filter((k): k is string => typeof k === "string") : [];
  } catch { return []; }
}
function writeAccepted(keys: string[]): boolean {
  try { globalThis.localStorage?.setItem(ACCEPTED_STORAGE_KEY, JSON.stringify(keys)); } catch { /* het tabblad en het bericht blijven */ }
  return sameKeys(storedAccepted(), keys);
}
const sameKeys = (x: string[], y: string[]) => x.length === y.length && x.every((k, i) => k === y[i]);
const isAcceptedNotRemoved = (a: Actie) => acceptedNotRemoved.has(acceptedKey(a)) || storedAccepted().includes(acceptedKey(a));
/** Geeft terug of de markering ook buiten dit tabblad bewaard is (`localStorage`), dus ook na herladen geldt. */
function rememberAccepted(a: Actie): boolean {
  const key = acceptedKey(a);
  acceptedNotRemoved.add(key);
  const keys = storedAccepted();
  const persisted = keys.includes(key) || writeAccepted([...keys, key]);
  try { queueChannel?.postMessage({ accepted: key }); } catch { /* localStorage en dit tabblad blijven */ }
  return persisted;
}
/**
 * #172 (D169): regels die de server heeft geweigerd, maar waarvan deze pc de weigering niet kon wegschrijven. Zelfde
 * aanpak als bij aangenomen regels (#171): nooit nog eens versturen, de markering op drie plekken, en de weigering alsnog
 * wegschrijven zodra de opslag weer werkt. De servertekst wordt begrensd bewaard; de inhoud van het verzoek niet.
 */
interface RejectedOutcome { key: string; status: "fout" | "beoordeling"; fout: string }
const rejectedNotStored = new Map<string, RejectedOutcome>();
const REJECTED_STORAGE_KEY = "batchgui:wachtrij:geweigerd:v1";
function validRejected(value: unknown): RejectedOutcome | undefined {
  const v = value as Partial<RejectedOutcome> | null | undefined;
  return v && typeof v.key === "string" && (v.status === "fout" || v.status === "beoordeling") && typeof v.fout === "string"
    ? { key: v.key, status: v.status, fout: v.fout.slice(0, 500) } : undefined;
}
function storedRejected(): RejectedOutcome[] {
  try {
    const value = JSON.parse(globalThis.localStorage?.getItem(REJECTED_STORAGE_KEY) ?? "[]");
    return Array.isArray(value) ? value.map(validRejected).filter((r): r is RejectedOutcome => !!r) : [];
  } catch { return []; }
}
function writeRejected(list: RejectedOutcome[]): boolean {
  try { globalThis.localStorage?.setItem(REJECTED_STORAGE_KEY, JSON.stringify(list)); } catch { /* het tabblad en het bericht blijven */ }
  return sameKeys(storedRejected().map((r) => r.key), list.map((r) => r.key));
}
const rejectedOutcome = (a: Actie) => rejectedNotStored.get(acceptedKey(a)) ?? storedRejected().find((r) => r.key === acceptedKey(a));
/** Geeft terug of de markering ook buiten dit tabblad bewaard is (`localStorage`). */
function rememberRejected(a: Actie, status: RejectedOutcome["status"], fout: string): boolean {
  const outcome = validRejected({ key: acceptedKey(a), status, fout })!;
  rejectedNotStored.set(outcome.key, outcome);
  const list = storedRejected();
  const persisted = list.some((r) => r.key === outcome.key) || writeRejected([...list, outcome]);
  try { queueChannel?.postMessage({ rejected: outcome }); } catch { /* localStorage en dit tabblad blijven */ }
  return persisted;
}
/** De uitkomst van deze regel staat al vast op de server (aangenomen of geweigerd): nooit nog eens versturen. */
const hasSettledOutcome = (a: Actie) => isAcceptedNotRemoved(a) || !!rejectedOutcome(a);
/** Is er ergens nog een markering (dan is opruimen aan het begin van een ronde nodig)? */
const anyOutcomeMarks = () => acceptedNotRemoved.size > 0 || storedAccepted().length > 0 || rejectedNotStored.size > 0 || storedRejected().length > 0;
/**
 * #175 (D169), G-172-B1 V02: staat er in de wachtrij nog een wachtende regel met een vastgestelde uitkomst die de pc niet
 * kon wegschrijven? Geteld op de wachtrij zelf, zodat een oude markering de melding niet blijvend aanhoudt.
 */
/**
 * G-170-B1 V03: staan alle markeringen van dit tabblad (aangenomen of geweigerd, nog niet weggeschreven) ook in
 * `localStorage`? Zo niet, dan eerst nog eens proberen ze daar te bewaren.
 */
function outcomeMarksPersisted(): boolean {
  const accepted = storedAccepted();
  const missing = [...acceptedNotRemoved].filter((k) => !accepted.includes(k));
  if (missing.length && !writeAccepted([...accepted, ...missing])) return false;
  const rejected = storedRejected();
  const missingRejected = [...rejectedNotStored.values()].filter((r) => !rejected.some((x) => x.key === r.key));
  if (missingRejected.length && !writeRejected([...rejected, ...missingRejected])) return false;
  return true;
}

async function openOutcomes(): Promise<boolean> {
  try { return (await opslag.alle<Actie>("wachtrij")).some((a) => a.status === "wacht" && hasSettledOutcome(a)); }
  catch { return true; }
}
/**
 * Aan het begin van een ronde, onder het slot: aangenomen regels die nog in de wachtrij staan alsnog weghalen, en geweigerde
 * regels alsnog als geweigerd wegschrijven; markeringen van regels die er niet meer zijn, vergeten. Geeft terug of de
 * opslag daarbij werkte.
 */
async function settleOutcomeRows(queue: Actie[]): Promise<boolean> {
  // Alleen regels die nog wachten, kunnen een open uitkomst hebben; is de regel weg of al bijgewerkt (ook door een ander
  // tabblad), dan wordt de markering vergeten (G-172-B1 V02).
  const present = new Set(queue.filter((a) => a.status === "wacht").map(acceptedKey));
  const keys = storedAccepted();
  const kept = keys.filter((k) => present.has(k));
  for (const k of [...acceptedNotRemoved]) if (!present.has(k)) acceptedNotRemoved.delete(k);
  const rejectedList = storedRejected();
  const keptRejected = rejectedList.filter((r) => present.has(r.key));
  for (const k of [...rejectedNotStored.keys()]) if (!present.has(k)) rejectedNotStored.delete(k);
  let ok = true;
  for (const row of queue) {
    const key = acceptedKey(row);
    if (row.status !== "wacht") continue;
    const rejected = rejectedNotStored.get(key) ?? keptRejected.find((r) => r.key === key);
    if (!rejected && !(acceptedNotRemoved.has(key) || kept.includes(key))) continue;
    try {
      if (rejected) {
        if (await writeIfCurrent(row, { ...row, status: rejected.status, fout: rejected.fout, serverRejected: true, caseId: undefined, caseStatus: undefined })) {
          rejectedNotStored.delete(key);
          const index = keptRejected.findIndex((r) => r.key === key);
          if (index >= 0) keptRejected.splice(index, 1);
        }
      } else if (await writeIfCurrent(row, "delete")) {
        acceptedNotRemoved.delete(key);
        // G-171-B2 V05: alleen de eigen markering weghalen; een markering die alleen in dit tabblad stond, staat niet in de lijst.
        const index = kept.indexOf(key);
        if (index >= 0) kept.splice(index, 1);
      }
    } catch { ok = false; /* #176 (D174): de andere regels toch proberen */ }
  }
  if (kept.length !== keys.length) writeAccepted(kept);
  if (keptRejected.length !== rejectedList.length) writeRejected(keptRejected);
  return ok;
}

let processing: Promise<void> = Promise.resolve();
/** Wacht tot een lopende verwerking (ook een eerder op de achtergrond gestarte) klaar is. */
export const queueIdle = () => processing;

let rerunRequested = false;
export function verwerk(options: { periodic?: boolean } = {}): Promise<void> {
  // Loopt er al een ronde, dan volgt in dezelfde belofte nog één ronde met de nieuwste stand (G-161-B4 Q10).
  // Een periodieke tik slaat een lopende ronde over en verlengt die niet (G-161-B5 R04).
  if (bezig) { if (!options.periodic) rerunRequested = true; return processing; }
  clearLoginNeededAfterNewLogin();
  if (status.inloggenNodig) return Promise.resolve();
  // #174 (D174): een verouderd tabblad verstuurt niets meer.
  if (isStaleTab()) return Promise.resolve();
  if (!queueLocks()?.request) {
    // G-161-B3 P02: zonder Web Locks kan verzenden niet veilig over tabbladen heen; niets versturen.
    meld({ unsupported: true });
    return Promise.resolve();
  }
  if (status.unsupported) meld({ unsupported: false });
  bezig = true;
  processing = (async () => {
    try {
      do { rerunRequested = false; await runQueue(); } while (rerunRequested && !status.inloggenNodig);
    } finally { bezig = false; }
  })();
  return processing;
}

async function runQueue(): Promise<void> {
  let before = "";
  let after = "";
  try {
    await withQueueLock(async () => {
    before = queueSignature(await opslag.alle<Actie>("wachtrij"));
    /**
     * #176 (D174): werkt de opslag maar half (weghalen lukt, bijwerken niet, bijvoorbeeld bij een volle schijf), dan
     * wachten alleen de regels die er last van hebben, samen met de latere regels van dezelfde registratie (de volgorde
     * per registratie blijft). Andere invoer gaat door. Alleen als ook de markering van een vaststaande uitkomst niet
     * buiten dit tabblad te bewaren is (`localStorage`), stopt de hele ronde: na herladen zou die regel anders opnieuw kunnen
     * gaan.
     */
    let roundProblem = false;
    const skipRows = new Set<number>();
    const skipRegistrations = new Set<string>();
    const skip = (a: Actie, wholeRegistration: boolean) => {
      roundProblem = true;
      meld({ opslagProbleem: true });
      const registration = registrationOf(a);
      if (wholeRegistration && registration) skipRegistrations.add(registration);
      else if (a.volgnr !== undefined) skipRows.add(a.volgnr);
    };
    /** Bijwerken dat mislukt, laat deze regel deze ronde staan (hij gaat dan ook niet weg); geeft terug of het lukte. */
    const writeOrSkip = async (a: Actie, next: Actie, wholeRegistration = false) => {
      try { await writeIfCurrent(a, next); return true; } catch { skip(a, wholeRegistration); return false; }
    };
    if (anyOutcomeMarks()) {
      const ok = await settleOutcomeRows(await opslag.alle<Actie>("wachtrij")).catch(() => false);
      // G-171-B2 V06: lukt het opruimen niet, ook na herladen, dan blijft het opslagprobleem zichtbaar. De registraties van
      // die regels wachten (hieronder); de rest gaat door (#176).
      if (!ok) { roundProblem = true; meld({ opslagProbleem: true }); }
      else if (!(await openOutcomes())) meld({ opslagProbleem: false });
    }
    // G-170-B1 V03: staat een vaststaande uitkomst alleen in dit tabblad (niet in `localStorage`), dan stopt elke ronde,
    // niet alleen de eerste: na herladen zou die regel anders opnieuw kunnen gaan, en intussen komen er zulke regels bij.
    const marksSafe = outcomeMarksPersisted();
    if (!marksSafe) { roundProblem = true; meld({ opslagProbleem: true }); }
    while (marksSafe) {
      if (isStaleTab()) break;
      const alle = await opslag.alle<Actie>("wachtrij");
      // Ook oude acties zonder persoonlijke bevestiging nooit automatisch versturen.
      for (const a of alle) {
        if (a.volgnr !== undefined && skipRows.has(a.volgnr)) continue;
        if (bevatGeheim(a.body) || (!toegestaanOffline(a.pad) && a.status !== "beoordeling")) {
          if (await writeOrSkip(a, { ...a, body: zonderGeheim(a.body), status: "beoordeling", caseId: undefined, caseStatus: undefined, fout: "Niet toegestane offline handeling; oorspronkelijke niet-geheime gegevens bewaard voor gecontroleerde beoordeling" }))
            a.status = "beoordeling";
        }
      }
      // Een wachtende regel met een vaststaande uitkomst die de pc niet kon wegschrijven, houdt zijn registratie tegen (#176).
      for (const a of alle) {
        const registration = registrationOf(a);
        if (a.status === "wacht" && registration && hasSettledOutcome(a)) skipRegistrations.add(registration);
      }
      const identiteit = sessie.inhoud();
      if (!sessie.geldig() || !identiteit || identiteit.gedeeld) { meld({ inloggenNodig: true }); break; }
      const volgende = alle.find((a) => a.status === "wacht" && !hasSettledOutcome(a) && !(a.volgnr !== undefined && skipRows.has(a.volgnr)) &&
        !skipRegistrations.has(registrationOf(a) ?? ""));
      if (!volgende) break;
      // Onzekere herkomst of andere persoon: niets versturen of heretiketteren.
      if (!volgende.userId || volgende.userId !== identiteit.sub || volgende.operatorId !== identiteit.operatorId) {
        await writeOrSkip(volgende, { ...volgende, status: "beoordeling", caseId: undefined, caseStatus: undefined, fout: "Persoonlijke herkomst niet bevestigd; bewaard voor gecontroleerde beoordeling" });
        await tel().catch(() => undefined);
        continue;
      }
      // Een geweigerde start of lotvorming laat niets meer door voor die registratie, van welke operator ook (P03).
      const registration = registrationOf(volgende);
      const blockedStart = registration && alle.some((a) => a.volgnr !== volgende.volgnr && createsRegistration(a) &&
        isRefusedStart(a) && registrationOf(a) === registration);
      if (blockedStart) {
        await writeOrSkip(volgende, { ...volgende, status: "beoordeling", caseId: undefined, caseStatus: undefined,
          fout: START_NOT_CONFIRMED }, true);
        await tel().catch(() => undefined);
        continue;
      }
      const startBody = volgende.pad === "/registraties"
        ? volgende.body as { control_recipe_revisie_id?: unknown; control_recipe_stap_id?: unknown } | undefined
        : undefined;
      const explicitStart = startBody?.control_recipe_revisie_id !== undefined || startBody?.control_recipe_stap_id !== undefined;
      if (explicitStart && (typeof startBody?.control_recipe_revisie_id !== "string" || !startBody.control_recipe_revisie_id ||
          typeof startBody.control_recipe_stap_id !== "string" || !startBody.control_recipe_stap_id)) {
        await writeOrSkip(volgende, { ...volgende, status: "beoordeling", caseId: undefined, caseStatus: undefined,
          fout: "Recepttoepassing ontbreekt of is onvolledig; startverzoek bewaard voor gecontroleerde beoordeling" }, true);
        await tel().catch(() => undefined);
        continue;
      }
      const token = sessie.token;
      if (!token || sessie.inhoud()?.sub !== identiteit.sub) break;
      const owner = identiteit.sub + ":" + identiteit.operatorId;
      // #171 (D168): een lokale fout vóór het versturen is geen serverweigering; niets verstuurd, de regel blijft wachten.
      // #176: alleen deze registratie wacht; de rest gaat door.
      let baseRevision: string | undefined;
      try { baseRevision = registration ? await copyRevision(registration, owner) : undefined; }
      catch { skip(volgende, true); continue; }
      if (token !== sessie.token) { rerunRequested = true; break; }
      if (isStaleTab()) break;
      let accepted = false, stored = true, removed = true;
      try {
        const antwoord = await withTimeout((signal) => stuur("POST", volgende.pad, volgende.body, { ...koppen(volgende), authorization: `Bearer ${token}` }, signal));
        // G-170-B1 V02: op een wachtrijpad antwoordt de server nooit leeg; een leeg antwoord kan van een tussenstation komen
        // terwijl de server niets kreeg. Onzeker: de regel blijft wachten.
        if (antwoord === null || antwoord === undefined) throw new OnzekereUitkomst(200);
        accepted = true;
        meld({ verbonden: true });
        // #171 (D168): vanaf hier staat de uitkomst vast: de server heeft de regel aangenomen. Een fout bij het bewaren op
        // deze pc maakt daar nooit een weigering van, en de regel gaat niet nog eens naar de server.
        try { await bewaarAntwoord(antwoord, volgende.volgnr!, owner, baseRevision); } catch { stored = false; }
        // Alleen de verzonden, nog wachtende versie verdwijnt.
        try { await writeIfCurrent(volgende, "delete"); } catch { removed = false; }
      } catch (e) {
        // G-171-B1 V04: na een aangenomen verzending is er geen weigering meer mogelijk, wat er ook misging.
        if (accepted) { stored = false; removed = false; }
        else if (e instanceof GeenVerbinding) {
          // Ook een onleesbaar antwoord (#173): onzeker, de regel blijft wachten en gaat later met dezelfde sleutel.
          meld({ verbonden: false });
          break; // later opnieuw, volgorde blijft bewaard
        }
        else if (e instanceof ApiFout && e.status === 401) {
          if (token !== sessie.token) {
            // #164: deze 401 hoort bij een eerdere sessie. De regel blijft wachten, met zijn eigenaar; een nieuwe
            // ronde beoordeelt de wachtrij met de sessie van nu.
            meld({ verbonden: true });
            rerunRequested = true;
            break;
          }
          meld({ verbonden: true, inloggenNodig: true });
          break;
        } else {
          // De server weigert: bewaren met de melding, zodat iemand ernaar kan kijken.
          meld({ verbonden: true });
          // #161 (D164): of er centraal een zaak is, bevestigt pas reconcileInputCases; tot dan rood.
          const rejectedStatus = createsRegistration(volgende) ? "beoordeling" : "fout";
          try {
            await writeIfCurrent(volgende, { ...volgende, status: rejectedStatus, fout: (e as Error).message,
              serverRejected: true, caseId: undefined, caseStatus: undefined });
          } catch {
            // #172 (D169): de weigering staat vast, maar de pc kan haar niet wegschrijven. Niet nog eens versturen; de
            // volgende ronde schrijft haar alsnog weg. #176 (D174): de rest van deze registratie wacht, andere invoer gaat
            // door, tenzij ook de markering niet buiten dit tabblad te bewaren is.
            const persisted = rememberRejected(volgende, rejectedStatus, (e as Error).message);
            skip(volgende, true);
            await tel().catch(() => undefined);
            if (!persisted) break;
            continue;
          }
        }
      }
      if (accepted) {
        const persisted = removed || rememberAccepted(volgende);
        // #175 (D169): de melding blijft zolang er nog een vastgestelde uitkomst openstaat.
        meld({ opslagProbleem: roundProblem || !stored || !removed || await openOutcomes() });
        if (!removed) {
          // #176 (D174): alleen deze registratie wacht; is de markering niet buiten dit tabblad te bewaren, dan stopt de ronde.
          skip(volgende, true);
          await tel().catch(() => undefined);
          if (!persisted) break;
          continue;
        }
      }
      await tel();
      // G-161-B4 Q01: wisselt de sessie tijdens een verzending, dan stopt deze ronde direct.
      const now = sessie.inhoud();
      if (!sessie.geldig() || !now || now.sub !== identiteit.sub || now.operatorId !== identiteit.operatorId) break;
    }
    after = queueSignature(await opslag.alle<Actie>("wachtrij"));
    });
  } finally {
    await tel();
  }
  if (before !== after) announceQueueChange(true);
  // #161 (D164): eigen centrale zaken laten bevestigen (alleen met verbinding).
  if (status.verbonden && !status.inloggenNodig) await reconcileInputCases().catch(() => false);
}

export function inloggenGelukt() {
  meld({ inloggenNodig: false });
  void verwerk();
}

/** Controleer de verbinding (ook als er niets in de wachtrij staat). */
async function peil() {
  try {
    await stuur("GET", "/gezondheid");
    meld({ verbonden: true });
    void verwerk();
  } catch {
    meld({ verbonden: false });
  }
}

export function startWachtrij() {
  window.addEventListener("online", () => void peil());
  window.addEventListener("offline", () => meld({ verbonden: false }));
  // #166 (D175): inloggen in een ander tabblad van deze pc geldt ook hier.
  onLoginElsewhere(() => { clearLoginNeededAfterNewLogin(); void verwerk(); });
  clearInterval(opnieuw);
  opnieuw = window.setInterval(() => (status.wacht > 0 ? void verwerk({ periodic: true }) : void peil()), 10_000);
  void tel().then(peil);
  void vasteOpslag();
}

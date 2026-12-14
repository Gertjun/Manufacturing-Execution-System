// Offline wachtrij. Elke invoer wordt eerst lokaal bewaard en daarna, op
// volgorde, naar de server gestuurd. Alles krijgt een id van dit apparaat,
// dus opnieuw versturen na een haperende verbinding maakt nooit dubbele records.
import { ApiFout, GeenVerbinding, nieuwId, stuur } from "./api";
import { opslag } from "./opslag";
import { sessie } from "./sessie";
import type { Registratie } from "./types";
import { bewaarEigenRegistratie, registratieSleutel, registratieIdentiteit } from "./registratieopslag";
import { rechten, heeftProductRecht } from "./rechten";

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
}

let status: Status = { verbonden: navigator.onLine, wacht: 0, fout: 0, beoordeling: 0, archived: 0, inloggenNodig: false };
const luisteraars = new Set<(s: Status) => void>();
let bezig = false;
let opnieuw: number | undefined;

export function opStatus(fn: (s: Status) => void) {
  luisteraars.add(fn);
  fn(status);
  return () => luisteraars.delete(fn);
}

function meld(wijziging: Partial<Status>) {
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
  return linkedCase(a) && (a.caseStatus === "handled" || a.caseStatus === "rejected");
}
/** #161 (D164): ooit aan een centrale zaak gekoppeld; dan nooit lokaal te verwijderen. */
export function hasCaseLink(a: Actie): boolean {
  return typeof a.caseId === "string" && a.caseId.length > 0;
}

async function tel() {
  const acties = await opslag.alle<Actie>("wachtrij");
  const open = acties.filter(hasConfirmedCase).length;
  const archived = acties.filter(isArchived).length;
  meld({ wacht: acties.filter((a) => a.status === "wacht").length,
    fout: acties.filter((a) => a.status !== "wacht").length - open - archived, beoordeling: open, archived });
}

// #161 (D164): verwerken en opruimen nooit tegelijk, ook niet over tabbladen heen (Web Locks waar beschikbaar).
const queueLocks = () => (globalThis.navigator as (Navigator & { locks?: LockManager }) | undefined)?.locks;
async function withQueueLock<T>(fn: () => Promise<T>): Promise<T> {
  const locks = queueLocks();
  // Zonder Web Locks verstuurt verwerk() zoals vóór D164 (de server ontdubbelt op id); bijwerken van zaken gebeurt dan niet.
  return locks?.request ? locks.request("batchgui-wachtrij", fn) as Promise<T> : fn();
}

// #161 (D164): andere tabbladen horen dat de wachtrij veranderde en tonen dan de actuele stand.
const queueChannel = typeof BroadcastChannel !== "undefined" ? new BroadcastChannel("batchgui-wachtrij") : null;
(queueChannel as unknown as { unref?: () => void } | null)?.unref?.();
// Een luisteraar mag zich tijdens een melding opnieuw aanmelden; daarom altijd over een kopie lopen (geen eindeloze lus).
const queueListeners = new Set<() => void>();
let queueVersion = 0;
/** Telt elke bekende wijziging; een scherm vergelijkt dit vóór en na het lezen. */
export const currentQueueVersion = () => queueVersion;
if (queueChannel) queueChannel.onmessage = () => { queueVersion++; void tel(); [...queueListeners].forEach((fn) => fn()); };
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

interface CaseState { path: string; request_key: string; registered_at?: string; case_id: string; status: string }
const CASE_STATES = new Set(["open", "handled", "rejected"]);
const sameAction = (x: Actie, y: Actie) => x.volgnr === y.volgnr && x.userId === y.userId && x.operatorId === y.operatorId &&
  x.pad === y.pad && x.aangemaakt === y.aangemaakt && x.requestKey === y.requestKey && x.registratieId === y.registratieId &&
  JSON.stringify(x.body ?? null) === JSON.stringify(y.body ?? null);
/** Geldt dezelfde persoonlijke sessie nog, op het moment van schrijven? */
function sameSession(token: string, sub: string, operatorId: string): boolean {
  const now = sessie.inhoud();
  return sessie.token === token && sessie.geldig() && !!now && !now.gedeeld && now.sub === sub && now.operatorId === operatorId;
}
let lookupCursor = 0;

/**
 * #161 (D164, keuze A voor alle wachtrijpaden; na G-161-B2: archiveren, nooit automatisch wissen). De pc vraagt
 * per eigen, geweigerde actie of er een eigen centrale zaak bestaat voor exact dat verzoek (pad, sleutel, moment).
 * Open: rustig "ter beoordeling". Afgewezen of afgehandeld: gearchiveerd; de regel blijft als bewijs en als
 * blokkade voor vervolginvoer op de pc staan. Eerder gekoppeld en nu niet meer bevestigd: rood ("missing").
 * Elke schrijfbeslissing controleert opnieuw de sessie en de ongewijzigde regel. Geeft terug of er iets veranderde.
 */
export async function reconcileInputCases(): Promise<boolean> {
  if (!queueLocks()?.request) return false;
  const token = sessie.token;
  const identity = sessie.inhoud();
  if (!token || !sessie.geldig() || !identity || identity.gedeeld || !identity.operatorId) return false;
  const { sub, operatorId } = identity as { sub: string; operatorId: string };
  const eligible = (await opslag.alle<Actie>("wachtrij")).filter((a) => a.status !== "wacht" && a.volgnr !== undefined &&
    !isArchived(a) && a.userId === sub && a.operatorId === operatorId).sort((x, y) => x.volgnr! - y.volgnr!);
  const keyedAll = (await Promise.all(eligible.map(async (a) => ({ action: a, key: await requestKey(a) }))))
    .filter(({ key }) => key.length > 0 && key.length <= 200);
  if (!keyedAll.length) return false;
  // Doorschuiven in groepen van hoogstens 100, zodat ook regel 101 en verder aan de beurt komen.
  const offset = lookupCursor % keyedAll.length;
  const keyed = [...keyedAll.slice(offset), ...keyedAll.slice(0, offset)].slice(0, 100);
  lookupCursor = offset + keyed.length;
  let answer: CaseState[];
  try {
    answer = await stuur<CaseState[]>("POST", "/conflicten/offline-invoer/status", { requests: keyed.map(({ action, key }) =>
      ({ path: action.pad, request_key: key, registered_at: action.aangemaakt })) }, { authorization: `Bearer ${token}` });
  } catch {
    return false;
  }
  if (!Array.isArray(answer) || !sameSession(token, sub, operatorId)) return false;
  let changed = false;
  await withQueueLock(async () => {
    for (const { action, key } of keyed) {
      const matches = answer.filter((c) => c && c.path === action.pad && c.request_key === key);
      const match = matches.length === 1 && matches[0].registered_at === action.aangemaakt && typeof matches[0].case_id === "string" &&
        UUID.test(matches[0].case_id) && CASE_STATES.has(matches[0].status) ? matches[0] : null;
      if (matches.length && !match) continue; // afwijkend antwoord: niets doen
      const outcome = await opslag.updateQueueEntry<Actie>(action.volgnr!, (current) => {
        if (!sameSession(token, sub, operatorId) || !current || current.status === "wacht" || !sameAction(current, action)) return null;
        if (!match) {
          // Geldige opvraag zonder bevestiging: een eerdere koppeling is niet meer zeker (rood, niet te verwijderen).
          return hasCaseLink(current) && current.caseStatus !== "missing" ? { ...current, caseStatus: "missing" } : null;
        }
        if (hasCaseLink(current) && current.caseId !== match.case_id) return null; // nooit een andere zaak overnemen
        const next = match.status as "open" | "handled" | "rejected";
        return current.caseId === match.case_id && current.caseStatus === next ? null : { ...current, caseId: match.case_id, caseStatus: next };
      });
      if (outcome !== "unchanged") changed = true;
    }
  });
  if (changed) {
    await tel();
    announceQueueChange(true);
  }
  return changed;
}

// UI krijgt uitsluitend de eigen, aantoonbaar persoonlijk herleidbare acties.
export function eigenActie(a: Actie): boolean {
  const i = sessie.inhoud();
  return !!i && sessie.geldig() && !!i.operatorId && !!a.userId &&
    a.userId === i.sub && a.operatorId === i.operatorId;
}
export async function acties(): Promise<Actie[]> {
  const token = sessie.token;
  const alle = await opslag.alle<Actie>("wachtrij");
  return token === sessie.token ? alle.filter(eigenActie) : [];
}
// Andere/onbekende herkomst: uitsluitend een aantal, geen inhoud of namen.
export async function afgeschermdeActies(): Promise<number> {
  const alle = await opslag.alle<Actie>("wachtrij");
  return alle.filter(a => !eigenActie(a)).length;
}

// Alleen de expliciet behouden, reguliere offline acties. Geen besluiten,
// correcties, feedback of wachtwoorden via de wachtrij.
function toegestaanOffline(pad: string): boolean {
  return ["/registraties","/batches","/lots","/stilstand","/overdracht"].includes(pad)
    || /^\/registraties\/[0-9a-f-]{36}\/(waarden|grondstoffen|instructies|afronden)$/i.test(pad)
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
type Context = { registratie: Registratie; startRecht?: "execution.start" | "inspection.start" };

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
    if (!reg || actie.registratieId !== reg.id ||
        (actie.pad.startsWith("/registraties/") && !actie.pad.startsWith("/registraties/" + reg.id + "/")))
      throw new Error("Registratiecontext ontbreekt");
    product = reg.product;
    if (actie.pad === "/lots") vereisten.push("execution.lot.create");
    else if (actie.pad === "/registraties" && context?.startRecht) vereisten.push(context.startRecht);
    else if (actie.pad.endsWith("/grondstoffen") || actie.pad.endsWith("/instructies") || actie.pad.endsWith("/middelen")) vereisten.push("execution.record");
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

/** Acties die op deze pc een registratie aanmaken: een start of een lotvorming (G-161-B2 N07). */
export const createsRegistration = (a: Actie) => a.pad === "/registraties" || a.pad === "/lots";

/** Een geweigerde (ook gearchiveerde) aanmaakactie blokkeert alle verdere invoer voor die registratie. */
export function refusedStart(queue: Actie[], registrationId: string): Actie | undefined {
  return queue.find(action => action.registratieId === registrationId && createsRegistration(action) &&
    action.status !== "wacht" && eigenActie(action));
}

export function startRefusalMessage(action: Actie): string {
  return "Startregistratie niet bevestigd. " + (action.fout ?? "Laat de geweigerde start beoordelen via Verzenden.");
}

// Context is uitsluitend lokaal voor de UI-controle; nooit autorisatiebewijs voor de server.
export async function voegActiesToe(nieuweActies: NieuweActie[], context?: Context, token = sessie.token) {
  const identiteit = registratieIdentiteit();
  const i = sessie.inhoud()!;
  const controleer = (queue?: unknown[]) => {
    if (token !== sessie.token || identiteit !== registratieIdentiteit()) throw new Error("Sessie gewijzigd");
    for (const actie of nieuweActies) controleerOfflineActie(actie, context);
    if (queue && context) {
      const refusal = refusedStart(queue as Actie[], context.registratie.id);
      if (refusal) throw new Error(startRefusalMessage(refusal));
    }
  };
  controleer();
  await opslag.voegActiesToe(nieuweActies.map(actie => ({
    ...actie, status: "wacht", aangemaakt: new Date().toISOString(),
    userId: i.sub, operatorId: i.operatorId, operatornaam: sessie.operatornaam ?? undefined, requestKey: nieuwId(),
  })), context ? { sleutel: registratieSleutel(context.registratie.id, identiteit), waarde: context.registratie } : undefined, controleer);
  await tel();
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
  const token = sessie.token;
  const identity = sessie.inhoud();
  if (!token || !identity?.operatorId) return;
  const { sub, operatorId } = identity as { sub: string; operatorId: string };
  const outcome = await opslag.updateQueueEntry<Actie>(volgnr, (current) => {
    if (!current || !sameSession(token, sub, operatorId) || (expected && !sameAction(current, expected))) return null;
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
  const alle = await opslag.alle<Actie>("wachtrij");
  return alle.some((a) => a.registratieId === registratieId && a.volgnr !== behalve);
}

/** Bewaar wat de server teruggaf, tenzij er nog lokale wijzigingen onderweg zijn. */
async function bewaarAntwoord(antwoord: unknown, volgnr: number, identiteit: string) {
  const a = antwoord as { id?: string; stapcode?: string; registratie?: Registratie } | null;
  const reg = a?.registratie ?? (a?.id && a?.stapcode ? (a as Registratie) : null);
  if (reg && !(await heeftWachtende(reg.id, volgnr))) {
    await bewaarEigenRegistratie({ ...reg, lokaal: false }, identiteit);
  }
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

export async function verwerk(): Promise<void> {
  if (bezig || status.inloggenNodig) return;
  bezig = true;
  let before = "";
  let after = "";
  try {
    await withQueueLock(async () => {
    before = queueSignature(await opslag.alle<Actie>("wachtrij"));
    for (;;) {
      const alle = await opslag.alle<Actie>("wachtrij");
      // Ook oude acties zonder persoonlijke bevestiging nooit automatisch versturen.
      for (const a of alle) {
        if (bevatGeheim(a.body) || (!toegestaanOffline(a.pad) && a.status !== "beoordeling")) {
          await opslag.zet("wachtrij", { ...a, body: zonderGeheim(a.body), status: "beoordeling", caseId: undefined, caseStatus: undefined, fout: "Niet toegestane offline handeling; oorspronkelijke niet-geheime gegevens bewaard voor gecontroleerde beoordeling" });
          a.status = "beoordeling";
        }
      }
      const identiteit = sessie.inhoud();
      if (!sessie.geldig() || !identiteit || identiteit.gedeeld) { meld({ inloggenNodig: true }); break; }
      const volgende = alle.find((a) => a.status === "wacht");
      if (!volgende) break;
      // Onzekere herkomst of andere persoon: niets versturen of heretiketteren.
      if (!volgende.userId || volgende.userId !== identiteit.sub || volgende.operatorId !== identiteit.operatorId) {
        await opslag.zet("wachtrij", { ...volgende, status: "beoordeling", caseId: undefined, caseStatus: undefined, fout: "Persoonlijke herkomst niet bevestigd; bewaard voor gecontroleerde beoordeling" });
        await tel();
        continue;
      }
      // A refused start must not release dependent measurements or completion to the server.
      const blockedStart = alle.find(a => a.registratieId && a.registratieId === volgende.registratieId &&
        createsRegistration(a) && a.status !== "wacht" &&
        (a.volgnr ?? 0) < (volgende.volgnr ?? 0) &&
        a.userId === volgende.userId && a.operatorId === volgende.operatorId);
      if (blockedStart) {
        await opslag.zet("wachtrij", { ...volgende, status: "beoordeling", caseId: undefined, caseStatus: undefined,
          fout: "Startregistratie niet bevestigd; afhankelijke invoer bewaard voor gecontroleerde beoordeling" });
        await tel();
        continue;
      }
      const startBody = volgende.pad === "/registraties"
        ? volgende.body as { control_recipe_revisie_id?: unknown; control_recipe_stap_id?: unknown } | undefined
        : undefined;
      const explicitStart = startBody?.control_recipe_revisie_id !== undefined || startBody?.control_recipe_stap_id !== undefined;
      if (explicitStart && (typeof startBody?.control_recipe_revisie_id !== "string" || !startBody.control_recipe_revisie_id ||
          typeof startBody.control_recipe_stap_id !== "string" || !startBody.control_recipe_stap_id)) {
        await opslag.zet("wachtrij", { ...volgende, status: "beoordeling", caseId: undefined, caseStatus: undefined,
          fout: "Recepttoepassing ontbreekt of is onvolledig; startverzoek bewaard voor gecontroleerde beoordeling" });
        await tel();
        continue;
      }
      try {
        const token = sessie.token;
        if (!token || sessie.inhoud()?.sub !== identiteit.sub) break;
        const antwoord = await stuur("POST", volgende.pad, volgende.body, { ...koppen(volgende), authorization: `Bearer ${token}` });
        meld({ verbonden: true });
        await bewaarAntwoord(antwoord, volgende.volgnr!, identiteit.sub + ":" + identiteit.operatorId);
        await opslag.weg("wachtrij", volgende.volgnr!);
      } catch (e) {
        if (e instanceof GeenVerbinding) {
          meld({ verbonden: false });
          break; // later opnieuw, volgorde blijft bewaard
        }
        if (e instanceof ApiFout && e.status === 401) {
          meld({ verbonden: true, inloggenNodig: true });
          break;
        }
        // De server weigert: bewaren met de melding, zodat iemand ernaar kan kijken.
        meld({ verbonden: true });
        // #161 (D164): of er centraal een zaak is, bevestigt pas reconcileInputCases; tot dan rood.
        await opslag.zet("wachtrij", { ...volgende, status: createsRegistration(volgende) ? "beoordeling" : "fout", fout: (e as Error).message,
          serverRejected: true, caseId: undefined, caseStatus: undefined });
      }
      await tel();
    }
    after = queueSignature(await opslag.alle<Actie>("wachtrij"));
    });
  } finally {
    bezig = false;
    await tel();
  }
  if (before !== after) announceQueueChange(true);
  // #161 (D164): eigen centrale zaken laten bevestigen en afgehandelde opruimen (alleen met verbinding).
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
  clearInterval(opnieuw);
  opnieuw = window.setInterval(() => (status.wacht > 0 ? void verwerk() : void peil()), 10_000);
  void tel().then(peil);
  void vasteOpslag();
}

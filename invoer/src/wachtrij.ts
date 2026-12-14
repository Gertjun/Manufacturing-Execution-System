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
}

export interface Status {
  verbonden: boolean;
  wacht: number;
  /** Geweigerd of lokaal tegengehouden, zonder bevestigde centrale zaak: aandacht nodig. */
  fout: number;
  /** #161 (D164): centraal bevestigd ter beoordeling; verdwijnt hier zodra de zaak is afgehandeld. */
  beoordeling: number;
  inloggenNodig: boolean;
}

let status: Status = { verbonden: navigator.onLine, wacht: 0, fout: 0, beoordeling: 0, inloggenNodig: false };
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

/** #161 (D164): de server heeft een eigen centrale zaak voor exact deze geweigerde actie bevestigd. */
export function hasConfirmedCase(a: Actie): boolean {
  return a.status !== "wacht" && typeof a.caseId === "string" && a.caseId.length > 0;
}

async function tel() {
  const acties = await opslag.alle<Actie>("wachtrij");
  const confirmed = acties.filter(hasConfirmedCase).length;
  meld({ wacht: acties.filter((a) => a.status === "wacht").length,
    fout: acties.filter((a) => a.status !== "wacht").length - confirmed, beoordeling: confirmed });
}

// #161 (D164): verwerken en opruimen nooit tegelijk, ook niet over tabbladen heen (Web Locks waar beschikbaar).
async function withQueueLock<T>(fn: () => Promise<T>): Promise<T> {
  const locks = (globalThis.navigator as (Navigator & { locks?: LockManager }) | undefined)?.locks;
  return locks?.request ? locks.request("batchgui-wachtrij", fn) as Promise<T> : fn();
}

// #161 (D164): andere tabbladen horen dat de wachtrij veranderde en tonen dan de actuele stand.
const queueChannel = typeof BroadcastChannel !== "undefined" ? new BroadcastChannel("batchgui-wachtrij") : null;
(queueChannel as unknown as { unref?: () => void } | null)?.unref?.();
const queueListeners = new Set<() => void>();
if (queueChannel) queueChannel.onmessage = () => { void tel(); queueListeners.forEach((fn) => fn()); };
export function onQueueChanged(fn: () => void): () => void {
  queueListeners.add(fn);
  return () => { queueListeners.delete(fn); };
}
function announceQueueChange(includeThisTab: boolean) {
  queueChannel?.postMessage("changed");
  if (includeThisTab) queueListeners.forEach((fn) => fn());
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

interface CaseState { path: string; request_key: string; case_id: string; status: string }
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const sameAction = (x: Actie, y: Actie) => x.userId === y.userId && x.operatorId === y.operatorId && x.pad === y.pad &&
  x.aangemaakt === y.aangemaakt && x.requestKey === y.requestKey && JSON.stringify(x.body ?? null) === JSON.stringify(y.body ?? null);

/**
 * #161 (D164, keuze A voor alle wachtrijpaden): vraag de server per eigen, geweigerde actie of er een eigen centrale
 * zaak voor exact dat verzoek bestaat. Open: de regel wordt "ter beoordeling" (rustig). Afgewezen of afgehandeld:
 * de regel verdwijnt, maar pas als er geen latere actie van dezelfde registratie meer wacht. Alles is gebonden aan
 * het token waarmee de vraag is gesteld; bij een andere sessie, een gewijzigde regel of geen antwoord blijft alles staan.
 * Geeft terug of er iets veranderde.
 */
export async function reconcileInputCases(options: { announceThisTab?: boolean } = {}): Promise<boolean> {
  const token = sessie.token;
  const identity = sessie.inhoud();
  if (!token || !sessie.geldig() || !identity || identity.gedeeld || !identity.operatorId) return false;
  const own = (await opslag.alle<Actie>("wachtrij")).filter((a) => a.status !== "wacht" && a.volgnr !== undefined &&
    a.userId === identity.sub && a.operatorId === identity.operatorId).slice(0, 100);
  if (!own.length) return false;
  const keyed = await Promise.all(own.map(async (a) => ({ action: a, key: await requestKey(a) })));
  let answer: CaseState[];
  try {
    answer = await stuur<CaseState[]>("POST", "/conflicten/offline-invoer/status",
      { requests: keyed.map(({ action, key }) => ({ path: action.pad, request_key: key })) }, { authorization: `Bearer ${token}` });
  } catch {
    return false;
  }
  if (!Array.isArray(answer) || sessie.token !== token) return false;
  let changed = false;
  await withQueueLock(async () => {
    for (const { action, key } of keyed) {
      const match = answer.find((c) => c && c.path === action.pad && c.request_key === key && typeof c.case_id === "string" && UUID.test(c.case_id));
      if (!match) continue;
      const outcome = await opslag.updateQueueEntry<Actie>(action.volgnr!, (current, queue) => {
        if (sessie.token !== token || !current || current.status === "wacht" || !sameAction(current, action)) return null;
        if (match.status === "open") return current.caseId === match.case_id ? null : { ...current, caseId: match.case_id };
        const dependentWaiting = !!current.registratieId && queue.some((o) => o.status === "wacht" &&
          (o.volgnr ?? 0) > (current.volgnr ?? 0) && o.registratieId === current.registratieId && o.userId === current.userId);
        if (dependentWaiting) return current.caseId === match.case_id ? null : { ...current, caseId: match.case_id };
        return "delete";
      });
      if (outcome !== "unchanged") changed = true;
    }
  });
  if (changed) {
    await tel();
    announceQueueChange(options.announceThisTab ?? false);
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

export function refusedStart(queue: Actie[], registrationId: string): Actie | undefined {
  return queue.find(action => action.registratieId === registrationId && action.pad === "/registraties" &&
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

export async function verwijder(volgnr: number) {
  const actie = await opslag.haal<Actie>("wachtrij", volgnr);
  if (!actie || actie.status !== "fout" || hasConfirmedCase(actie) || actie.pad === "/registraties" || !actie.userId || actie.userId !== sessie.inhoud()?.sub || actie.operatorId !== sessie.inhoud()?.operatorId || actie.fout?.startsWith("Persoonlijke herkomst")) return;
  await opslag.weg("wachtrij", volgnr);
  await tel();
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
          await opslag.zet("wachtrij", { ...a, body: zonderGeheim(a.body), status: "beoordeling", caseId: undefined, fout: "Niet toegestane offline handeling; oorspronkelijke niet-geheime gegevens bewaard voor gecontroleerde beoordeling" });
          a.status = "beoordeling";
        }
      }
      const identiteit = sessie.inhoud();
      if (!sessie.geldig() || !identiteit || identiteit.gedeeld) { meld({ inloggenNodig: true }); break; }
      const volgende = alle.find((a) => a.status === "wacht");
      if (!volgende) break;
      // Onzekere herkomst of andere persoon: niets versturen of heretiketteren.
      if (!volgende.userId || volgende.userId !== identiteit.sub || volgende.operatorId !== identiteit.operatorId) {
        await opslag.zet("wachtrij", { ...volgende, status: "beoordeling", caseId: undefined, fout: "Persoonlijke herkomst niet bevestigd; bewaard voor gecontroleerde beoordeling" });
        await tel();
        continue;
      }
      // A refused start must not release dependent measurements or completion to the server.
      const blockedStart = alle.find(a => a.registratieId && a.registratieId === volgende.registratieId &&
        a.pad === "/registraties" && a.status !== "wacht" &&
        (a.volgnr ?? 0) < (volgende.volgnr ?? 0) &&
        a.userId === volgende.userId && a.operatorId === volgende.operatorId);
      if (blockedStart) {
        await opslag.zet("wachtrij", { ...volgende, status: "beoordeling", caseId: undefined,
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
        await opslag.zet("wachtrij", { ...volgende, status: "beoordeling", caseId: undefined,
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
        await opslag.zet("wachtrij", { ...volgende, status: volgende.pad === "/registraties" ? "beoordeling" : "fout", fout: (e as Error).message,
          serverRejected: true, caseId: undefined });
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
  if (status.verbonden && !status.inloggenNodig) await reconcileInputCases({ announceThisTab: true }).catch(() => false);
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

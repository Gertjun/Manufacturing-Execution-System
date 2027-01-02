import { opslag } from "./opslag";
import { assertScreenOwner, sessie } from "./sessie";

export class ApiFout extends Error {
  /** `data`: het volledige antwoord van de server bij de fout. */
  constructor(public status: number, bericht: string, public data?: unknown) {
    super(bericht);
  }
}

/** Geen antwoord van de server (netwerk weg of server uit). */
export class GeenVerbinding extends Error {
  constructor() {
    super("Geen verbinding met de server");
  }
}

/** #173 (D174): wel een antwoord, maar niet te lezen; of de server iets aannam, is onzeker. Telt als geen verbinding. */
export class OnzekereUitkomst extends GeenVerbinding {
  constructor(public status: number) {
    super();
    this.message = "Onleesbaar antwoord van de server; de uitkomst is onzeker";
  }
}

/**
 * #168 (D175): ophalen heeft altijd een tijdslimiet. Hangt de server, dan telt dat als geen verbinding en valt het scherm terug
 * op de laatst bekende stand. Na een overschrijding is de limiet kort, zodat een scherm met meer vragen niet telkens weer
 * volledig wacht; het eerste antwoord zet de gewone limiet terug. Opslaan houdt zijn eigen limiet (wachtrij).
 */
const READ_TIMEOUT_MS = 10_000, READ_TIMEOUT_AFTER_HANG_MS = 2_000;
let readTimeouts = { normal: READ_TIMEOUT_MS, afterHang: READ_TIMEOUT_AFTER_HANG_MS };
let serverHangs = false;
/** Alleen voor tests. */
export function setReadTimeouts(normal = READ_TIMEOUT_MS, afterHang = READ_TIMEOUT_AFTER_HANG_MS) { readTimeouts = { normal, afterHang }; serverHangs = false; }

export async function stuur<T>(methode: string, pad: string, body?: unknown, extra?: Record<string, string>, signal?: AbortSignal): Promise<T> {
  // G-H1-B1-04 (D177): rechtstreeks opslaan hoort bij wie dit scherm opende. Wie zelf een aanmelding meegeeft, toetst die al.
  if (methode !== "GET" && !extra?.authorization) assertScreenOwner();
  return methode !== "GET" || signal ? request<T>(methode, pad, body, extra, signal) : readWithin<T>(pad, readTimeouts.normal, extra);
}

/** Ophalen met een eigen limiet; na een overschrijding geldt voor alle volgende vragen de korte limiet. */
export async function readWithin<T>(pad: string, limitMs: number, extra?: Record<string, string>): Promise<T> {
  const controller = new AbortController();
  const timer = setTimeout(() => { serverHangs = true; controller.abort(); }, serverHangs ? Math.min(limitMs, readTimeouts.afterHang) : limitMs);
  try {
    const answer = await request<T>("GET", pad, undefined, extra, controller.signal);
    serverHangs = false;
    return answer;
  } catch (e) {
    // Ook een weigering is een antwoord.
    if (!(e instanceof GeenVerbinding)) serverHangs = false;
    throw e;
  } finally { clearTimeout(timer); }
}

async function request<T>(methode: string, pad: string, body?: unknown, extra?: Record<string, string>, signal?: AbortSignal): Promise<T> {
  const headers: Record<string, string> = { ...extra };
  if (body !== undefined) headers["content-type"] = "application/json";
  if (sessie.token && !headers.authorization) headers.authorization = `Bearer ${sessie.token}`;
  let r: Response;
  try {
    r = await fetch(pad, { method: methode, headers, body: body === undefined ? undefined : JSON.stringify(body), signal });
  } catch {
    throw new GeenVerbinding();
  }
  // Een antwoord dat halverwege stokt of wordt afgebroken, geldt als geen verbinding (onzekere uitkomst, regel blijft staan).
  let tekst: string;
  try { tekst = await r.text(); } catch { throw new GeenVerbinding(); }
  // #173 (D174): de server antwoordt altijd met leesbare inhoud. Een antwoord dat niet te lezen is (bijvoorbeeld een
  // pagina van een tussenstation), zegt niet of de server de invoer aannam: een onzekere uitkomst, nooit een weigering.
  // De wachtrij behandelt dat als geen verbinding: de regel blijft wachten en gaat later met dezelfde sleutel opnieuw,
  // die de server maar één keer aanneemt.
  let data: unknown;
  try { data = tekst ? JSON.parse(tekst) : null; } catch { throw new OnzekereUitkomst(r.status); }
  // G-170-B1 V02: een fout van de server heeft altijd de vaste vorm { fout: "..." }. Een andere vorm, of 502, 503 of 504
  // (tussenstation, of een server die niet bij de database kan), zegt niet of de invoer is aangenomen: ook onzeker.
  const fout = (data as { fout?: unknown } | null)?.fout;
  if (!r.ok && (r.status === 502 || r.status === 503 || r.status === 504 || typeof fout !== "string")) throw new OnzekereUitkomst(r.status);
  if (!r.ok) throw new ApiFout(r.status, fout as string, data);
  return data as T;
}

/**
 * GET met terugval op de laatst bekende versie. `vers` geeft aan of het
 * antwoord nu van de server kwam.
 */
let cacheToken: string | null = null;
/** Met het moment van opvragen, om een bewaarde lijst met het werkpakket te kunnen vergelijken (G-H1-B2-01, D178). */
const persoonlijkeCache = new Map<string, { data: unknown; requestedAt: number }>();
export function wisPersoonlijkeCache() { persoonlijkeCache.clear(); cacheToken = null; }

/**
 * Bevinding 41 (D204): de werklijsten blijven ook na verversen zonder verbinding staan. Alleen lijsten met werk, alleen voor dezelfde
 * aanmelding, hoogstens zo lang als het werkpakket geldt (12 uur), en gewist bij afmelden.
 */
const WORK_LISTS_KEY = "work-lists:v1", WORK_LISTS_MAX_MS = 12 * 3600_000;
const isWorkList = (path: string) => /^\/(werkvoorraad|stilstand$|keuringen|planning\/vandaag)/.test(path);
interface StoredWorkLists { token: string; lists: [string, { data: unknown; requestedAt: number }][] }
let restoredFor: string | null = null, restoring: Promise<void> = Promise.resolve();
function restoreWorkLists(token: string | null): Promise<void> {
  if (!token || restoredFor === token) return restoring;
  restoredFor = token;
  return restoring = (async () => {
    const stored = await opslag.haal<StoredWorkLists>("cache", WORK_LISTS_KEY).catch(() => undefined);
    if (!stored || stored.token !== token || token !== sessie.token || cacheToken !== token) return;
    for (const [path, row] of stored.lists) if (Date.now() - row.requestedAt < WORK_LISTS_MAX_MS && !persoonlijkeCache.has(path)) persoonlijkeCache.set(path, row);
  })();
}
function storeWorkLists(token: string) {
  const lists = [...persoonlijkeCache].filter(([path]) => isWorkList(path));
  return opslag.zet("cache", { token, lists } satisfies StoredWorkLists, WORK_LISTS_KEY).catch(() => {});
}
export async function clearWorkLists() { restoredFor = null; await opslag.weg("cache", WORK_LISTS_KEY).catch(() => {}); }

export async function haal<T>(pad: string): Promise<{ data: T; vers: boolean; requestedAt: number }> {
  const requestedAt = Date.now();
  const token = sessie.token;
  const identiteit = sessie.inhoud();
  // Alleen de openbare pc-lijst mag zonder persoonlijke sessie worden bewaard.
  // Persoonlijke GET-cache uitsluitend in geheugen, gekoppeld aan exact token.
  const openbaar = pad === "/config/pcs";
  if (cacheToken !== token) { persoonlijkeCache.clear(); cacheToken = token; }
  if (!openbaar && isWorkList(pad)) await restoreWorkLists(token);
  try {
    const data = await stuur<T>("GET", pad);
    if (token !== sessie.token) throw new ApiFout(409,"Sessie gewijzigd");
    if (openbaar) opslag.zet("cache", data, "public:v2:"+pad).catch(() => {});
    else if (identiteit && sessie.geldig()) {
      persoonlijkeCache.set(pad, { data: structuredClone(data), requestedAt });
      if (token && isWorkList(pad)) void storeWorkLists(token);
    }
    return { data, vers: true, requestedAt };
  } catch (e) {
    if (!(e instanceof GeenVerbinding)) {
      persoonlijkeCache.delete(pad);
      throw e;
    }
    if (token !== sessie.token) throw new ApiFout(409,"Sessie gewijzigd");
    const own = !openbaar && identiteit && sessie.geldig() && cacheToken === token ? persoonlijkeCache.get(pad) : undefined;
    const bewaard = openbaar ? await opslag.haal<T>("cache","public:v2:"+pad) : own?.data as T | undefined;
    if (bewaard === undefined || token !== sessie.token) throw e;
    return { data: structuredClone(bewaard), vers: false, requestedAt: own?.requestedAt ?? 0 };
  }
}

export const nieuwId = (): string =>
  crypto.randomUUID?.() ??
  "10000000-1000-4000-8000-100000000000".replace(/[018]/g, (c) =>
    (Number(c) ^ (crypto.getRandomValues(new Uint8Array(1))[0] & (15 >> (Number(c) / 4)))).toString(16),
  );

import { opslag } from "./opslag";
import { sessie } from "./sessie";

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

export async function stuur<T>(methode: string, pad: string, body?: unknown, extra?: Record<string, string>, signal?: AbortSignal): Promise<T> {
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
const persoonlijkeCache = new Map<string, unknown>();
export function wisPersoonlijkeCache() { persoonlijkeCache.clear(); cacheToken = null; }

export async function haal<T>(pad: string): Promise<{ data: T; vers: boolean }> {
  const token = sessie.token;
  const identiteit = sessie.inhoud();
  // Alleen de openbare pc-lijst mag zonder persoonlijke sessie worden bewaard.
  // Persoonlijke GET-cache uitsluitend in geheugen, gekoppeld aan exact token.
  const openbaar = pad === "/config/pcs";
  if (cacheToken !== token) { persoonlijkeCache.clear(); cacheToken = token; }
  try {
    const data = await stuur<T>("GET", pad);
    if (token !== sessie.token) throw new ApiFout(409,"Sessie gewijzigd");
    if (openbaar) opslag.zet("cache", data, "public:v2:"+pad).catch(() => {});
    else if (identiteit && sessie.geldig()) persoonlijkeCache.set(pad, structuredClone(data));
    return { data, vers: true };
  } catch (e) {
    if (!(e instanceof GeenVerbinding)) {
      persoonlijkeCache.delete(pad);
      throw e;
    }
    if (token !== sessie.token) throw new ApiFout(409,"Sessie gewijzigd");
    const bewaard = openbaar ? await opslag.haal<T>("cache","public:v2:"+pad)
      : identiteit && sessie.geldig() && cacheToken === token ? persoonlijkeCache.get(pad) as T | undefined : undefined;
    if (bewaard === undefined || token !== sessie.token) throw e;
    return { data: structuredClone(bewaard), vers: false };
  }
}

export const nieuwId = (): string =>
  crypto.randomUUID?.() ??
  "10000000-1000-4000-8000-100000000000".replace(/[018]/g, (c) =>
    (Number(c) ^ (crypto.getRandomValues(new Uint8Array(1))[0] & (15 >> (Number(c) / 4)))).toString(16),
  );

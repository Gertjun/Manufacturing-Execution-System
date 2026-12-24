import { GeenVerbinding, readWithin } from "./api";
import { sessie } from "./sessie";
import { bewaardeRechten } from "./werkpakket";

interface Projectie { global: string[]; products: { permission: string; product: string }[]; personal: boolean; linkedPerson: boolean }
let projectie: Projectie | null = null;
let tokenVanProjectie: string | null = null;
let generatie = 0;
let online = false;
// #168 (D175): het scherm opent pas na deze vraag; hangt de server, dan geldt na deze tijd de laatst bekende stand.
const RIGHTS_TIMEOUT_MS = 5000;

// Alleen in geheugen, uitsluitend voor hetzelfde token. Offline is dit een
// UI-hulpmiddel, nooit bewijs voor de server of een bevestigde beslissing.
export function rechten(): Projectie | null {
  return sessie.geldig() && tokenVanProjectie === sessie.token ? projectie : null;
}
export const heeftRecht = (...codes: string[]) => codes.some(c => rechten()?.global.includes(c));
export const heeftProductRecht = (product: string | null | undefined, ...codes: string[]) =>
  heeftRecht(...codes) || !!product && !!rechten()?.products.some(p => p.product === product && codes.includes(p.permission));
export const magInvoer = () => !!rechten()?.personal && !!rechten()?.linkedPerson &&
  heeftRecht("execution.read","inspection.read","engineering.execution.read","analysis.execution.read") &&
  ["execution.start","execution.record","execution.complete","execution.correct","inspection.start","inspection.record","inspection.decide"].some(c =>
    heeftRecht(c) || rechten()?.products.some(p => p.permission === c));
export const rechtenOnline = () => online && !!rechten();
let inFlight: { token: string | null; done: Promise<boolean> } | null = null;
export function vernieuwRechten(): Promise<boolean> {
  const mine = { token: sessie.token, done: fetchRights() };
  inFlight = mine;
  return mine.done.finally(() => { if (inFlight === mine) inFlight = null; });
}
/**
 * G-H1-B2-02 (D178): vóór een bevestigde handeling. Zijn de bevoegdheden van een nieuwe aanmelding nog onderweg, dan daarop wachten in
 * plaats van te weigeren. Komt er geen antwoord, dan volgt de gewone toets met zijn eigen melding.
 */
export async function ensureRights(): Promise<void> {
  if (rechten() || !sessie.geldig()) return;
  await (inFlight?.token === sessie.token ? inFlight.done : vernieuwRechten()).catch(() => false);
}
async function fetchRights(): Promise<boolean> {
  if (typeof window !== "undefined") window.dispatchEvent(new Event("genealogy-invalidated"));
  const token = sessie.token;
  const g = ++generatie;
  online = false;
  if (!token || token !== tokenVanProjectie) { projectie = null; tokenVanProjectie = null; }
  if (!token) return false;
  try {
    const r = await readWithin<Projectie>("/auth/permissions", RIGHTS_TIMEOUT_MS, {authorization:"Bearer "+token});
    if (g !== generatie || token !== sessie.token) return false;
    projectie = r; tokenVanProjectie = token; online = true;
    return true;
  } catch(e) {
    if (g !== generatie || token !== sessie.token) return false;
    if (e instanceof GeenVerbinding) {
      if (rechten()) return true;
      // #122 (D129/P12): na herladen zonder verbinding de bewaarde bevoegdheden uit het werkpakket (zelfde token, binnen geldigheid).
      const bewaard = await bewaardeRechten(token);
      if (bewaard && g === generatie && token === sessie.token) { projectie = bewaard; tokenVanProjectie = token; return true; }
      return false;
    }
    projectie = null; tokenVanProjectie = null;
    throw e;
  }
}

// Wat deze pc onthoudt: zijn eigen naam en het token van de ingelogde gebruiker.
import type { Rol } from "./types";
import { neemPortaloverdracht, wisPortaloverdracht } from "../../gedeeld/portaloverdracht";

const PC = "invoer.pc";
const TOKEN = "invoer.token";
const NAAM = "invoer.operatornaam";
const PORTAAL_TOKEN = "portaal.token";

interface TokenInhoud {
  sub: string;
  naam: string;
  rol: Rol;
  pcId?: string;
  operatorId?: string;
  gedeeld?: boolean;    // het oude gedeelde operatoraccount: kiest een naam (D53)
  exp: number;
}

function lees(sleutel: string): string | null {
  try {
    return localStorage.getItem(sleutel);
  } catch {
    return null;
  }
}
function schrijf(sleutel: string, waarde: string | null) {
  try {
    if (waarde === null) localStorage.removeItem(sleutel);
    else localStorage.setItem(sleutel, waarde);
  } catch {
    /* opslag niet beschikbaar: alleen deze sessie */
  }
}

/** #166 (D175): een ander tabblad van deze pc heeft een andere aanmelding opgeslagen (alleen een geldige; niet bij afmelden). */
export function onLoginElsewhere(fn: () => void): () => void {
  const listener = (e: StorageEvent) => { if (e.key === TOKEN && e.newValue && e.newValue !== e.oldValue && sessie.geldig()) fn(); };
  window.addEventListener("storage", listener);
  return () => window.removeEventListener("storage", listener);
}

// G-H1-B1-04 (D177): voor wie dit scherm is getekend. Meldt iemand anders zich op deze pc aan (ander tabblad), dan mag wat hier
// nog openstaat niet op diens naam worden opgeslagen.
let screenOwner: string | null = null;
const contentOf = (t: string | null | undefined): TokenInhoud | null => {
  if (!t) return null;
  try { return JSON.parse(decodeURIComponent(escape(atob(t.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))))); } catch { return null; }
};
const personOf = (t: string | null | undefined) => { const i = contentOf(t); return i?.sub ? `${i.sub}:${i.operatorId ?? ""}` : null; };
export const currentPerson = () => personOf(sessie.token);
/**
 * G-H1-B2-02 (D178): werkt nu nog dezelfde persoon als bij deze aanmelding? Opnieuw inloggen geeft een nieuw token; een handeling
 * die iemand heeft bevestigd, gaat dan gewoon door, op de aanmelding van nu.
 */
export const isSamePerson = (token: string | null | undefined) => sessie.geldig() && personOf(token) !== null && personOf(token) === currentPerson();
/** Uitgelogd of aanmelding verlopen is iets anders dan "iemand anders ingelogd" (G-H1-B7-07, D183). */
const nobodyLoggedIn = () => currentPerson() === null || !sessie.geldig();
/** Wat op het scherm staat, mag niet op naam van wie er nu is ingelogd worden opgeslagen. */
export const otherPersonMessage = () => nobodyLoggedIn()
  ? "Je bent op deze pc niet meer ingelogd. Wat hier nog staat, is niet opgeslagen. Schrijf je waarden op en log opnieuw in."
  : "Op deze pc is intussen iemand anders ingelogd. Wat hier nog staat, is niet opgeslagen. Schrijf je waarden op en open dit scherm opnieuw, of log eerst zelf weer in.";
/** Het scherm hoort vanaf nu bij wie er is ingelogd (route); `null` voor schermen zonder persoon (inloggen, pc kiezen, hulp). */
export function claimScreen(forPerson = true) { screenOwner = forPerson ? currentPerson() : null; }
export const screenBelongsToOther = () => screenOwner !== null && screenOwner !== currentPerson();
export function assertScreenOwner() { if (screenBelongsToOther()) throw new Error(otherPersonMessage()); }
/** Voor vensters: wie er bij het openen achter dit scherm zat. */
export const screenPerson = () => screenOwner ?? currentPerson();
export const isCurrentPerson = (person: string | null) => person === currentPerson();
/** Een bevestigde handeling die nog niet was verstuurd en daarom stopt. Niet gebruiken als het verzoek al weg is. */
export const notRecordedMessage = () => nobodyLoggedIn()
  ? "Je bent op deze pc niet meer ingelogd. De handeling is niet vastgelegd. Log opnieuw in en doe haar dan opnieuw."
  : "Op deze pc is intussen iemand anders ingelogd. De handeling van wie hiervoor was ingelogd, is niet vastgelegd.";
/**
 * G-H1-B6-03 (D182): een handeling hoort bij wie haar bevestigde. Leg de aanmelding vast vóór het eerste wachten en toets hier
 * direct vóór het versturen; anders gaat zij op naam van wie intussen inlogde. Opnieuw inloggen als dezelfde persoon mag.
 */
export function assertStillPerson(token: string | null | undefined) { if (personOf(token) !== currentPerson()) throw new Error(notRecordedMessage()); }

export const sessie = {
  get pc() {
    return lees(PC);
  },
  set pc(naam: string | null) {
    schrijf(PC, naam);
  },
  get token() {
    return lees(TOKEN);
  },
  set token(t: string | null) {
    if (this.token !== t && typeof window !== "undefined") window.dispatchEvent(new Event("genealogy-invalidated"));
    schrijf(TOKEN, t);
  },
  get operatornaam() {
    return lees(NAAM);
  },
  set operatornaam(n: string | null) {
    schrijf(NAAM, n);
  },

  inhoud(): TokenInhoud | null {
    return contentOf(this.token);
  },

  /** Geldig token, met een kwartier marge. */
  geldig(): boolean {
    const i = this.inhoud();
    return !!i && !i.gedeeld && i.exp * 1000 > Date.now() + 15 * 60 * 1000;
  },

  get rol(): Rol | null {
    return this.inhoud()?.rol ?? null;
  },

  heeftNaam(): boolean {
    return !!this.inhoud()?.operatorId;
  },

  /** Wis uitsluitend de invoersessie, nooit de registraties of wachtrij. */
  wisInvoersessie() {
    this.token = null;
    this.operatornaam = null;
  },
  actueelPortaalToken(): string | null { return lees(PORTAAL_TOKEN); },
  /** Afmelden geldt voor de hele app (D54). */
  afmelden() {
    this.wisInvoersessie();
    wisPortaloverdracht();
    schrijf(PORTAAL_TOKEN, null);
  },

  /** Eenmalige expliciete keuze, aan het actuele portaal-JWT gebonden. */
  portaalToken(): string | null {
    const t = this.actueelPortaalToken();
    const gekozen = neemPortaloverdracht(t);
    if (!t || !gekozen) return null;
    try {
      const i = JSON.parse(decodeURIComponent(escape(atob(t.split(".")[1].replace(/-/g, "+").replace(/_/g, "/")))));
      if (i.gedeeld || !Number.isFinite(i.exp) || i.exp * 1000 <= Date.now() + 15 * 60 * 1000) return null;
      return t;
    } catch { return null; }
  },
};

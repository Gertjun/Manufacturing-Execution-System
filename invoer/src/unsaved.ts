import { currentPerson, isCurrentPerson } from "./sessie";
import { vastHouden } from "./ui";

/** Staat er iets op het scherm dat de medewerker nog niet heeft opgeslagen? Dan ververst niets vanzelf (#166, D175, D177). */
export function unsavedWork(): boolean {
  if (document.querySelector("dialog[open]")) return true;
  return [...document.querySelectorAll<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>("#scherm input, #scherm textarea, #scherm select")].some((i) => {
    // Een keuzelijst telt als werk zodra de keuze afwijkt van waarmee het scherm haar tekende (G-H1-B1-06).
    if (i instanceof HTMLSelectElement) return i.selectedIndex !== Math.max(0, [...i.options].findIndex((o) => o.defaultSelected));
    // Wat het scherm zelf al had ingevuld (het nummer bij Zoeken), is geen werk van de medewerker (G-H1-B5-03, D181).
    return i instanceof HTMLInputElement && i.type === "checkbox" ? i.checked : i.value.trim() !== i.defaultValue.trim();
  });
}

/**
 * G-H1-B4-04 (D180): vastleggen vóór het wachten op de server, vragen vóór het opnieuw tekenen. Is de medewerker intussen naar een
 * ander scherm, dan mag de uitkomst daar niet overheen. Is hetzelfde scherm door opnieuw inloggen vernieuwd, dan mag het alleen
 * als er niets is getypt. Altijd alleen voor dezelfde persoon: wat de eerste had getypt, blijft staan om op te schrijven (G-H1-B5-07, D181).
 * Leg vast vóór het eerste wachten, ook als er daarna nog een venster komt (G-H1-B5-02, D181).
 */
export function keepScreen(): () => boolean {
  const current = vastHouden(), hash = location.hash, person = currentPerson();
  return () => location.hash === hash && isCurrentPerson(person) && (current() || !unsavedWork());
}

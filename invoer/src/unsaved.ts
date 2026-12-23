import { currentPerson, isCurrentPerson } from "./sessie";
import { vastHouden } from "./ui";

/** Staat er iets op het scherm dat de medewerker nog niet heeft opgeslagen? Dan ververst niets vanzelf (#166, D175, D177). */
export function unsavedWork(): boolean {
  if (document.querySelector("dialog[open]")) return true;
  return [...document.querySelectorAll<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>("#scherm input, #scherm textarea, #scherm select")].some((i) => {
    // Een keuzelijst telt als werk zodra de keuze afwijkt van waarmee het scherm haar tekende (G-H1-B1-06).
    if (i instanceof HTMLSelectElement) return i.selectedIndex !== Math.max(0, [...i.options].findIndex((o) => o.defaultSelected));
    return i instanceof HTMLInputElement && i.type === "checkbox" ? i.checked : i.value.trim() !== "";
  });
}

/**
 * G-H1-B4-04 (D180): vastleggen vóór het wachten op de server, vragen vóór het opnieuw tekenen. Is de medewerker intussen naar een
 * ander scherm, dan mag de uitkomst daar niet overheen. Is hetzelfde scherm door opnieuw inloggen vernieuwd, dan mag het alleen
 * voor dezelfde persoon en als er niets is getypt.
 */
export function keepScreen(): () => boolean {
  const current = vastHouden(), hash = location.hash, person = currentPerson();
  return () => location.hash === hash && (current() || isCurrentPerson(person) && !unsavedWork());
}

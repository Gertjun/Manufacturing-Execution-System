// Bevinding 120 (D195): korte uitleg van begrippen, op de schermen waar je ze tegenkomt. Eén lijst voor de portalen en
// het invoerscherm; zit in het pakket, dus werkt ook zonder verbinding. Geen vervanging voor waarschuwingen of instructies.
import { h, setAfterShow } from "./ui";

/** Eén omschrijving per begrip: wat het is en waarvoor je het gebruikt. */
export const TERMS = {
  "Middel": "Een vaste plek in de productie, bijvoorbeeld Menger 3. Recepten en planning gebruiken het middel; het blijft bestaan als de machine wordt vervangen.",
  "Machine": "Het echte apparaat met een eigen nummer dat nu op die plek staat. Vervang je het apparaat, dan koppel je het oude los en het nieuwe vast. Zo weet je later welk apparaat er toen stond.",
  "Middelklasse": "Een soort middel, bijvoorbeeld Menger. Een recept vraagt om een klasse; de planner of operator kiest het middel zelf.",
  "Technische status": "Of een middel volgens de technische dienst gebruikt mag worden. Onbekend telt als niet beschikbaar. Het is iets anders dan stilstand.",
  "Stilstand": "Een middel of stap die op dit moment niet draait, met de oorzaak en het begin.",
  "Capaciteit": "Hoeveel een middel of stap aankan. Bij het plannen is het een hulpmiddel; het houdt werk niet tegen.",
  "Master Recipe": "Het recept voor een product: stappen, grondstoffen, instellingen en grenzen. Na de vrijgave verandert het niet meer; een wijziging is een nieuwe revisie.",
  "Control Recipe": "Het recept van één batch, gemaakt bij de werkuitgifte. Een later gewijzigd Master Recipe verandert deze batch niet.",
  "Revisie": "Een genummerde uitgave van een recept. Oude revisies blijven bewaard.",
  "Procesgrens": "De waarde moet hierbinnen blijven. Erbuiten is een afwijking die beoordeeld wordt.",
  "Bedieningstolerantie": "De speling rond de ingestelde waarde. Erbuiten is een waarschuwing.",
  "Specificatiegrens": "De eis aan het product zelf. Kwaliteit gebruikt die bij de beoordeling.",
  "Regelgrens": "Een grens die uit eerdere metingen is berekend. Hij laat zien of het proces zich anders gedraagt dan gewoon; het is geen producteis.",
  "Lotnorm": "Hoeveel batches volgens het recept samen één lot worden. Afwijken kan, met een reden.",
  "Productieorder": "De opdracht om een hoeveelheid van een product te maken. Daaronder vallen de batches en lots.",
  "Lot": "De batches die samen verder gaan. Indelen kan tot het lot is gevormd.",
  "Werkuitgifte": "Het moment waarop de ploegleider een geplande batch uitgeeft. Dan ontstaat het batchnummer. Uitgeven is nog niet starten en ook geen vrijgave door Kwaliteit.",
  "Bezetting": "Welke middelen en personen voor een batch zijn gekozen.",
  "Vrijgave door Kwaliteit": "Het besluit dat een batch of lot verder mag. Meten en besluiten zijn twee aparte handelingen.",
  "Herbewerken": "Een batch of lot doet een stap en alles daarna opnieuw. De eerste registraties blijven bewaard.",
  "Afwijking": "Een meting buiten de grens of de tolerantie die toen gold.",
  "Vasthouden": "De ploegleider zet een batch stil. Een stap die loopt mag je afronden; een nieuwe stap start pas na opheffen.",
  "Doel en grenzen": "Het doel is de waarde die je instelt. Tussen de twee grenzen is de meting goed; daarbuiten is het een afwijking.",
  "Binnen grenzen": "De meting is goed.",
  "Buiten tolerantie": "De meting ligt te ver van de instelling, maar nog binnen de grens. Kijk of je goed hebt afgelezen en of de instelling klopt.",
  "Buiten grens": "De meting is een afwijking. Je kunt haar opslaan; de ploegleider en Kwaliteit krijgen dan een melding.",
  "Opslaan": "Bewaart wat je hebt ingevuld. Je kunt tussendoor opslaan en later verdergaan.",
  "Stap afronden": "Sluit deze stap af. Dat kan zodra alles onder Nog te doen is ingevuld en opgeslagen.",
  "Bezig": "Werk dat in deze stap is gestart en nog niet is afgerond. Jouw eigen werk staat bovenaan.",
  "Overnemen": "Een collega is gestart en jij gaat verder. Wat jij invult, komt op jouw naam.",
  "Klaar om te starten": "Werk waarvan de vorige stap klaar is. Tik op Start om te beginnen.",
  "Nog niet verstuurd": "De invoer staat veilig op deze pc en gaat vanzelf naar de server zodra er verbinding is.",
  "Geweigerd": "De server heeft de invoer niet verwerkt; de reden staat erbij. Niet wissen: opnieuw starten of laten beoordelen.",
  "Invoer om na te kijken": "Invoer die niet zomaar verwerkt kon worden. Een bevoegde collega bekijkt haar; tot die tijd telt ze niet mee.",
} as const;
type Term = keyof typeof TERMS;

let current: Term[] = [], open = false, page = "", about = "";

/**
 * Zet de uitleg voor deze pagina klaar; `toon` plaatst de knop daarna naast de titel. `text` zegt wat je hier ziet en doet
 * (115, D209), de begrippen staan eronder. Zonder allebei komt er geen knop.
 */
export function explainPage(id: string, terms: Term[] = [], text = "") {
  if (id !== page) open = false;
  page = id; current = terms; about = text;
}

setAfterShow((screen) => {
  const title = screen.querySelector("h1");
  if ((!current.length && !about) || !title) return;
  const panel = h("section", { id: "explain-panel", class: "explain-panel", hidden: !open, "aria-label": "Uitleg bij deze pagina" },
    about ? h("p", { class: "explain-about" }, about) : null,
    current.length ? h("dl", {}, current.flatMap((t) => [h("dt", {}, t), h("dd", {}, TERMS[t])])) : null);
  const button = h("button", { type: "button", class: "knop knop-klein knop-stil explain-button", "aria-expanded": String(open), "aria-controls": "explain-panel",
    onclick: () => { open = !open; panel.hidden = !open; button.setAttribute("aria-expanded", String(open)); } }, "Uitleg");
  const side = title.closest(".registration-head, [data-step-list]")?.querySelector(".kop-rechts");
  if (side) side.append(button); else title.after(button);
  (title.closest(".kop") ?? button).after(panel);
});

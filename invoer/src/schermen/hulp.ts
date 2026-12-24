// Hulp in het invoerscherm (D59): de tekst voor de eigen rol, afdrukbaar als A4. Werkt offline.
import { hulpBlad } from "../../../gedeeld/hulp";
import "../../../gedeeld/hulp.css";
import { VERSIE } from "../../../gedeeld/versie";
import { currentPerson, isCurrentPerson, sessie } from "../sessie";
import { keepScreen } from "../unsaved";
import { h, melding, toon } from "../ui";
import { stuur, GeenVerbinding } from "../api";
import { wachtwoordFormulier } from "../../../gedeeld/wachtwoord";

export function hulpScherm() {
  // Zonder inlog: de hulp voor operators (daar staat ook het inloggen in).
  const rol = sessie.geldig() ? sessie.rol : null;
  toon(
    hulpBlad(rol === "ploegleider" || rol === "kwaliteit" ? rol : "operator", VERSIE, h("div", { class: "hulp-keuze" },
      h("button", { class: "knop", type: "button", onclick: () => window.print() }, "Afdrukken"),
      h("button", { class: "knop knop-stil", type: "button", onclick: () => { location.hash = sessie.geldig() ? "#/stappen" : "#/login"; } }, "Terug"),
      sessie.geldig() ? h("a", { class: "hulp-link", href: "#/wachtwoord" }, "Wachtwoord wijzigen") : null)),
  );
}

/** Eigen wachtwoord wijzigen (#76, D61). Alleen met verbinding; de wachtrij merkt er niets van. */
export function wachtwoordWijzigen() {
  toon(
    h("h1", {}, "Wachtwoord wijzigen"),
    h("p", { class: "sub" }, "Je nieuwe wachtwoord geldt voor het invoerscherm en de portalen. Wijzigen kan alleen met verbinding."),
    wachtwoordFormulier({
      metHuidig: true, foutKlasse: "label-buiten_grens",
      opslaan: async (huidig, nieuw) => {
        const person = currentPerson(), stillOpen = keepScreen();
        // Is er intussen iemand anders ingelogd, dan blijft die ingelogd (G-H1-B5-09, D181).
        const forOther = () => {
          if (isCurrentPerson(person)) return false;
          melding("Het wijzigen van een wachtwoord hoorde bij wie hiervoor was ingelogd. Jouw wachtwoord is niet gewijzigd.", "info");
          return true;
        };
        try {
          const r = await stuur<{ token: string }>("POST", "/auth/wachtwoord", { huidig, nieuw });
          if (forOther()) return;
          sessie.token = r.token;
        } catch (e) {
          if (forOther()) return;
          const error = e instanceof GeenVerbinding ? new Error("Geen verbinding met de server. Probeer het later opnieuw.") : e as Error;
          if (stillOpen()) throw error;
          return melding(`Wachtwoord wijzigen: ${error.message}`, "fout");
        }
        melding("Je wachtwoord is opgeslagen", "ok");
        if (stillOpen()) location.hash = "#/stappen";
      },
    }),
  );
}

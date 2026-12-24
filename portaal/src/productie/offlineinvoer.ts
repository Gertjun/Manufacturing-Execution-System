import { h, toon, vastHouden, melding, vraag, laden, disclosure } from "../../../gedeeld/ui";
import { haal, stuur } from "../basis";
import { caseAction, caseSubject, type InputCaseContext } from "../../../gedeeld/input-case";

// #120.5 (D124/C4): geweigerde handelingen uit de offline wachtrij, met oorspronkelijke inhoud en herkomst.
// De beoordelaar sluit een zaak als afgewezen of buiten deze route afgehandeld; er wordt nooit iets
// automatisch verwerkt. Een eigen geweigerde invoer handelt een ander af (database).
interface Zaak { id: string; source_path: string; payload: unknown; pc: string | null; user: string | null; operator: string | null; batchnummer: string | null;
  stapcode: string | null; registered_at: string | null; received_at: string; http_status: number; reason_code: string; reason: string | null; status: string;
  context?: InputCaseContext | null; resolved_by: string | null; resolved_at: string | null; resolution_note: string | null; submitted_by?: string | null; origin_verified?: boolean | null }

const tijd = (t: string | null) => t ? new Date(t).toLocaleString("nl-NL", { timeZone: "Europe/Amsterdam" }) : "onbekend";
const REDEN: Record<string, string> = { legacy_unplanned_batch_closed: "Ongeplande batch (route gesloten)", rejected_input: "Geweigerd door de server",
  held_input_exception: "Uitzondering: middel kiezen met niet-verzonden invoer", leftover_input: "Achtergebleven invoer, doorgestuurd door een ploegleider",
  equipment_reported: "Gebruikt middel gemeld zonder verbinding" };
const STATUS: Record<string, string> = { open: "Open – beoordeling nodig", rejected: "Afgewezen", handled: "Afgehandeld" };
// D166: geen weigering maar een uitzondering van een ploegleider; alleen nakijken en sluiten.
const isException = (z: Zaak) => z.reason_code === "held_input_exception";
// #169 pakket 1 (D167): niet verstuurde invoer van een afwezige collega; telt niet vanzelf mee.
const isLeftover = (z: Zaak) => z.reason_code === "leftover_input";
// #169 pakket 3 (D172): een operator meldde na het werk welk middel hij gebruikte; de server kon het niet vanzelf vastleggen.
const isReport = (z: Zaak) => z.reason_code === "equipment_reported";
const reportOf = (z: Zaak) => (z.payload ?? {}) as { eis?: string; middel?: string; problem?: string };
// Wat de server nooit vastlegt, ook niet met akkoord (D167: geblokkeerd blijft blokkeren).
const reportFinal = (z: Zaak) => ["blocked", "unknown_equipment", "other_requirement", "enough"].includes(reportOf(z).problem ?? "");
const heldCount = (z: Zaak) => (z.payload as { held_input_count?: number } | null)?.held_input_count ?? "onbekend aantal";
const caseState = (status: string) => {
  const known = Object.prototype.hasOwnProperty.call(STATUS, status);
  const symbol = status === "open" ? "○" : status === "rejected" ? "×" : status === "handled" ? "✓" : "?";
  return h("span", { class: "case-state" + (known ? " case-state-" + status : "") },
    h("span", { "aria-hidden": "true" }, symbol), known ? STATUS[status] : "Onbekende status");
};

export async function offlineInvoer(alleen_open = true): Promise<void> {
  const actueel = vastHouden();
  toon(h("div", { class: "kop" }, h("h1", {}, "Invoer ter beoordeling")), laden());
  try {
    const zaken = await haal<Zaak[]>("/conflicten/offline-invoer?open=" + String(alleen_open));
    if (!actueel()) return;
    const afhandelen = async (z: Zaak, besluit: "rejected" | "handled") => {
      const r = await vraag(isReport(z) ? (besluit === "handled" ? "Akkoord: middel vastleggen" : "Niet akkoord")
        : besluit === "rejected" ? "Afwijzen" : isException(z) ? "Uitzondering nagekeken" : "Afgehandeld buiten deze route", [
        { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 500 },
        { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" },
      ], isReport(z) ? (besluit === "handled" ? "Akkoord" : "Niet akkoord") : besluit === "rejected" ? "Afwijzen" : "Afgehandeld");
      if (!r || !actueel()) return;
      try {
        await stuur("POST", `/conflicten/offline-invoer/${z.id}/afhandelen`, { besluit, reden: r.reden, wachtwoord: r.wachtwoord });
        melding(isReport(z) ? (besluit === "handled" ? "Middel vastgelegd als gebruikt" : "Geen akkoord vastgelegd")
          : besluit === "rejected" ? "Zaak afgewezen" : "Zaak afgehandeld", "ok");
        if (actueel()) await offlineInvoer(alleen_open);
      } catch (e) { if (actueel()) melding((e as Error).message, "fout"); }
    };
    toon(h("div", { class: "kop" }, h("div", {}, h("h1", {}, "Invoer ter beoordeling"),
        h("p", { class: "sub" }, "Handelingen van pc's die de server niet kon verwerken. Ook een weigering tijdens online werken kan hier staan. Online of offline ontstaan is bij bestaande zaken niet betrouwbaar geregistreerd. De oorspronkelijke invoer blijft bewaard; niets wordt automatisch verwerkt.")),
        h("button", { class: "knop", onclick: () => offlineInvoer(!alleen_open) }, alleen_open ? "Ook afgehandelde tonen" : "Alleen open tonen")),
      zaken.length ? h("div", {}, zaken.map(z => h("section", { class: "blok mes-kaart-uitvoering offline-zaak" },
        h("h2", {}, caseSubject(z)),
        h("p", {}, h("strong", {}, caseAction(z)), ` · ${REDEN[z.reason_code] ?? "Onbekende reden"}`),
        h("p", {}, caseState(z.status)),
        h("p", { class: "sub" }, `${z.user ?? "onbekende gebruiker"} (${z.operator ?? "onbekende naam"}) op ${z.pc ?? "onbekende pc"}`),
        ...(isException(z) ? [h("p", {}, `Vastgelegd: ${tijd(z.received_at)}`), h("p", {}, "Reden van de ploegleider: " + (z.reason ?? "geen uitleg")),
          h("p", {}, `Op deze pc staat nog ${heldCount(z)} keer invoer die niet is verstuurd. Laat nagaan wat dat was en of alles alsnog is vastgelegd. Een ander dan de ploegleider die de uitzondering maakte, sluit deze zaak.`)]
          : isReport(z) ? [h("p", {}, `Gemeld: ${reportOf(z).middel ?? "onbekend middel"} gebruikt voor ${reportOf(z).eis ?? "onbekende eis"} · tijd van de melding (volgens de pc): ${tijd(z.registered_at)} · ontvangen: ${tijd(z.received_at)}`),
            h("p", {}, "Waarom de server het niet vanzelf vastlegde: " + (z.reason ?? "geen uitleg")),
            reportFinal(z)
              ? h("p", { class: "waarschuwing" }, "Dit middel kan niet worden vastgelegd, ook niet met akkoord. Sluit de zaak met Niet akkoord en laat de stap met verbinding afmaken.")
              : h("p", {}, "Akkoord: het middel staat vast als gebruikt, op naam van de melder en met de tijd van de melding; daarna kan de stap worden afgerond. Niet akkoord: er wordt niets vastgelegd en de stap blijft open. Een ander dan de melder beslist.")]
          : isLeftover(z) ? [h("p", {}, `Ingevoerd op het apparaat: ${tijd(z.registered_at)} · doorgestuurd: ${tijd(z.received_at)}`),
            h("p", {}, `Doorgestuurd door ${z.submitted_by ?? "onbekend"}. Reden: ${z.reason ?? "geen uitleg"}`),
            // G-169-B1 V03, G-169-B2 N01 en G-169-B3 N04: de persoon komt van de pc. Bevestigd betekent alleen dat de server rond dat
            // tijdstip een inlog of sessie van die persoon op deze pc zag, zonder inlog van een ander ertussen; de inhoud blijft van de pc.
            z.origin_verified
              ? h("p", {}, "Herkomst: deze persoon was rond het tijdstip van de invoer (tijd volgens de pc) als laatste op deze pc ingelogd. De inhoud komt van de pc.")
              : h("p", { class: "waarschuwing" }, "Herkomst volgens de pc. De server kan niet bevestigen dat deze persoon rond dit tijdstip op deze pc werkte."),
            h("p", {}, "Deze invoer is nooit verstuurd en telt niet mee. Laat de collega de waarden zo nodig zelf opnieuw invoeren, of leg ze vast via de gewone correctieroute. Een ander dan wie haar doorstuurde, sluit deze zaak.")]
          : [h("p", {}, `Ingevoerd op het apparaat: ${tijd(z.registered_at)} · ontvangen: ${tijd(z.received_at)}`), h("p", {}, "Reden van de server: " + (z.reason ?? "geen uitleg"))]),
        disclosure("Oorspronkelijke invoer – technische details",
          h("p", {}, `Technische route: ${z.source_path} · HTTP ${z.http_status} · ${z.reason_code}`),
          h("pre", { class: "code" }, JSON.stringify(z.payload, null, 2))),
        z.status === "open"
          ? isReport(z)
            ? h("div", { class: "knoppen" }, reportFinal(z) ? null : h("button", { class: "knop knop-hoofd", onclick: () => afhandelen(z, "handled") }, "Akkoord"),
                h("button", { class: "knop", onclick: () => afhandelen(z, "rejected") }, "Niet akkoord"))
            : h("div", { class: "knoppen" }, isException(z) ? null : h("button", { class: "knop", onclick: () => afhandelen(z, "rejected") }, "Afwijzen"),
              h("button", { class: "knop", onclick: () => afhandelen(z, "handled") }, isException(z) ? "Nagekeken" : "Afgehandeld buiten deze route"))
          : h("p", { class: "sub" }, `${isReport(z) ? (z.status === "handled" ? "Akkoord" : "Niet akkoord") : STATUS[z.status]} door ${z.resolved_by} op ${tijd(z.resolved_at)}: ${z.resolution_note}`))))
        : h("p", { class: "leeg" }, alleen_open ? "Geen open zaken." : "Geen zaken."));
  } catch (e) {
    if (actueel()) toon(h("p", { class: "foutmelding", role: "alert" }, (e as Error).message));
  }
}

import { formatDateTime, h, toon, vastHouden, melding, vraag, laden, disclosure } from "../../../gedeeld/ui";
import { haal, stuur } from "../basis";
import { kop } from "../kwaliteit/schermen";
import { caseAction, caseSubject, type InputCaseContext } from "../../../gedeeld/input-case";

// #120.5 (D124/C4): geweigerde handelingen uit de offline wachtrij, met oorspronkelijke inhoud en herkomst.
// De beoordelaar sluit een zaak als afgewezen of buiten deze route afgehandeld; er wordt nooit iets
// automatisch verwerkt. Een eigen geweigerde invoer handelt een ander af (database).
interface Zaak { id: string; source_path: string; payload: unknown; pc: string | null; user: string | null; operator: string | null; batchnummer: string | null;
  stapcode: string | null; registered_at: string | null; received_at: string; http_status: number; reason_code: string; reason: string | null; status: string;
  context?: InputCaseContext | null; resolved_by: string | null; resolved_at: string | null; resolution_note: string | null; submitted_by?: string | null; origin_verified?: boolean | null }

const tijd = (t: string | null) => formatDateTime(t) || "onbekend";
const REDEN: Record<string, string> = { legacy_unplanned_batch_closed: "Batch zonder opdracht", rejected_input: "Kon niet worden verwerkt",
  held_input_exception: "Middel gekozen terwijl er nog invoer op de pc stond", leftover_input: "Achtergebleven invoer van een collega",
  equipment_reported: "Gebruikt middel gemeld zonder verbinding" };
const STATUS: Record<string, string> = { open: "Nog na te kijken", rejected: "Afgewezen", handled: "Afgehandeld" };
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
  toon(kop("Invoer om na te kijken"), laden());
  try {
    const zaken = await haal<Zaak[]>("/conflicten/offline-invoer?open=" + String(alleen_open));
    if (!actueel()) return;
    const afhandelen = async (z: Zaak, besluit: "rejected" | "handled") => {
      const r = await vraag(isReport(z) ? (besluit === "handled" ? "Akkoord: middel vastleggen" : "Niet akkoord")
        : besluit === "rejected" ? "Afwijzen" : isException(z) ? "Uitzondering nagekeken" : "Is al op een andere manier geregeld", [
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
    /** Wat er is gebeurd, per soort zaak. */
    const story = (z: Zaak): (Node | null)[] => isException(z)
      ? [h("p", {}, "Reden van de ploegleider: " + (z.reason ?? "geen uitleg")),
          h("p", {}, `Op deze pc staat nog ${heldCount(z)} keer invoer die niet is verstuurd. Ga na wat dat was en of alles alsnog is vastgelegd.`)]
      : isReport(z)
      ? [h("p", {}, `Gemeld: ${reportOf(z).middel ?? "onbekend middel"} gebruikt voor ${reportOf(z).eis ?? "onbekende eis"}.`),
          h("p", {}, "Waarom dit niet vanzelf is vastgelegd: " + (z.reason ?? "geen uitleg")),
          reportFinal(z)
            ? h("p", { class: "attention-text" }, "Dit middel kan niet worden vastgelegd, ook niet met akkoord. Kies Niet akkoord en laat de stap met verbinding afmaken.")
            : h("p", {}, "Akkoord: het middel staat vast als gebruikt, op naam van de melder. Niet akkoord: er wordt niets vastgelegd en de stap blijft open.")]
      : isLeftover(z)
      ? [h("p", {}, `Doorgestuurd door ${z.submitted_by ?? "onbekend"}. Reden: ${z.reason ?? "geen uitleg"}`),
          // G-169-B1 V03, G-169-B2 N01 en G-169-B3 N04: de persoon komt van de pc. Bevestigd betekent alleen dat de server rond dat
          // tijdstip een inlog of sessie van die persoon op deze pc zag, zonder inlog van een ander ertussen; de inhoud blijft van de pc.
          z.origin_verified
            ? h("p", {}, "Deze persoon was rond dat tijdstip als laatste op deze pc ingelogd (tijd volgens de pc).")
            : h("p", { class: "attention-text" }, "Niet zeker is dat deze persoon rond dat tijdstip op deze pc werkte."),
          h("p", {}, "Deze invoer telt niet mee. Laat de collega de waarden zo nodig zelf opnieuw invoeren.")]
      : [h("p", {}, "Waarom niet verwerkt: " + (z.reason ?? "geen uitleg"))];
    const buttons = (z: Zaak) => isReport(z)
      ? [reportFinal(z) ? null : h("button", { class: "knop knop-hoofd", onclick: () => afhandelen(z, "handled") }, "Akkoord"),
          h("button", { class: "knop", onclick: () => afhandelen(z, "rejected") }, "Niet akkoord")]
      : [h("button", { class: isException(z) ? "knop knop-hoofd" : "knop", onclick: () => afhandelen(z, "handled") }, isException(z) ? "Nagekeken" : "Is al geregeld"),
          isException(z) ? null : h("button", { class: "knop", onclick: () => afhandelen(z, "rejected") }, "Afwijzen")];
    toon(kop("Invoer om na te kijken", "Invoer die niet vanzelf kon worden verwerkt en nu niet meetelt. Je eigen invoer kijkt een ander na.",
        h("button", { class: "knop", onclick: () => offlineInvoer(!alleen_open) }, alleen_open ? "Ook afgehandelde tonen" : "Alleen open tonen")),
      zaken.length ? h("div", { class: "case-list" }, zaken.map(z => h("section", { class: "blok offline-zaak" },
        h("div", { class: "case-main" },
          h("h2", {}, caseSubject(z)),
          h("p", {}, h("strong", {}, caseAction(z)), ` door ${z.operator ?? z.user ?? "onbekend"} op ${z.pc ?? "onbekende pc"}, ${tijd(z.registered_at ?? z.received_at)}`),
          h("p", { class: "sub" }, REDEN[z.reason_code] ?? "Onbekende reden"),
          story(z),
          disclosure("Technische gegevens",
            h("p", {}, `Account ${z.user ?? "onbekend"} · ontvangen ${tijd(z.received_at)} · ${z.source_path} · HTTP ${z.http_status} · ${z.reason_code}`),
            h("pre", { class: "code" }, JSON.stringify(z.payload, null, 2)))),
        h("div", { class: "case-side" }, h("p", {}, caseState(z.status)),
          z.status === "open" ? h("div", { class: "case-buttons" }, buttons(z))
            : h("p", { class: "sub" }, `${isReport(z) ? (z.status === "handled" ? "Akkoord" : "Niet akkoord") : STATUS[z.status]} door ${z.resolved_by} op ${tijd(z.resolved_at)}: ${z.resolution_note}`)))))
        : h("p", { class: "leeg" }, alleen_open ? "Er is niets om na te kijken." : "Er is nog nooit iets nagekeken."));
  } catch (e) {
    if (actueel()) toon(h("p", { class: "foutmelding", role: "alert" }, (e as Error).message));
  }
}

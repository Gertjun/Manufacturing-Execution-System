// Een batch of lot opzoeken: geschiedenis, herbewerking en besluiten.
import { isBatchNumber, isLotNumber } from "../../../gedeeld/nummers";
import { ApiFout, GeenVerbinding, stuur } from "../api";
import { stappen } from "../registraties";
import { sessie } from "../sessie";
import { keepScreen } from "../unsaved";
import { heeftProductRecht, rechtenOnline } from "../rechten";
import type { Registratie } from "../types";
import { caseAction, caseSubject, phaseText, type InputCaseContext } from "../../../gedeeld/input-case";
import { reworkText, type Rework } from "../../../gedeeld/rework";
import { toonGetal } from "../../../gedeeld/markering";
import { bezigBij, disclosure, h, laden, melding, tijd, toon, vastHouden, vraag } from "../ui";
import { acties, afgeschermdeActies, archivedActions, archivedWithStart, confirmOwnLeftover, createsRegistration, currentQueueVersion, forwardLeftover, hasCaseLink, hasConfirmedCase, isArchived, leftoverOfOthers, onQueueChanged, ownLeftoverInput, queueStatus, reconcileInputCases, refreshQueueStatus, STALE_TAB_MESSAGE, verwerk, verwijder, type Actie } from "../wachtrij";

interface BatchDetail {
  rework?: Rework | null;
  product?: string | null;
  batchnummer: string;
  status: string;
  lotnummer: string | null;
  registraties: Registratie[];
  besluiten: { besluit: string; reden: string; besloten_door: string; besloten_op: string }[];
}
interface LotDetail {
  rework?: Rework | null;
  product?: string | null;
  lotnummer: string;
  status: string;
  batches: string[];
  registraties: Registratie[];
}

/** De ingevoerde metingen van een bewaarde regel, om na te lezen (#195). */
function enteredValues(a: Actie): string {
  const values = (a.body as { waarden?: { veldcode?: unknown; gemeten?: unknown }[] } | undefined)?.waarden;
  const text = Array.isArray(values) ? values.filter((w) => typeof w?.veldcode === "string" && typeof w.gemeten === "number")
    .map((w) => `${w.veldcode}: ${toonGetal(w.gemeten as number)}`).join(", ") : "";
  return text ? ` Ingevoerd: ${text}.` : "";
}

const statusTekst: Record<string, string> = {
  gepland: "Gepland",
  in_productie: "In productie",
  in_beoordeling: "In beoordeling",
  in_lot: "In een lot",
  afgekeurd: "Afgekeurd",
  vrijgegeven: "Vrijgegeven",
  gereed: "Gereed",
  geblokkeerd: "Geblokkeerd",
};

function zoekVorm(waarde = "") {
  const veld = h("input", { id: "zoek", type: "text", class: "breed", placeholder: "Batchnummer of lotnummer", value: waarde, autocomplete: "off" }) as HTMLInputElement;
  return h(
    "form",
    {
      class: "nieuw",
      onsubmit: (e: Event) => {
        e.preventDefault();
        const n = veld.value.trim().toUpperCase();
        if (n) location.hash = `#/zoek/${n}`;
      },
    },
    h("label", { for: "zoek" }, "Batch- of lotnummer", veld),
    h("button", { class: "knop knop-hoofd", type: "submit" }, "Zoeken"),
  );
}

const attempt = (r: Registratie) => (r.recipe_phase ? r.recipe_phase.attempt_no : r.poging) ?? 1;

function regLijst(regs: Registratie[]) {
  return h(
    "ul",
    { class: "lijst" },
    regs.map((r) =>
      h(
        "li",
        {},
        h(
          "a",
          { class: "rij", href: `#/reg/${r.id}` },
          h(
            "div",
            {},
            // #160/127 (D175): met recept telt de poging binnen de receptfase; een herhaalde fase is geen nieuwe poging.
            h("div", { class: "rij-hoofd" }, `${r.stapnaam}${attempt(r) > 1 ? `, poging ${attempt(r)}` : ""}`),
            r.recipe_phase ? h("div", { class: "rij-info" }, phaseText(r.recipe_phase)) : null,
            h("div", { class: "rij-info" }, `${r.batchnummer ?? r.lotnummer}, ${r.operator}, ${tijd(r.gestart_op)}`,
              r.afgerond_door && r.afgerond_door !== r.operator ? `, afgerond door ${r.afgerond_door}` : "",
              r.nageleverd_door ? ", van papier" : "",
              r.herbewerking_start ? `, herbewerking: ${r.reden}` : "", r.status === "afgebroken" && r.reden ? `, ${r.reden}` : ""),
          ),
          r.status === "afgebroken"
            ? h("span", { class: "label label-buiten_grens" }, "Afgebroken")
            : h("span", { class: `label label-${r.status}` }, r.status === "open" ? "Bezig" : "Afgerond"),
        ),
      ),
    ),
  );
}

export async function zoekScherm(nummer?: string) {
  if (!nummer) {
    toon(h("h1", {}, "Zoeken"), zoekVorm());
    return;
  }
  const actueel = vastHouden();
  toon(h("h1", {}, nummer), laden());
  const isLot = !isBatchNumber(nummer) && isLotNumber(nummer);
  try {
    if (isLot) {
      const lot = await stuur<LotDetail>("GET", `/lots/${nummer}`);
      const lotStappen = await stappen(); // welke stappen per lot lopen, staat in de registraties van het lot (D200)
      if (actueel()) toonLot(lot, lotStappen);
    } else {
      const batch = await stuur<BatchDetail>("GET", `/batches/${nummer}`);
      if (actueel()) toonBatch(batch);
    }
  } catch (e) {
    if (!actueel()) return;
    const tekst =
      e instanceof GeenVerbinding ? "Zoeken kan alleen met verbinding." :
      e instanceof ApiFout && (e.status === 404 || e.status === 400) ? `${nummer} is niet gevonden.` : (e as Error).message;
    toon(h("h1", {}, "Zoeken"), zoekVorm(nummer), h("p", { class: "leeg", style: "margin-top:16px" }, tekst));
  }
}

function toonLot(lot: LotDetail, lotStappen: Awaited<ReturnType<typeof stappen>>) {
  const gedaan = new Set(lot.registraties.map((r) => r.stapcode));
  const terugNaar = lotStappen.filter((s) => gedaan.has(s.code));
  const open = lot.registraties.some((r) => r.status === "open");
  const kanInvoeren = heeftProductRecht(lot.product,"execution.start");

  toon(
    h("div", { class: "kop" }, h("div", {}, h("p", { class: "sub" }, "Lot"), h("h1", { class: "getal" }, [lot.lotnummer, lot.registraties[0]?.product_name ?? lot.product].filter(Boolean).join(" · ")),
      h("p", { class: "sub" }, lot.batches.length ? `Batches: ${lot.batches.join(", ")}` : "Zonder batches gemaakt")), h("span", { class: `label ${lot.rework ? "label-wacht" : "label-open"}` }, lot.rework ? "Herbewerking open" : statusTekst[lot.status] ?? lot.status)),
    lot.rework ? h("p", { class: "waarschuwing", style: "margin-top:16px" }, reworkText(lot.rework)) : null,
    zoekVorm(lot.lotnummer),
    // Herbewerking: Kwaliteit of de productiemanager maakt hem aan in het portaal; daarna staat het lot klaar in die stap (#61, D57).
    kanInvoeren && terugNaar.length && !open
      ? h("p", { class: "sub" }, "Moet dit lot terug naar een eerdere stap? Dat besluiten Kwaliteit of de productiemanager. Daarna staat het lot in die stap klaar om te starten.")
      : null,
    h("h2", {}, "Geschiedenis van het lot"),
    lot.registraties.length ? regLijst(lot.registraties) : h("p", { class: "leeg" }, "Nog geen registraties."),
    lot.batches.length ? h("h2", {}, "Batches in dit lot") : null,
    lot.batches.length ? h("ul", { class: "lijst" }, lot.batches.map((b) => h("li", {}, h("a", { class: "rij", href: `#/zoek/${b}` }, h("span", { class: "rij-hoofd" }, b), h("span", { class: "knop knop-klein" }, "Bekijken"))))) : null,
  );
}

const besluitTekst: Record<string, string> = {
  in_beoordeling: "In beoordeling gezet",
  vrijgegeven: "Keurresultaat OK, vrijgegeven",
  afgekeurd: "Keurresultaat NOK, afgekeurd",
};

function toonBatch(b: BatchDetail) {
  // In beoordeling zetten: ploegleider of Kwaliteit. Keurresultaat OK/NOK: alleen Kwaliteit.
  const magBeoordeling = rechtenOnline() && heeftProductRecht(b.product,"execution.hold","inspection.hold");
  const magKeuren = rechtenOnline() && heeftProductRecht(b.product,"inspection.batch.decide");
  const besluit = async (soort: string, titel: string, knop: string) => {
    const stillOpen = keepScreen();
    const r = await vraag(titel, [{ naam: "reden", label: "Reden" }, ...(soort === "in_beoordeling" ? [] : [{ naam: "wachtwoord", label: "Bevestig met je eigen wachtwoord", type: "password" as const }])], knop);
    if (!r) return; // was het intussen iemand anders, dan heeft het venster dat al gemeld (D177)
    try {
      await stuur("POST", `/batches/${b.batchnummer}/besluiten`, { besluit: soort, reden: r.reden, ...(soort === "in_beoordeling" ? {} : { wachtwoord: r.wachtwoord }) });
      melding("Besluit vastgelegd", "ok");
      if (stillOpen()) void zoekScherm(b.batchnummer);
    } catch (e) {
      melding(e instanceof GeenVerbinding ? "Een besluit vastleggen kan alleen met verbinding" : (e as Error).message, "fout");
    }
  };
  toon(
    h("div", { class: "kop" }, h("div", {}, h("p", { class: "sub" }, "Batch"), h("h1", { class: "getal" }, [b.batchnummer, b.registraties[0]?.product_name ?? b.product].filter(Boolean).join(" · ")),
      b.lotnummer ? h("p", { class: "sub" }, "In lot ", h("a", { href: `#/zoek/${b.lotnummer}` }, b.lotnummer)) : null),
      h("span", { class: `label ${b.status === "afgekeurd" ? "label-buiten_grens" : b.status === "in_beoordeling" ? "label-wacht" : "label-open"}` }, statusTekst[b.status] ?? b.status)),
    b.rework ? h("p", { class: "waarschuwing", style: "margin-top:16px" }, reworkText(b.rework)) : null,
    zoekVorm(b.batchnummer),
    magBeoordeling && b.status === "in_productie"
      ? h("div", { class: "knoppen" }, h("button", { class: "knop", onclick: () => besluit("in_beoordeling", `${b.batchnummer} in beoordeling zetten`, "In beoordeling zetten") }, "In beoordeling zetten"))
      : null,
    magKeuren && b.status === "in_beoordeling"
      ? h("div", { class: "knoppen" },
          h("button", { class: "knop", onclick: () => besluit("vrijgegeven", `Keurresultaat OK voor ${b.batchnummer}`, "OK: vrijgeven") }, "Keurresultaat OK"),
          h("button", { class: "knop knop-gevaar", onclick: () => besluit("afgekeurd", `Keurresultaat NOK voor ${b.batchnummer}`, "NOK: afkeuren") }, "Keurresultaat NOK"))
      : null,
    !magKeuren && b.status === "in_beoordeling"
      ? h("p", { class: "waarschuwing", style: "margin-top:16px" }, "Deze batch wacht op het keurresultaat van Kwaliteit. OK geeft de batch vrij, NOK keurt hem af.")
      : null,
    b.besluiten.length ? h("h2", {}, "Besluiten") : null,
    b.besluiten.length
      ? h("ul", { class: "lijst" }, b.besluiten.map((d) => h("li", { class: "rij" },
          h("div", {}, h("div", { class: "rij-hoofd" }, besluitTekst[d.besluit] ?? d.besluit), h("div", { class: "rij-info" }, `${d.reden}, ${d.besloten_door}, ${tijd(d.besloten_op)}`)))))
      : null,
    h("h2", {}, "Geschiedenis van de batch"),
    b.registraties.length ? regLijst(b.registraties) : h("p", { class: "leeg" }, "Nog geen registraties."),
  );
}

interface Zaak { id: string; source_path: string; batchnummer: string | null; stapcode: string | null; registered_at: string | null;
  received_at: string; reason: string | null; status: string; resolved_at: string | null; resolution_note: string | null; request_key?: string | null;
  context?: InputCaseContext | null }
const ZAAK: Record<string, string> = { open: "Wacht op beoordeling", rejected: "Afgewezen", handled: "Afgehandeld" };

let stopQueueListener: (() => void) | undefined;
let refreshOnFocus = false;
// G-161-B3 P09: gelijktijdige verversingen samenvoegen tot één lopende plus hoogstens één volgende.
let rendering: Promise<void> | null = null;
let pendingRender: boolean | null = null;
/** Hoort het uitgestelde verversen nog bij het scherm dat openstaat? */
let pendingWanted: (() => boolean) | undefined;
// G-161-B4 Q08: alleen opnieuw tekenen voor een wijziging die nieuwer is dan wat al gelezen is.
let renderedVersion = -1;

/** #169 pakket 1 (D167): achtergebleven invoer per collega, zodat de ploegleider per persoon besluit. */
function perCollega(rows: Actie[]): [string, Actie[]][] {
  const groups = new Map<string, { naam: string; rows: Actie[] }>();
  for (const a of rows) {
    const key = JSON.stringify([a.userId ?? null, a.operatorId ?? null]);
    const group = groups.get(key) ?? { naam: a.operatornaam || "Onbekende collega", rows: [] };
    group.rows.push(a); groups.set(key, group);
  }
  return [...groups.values()].map((g) => [g.naam, g.rows]);
}
export function wachtrijScherm(reconcile = true): Promise<void> {
  if (rendering) {
    pendingRender = (pendingRender ?? false) || reconcile;
    pendingWanted = vastHouden();
    return rendering;
  }
  rendering = renderQueueScreen(reconcile).finally(() => {
    rendering = null;
    const next = pendingRender, wanted = pendingWanted;
    pendingRender = null; pendingWanted = undefined;
    if (wanted && !wanted()) return; // intussen naar een ander scherm: daar niet overheen tekenen (D179)
    if (next === true || (next === false && currentQueueVersion() !== renderedVersion)) void wachtrijScherm(next);
  });
  return rendering;
}

async function renderQueueScreen(reconcile: boolean) {
  const actueel = vastHouden();
  const token = sessie.token;
  // Zonder meldingen tussen tabbladen (of bij een gemiste melding) ververst het scherm bij terugkeer naar het venster.
  if (!refreshOnFocus) {
    refreshOnFocus = true;
    const again = () => { if (location.hash === "#/wachtrij" && document.visibilityState === "visible") { void refreshQueueStatus(); void wachtrijScherm(); } };
    window.addEventListener("focus", again);
    document.addEventListener("visibilitychange", again);
  }
  // Luisteren vóór het lezen, zodat een wijziging tijdens het laden niet verloren gaat (G-161-B2 N08).
  stopQueueListener?.();
  stopQueueListener = onQueueChanged(() => {
    if (actueel() && token === sessie.token) void wachtrijScherm(false);
    else { stopQueueListener?.(); stopQueueListener = undefined; }
  });
  // #161 (D164): eerst eigen zaken laten bevestigen, daarna pas de wachtrij lezen.
  if (reconcile) await reconcileInputCases().catch(() => false);
  const version = currentQueueVersion();
  // #122 (D129 V5): eigen geweigerde acties op de server (zaken ter beoordeling), alleen met verbinding.
  const [zaken, lijst, archiveRows, afgeschermd, eigenAchtergebleven, vanCollegas] = await Promise.all([stuur<Zaak[]>("GET", "/conflicten/offline-invoer/mijn").catch(() => null),
    acties(), archivedActions(), afgeschermdeActies(), ownLeftoverInput(), leftoverOfOthers()]);
  if (!actueel() || token !== sessie.token) return;
  if (version !== currentQueueVersion()) { pendingRender = pendingRender ?? false; pendingWanted ??= actueel; return; }
  renderedVersion = version;
  const archiveWasOpen = !!document.querySelector("details.archief[open]");
  const centraal = lijst.filter(hasConfirmedCase);
  const beoordelingNodig = (a: Actie) => !hasConfirmedCase(a) && !isArchived(a) && (a.status === "beoordeling" || hasCaseLink(a) ||
    (a.status === "fout" && (createsRegistration(a) || !a.userId || a.fout?.startsWith("Persoonlijke herkomst"))));
  const rij = (a: Actie) => {
    const bevestigd = hasConfirmedCase(a);
    const archived = isArchived(a);
    const voorBeoordeling = bevestigd || archived || beoordelingNodig(a);
    return h(
      "li",
      // Bevinding 26: afgehandeld is klaar; dan geen gele rand en geen rode tekst meer.
      { class: `rij${archived ? "" : ` wachtrij-${voorBeoordeling ? "beoordeling" : a.status}`}` },
      h("div", {}, h("div", { class: "rij-hoofd" }, a.omschrijving), h("div", { class: "rij-info" }, tijd(a.aangemaakt), a.operatornaam ? ` · ${a.operatornaam}` : ""),
        a.fout && !archivedWithStart(a) ? h("div", archived ? { class: "rij-info" } : { class: "label-buiten_grens", style: "font-weight:700" }, a.fout) : null,
        bevestigd ? h("div", { class: "rij-info" }, "Centraal bewaard voor beoordeling; gaat na afhandeling naar Afgehandeld.")
          : archivedWithStart(a) ? h("div", { class: "rij-info" }, `Hoorde bij een geweigerde start die is afgehandeld. Bewaard op deze pc; is nooit verstuurd.${enteredValues(a)}`)
          : archived ? h("div", { class: "rij-info" }, "Centraal beoordeeld. Bewaard op deze pc; wordt niet opnieuw verstuurd.")
          : a.caseStatus === "missing" ? h("div", { class: "rij-info" }, "Eerder centraal bevestigd, nu niet meer. Laat dit beoordelen.")
          : a.serverRejected ? h("div", { class: "rij-info" }, "Centrale bevestiging ontbreekt nog; blijft op deze pc staan.") : null),
      bevestigd
        ? h("span", { class: "label label-info" }, "Ter beoordeling")
        : archived
        ? h("span", { class: "label" }, archivedWithStart(a) ? "Niet verstuurd" : a.caseStatus === "rejected" ? "Afgewezen" : "Afgehandeld")
        : voorBeoordeling
        ? h("span", { class: "label label-wacht" }, "Beoordeling nodig")
        : a.status === "fout"
        ? h("button", {
            class: "knop knop-klein",
            onclick: async () => {
              const stillOpen = keepScreen();
              await verwijder(a.volgnr!, a);
              if (stillOpen()) void wachtrijScherm();
            },
          }, "Verwijderen")
        : h("span", { class: "label label-info" }, "Wacht"),
    );
  };
  // #169 pakket 1 (D167): eigen invoer van een eerdere keer staat in een eigen blok, met bevestigen.
  const ownLeftoverNumbers = new Set(eigenAchtergebleven.map((a) => a.volgnr));
  const beoordeling = lijst.filter((a) => beoordelingNodig(a) && !ownLeftoverNumbers.has(a.volgnr));
  const fouten = lijst.filter((a) => a.status === "fout" && !hasConfirmedCase(a) && !isArchived(a) && !beoordelingNodig(a));
  const wacht = lijst.filter((a) => a.status === "wacht");
  toon(
    h("div", { class: "kop" }, h("h1", {}, "Verzenden"),
      h("button", { class: "knop knop-klein", onclick: async () => { const stillOpen = keepScreen(); await verwerk(); if (stillOpen()) void wachtrijScherm(); } }, "Nu versturen")),
    h("p", { class: "sub" }, "Invoer wordt eerst op deze pc bewaard en daarna automatisch naar de server gestuurd."),
    // #174 (D174): een verouderd tabblad verstuurt niets meer.
    queueStatus().verouderd ? h("p", { class: "waarschuwing" }, STALE_TAB_MESSAGE) : null,
    // #176 (D174): een opslag die maar half werkt, houdt alleen de getroffen invoer tegen; zeg wat te doen.
    queueStatus().opslagProbleem ? h("p", { class: "waarschuwing" },
      "De opslag op deze pc werkt nu niet goed, bijvoorbeeld door een volle schijf. Invoer die daardoor niet verder kan, blijft veilig op deze pc staan " +
      "en gaat niet dubbel naar de server; andere invoer gaat gewoon door. Maak ruimte vrij of start de pc opnieuw. Lukt dat niet, meld het dan " +
      "bij de ploegleider en ga verder op papier.") : null,
    eigenAchtergebleven.length ? h("h2", {}, "Jouw invoer van een eerdere keer") : null,
    eigenAchtergebleven.length ? h("p", {}, "Deze invoer staat op jouw naam, maar is niet verstuurd omdat daarna iemand anders op deze pc werkte. Kijk of hij klopt en bevestig met je wachtwoord; daarna gaat hij op jouw naam naar de server.") : null,
    eigenAchtergebleven.length ? h("ul", { class: "lijst" }, eigenAchtergebleven.map((a) => h("li", { class: "rij wachtrij-beoordeling" },
      h("div", {}, h("div", { class: "rij-hoofd" }, a.omschrijving), h("div", { class: "rij-info" }, tijd(a.aangemaakt)))))) : null,
    eigenAchtergebleven.length ? h("div", { class: "knoppen" }, h("button", { class: "knop", onclick: bezigBij(async () => {
      const current = vastHouden();
      const r = await vraag("Eigen invoer bevestigen", [{ naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }],
        "Bevestigen en versturen", "Je bevestigt dat deze invoer van jou is. De server controleert elke regel daarna gewoon opnieuw.");
      if (!r) return;
      try {
        const n = await confirmOwnLeftover(r.wachtwoord);
        if (!n) melding("Er is geen regel bevestigd. Kijk in de bijgewerkte lijst wat er nog staat.", "info"); // nooit "0 regels bevestigd" (G-H1-B7-05, D183)
        else melding(n === 1 ? "1 regel bevestigd; hij wordt verstuurd." : `${n} regels bevestigd; ze worden verstuurd.`, "ok");
        if (current()) void wachtrijScherm();
      } catch (e) { melding((e as Error).message, "fout"); }
    }) }, "Bevestigen en versturen")) : null,
    // D167: alleen een ploegleider ziet hier inhoud en naam van een collega, om die invoer naar beoordeling te sturen.
    vanCollegas.length ? h("h2", {}, "Achtergebleven invoer van collega's") : null,
    vanCollegas.length ? h("p", {}, "Deze invoer is niet verstuurd. Is de collega er zelf, laat hem dan inloggen en bevestigen. Is hij er niet, stuur de invoer dan met een reden naar Invoer ter beoordeling. De waarden tellen dan niet vanzelf mee en komen nooit op een andere naam.") : null,
    ...perCollega(vanCollegas).flatMap(([naam, rows]) => [
      h("h3", {}, `${naam} · ${rows.length === 1 ? "1 regel" : `${rows.length} regels`}`),
      h("ul", { class: "lijst achtergebleven" }, rows.map((a) => h("li", { class: "rij wachtrij-beoordeling" },
        h("div", {}, h("div", { class: "rij-hoofd" }, a.omschrijving), h("div", { class: "rij-info" }, `${tijd(a.aangemaakt)} · ${naam}`),
          disclosure("Inhoud", h("pre", { class: "code" }, JSON.stringify(a.body ?? {}, null, 2))))))),
      h("div", { class: "knoppen" }, h("button", { class: "knop", onclick: bezigBij(async () => {
        const current = vastHouden();
        const r = await vraag(`Invoer van ${naam} naar beoordeling`, [
          { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 500 },
          { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" },
        ], "Doorsturen", `De invoer van ${naam} wordt niet verwerkt en komt niet op een andere naam. Een ander dan jij beoordeelt hem bij Invoer ter beoordeling.`);
        if (!r) return;
        try {
          const n = await forwardLeftover(rows, r.reden, r.wachtwoord);
          if (!n) melding("Er is op deze pc geen regel bijgewerkt. Kijk in de lijst en bij Invoer ter beoordeling.", "info");
          else melding(n === 1 ? "1 regel naar Invoer ter beoordeling gestuurd." : `${n} regels naar Invoer ter beoordeling gestuurd.`, "ok");
          if (current()) void wachtrijScherm();
        } catch (e) { melding((e as Error).message, "fout"); }
      }) }, `Invoer van ${naam} doorsturen`)),
    ]),
    afgeschermd - vanCollegas.length > 0 ? h("p", { class: "waarschuwing" }, `${afgeschermd - vanCollegas.length} afgeschermde acties met andere of onbekende herkomst. De inhoud is niet zichtbaar. Laat ze gecontroleerd beoordelen.`) : null,
    centraal.length ? h("h2", {}, "Centraal ter beoordeling") : null,
    centraal.length ? h("p", {}, "De server bewaart deze invoer voor beoordeling. Niet opnieuw invoeren; de regel verdwijnt hier vanzelf na afhandeling.") : null,
    centraal.length ? h("ul", { class: "lijst centraal" }, centraal.map(rij)) : null,
    beoordeling.length ? h("h2", {}, "Gecontroleerde beoordeling nodig") : null,
    beoordeling.length ? h("p", {}, "Niet opnieuw invoeren of verwijderen. Laat de oorspronkelijke gegevens door een bevoegde medewerker beoordelen.") : null,
    beoordeling.length ? h("ul", { class: "lijst" }, beoordeling.map(rij)) : null,
    fouten.length ? h("h2", {}, "Geweigerd door de server") : null,
    fouten.length ? h("p", {}, "De server heeft deze invoer niet verwerkt; een centrale bevestiging ontbreekt. Lees de melding, voer het zo nodig opnieuw in en verwijder de regel daarna.") : null,
    fouten.length ? h("ul", { class: "lijst" }, fouten.map(rij)) : null,
    h("h2", {}, "Wacht op verzending"),
    wacht.length ? h("ul", { class: "lijst" }, wacht.map(rij)) : h("p", { class: "leeg" }, centraal.length || beoordeling.length || fouten.length || afgeschermd ? "Geen eigen acties klaar voor verzending." : "Alles is verstuurd."),
    archiveRows.length ? h("details", { class: "archief", ...(archiveWasOpen ? { open: "" } : {}) }, h("summary", {}, `Afgehandeld op de server (${archiveRows.length})`),
      h("p", {}, "Centraal afgewezen of afgehandeld, met de invoer die op zo'n geweigerde start volgde. Deze regels blijven op deze pc bewaard en worden niet opnieuw verstuurd."),
      h("ul", { class: "lijst archief-lijst" }, archiveRows.map(rij))) : null,
    h("h2", {}, "Mijn zaken ter beoordeling"),
    zaken === null ? h("p", { class: "leeg" }, "Alleen zichtbaar met verbinding.")
      : zaken.length ? h("ul", { class: "lijst zaken" }, zaken.map((z) => h("li", { class: "rij" },
          h("div", {}, h("div", { class: "rij-hoofd" }, caseSubject(z)),
            h("div", { class: "rij-info" }, caseAction(z)),
            h("div", { class: "rij-info" }, `Gedaan ${tijd(z.registered_at ?? z.received_at)} · ontvangen ${tijd(z.received_at)}`),
            z.reason ? h("div", { class: "rij-info" }, `Reden: ${z.reason}`) : null,
            z.resolution_note ? h("div", { class: "rij-info" }, `Afhandeling: ${z.resolution_note}`) : null),
          h("span", { class: `label ${z.status === "open" ? "label-info" : "label-afgerond"}` }, ZAAK[z.status] ?? z.status))))
      : h("p", { class: "leeg" }, "Geen geweigerde acties."),
  );
}

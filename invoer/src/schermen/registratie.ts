// Het invulformulier van één stapregistratie. Het formulier wordt opgebouwd
// uit de velden die bij de stap zijn ingesteld.
import { GeenVerbinding, stuur } from "../api";
import { leesGetal, markeringTekst, markeringVoorVeld, toonGetal } from "../markering";
import { drukEtikettenAf, FORMATEN, type EtiketInfo, type Formaat } from "../../../gedeeld/etiket";
import { addMeasurementNote, decideTypingError, reportTypingError, withdrawTypingError, acknowledgeStartContext, beslisKeuring, bevestigInstructie, chooseEquipment, corrigeer, reportEquipmentUse, EQUIPMENT_ONLINE_ONLY, makeEquipmentException, mayMakeEquipmentException, corrigeerGrondstof, losConflictOp, registratie, rondAf, slaGrondstoffenOp, slaWaardenOp, stappen, type GrondstofInvoer, type Invoer, uncertainEquipment } from "../registraties";
import { currentPerson, isCurrentPerson, sessie } from "../sessie";
import { heeftProductRecht, rechten, rechtenOnline } from "../rechten";
import { acties, blockedRegistration, earlierValues, heldInput, isRestartableStart, opStatus, ownPendingFor, queueStatus, startRefusalMessage, type Status } from "../wachtrij";
import type { Conflict, Instructie, Markering, EquipmentChoice, Registratie, StartContextChange, VeldMetWaarde } from "../types";
import { keepScreen, unsavedWork } from "../unsaved";
import { bevestig, bezigBij, h, laden, melding, tijd, toon, vastHouden, vraag } from "../ui";
import { formatExactDecimal } from "../../../gedeeld/notatie";
import { lotComposition } from "./lot-composition";
import { completionBlockText, completionSummary, displayUnit } from "./registration-presentation";

/** D185: is er voor dit meetveld een grens om aan te toetsen? Zonder grens zegt het scherm niet "Binnen grenzen". */
function hasLimits(v: VeldMetWaarde): boolean {
  const r = v.recept;
  return (r ? [r.procesgrens_min, r.procesgrens_max, r.bediening_min, r.bediening_max, r.specificatie_min, r.specificatie_max]
    : [v.grens_min, v.grens_max, v.tolerantie]).some((x) => x !== null);
}

/** Receptwaarden (Control Recipe, #120.7): wat moest; apart van wat de operator registreert. */
function receptTekst(v: VeldMetWaarde): string {
  const r = v.recept!;
  const e = v.eenheid ? ` ${v.eenheid}` : "";
  const getal = (n: number | null) => toonGetal(n, v.decimalen);
  const bereik = (naam: string, min: number | null, max: number | null) =>
    min !== null && max !== null ? `${naam} ${getal(min)} tot ${getal(max)}${e}` : max !== null ? `${naam} maximaal ${getal(max)}${e}` : min !== null ? `${naam} minimaal ${getal(min)}${e}` : null;
  return ["Recept:", [r.doelwaarde !== null ? `doel ${getal(r.doelwaarde)}${e}` : null, bereik("procesgrens", r.procesgrens_min, r.procesgrens_max),
    bereik("tolerantie", r.bediening_min, r.bediening_max), bereik("specificatie", r.specificatie_min, r.specificatie_max), hasLimits(v) ? null : "geen grens vastgelegd"].filter(Boolean).join(", ")].join(" ");
}

function grensTekst(v: VeldMetWaarde, byRecipe: boolean): string {
  if (v.recept) return receptTekst(v);
  if (byRecipe && !hasLimits(v)) return "Geen grens in het recept";
  const e = v.eenheid ? ` ${v.eenheid}` : "";
  const delen: string[] = [];
  if (v.grens_min !== null && v.grens_max !== null) delen.push(`Grens ${toonGetal(v.grens_min, v.decimalen)} tot ${toonGetal(v.grens_max, v.decimalen)}${e}`);
  else if (v.grens_max !== null) delen.push(`Maximaal ${toonGetal(v.grens_max, v.decimalen)}${e}`);
  else if (v.grens_min !== null) delen.push(`Minimaal ${toonGetal(v.grens_min, v.decimalen)}${e}`);
  if (v.tolerantie !== null) delen.push(`tolerantie ±${toonGetal(v.tolerantie)}${v.tolerantie_soort === "procent" ? " %" : e}`);
  return delen.join(", ");
}

const markeringLabel = (m: Markering, limited = true) => m === "ok" && !limited
  ? h("span", { class: "label label-afgerond" }, "Geen grens") : h("span", { class: `label label-${m}` }, markeringTekst[m]);

function showRefusedStart(message: string, restart?: string) {
  toon(h("h1", {}, "Start geweigerd"), h("p", { role: "alert" }, message),
    // #169 pakket 2 (D171): de eigen geweigerde start kan opnieuw, vanuit de stap.
    restart ? h("p", {}, h("a", { href: `#/stap/${restart}` }, "Opnieuw starten in de stap"), " (alleen met verbinding)") : null,
    h("a", { href: "#/wachtrij" }, "Naar Verzenden"),
    h("a", { href: "#/stappen" }, "Terug naar de stappen"));
}

export async function registratieScherm(id: string) {
  const actueel = vastHouden();
  toon(laden());
  const token = sessie.token;
  let reg: Registratie | undefined;
  try {
    reg = await registratie(id);
    if (!actueel()) return;
  } catch (e) {
    const refusal = await blockedRegistration(id);
    if (!actueel() || token !== sessie.token) return;
    if (refusal) return showRefusedStart(startRefusalMessage(refusal),
      isRestartableStart(refusal) ? (refusal.body as { stapcode?: string } | undefined)?.stapcode : undefined);
    toon(h("h1", {}, "Registratie niet gevonden"), h("p", {}, (e as Error).message), h("a", { href: "#/stappen" }, "Terug naar de stappen"));
    return;
  }
  // Voor "Iets melden" (#78): bij welke stap de melding hoort.
  if (reg) document.body.dataset.stap = reg.stapcode;
  if (!reg) {
    toon(h("h1", {}, "Registratie niet beschikbaar"), h("p", {}, "Deze registratie is niet op deze pc bewaard en de server is niet bereikbaar."));
    return;
  }
  teken(reg);
  if (reg.status === "open") await prefillEarlierValues(reg.id, actueel);
}

/** Getal zoals een operator het intypt (komma, geen scheidingstekens voor duizendtallen). */
const asTyped = (n: number) => String(n).replace(".", ",");
/**
 * #169 pakket 2 (D171): na opnieuw starten staan de meetwaarden van de geweigerde start klaar in de lege velden, gemarkeerd
 * als eerder ingevoerd. Ze gaan pas mee als de operator zelf opslaat; dan is het gewone nieuwe invoer.
 */
async function prefillEarlierValues(id: string, actueel: () => boolean) {
  let earlier: Awaited<ReturnType<typeof earlierValues>>;
  try { earlier = await earlierValues(id); } catch { return; }
  if (!earlier.size || !actueel()) return;
  let filled = 0;
  for (const [code, w] of earlier) {
    const gemeten = document.getElementById(`g-${code}`) as HTMLInputElement | null;
    if (!gemeten || gemeten.value !== "") continue;
    const setting = document.getElementById(`s-${code}`) as HTMLInputElement | null;
    if (setting && setting.value === "" && w.setting !== null) setting.value = asTyped(w.setting);
    gemeten.value = asTyped(w.gemeten);
    markEarlier(gemeten);
    gemeten.dispatchEvent(new Event("input"));
    filled++;
  }
  if (filled) earlierNotice(filled);
}

// Vernieuw een eigen lokale registratie nadat de server de acties voor die registratie heeft verwerkt: status, receptfase en
// revisie zijn dan die van de server (#160/47, 77, 84 en 128, D175). Geen optimistische vrijgave.
// Een andere sessie of route, afgewezen invoer of onopgeslagen tekst blokkeert
// de automatische verversing.
let stopVerversing: (() => void) | undefined;
function watchLocalRegistration(reg: Registratie) {
  stopVerversing?.();
  stopVerversing = checkLocalRegistration = undefined;
  if (!reg.lokaal) return;
  const actueel = vastHouden(), route = location.hash, person = currentPerson();
  let bezig = false, gestopt = false, again = false, noticeUpdated = false;
  let stop: (() => void) | undefined;
  const klaar = () => {
    gestopt = true;
    stop?.();
    if (stopVerversing === klaar) stopVerversing = undefined;
  };
  stopVerversing = klaar;
  const screenOpen = () => !gestopt && actueel() && route === location.hash;
  // Opnieuw inloggen als dezelfde persoon stopt het volgen niet (G-H1-B4-01, D180).
  const nogActueel = () => screenOpen() && isCurrentPerson(person);
  // Ook een open venster of een al gekozen middel is werk van de medewerker dat niet mag verdwijnen.
  const getypt = unsavedWork;
  // G-H1-B1-09 (D177): alleen eigen invoer houdt het verversen tegen; die van een collega verandert dit scherm niet.
  const ownPending = async () => ownPendingFor(reg.id, ["wacht", "fout", "beoordeling"])(await acties());
  const check = (st: Status) => {
    if (!screenOpen()) return klaar();
    if (!nogActueel()) return;
    // Een status tijdens een lopende controle kan net de laatste zijn (alles verstuurd): daarna nog één keer kijken.
    if (bezig) { again = true; return; }
    bezig = true;
    void (async () => {
      try {
        const refusal = await blockedRegistration(reg.id);
        if (!nogActueel()) return;
        if (refusal) {
          klaar();
          showRefusedStart(startRefusalMessage(refusal));
          return;
        }
        // Is er iets getypt, dan volgt alleen de melding "Gewijzigde grenzen", één keer; de rest wacht (G-H1-B4-01, D180).
        const wait = () => getypt() && (noticeUpdated || !rechtenOnline() || !document.querySelector(NOTICE));
        if (!st.verbonden || st.inloggenNodig || !rechten() || wait()) return;
        if (await ownPending()) return;
        if (!nogActueel() || wait()) return;
        const vers = await registratie(reg.id);
        if (!nogActueel() || wait() || !vers || vers.lokaal || await ownPending()) return;
        if (!nogActueel() || !rechten() || wait()) return;
        if (getypt()) { noticeUpdated = true; return replaceNotice(vers); }
        klaar();
        redrawInPlace(vers);
      } catch { /* behoud het scherm en probeer opnieuw bij een volgende status */ }
      finally {
        bezig = false;
        if (again && !gestopt) { again = false; check(queueStatus()); }
      }
    })();
  };
  checkLocalRegistration = () => check(queueStatus());
  stop = opStatus(check);
  if (gestopt) stop();
}
/** Meteen kijken in plaats van bij de volgende status: de bevoegdheden zijn terug. */
let checkLocalRegistration: (() => void) | undefined;
const NOTICE = "#scherm .start-context";
function replaceNotice(reg: Registratie) {
  const notice = document.querySelector(NOTICE), fresh = startContextNotice(reg, heeftProductRecht(reg.product, "execution.record"));
  if (fresh) notice?.replaceWith(fresh); else notice?.remove();
}

/**
 * Twee keer ingevuld (#85, D75): wat er staat en wat er als tweede binnenkwam. Wie mag kiezen, ziet twee knoppen;
 * de rest ziet wie kiest. Kiezen kan alleen met verbinding, net als corrigeren.
 */
function conflictBlok(reg: Registratie, c: Conflict): HTMLElement {
  const magKiezen = !reg.lokaal && rechtenOnline() && heeftProductRecht(reg.product, c.wie_kiest === "kwaliteit" ? "inspection.decide" : "execution.correct");
  const kies = (keuze: "bestaand" | "nieuw") => bezigBij(async () => {
    const tekst = keuze === "bestaand" ? `${c.bestaand} laten staan` : `${c.nieuw} nemen`;
    const drawAnswer = keepAnswer();
    const r = await vraag(`${c.code}: ${tekst}`, [{ naam: "reden", label: "Reden van de keuze" }], tekst);
    if (!r) return;
    try {
      const updated = await losConflictOp(reg, c.id, keuze, r.reden.trim());
      melding(`${c.code}: ${tekst}`, "ok");
      await drawAnswer(updated, `${c.code}: ${tekst}`);
    } catch (e) {
      melding(e instanceof GeenVerbinding ? "Kiezen kan alleen met verbinding" : (e as Error).message, "fout");
    }
  });
  return h("div", { class: "conflict", role: "group", "aria-label": `${c.code} twee keer ingevuld` },
    h("p", { class: "conflict-kop" }, "⚠ Twee keer ingevuld"),
    h("dl", { class: "conflict-lijst" },
      h("dt", {}, "Staat nu"), h("dd", {}, h("strong", { class: "getal" }, c.bestaand), ` door ${c.bestaand_door ?? "?"}, ${tijd(c.bestaand_op)}`),
      h("dt", {}, "Ook ingevuld"), h("dd", {}, h("strong", { class: "getal" }, c.nieuw), ` door ${c.nieuw_door}, ${tijd(c.nieuw_op)}`)),
    magKiezen
      ? h("div", { class: "conflict-knoppen" },
          h("button", { class: "knop knop-klein", onclick: kies("bestaand") }, `${c.bestaand} laten staan`),
          h("button", { class: "knop knop-klein", onclick: kies("nieuw") }, `${c.nieuw} nemen`))
      : h("p", { class: "sub" }, c.wie_kiest === "kwaliteit" ? "Kwaliteit kiest welke blijft." : "Een ploegleider kiest welke blijft."));
}

/** Een korte handeling bij een meting (D192, D193): vraag eerst, stuur dan rechtstreeks, en teken de nieuwe stand. */
const measurementStep = (title: string, fields: Parameters<typeof vraag>[1], confirmText: string, done: string, send: (answer: Record<string, string>) => Promise<Registratie>) => bezigBij(async () => {
  const drawAnswer = keepAnswer();
  const r = await vraag(title, fields, confirmText);
  if (!r) return;
  try {
    const updated = await send(r);
    melding(done, "ok");
    await drawAnswer(updated, done);
  } catch (e) {
    melding(e instanceof GeenVerbinding ? "Dit kan alleen met verbinding" : (e as Error).message, "fout");
  }
});

/** D192: een gemelde tikfout; iemand anders van Kwaliteit keurt hem goed of wijst hem af. */
function correctionBlock(reg: Registratie, v: VeldMetWaarde): HTMLElement | null {
  const c = v.correction;
  if (!c) return null;
  const online = !reg.lokaal && rechtenOnline(), own = c.requested_by === sessie.inhoud()?.naam;
  const mayDecide = online && !own && heeftProductRecht(reg.product, "inspection.decide");
  const value = (setting: number | null, measured: number) => `${setting !== null ? `instelling ${toonGetal(setting, v.decimalen)}, gemeten ` : ""}${toonGetal(measured, v.decimalen)}${v.eenheid ? ` ${v.eenheid}` : ""}`;
  const password = { naam: "wachtwoord", label: "Je eigen wachtwoord", type: "password" };
  const decided = reg.keuring && reg.keuring.status !== "open";
  return h("div", { class: "conflict", role: "group", "aria-label": `Tikfout gemeld bij ${v.code}` },
    h("p", { class: "conflict-kop" }, "⚠ Tikfout gemeld"),
    h("dl", { class: "conflict-lijst" },
      h("dt", {}, "Staat nu"), h("dd", {}, h("strong", { class: "getal" }, v.waarde ? value(v.waarde.setting, v.waarde.gemeten) : "")),
      h("dt", {}, "Moet zijn"), h("dd", {}, h("strong", { class: "getal" }, value(c.setting, c.measured)), ` volgens ${c.requested_by}, ${tijd(c.requested_at)}: ${c.reason}`)),
    decided ? h("p", { class: "sub" }, "Over deze stap is al beslist. De waarde verandert niet meer; de melding kan alleen worden afgewezen.") : null,
    mayDecide ? h("div", { class: "conflict-knoppen" },
      decided ? null : h("button", { class: "knop knop-klein", onclick: measurementStep(`${v.code}: ${value(c.setting, c.measured)} overnemen`, [password], "Goedkeuren", `${v.code}: tikfout hersteld`, (r) => decideTypingError(reg, c.id, true, undefined, r.wachtwoord)) }, "Goedkeuren"),
      h("button", { class: "knop knop-klein", onclick: measurementStep(`${v.code}: melding afwijzen`, [{ naam: "reden", label: "Reden", maxLengte: 500 }, password], "Afwijzen", `${v.code}: melding afgewezen`, (r) => decideTypingError(reg, c.id, false, r.reden.trim(), r.wachtwoord)) }, "Afwijzen"))
      : h("p", { class: "sub" }, own ? "Iemand anders van Kwaliteit beoordeelt je melding." : "Kwaliteit beoordeelt deze melding."),
    own && online ? h("div", { class: "conflict-knoppen" }, h("button", { class: "knop knop-klein", onclick: bezigBij(async () => {
      const drawAnswer = keepAnswer();
      if (!await bevestig(`${v.code}: melding intrekken?`, "De waarde blijft zoals zij is.", "Intrekken")) return;
      try { const updated = await withdrawTypingError(reg, c.id); melding(`${v.code}: melding ingetrokken`, "ok"); await drawAnswer(updated, `${v.code}: melding ingetrokken`); }
      catch (e) { melding(e instanceof GeenVerbinding ? "Dit kan alleen met verbinding" : (e as Error).message, "fout"); }
    }) }, "Melding intrekken")) : null);
}

/** D193: vrijwillige toelichting bij een waarde buiten de grens. */
function noteBlock(reg: Registratie, v: VeldMetWaarde): HTMLElement | null {
  const w = v.waarde, quality = v.gemeten_door === "kwaliteit", notes = v.notes ?? [];
  const mayAdd = !!w && !w.wacht && w.markering !== "ok" && !reg.lokaal && rechtenOnline()
    && heeftProductRecht(reg.product, ...(quality ? ["inspection.record", "inspection.decide"] : ["execution.record", "execution.correct"]));
  if (!notes.length && !mayAdd) return null;
  return h("div", { class: "measurement-notes" },
    notes.map((n) => h("p", { class: "sub" }, h("strong", {}, "Toelichting: "), `${n.note} (${n.written_by}, ${tijd(n.written_at)}${n.current ? "" : "; bij de vorige waarde"})`)),
    mayAdd ? h("button", { class: "knop knop-klein", onclick: measurementStep(`Toelichting bij ${v.code}`,
      [{ naam: "tekst", label: "Wat is er aan de hand?", type: "tekstvak", maxLengte: 500, hint: "De meting en de beoordeling veranderen hierdoor niet.", controle: (t) => t.trim().length < 3 ? "Schrijf minstens 3 tekens" : null }],
      "Opslaan", `Toelichting bij ${v.code} opgeslagen`, (r) => addMeasurementNote(reg, v.code, w!.id, r.tekst.trim())) }, notes.length ? "Nog een toelichting" : "Toelichting geven") : null);
}

/** Elke keer dat een registratie wordt getekend; zo is te zien of er tijdens een verzoek iets anders is opgeslagen. */
let drawCount = 0;
/** Een getypte waarde waarvoor na het tekenen geen invoerveld meer is. */
type LostEntry = { code: string; value: string };
const lostText = (lost: LostEntry[]) => lost.length
  ? `Wat je had ingevuld bij ${lost.map((l) => `${l.code} (${l.value})`).join(", ")} is niet opgeslagen: dat is intussen al ingevuld of niet meer in te vullen.` : "";
/** De uitkomst van een handeling, met wat er bij het tekenen niet kon blijven staan. */
function tellOutcome(outcome: string, lost: LostEntry[]) {
  if (lost.length) melding(`${outcome}. ${lostText(lost)}`, "fout"); else melding(outcome, "ok");
}
/**
 * De uitkomst van een rechtstreekse handeling tekenen, als het scherm nog openstaat. Is de registratie intussen opnieuw getekend
 * (bijvoorbeeld na opslaan), dan kan het antwoord ouder zijn dan wat er staat: eerst opnieuw ophalen (G-H1-B6-06, D182), net zo
 * lang tot er tijdens het ophalen niets meer is getekend (G-H1-B7-01, D183). De aanroeper heeft de uitkomst al gemeld; hier
 * volgt alleen een nieuwe melding als het scherm niet alles kan tonen (B7-02, B7-04).
 */
function keepAnswer() {
  const stillOpen = keepScreen();
  let seen = drawCount;
  return async (updated: Registratie, outcome: string) => {
    if (!stillOpen()) return;
    while (drawCount !== seen) {
      seen = drawCount;
      const fresh = await registratie(updated.id).catch(() => undefined);
      if (!stillOpen()) return;
      if (!fresh) return melding(`${outcome}, maar de actuele stand kon niet worden opgehaald. Open de registratie opnieuw voordat je verdergaat.`, "fout");
      updated = fresh;
    }
    const lost = redrawKeepingInput(updated);
    if (lost.length) tellOutcome(outcome, lost);
  };
}
/** Een waarde van een geweigerde start blijft herkenbaar tot zij is opgeslagen (D171; G-H1-B6-04, D182). */
function markEarlier(input: HTMLInputElement) {
  const row = input.closest(".veld");
  row?.classList.add("field-earlier");
  row?.lastElementChild?.prepend(h("span", { class: "label label-earlier" }, "Eerder ingevoerd"));
}
function earlierNotice(filled: number) {
  document.querySelector("#scherm .kop")?.after(h("p", { class: "notice-earlier", role: "status" },
    `${filled} ${filled === 1 ? "waarde" : "waarden"} van je geweigerde start ${filled === 1 ? "staat" : "staan"} klaar. Controleer ze en sla op; pas dan gaan ze mee.`));
}

/** Staat precies deze waarde al vast? Dan is er niets verloren als haar invoerveld weg is. */
function alreadyRecorded(reg: Registratie, id: string, value: string): boolean {
  const kind = id.slice(0, 2), code = id.slice(2);
  const measured = reg.velden?.find((v) => v.code === code)?.waarde, used = reg.grondstoffen?.find((g) => g.code === code)?.gebruik;
  if (kind === "p-") return used?.partij.trim().toLowerCase() === value.trim().toLowerCase();
  const recorded = kind === "g-" ? measured?.gemeten : kind === "s-" ? measured?.setting : used?.hoeveelheid;
  return recorded !== null && recorded !== undefined && leesGetal(value) === recorded;
}
/**
 * Opnieuw tekenen na een antwoord van de server, met behoud van wat intussen is getypt (#163) of gekozen (G-H1-B7-04, D183).
 * Geeft terug wat niet kon blijven staan, omdat er geen invoerveld meer voor is en er iets anders is vastgelegd.
 */
function redrawKeepingInput(reg: Registratie): LostEntry[] {
  const typed = [...document.querySelectorAll<HTMLInputElement>("#scherm input[id]")].filter((i) => i.value !== "")
    .map((i) => ({ id: i.id, value: i.value, changed: i.value.trim() !== i.defaultValue.trim() }));
  const chosen = [...document.querySelectorAll<HTMLSelectElement>("#scherm select[id]")].filter((s) => s.value !== "").map((s) => ({ id: s.id, value: s.value }));
  const earlier = [...document.querySelectorAll<HTMLInputElement>('#scherm .field-earlier input[id^="g-"]')].map((i) => i.id);
  const focused = document.activeElement?.closest("#scherm") ? document.activeElement.id : "";
  teken(reg);
  const lost: LostEntry[] = [];
  for (const { id, value, changed } of typed) {
    const input = document.getElementById(id) as HTMLInputElement | null;
    if (input?.value === "") { input.value = value; input.dispatchEvent(new Event("input")); }
    else if (!input && changed && /^[gsph]-/.test(id) && !alreadyRecorded(reg, id, value)) lost.push({ code: id.slice(2), value: value.trim() });
  }
  for (const { id, value } of chosen) {
    const requirement = reg.control_recipe?.middelkeuze?.find((k) => `m-${k.eis}` === id);
    // Wat net zelf is gekozen of gemeld, komt niet opnieuw in de lijst te staan.
    if (requirement?.gekozen.includes(value) || requirement?.gemeld?.some((g) => g.middel === value)) continue;
    const select = document.getElementById(id) as HTMLSelectElement | null;
    const available = select && [...select.options].some((o) => o.value === value && !o.disabled);
    if (available) { select.value = value; select.dispatchEvent(new Event("change")); } else lost.push({ code: id.slice(2), value });
  }
  const stillEarlier = earlier.map((id) => document.getElementById(id)).filter((i): i is HTMLInputElement => i instanceof HTMLInputElement);
  stillEarlier.forEach(markEarlier);
  if (stillEarlier.length) earlierNotice(stillEarlier.length);
  // Wie midden in een veld aan het typen is, typt daar door (G-H1-B5-07, D181).
  if (focused) document.getElementById(focused)?.focus({ preventScroll: true });
  return lost;
}

/** #160/128 (D175): lotstap met lotcontract waarvan de server de start nog niet bevestigde. Geen invoer op algemene grenzen. */
function drawContextPending(reg: Registratie) {
  toon(
    h("div", { class: "kop" }, h("div", {}, h("p", { class: "sub" }, h("a", { href: `#/stap/${reg.stapcode}` }, reg.stapnaam)),
      h("h1", { class: "getal" }, reg.lotnummer ?? reg.batchnummer),
      h("p", { class: "sub" }, `Lot${reg.product ? ` ${reg.product}` : ""}, gestart ${tijd(reg.gestart_op)} door ${reg.operator} op ${reg.pc}`)),
      h("div", { class: "kop-rechts" }, h("span", { class: "label label-info" }, "Nog niet verstuurd"))),
    h("p", { class: "waarschuwing", role: "status" }, "Je start is bewaard op deze pc. De receptgegevens van deze lotstap komen van de server; zodra de start is bevestigd, " +
      "verschijnen ze hier vanzelf en kun je invoeren."),
    h("p", {}, "Geen verbinding en kan het werk niet wachten? Schrijf de waarden op het lege formulier van deze stap en voer ze in zodra er weer verbinding is."));
  watchLocalRegistration(reg);
}

const CONTEXT_PARTS: [string, string, string][] = [["proces", "process_lower", "process_upper"], ["specificatie", "specification_lower", "specification_upper"],
  ["bediening", "operating_lower", "operating_upper"], ["regelgrens", "statistical_lower", "statistical_upper"]];
/** Afgerond zoals bij het veld (G-H1-B2-04, D178); vallen oud en nieuw daardoor samen, dan voluit. */
const contextNumber = (n: number | null | undefined, decimals: number | null, same: boolean) => n === null || n === undefined ? "geen" : same ? formatExactDecimal(n) : toonGetal(n, decimals);
/** Eén verschil in gewone woorden: "proces 1519 tot 1759 kg". Alleen de onderdelen die verschillen. */
function contextDifference(c: StartContextChange, side: "shown" | "applied", decimals: number | null): string {
  const values = c[side], unit = displayUnit(c.unit), changed = (key: string) => c.shown[key] !== c.applied[key];
  const number = (key: string) => contextNumber(values[key], decimals, changed(key) && toonGetal(c.shown[key] ?? null, decimals) === toonGetal(c.applied[key] ?? null, decimals));
  if (c.kind === "material") return `${contextNumber(values.quantity, null, true)}${unit ? ` ${unit}` : ""}`;
  return [...(changed("target_value") ? [`doel ${number("target_value")}`] : []),
    ...CONTEXT_PARTS.filter(([, lower, upper]) => changed(lower) || changed(upper)).map(([name, lower, upper]) => `${name} ${number(lower)} tot ${number(upper)}`)]
    .map((t) => `${t}${unit ? ` ${unit}` : ""}`).join(", ");
}
/** G-H1-B1-01 (D177): de weging is na het ophalen van de gegevens gewijzigd. Blijft staan tot de medewerker bevestigt. */
function startContextNotice(reg: Registratie, mayConfirm: boolean): HTMLElement | null {
  const changes = reg.start_context_changes;
  if (!changes?.length) return null;
  const online = !reg.lokaal && rechtenOnline();
  return h("section", { class: "conflict start-context", role: "alert", "aria-label": "Gewijzigde grenzen" },
    h("p", { class: "conflict-kop" }, "⚠ De grenzen waren gewijzigd toen je startte"),
    h("p", {}, "De weging van dit lot is gecorrigeerd. De server keurt je waarden op de nieuwe grenzen. Controleer wat je hebt ingevuld."),
    h("ul", {}, changes.map((c) => { const decimals = c.kind === "field" ? reg.velden?.find((v) => v.code === c.code)?.decimalen ?? null : null;
      return h("li", {}, h("strong", {}, c.code), `: op je scherm ${contextDifference(c, "shown", decimals)}; nu geldt ${contextDifference(c, "applied", decimals)}`); })),
    mayConfirm ? h("button", { class: "knop", disabled: !online, onclick: async () => {
      const drawAnswer = keepAnswer();
      try { const updated = await acknowledgeStartContext(reg); melding("Bevestigd", "ok"); await drawAnswer(updated, "Bevestigd"); }
      catch (e) { melding(e instanceof GeenVerbinding ? "Bevestigen kan alleen met verbinding" : (e as Error).message, "fout"); }
    } }, "Waarden gecontroleerd") : null,
    mayConfirm && !online ? h("p", { class: "sub" }, "Bevestigen kan zodra alles is verstuurd en er verbinding is.") : null);
}

function teken(reg: Registratie) {
  drawCount++;
  if (reg.contextPending) return drawContextPending(reg);
  const opVloer = heeftProductRecht(reg.product, "execution.record");
  const isKwaliteit = heeftProductRecht(reg.product, "inspection.record");
  const magBeslissen = heeftProductRecht(reg.product, "inspection.decide") && !reg.lokaal && rechtenOnline();
  const magAfronden = heeftProductRecht(reg.product, "execution.complete");
  // Keuring (#64): velden die Kwaliteit meet, vult Kwaliteit in; ook nog als de stap afgerond is en op Kwaliteit wacht.
  const keuringOpen = reg.keuring?.status === "open";
  // D192: geen vrijgave zolang een dubbele invoer of gemelde tikfout openstaat; de server weigert het ook.
  const reviewOpen = !!reg.conflicten?.length || !!reg.velden?.some((v) => v.correction);
  const vanKwaliteit = (v: VeldMetWaarde) => v.gemeten_door === "kwaliteit";
  const magVeld = (v: VeldMetWaarde) => (vanKwaliteit(v) ? isKwaliteit && (reg.status === "open" || keuringOpen) : opVloer && reg.status === "open");
  const metKwaliteit = reg.velden!.some(vanKwaliteit);
  const magInvoeren = reg.status === "open" && opVloer;
  const magCorrigeren = heeftProductRecht(reg.product, "execution.correct") && !reg.lokaal && rechtenOnline();
  const invoer = new Map<string, { setting?: HTMLInputElement; gemeten: HTMLInputElement; label: HTMLElement; rij: HTMLElement; fout: HTMLElement }>();
  // Rijen die de operator al heeft verlaten: daar tonen we een foutmelding onder het veld (niet tijdens het typen, D50).
  const verlaten = new Set<string>();
  const toonFout = (code: string, tekst: string | null, velden: (HTMLInputElement | undefined)[], ongeldig: (HTMLInputElement | undefined)[]) => {
    const el = rijFout.get(code);
    const zichtbaar = verlaten.has(code) ? tekst : null;
    if (el) el.textContent = zichtbaar ?? "";
    for (const v of velden) v?.setAttribute("aria-invalid", String(!!zichtbaar && ongeldig.includes(v)));
  };
  const rijFout = new Map<string, HTMLElement>();

  // #121/U1: instructies uit de Control Recipe; bevestigingsplichtige vóór het afronden.
  const instructies = reg.control_recipe?.instructies ?? [];
  const teBevestigen = instructies.filter((i) => i.bevestigen && !i.bevestigd_op).length;
  const instructieRij = (i: Instructie) => h("div", { class: "instructie" + (i.bevestigen ? " instructie-bevestigen" : "") },
    h("p", { class: "instructie-tekst" }, i.tekst),
    h("p", { class: "sub" }, `${i.code}${i.receptfase ? "" : " · geldt voor de hele operatie"}`,
      i.bevestigd_op ? ` · bevestigd${i.bevestigd_door ? ` door ${i.bevestigd_door}` : ""} ${tijd(i.bevestigd_op)}${i.wacht ? " (nog niet verstuurd)" : ""}` : ""),
    i.bevestigen && !i.bevestigd_op && opVloer && reg.status === "open"
      ? h("button", { class: "knop knop-klein", onclick: bezigBij(async () => {
          const stillOpen = keepScreen();
          reg = await bevestigInstructie(reg, i.code);
          tellOutcome(`Instructie ${i.code} bevestigd`, stillOpen() ? redrawKeepingInput(reg) : []);
        }) }, "Gelezen en uitgevoerd")
      : null);
  const middelen = reg.control_recipe?.middelen ?? [];
  // D151: in een lotstap kiest de operator per vereiste de middelen; afronden kan pas daarna.
  const middelkeuze = reg.control_recipe?.middelkeuze ?? [];
  const nogKiezen = middelkeuze.filter((k) => k.gekozen.length < k.aantal).length;
  const REASON_TEXT: Record<string, string> = { class: "andere soort", area: "ander gebied", capacity: "te weinig capaciteit",
    capacity_unknown: "capaciteit onbekend", blocked: "geblokkeerd", status_unknown: "technische status onbekend", in_use: "bezet" };
  // #163 (D165): kiezen kan alleen met verbinding; zonder verbinding staat de reden erbij en is de knop uit.
  const equipmentButtons: HTMLButtonElement[] = [];
  // #169 pakket 3 (D172): zonder verbinding meldt de operator na het werk welk middel hij gebruikte; geen keuze vooraf.
  const reportButtons: HTMLElement[] = [];
  const equipmentNotice = h("p", { class: "waarschuwing", role: "status", hidden: true },
    `${EQUIPMENT_ONLINE_ONLY} Is het werk klaar? Meld dan welk middel je hebt gebruikt; de server controleert dat zodra er verbinding is. Andere invoer kun je wel opslaan.`);
  const pendingReports = (k: EquipmentChoice) => (k.gemeld ?? []).filter((g) => g.status !== "rejected");
  const REPORT_TEXT = { wacht: "gemeld als gebruikt, nog niet verstuurd", review: "gemeld als gebruikt; de ploegleider beoordeelt het",
    rejected: "gemeld als gebruikt; geen akkoord van de ploegleider" } as const;
  const lowerFirst = (t: string) => t.charAt(0).toLowerCase() + t.slice(1);
  // G-163-B1 V01/V02: is een eerdere keuze nog onzeker, dan kan op die rij alleen die keuze worden gecontroleerd.
  let uncertain: { eis: string; middel: string } | undefined;
  const equipmentRows: { eis: string; select: HTMLSelectElement; button: HTMLButtonElement; note: HTMLElement }[] = [];
  const showUncertainEquipment = async () => {
    uncertain = await uncertainEquipment(reg).catch(() => undefined);
    for (const row of equipmentRows) {
      const mine = uncertain?.eis === row.eis;
      row.select.disabled = mine;
      row.button.textContent = mine ? `Controleer ${uncertain!.middel}` : "Kiezen";
      row.note.hidden = !mine;
      row.note.textContent = mine ? `Niet zeker of ${uncertain!.middel} is gekozen. Controleer dit eerst; daarna kun je verder.` : "";
    }
  };
  // D166: houdt invoer van een ander op deze pc de keuze tegen, dan kan een ploegleider een uitzondering maken.
  const heldNotice = h("div", { class: "waarschuwing", role: "status", hidden: true });
  const exceptionButton = h("button", { class: "knop knop-klein", onclick: bezigBij(async () => {
    const current = vastHouden();
    const r = await vraag("Uitzondering maken", [
      { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 500 },
      { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" },
    ], "Uitzondering vastleggen", "Daarna kan voor deze stap weer een middel worden gekozen. De tegengehouden invoer wordt niet verstuurd: voer die waarden zo nodig opnieuw in. De uitzondering staat op jouw naam en komt bij Invoer ter beoordeling.");
    if (!r) return;
    try {
      await makeEquipmentException(reg, r.reden, r.wachtwoord);
      melding("Uitzondering vastgelegd. Er kan weer een middel worden gekozen.", "ok");
      if (current()) await showHeldInput();
    } catch (e) {
      melding((e as Error).message, "fout");
    }
  }) }, "Uitzondering maken") as HTMLButtonElement;
  const showHeldInput = async () => {
    const n = (await heldInput(reg.id)).length;
    heldNotice.hidden = !n;
    const allowed = mayMakeEquipmentException(reg);
    heldNotice.replaceChildren(h("p", {}, `Op deze pc staat nog ${n === 1 ? "1 invoer" : `${n} keer invoer`} voor deze stap die niet is verstuurd. Daarom kan hier nog geen middel worden gekozen.`),
      allowed ? exceptionButton : h("p", {}, "Een ploegleider kan op deze pc inloggen en een uitzondering maken."));
  };
  const equipmentRow = (k: EquipmentChoice) => {
    const vrij = k.kandidaten.filter((c) => !c.reden);
    const keuze = h("select", { id: `m-${k.eis}` },
      h("option", { value: "" }, vrij.length ? "Maak een keuze" : "Geen middel beschikbaar"),
      k.kandidaten.map((c) => h("option", { value: c.middel, disabled: !!c.reden }, `${c.middel} ${c.naam}${c.gepland ? " · gepland" : ""}${c.reden ? ` (${REASON_TEXT[c.reden] ?? "niet beschikbaar"})` : ""}`))) as HTMLSelectElement;
    // D172: een gemeld middel dat nog wacht of wordt beoordeeld, houdt zijn plaats vast; pas na "geen akkoord" weer kiezen.
    const kan = k.gekozen.length + pendingReports(k).length < k.aantal && opVloer && reg.status === "open";
    const canReport = kan;
    const report = canReport ? h("button", { class: "knop knop-klein", onclick: bezigBij(async () => {
      const chosen = keuze.value;
      if (!chosen) return melding("Kies eerst het middel dat je hebt gebruikt", "fout");
      const current = vastHouden();
      const ok = await bevestig("Werk klaar melden", h("div", {},
        h("p", {}, `Je meldt dat je ${chosen} hebt gebruikt voor ${k.eis} ${k.omschrijving}. De pc bewaart dit met de tijd van nu.`),
        h("p", {}, "Zodra er verbinding is, controleert de server het middel. Klopt het, dan rond je daarna de stap af; anders beoordeelt de ploegleider het.")),
        "Werk klaar melden");
      if (!ok) return;
      try {
        await reportEquipmentUse(reg, k.eis, chosen);
        tellOutcome(`${chosen} gemeld als gebruikt`, current() ? redrawKeepingInput(reg) : []);
      } catch (e) {
        melding((e as Error).message, "fout");
      }
    }) }, "Werk klaar melden") as HTMLButtonElement : null;
    // In een span: de knopstijl zou het hidden-attribuut van de knop zelf overschrijven.
    const reportWrap = report ? h("span", { hidden: true }, report) : null;
    if (reportWrap) reportButtons.push(reportWrap);
    const reports = (k.gemeld ?? []).map((g) => h("div", { class: g.status === "rejected" ? "waarschuwing" : "sub", role: "status" },
      `${g.middel} ${REPORT_TEXT[g.status]}`, g.reden && g.status !== "wacht" ? `: ${lowerFirst(g.reden)}` : "", g.gemeld_op ? ` (gemeld ${tijd(g.gemeld_op)})` : ""));
    const choose = kan ? h("button", { class: "knop knop-klein", onclick: bezigBij(async () => {
      const checking = uncertain?.eis === k.eis;
      const chosen = checking ? uncertain!.middel : keuze.value;
      if (!chosen) return melding("Kies eerst een middel", "fout");
      const current = vastHouden(), drawAnswer = keepAnswer();
      try {
        const updated = await chooseEquipment(reg, k.eis, chosen);
        melding(`Middel ${chosen} gekozen`, "ok"); // ook als het scherm is verlaten (G-H1-B5-08, D181)
        await drawAnswer(updated, `Middel ${chosen} gekozen`);
      } catch (e) {
        if (current()) { await showUncertainEquipment(); await showHeldInput(); }
        melding((e as Error).message, "fout");
      }
    }) }, "Kiezen") as HTMLButtonElement : null;
    const uncertainNote = h("div", { class: "waarschuwing", role: "status", hidden: true });
    if (choose) {
      equipmentButtons.push(choose);
      equipmentRows.push({ eis: k.eis, select: keuze, button: choose, note: uncertainNote });
    }
    return h("div", { class: "veld" },
      h("div", {}, h("div", { class: "veld-code" }, `${k.eis} ${k.omschrijving}`),
        h("div", { class: "veld-grens" }, k.aantal === 1 ? "Kies één middel" : `Kies ${k.aantal} middelen`), uncertainNote, reports),
      k.gekozen.length ? h("div", { class: "veld-waarde" }, k.gekozen.join(", "), k.wacht ? h("span", { class: "eenheid" }, " (nog niet verstuurd)") : null)
        : kan ? h("div", { class: "veld-invoer" }, h("label", { for: `m-${k.eis}` }, "Middel", keuze))
        : h("div", { class: "sub" }, pendingReports(k).length ? "Nog niet bevestigd" : "Nog niet gekozen"),
      h("div", { class: "veld-rechts" }, kan && k.gekozen.length ? h("label", { for: `m-${k.eis}` }, "Nog een middel", keuze) : null,
        choose, reportWrap));
  };

  // #185: de server weigert afronden bij een batch in beoordeling of afgekeurd en bij een geblokkeerd lot; zeg dat vooraf.
  const completionBlock = reg.status === "open" ? completionBlockText(reg.subject_status) : null;
  const opslaan = h("button", { class: "knop knop-hoofd", disabled: true }, "Opslaan") as HTMLButtonElement;
  const afronden = h("button", { class: "knop" }, "Stap afronden") as HTMLButtonElement;
  const vrijgeven = h("button", { class: "knop knop-hoofd" }, "Vrijgeven") as HTMLButtonElement;
  const hint = h("span", { class: "hint" });

  /** Lees één veld; geeft null als het (nog) niet compleet of ongeldig is. */
  const lees = (v: VeldMetWaarde): { invoer: Invoer | null; leeg: boolean; fout: boolean } => {
    const i = invoer.get(v.code)!;
    const gemeten = leesGetal(i.gemeten.value);
    const setting = i.setting ? leesGetal(i.setting.value) : null;
    const leeg = i.gemeten.value.trim() === "" && (!i.setting || i.setting.value.trim() === "");
    const fout =
      (i.gemeten.value.trim() !== "" && gemeten === null) || (!!i.setting && i.setting.value.trim() !== "" && setting === null);
    const gOngeldig = i.gemeten.value.trim() !== "" && gemeten === null;
    const sOngeldig = !!i.setting && i.setting.value.trim() !== "" && setting === null;
    const sLeeg = !!i.setting && i.setting.value.trim() === "";
    const gLeeg = i.gemeten.value.trim() === "";
    const tekst =
      gOngeldig || sOngeldig ? "Vul een getal in, bijvoorbeeld 86,5" :
      !leeg && gLeeg ? "Vul ook de gemeten waarde in" :
      !leeg && sLeeg ? "Vul ook de instelling in" : null;
    const leegVeld = !leeg && gLeeg ? i.gemeten : !leeg && sLeeg ? i.setting : undefined;
    toonFout(v.code, tekst, [i.gemeten, i.setting], [gOngeldig ? i.gemeten : undefined, sOngeldig ? i.setting : undefined, leegVeld]);
    if (gemeten === null || (i.setting && setting === null)) return { invoer: null, leeg, fout };
    return { invoer: { code: v.code, setting: i.setting ? setting : null, gemeten }, leeg, fout };
  };

  // Grondstoffen: partijnummer (verplicht om op te slaan) en eventueel hoeveelheid.
  const gsInvoer = new Map<string, { partij: HTMLInputElement; hoeveelheid: HTMLInputElement; receptmaat: boolean }>();
  const leesGs = (): { klaar: GrondstofInvoer[]; fout: boolean } => {
    const klaar: GrondstofInvoer[] = [];
    let fout = false;
    for (const [code, i] of gsInvoer) {
      const partij = i.partij.value.trim();
      const hv = i.hoeveelheid.value.trim();
      const hoeveelheid = hv === "" ? null : leesGetal(hv);
      const ongeldig = (hv !== "" && (hoeveelheid === null || hoeveelheid <= 0)) || (partij === "" && hv !== "");
      const hOngeldig = hv !== "" && (hoeveelheid === null || hoeveelheid <= 0);
      const pLeeg = partij === "" && hv !== "";
      // D149: het recept schrijft een hoeveelheid voor; die is dan verplicht.
      const quantityMissing = i.receptmaat && partij !== "" && hv === "";
      toonFout(code, hOngeldig ? "Vul een hoeveelheid groter dan 0 in, bijvoorbeeld 118,5" : pLeeg ? "Vul het partijnummer van de leverancier in"
        : quantityMissing ? "Vul de gebruikte hoeveelheid in" : null,
        [i.partij, i.hoeveelheid], [hOngeldig || quantityMissing ? i.hoeveelheid : undefined, pLeeg ? i.partij : undefined]);
      if (ongeldig || quantityMissing) fout = true;
      else if (partij) klaar.push({ code, partij, hoeveelheid });
    }
    return { klaar, fout };
  };

  const werkBij = () => {
    let klaar = 0;
    let half = 0;
    for (const v of reg.velden!) {
      if (!invoer.has(v.code)) continue;
      const r = lees(v);
      const i = invoer.get(v.code)!;
      if (r.invoer) {
        klaar++;
        const m = markeringVoorVeld(v, r.invoer.setting, r.invoer.gemeten);
        i.label.replaceChildren(markeringLabel(m, hasLimits(v)));
        i.rij.dataset.markering = m;
      } else {
        if (!r.leeg) half++;
        i.label.replaceChildren();
        delete i.rij.dataset.markering;
      }
    }
    const gs = leesGs();
    klaar += gs.klaar.length;
    if (gs.fout) half++;
    const ontbreekt = isKwaliteit
      ? reg.velden!.filter((v) => vanKwaliteit(v) && v.verplicht && !v.waarde).length
      : reg.velden!.filter((v) => !vanKwaliteit(v) && v.verplicht && !v.waarde).length + (reg.grondstoffen ?? []).filter((g) => g.verplicht && !g.gebruik).length;
    opslaan.disabled = klaar === 0 || half > 0;
    afronden.disabled = !magAfronden || reg.velden!.some(v => !vanKwaliteit(v) && v.verplicht && !v.waarde) || (reg.grondstoffen ?? []).some(g => g.verplicht && !g.gebruik)
      || teBevestigen > 0 || nogKiezen > 0 || reg.status !== "open" || !!completionBlock;
    vrijgeven.disabled = !magBeslissen || reg.velden!.some(v => vanKwaliteit(v) && v.verplicht && !v.waarde) || !keuringOpen || reviewOpen;
    hint.textContent = isKwaliteit
      ? (half > 0 ? "Vul een geldig getal in" :
         klaar > 0 ? `${klaar} ${klaar === 1 ? "meting" : "metingen"} klaar om op te slaan` :
         ontbreekt > 0 ? `Nog ${ontbreekt} ${ontbreekt === 1 ? "meting" : "metingen"} van Kwaliteit; daarna volgt de beoordeling` :
         keuringOpen && reviewOpen ? "Vrijgeven kan pas als de dubbele invoer of de gemelde tikfout is afgehandeld." :
         keuringOpen ? (magBeslissen ? "Alle verplichte metingen zijn ingevuld: beoordeel de stap." : "Alle verplichte metingen zijn ingevuld. De bevoegde kwaliteitsbeoordelaar beslist.")
           : reg.lokaal ? "Nog niet bij de server; de beoordeling volgt na bevestiging door de server." : reg.keuring && reg.keuring.status !== "open" ? "De beoordeling is afgerond." : "De operator rondt de stap nog af; daarna volgt de beoordeling.")
      : half > 0 ? (gs.fout ? "Vul bij een grondstof het partijnummer in, en een geldige hoeveelheid" : "Vul bij een procesparameter zowel instelling als gemeten waarde in") :
      klaar > 0 ? `${klaar} ${klaar === 1 ? "invoer" : "invoeren"} klaar om op te slaan${ontbreekt > 0 && !completionBlock ? "; de stap afronden kan als alle verplichte velden zijn opgeslagen" : ""}` :
      completionBlock ? "Afronden kan nu niet" :
      ontbreekt > 0 ? `Nog ${ontbreekt} ${ontbreekt === 1 ? "veld" : "velden"} in te vullen; daarna kun je de stap afronden` :
      teBevestigen > 0 && reg.status === "open" ? `Nog ${teBevestigen} ${teBevestigen === 1 ? "instructie" : "instructies"} te bevestigen; daarna kun je de stap afronden` :
      nogKiezen > 0 && reg.status === "open" && middelkeuze.some((k) => pendingReports(k).length) ?
        "Gebruikt middel gemeld; afronden kan zodra de server het heeft bevestigd (met verbinding)" :
      nogKiezen > 0 && reg.status === "open" ? `Kies nog ${nogKiezen === 1 ? "een middel" : `middelen voor ${nogKiezen} vereisten`}; daarna kun je de stap afronden` :
      reg.status === "open" ? "Alle velden zijn ingevuld" : "";
  };

  const velden = reg.velden!.map((v) => {
    const rij = h("div", { class: "veld" });
    const links = h("div", {}, h("div", { class: "veld-code" }, `${v.code} ${v.naam}`), h("div", { class: "veld-grens" }, grensTekst(v, !!reg.control_recipe) || " "));
    let midden: HTMLElement;
    const rechts = h("div", { class: "veld-rechts" });

    if (v.waarde) {
      rij.dataset.markering = v.waarde.markering;
      midden = h(
        "div",
        { class: "veld-waarde value-columns getal" },
        // Bevinding 55: instelling en gemeten in vaste kolommen, met even grote getallen.
        v.soort === "procesparameter" ? h("span", { class: "value-column" }, h("small", {}, "Instelling"),
          h("span", {}, v.waarde.setting !== null ? toonGetal(v.waarde.setting, v.decimalen) : "—", v.waarde.setting !== null && v.eenheid ? h("span", { class: "eenheid" }, ` ${v.eenheid}`) : null)) : null,
        h("span", { class: "value-column" }, h("small", {}, v.soort === "gewicht" ? "Gewicht" : "Gemeten"),
          h("span", {}, toonGetal(v.waarde.gemeten, v.decimalen), v.eenheid ? h("span", { class: "eenheid" }, ` ${v.eenheid}`) : null)),
      );
      rechts.append(markeringLabel(v.waarde.markering, hasLimits(v)));
      if (v.waarde.wacht) rechts.append(h("span", { class: "label label-info" }, "Nog niet verstuurd"));
      if (v.waarde.gecorrigeerd) rechts.append(h("span", { class: "label label-afgerond" }, "Gecorrigeerd"));
      if (magCorrigeren && !v.waarde.wacht && !vanKwaliteit(v)) {
        rechts.append(
          h("button", {
            class: "knop knop-klein",
            onclick: async () => {
              const velden = [
                ...(v.soort === "procesparameter" ? [{ naam: "setting", label: `Instelling${v.eenheid ? ` (${v.eenheid})` : ""}`, type: "getal" }] : []),
                { naam: "gemeten", label: `Gemeten${v.eenheid ? ` (${v.eenheid})` : ""}`, type: "getal" },
                { naam: "reden", label: "Reden van de correctie" },
              ];
              const drawAnswer = keepAnswer();
              const r = await vraag(`${v.code} corrigeren`, velden, "Correctie opslaan");
              if (!r) return;
              const gemeten = leesGetal(r.gemeten);
              const setting = r.setting !== undefined ? leesGetal(r.setting) : undefined;
              if (gemeten === null || setting === null) return melding("Vul geldige getallen in", "fout");
              try {
                const updated = await corrigeer(reg, v.code, gemeten, setting, r.reden);
                melding(`${v.code} gecorrigeerd`, "ok");
                await drawAnswer(updated, `${v.code} gecorrigeerd`);
              } catch (e) {
                melding(e instanceof GeenVerbinding ? "Corrigeren kan alleen met verbinding" : (e as Error).message, "fout");
              }
            },
          }, "Corrigeer"),
        );
      }
      // D192: een waarde van Kwaliteit verandert alleen via een melding die iemand anders goedkeurt, en niet meer na het besluit.
      if (vanKwaliteit(v) && !v.waarde.wacht && !v.correction && (reg.keuring ? keuringOpen : reg.status === "open")
        && !reg.lokaal && rechtenOnline() && heeftProductRecht(reg.product, "inspection.record", "inspection.decide") && !(reg.conflicten ?? []).some((c) => c.code === v.code)) {
        const w = v.waarde;
        rechts.append(h("button", { class: "knop knop-klein", onclick: measurementStep(`Tikfout melden bij ${v.code}`, [
          ...(v.soort === "procesparameter" ? [{ naam: "setting", label: `Juiste instelling${v.eenheid ? ` (${v.eenheid})` : ""}`, type: "getal" }] : []),
          { naam: "gemeten", label: `Juiste waarde${v.eenheid ? ` (${v.eenheid})` : ""}`, type: "getal", hint: "De waarde verandert pas als iemand anders van Kwaliteit de melding goedkeurt." },
          { naam: "reden", label: "Wat ging er mis?", maxLengte: 500 },
        ], "Melden", `Tikfout bij ${v.code} gemeld`, async (r) => {
          const measured = leesGetal(r.gemeten), setting = r.setting === undefined ? undefined : leesGetal(r.setting);
          if (measured === null || setting === null) throw new Error("Vul geldige getallen in");
          return reportTypingError(reg, v.code, w.id, measured, setting, r.reden.trim());
        }) }, "Tikfout melden"));
      }
    } else if (magVeld(v)) {
      const gemeten = h("input", { type: "text", inputmode: "decimal", autocomplete: "off", id: `g-${v.code}`, "aria-describedby": `f-${v.code}`, oninput: werkBij }) as HTMLInputElement;
      const setting =
        v.soort === "procesparameter"
          ? (h("input", { type: "text", inputmode: "decimal", autocomplete: "off", id: `s-${v.code}`, "aria-describedby": `f-${v.code}`, oninput: werkBij }) as HTMLInputElement)
          : undefined;
      const label = h("div");
      const fout = h("p", { class: "veld-fout", id: `f-${v.code}`, "aria-live": "polite" });
      rijFout.set(v.code, fout);
      rij.addEventListener("focusout", (e) => { if (!rij.contains((e as FocusEvent).relatedTarget as Node | null)) { verlaten.add(v.code); werkBij(); } });
      invoer.set(v.code, { setting, gemeten, label, rij, fout });
      midden = h(
        "div",
        { class: "veld-invoer" },
        setting ? h("label", { for: `s-${v.code}` }, `Instelling${v.eenheid ? ` (${v.eenheid})` : ""}`, setting) : null,
        h("label", { for: `g-${v.code}` }, `${v.soort === "gewicht" ? "Gewicht" : "Gemeten"}${v.eenheid ? ` (${v.eenheid})` : ""}`, gemeten),
        fout,
      );
      rechts.append(label);
      if (!v.verplicht) rechts.append(h("span", { class: "veld-grens" }, "Niet verplicht"));
      if (vanKwaliteit(v)) rechts.append(h("span", { class: "label label-kwaliteit" }, "Kwaliteit"));
    } else if (vanKwaliteit(v)) {
      midden = h("div", { class: "sub" }, reg.status === "open" || keuringOpen ? "Meet Kwaliteit" : "Niet gemeten");
      rechts.append(h("span", { class: "label label-kwaliteit" }, "Kwaliteit"));
    } else {
      midden = h("div", { class: "sub" }, "Niet ingevuld");
    }
    rij.append(links, midden, rechts);
    for (const c of (reg.conflicten ?? []).filter((x) => x.soort === "waarde" && x.code === v.code)) rij.append(conflictBlok(reg, c));
    const correction = correctionBlock(reg, v), note = noteBlock(reg, v);
    if (correction) rij.append(correction);
    if (note) rij.append(note);
    return rij;
  });

  // D149: toon álle bevroren receptmaterialen, ook zonder grondstofveld en uitgaande materialen.
  // Geen nieuwe registratie-identiteit, koppeling of hoeveelheid afleiden uit deze weergave.
  const recipeMaterials = reg.control_recipe?.materialen ?? [];
  // Bevinding 46: staat het voorschrift al volledig bij de grondstof zelf, dan niet nog een keer in een eigen blok.
  const shownWithInput = (m: (typeof recipeMaterials)[number]) => {
    const rows = m.richting === "input" && m.grondstof ? (reg.grondstoffen ?? []).filter(g => g.code === m.grondstof) : [];
    return rows.length === 1 && !!rows[0].recept && rows[0].recept.hoeveelheid !== null && rows[0].eenheid === m.eenheid
      && recipeMaterials.filter(x => x.richting === "input" && x.grondstof === m.grondstof).length === 1;
  };
  const separateMaterials = recipeMaterials.filter(m => !shownWithInput(m));
  const materialOverview = separateMaterials.length ? h("section", { class: "formulier" },
    ...separateMaterials.map(m => {
      const linked = m.grondstof ? (reg.grondstoffen ?? []).filter(g => g.code === m.grondstof) : [];
      const matching = m.grondstof ? recipeMaterials.filter(x => x.richting === "input" && x.grondstof === m.grondstof) : [];
      const problem = m.richting === "input" && (!m.grondstof || linked.length !== 1 || matching.length !== 1)
        ? "Geen eenduidig grondstofveld beschikbaar. Laat de receptkoppeling controleren; gebruik geen ander veld."
        : m.richting === "input" && linked[0]?.eenheid !== m.eenheid
          ? "Eenheid van grondstofveld wijkt af van recept. Laat de koppeling controleren."
          : null;
      return h("div", { class: "veld" }, h("div", {}, h("div", { class: "veld-code" }, m.code + " · " + m.naam),
        h("p", { class: "veld-grens" }, m.materiaal + " · revisie " + m.revisie + " · " + (m.richting === "input" ? "Ingaand" : "Uitgaand"))),
        h("div", {}, h("p", {}, m.hoeveelheid === null || m.hoeveelheid === undefined ? "Recepthoeveelheid niet vastgesteld" : "Recept: " + formatExactDecimal(m.hoeveelheid) + " " + displayUnit(m.eenheid)),
          m.richting === "input" && m.grondstof ? h("p", { class: "veld-grens" }, "Grondstofveld: " + m.grondstof) : null,
          problem ? h("p", { class: "mes-waarschuwing" }, problem) : null));
    })) : null;

  const grondstoffen = (reg.grondstoffen ?? []).map((g) => {
    const rij = h("div", { class: "veld veld-grondstof" });
    const unit = displayUnit(g.eenheid);
    const eenheid = unit ? ` (${unit})` : "";
    // D149: met een receptmaat toont de regel welk materiaal en hoeveel het recept voorschrijft.
    const maat = g.recept ? `Recept: ${g.recept.hoeveelheid !== null ? `${toonGetal(g.recept.hoeveelheid)} ${displayUnit(g.recept.eenheid)}` : "hoeveelheid volgens recept"}`
      + ` (materiaal ${g.recept.materiaal}, revisie ${g.recept.revisie})` : null;
    const links = h("div", {}, h("div", { class: "veld-code" }, `${g.code} ${g.naam}`),
      maat ? h("div", { class: "veld-grens" }, maat) : null,
      h("div", { class: "veld-grens" }, g.recept ? "Partijnummer en gebruikte hoeveelheid" : "Partijnummer van de leverancier"));
    const rechts = h("div", { class: "veld-rechts" });
    let midden: HTMLElement;
    if (g.gebruik) {
      midden = h("div", { class: "veld-waarde" }, g.gebruik.partij,
        g.gebruik.hoeveelheid !== null ? h("span", { class: "eenheid" }, `, ${toonGetal(g.gebruik.hoeveelheid)}${unit ? ` ${unit}` : ""}`) : null);
      if (g.gebruik.wacht) rechts.append(h("span", { class: "label label-info" }, "Nog niet verstuurd"));
      if (g.gebruik.gecorrigeerd) rechts.append(h("span", { class: "label label-afgerond" }, "Gecorrigeerd"));
      if (magCorrigeren && !g.gebruik.wacht) {
        rechts.append(h("button", {
          class: "knop knop-klein",
          onclick: async () => {
            const drawAnswer = keepAnswer();
            const r = await vraag(`${g.code} corrigeren`, [
              { naam: "partij", label: "Partijnummer", waarde: g.gebruik!.partij },
              { naam: "hoeveelheid", label: `Hoeveelheid${eenheid}`, type: "getal", optioneel: true, waarde: g.gebruik!.hoeveelheid !== null ? toonGetal(g.gebruik!.hoeveelheid) : "" },
              { naam: "reden", label: "Reden van de correctie" },
            ], "Correctie opslaan");
            if (!r) return;
            const hv = r.hoeveelheid === "" ? null : leesGetal(r.hoeveelheid);
            if (r.hoeveelheid !== "" && hv === null) return melding("Vul een geldige hoeveelheid in", "fout");
            try {
              const updated = await corrigeerGrondstof(reg, g.code, r.partij, hv, r.reden);
              melding(`${g.code} gecorrigeerd`, "ok");
              await drawAnswer(updated, `${g.code} gecorrigeerd`);
            } catch (e) {
              melding(e instanceof GeenVerbinding ? "Corrigeren kan alleen met verbinding" : (e as Error).message, "fout");
            }
          },
        }, "Corrigeer"));
      }
    } else if (magInvoeren) {
      const partij = h("input", { type: "text", autocomplete: "off", id: `p-${g.code}`, "aria-describedby": `f-${g.code}`, oninput: werkBij, maxlength: 60 }) as HTMLInputElement;
      const hoeveelheid = h("input", { type: "text", inputmode: "decimal", autocomplete: "off", id: `h-${g.code}`, "aria-describedby": `f-${g.code}`, oninput: werkBij }) as HTMLInputElement;
      gsInvoer.set(g.code, { partij, hoeveelheid, receptmaat: !!g.recept });
      const fout = h("p", { class: "veld-fout", id: `f-${g.code}`, "aria-live": "polite" });
      rijFout.set(g.code, fout);
      rij.addEventListener("focusout", (e) => { if (!rij.contains((e as FocusEvent).relatedTarget as Node | null)) { verlaten.add(g.code); werkBij(); } });
      midden = h("div", { class: "veld-invoer" },
        h("label", { for: `p-${g.code}` }, "Partijnummer", partij),
        h("label", { for: `h-${g.code}` }, `Hoeveelheid${eenheid}`, hoeveelheid),
        fout);
    } else {
      midden = h("div", { class: "sub" }, "Niet ingevuld");
    }
    rij.append(links, midden, rechts);
    if (!g.verplicht) rechts.append(h("span", { class: "veld-grens" }, "Niet verplicht"));
    for (const c of (reg.conflicten ?? []).filter((x) => x.soort === "grondstof" && x.code === g.code)) rij.append(conflictBlok(reg, c));
    return rij;
  });

  opslaan.addEventListener("click", bezigBij(async () => {
    const klaar = reg.velden!.map((v) => (invoer.has(v.code) ? lees(v).invoer : null)).filter((x): x is Invoer => !!x);
    const gsKlaar = leesGs().klaar;
    const regels = klaar.map((i) => {
      const v = reg.velden!.find((x) => x.code === i.code)!;
      const m = markeringVoorVeld(v, i.setting, i.gemeten);
      return { i, v, m };
    });
    const afwijkend = regels.filter((r) => r.m !== "ok").length;
    // Wat er in het venster ter bevestiging staat; daarna aangepast telt niet mee (G-H1-B6-07, D182).
    const confirmed = [...klaar.map((i) => i.code).flatMap((code) => { const v = invoer.get(code)!; return [[code, v.gemeten], [code, v.setting]] as const; }),
      ...gsKlaar.flatMap(({ code }) => { const g = gsInvoer.get(code)!; return [[code, g.partij], [code, g.hoeveelheid]] as const; })]
      .flatMap(([code, input]) => input ? [{ code, id: input.id, value: input.value }] : []);
    const stillOpen = keepScreen();
    const ok = await bevestig(
      "Klopt dit?",
      h(
        "div",
        {},
        h(
          "ul",
          { class: "samenvatting" },
          regels.map(({ i, v, m }) =>
            h("li", {}, h("span", {}, `${v.code} ${v.naam}`),
              h("span", { class: "getal" }, i.setting !== null ? `${toonGetal(i.setting, v.decimalen)} / ` : "", `${toonGetal(i.gemeten, v.decimalen)}${v.eenheid ? ` ${v.eenheid}` : ""} `, markeringLabel(m, hasLimits(v)))),
          ),
          gsKlaar.map((g) => {
            const gg = reg.grondstoffen!.find((x) => x.code === g.code)!;
            return h("li", {}, h("span", {}, `${g.code} ${gg.naam}`),
              h("span", {}, `partij ${g.partij}${g.hoeveelheid !== null ? `, ${toonGetal(g.hoeveelheid)}${gg.eenheid ? ` ${gg.eenheid}` : ""}` : ""}`));
          }),
        ),
        afwijkend ? h("p", { class: "waarschuwing" }, `${afwijkend} ${afwijkend === 1 ? "waarde wijkt" : "waarden wijken"} af. Controleer of je goed hebt afgelezen.`) : null,
        regels.some(({ v }) => vanKwaliteit(v)) ? h("p", { class: "sub" }, "Een opgeslagen kwaliteitsmeting kan niet rechtstreeks worden gecorrigeerd. Een tikfout meld je bij de meting; iemand anders van Kwaliteit keurt de juiste waarde goed.") : null,
        regels.some(({ v }) => !vanKwaliteit(v)) || gsKlaar.length ? h("p", { class: "sub" }, "Een opgeslagen productie-invoer kan alleen worden gecorrigeerd met de daarvoor geldende bevoegdheid.") : null,
      ),
      "Opslaan",
    );
    if (!ok) return;
    // Metingen en grondstoffen horen bij wie nu bevestigde (G-H1-B6-03, D182).
    const token = sessie.token;
    // Aangepast terwijl het opslaan liep: dat is niet meegegaan, en mag niet stil verdwijnen (G-H1-B6-07, D182). Op het id van het
    // veld, want een ander antwoord kan het scherm intussen opnieuw hebben getekend (G-H1-B7-03, D183).
    const redrawSaved = (codes: string[]): string => {
      if (!stillOpen()) return "";
      const changed = new Set(confirmed.filter((c) => { const now = document.getElementById(c.id) as HTMLInputElement | null;
        return codes.includes(c.code) && now && now.value.trim() !== c.value.trim(); }).map((c) => c.code));
      const lost = redrawKeepingInput(reg).filter((l) => !changed.has(l.code));
      return [changed.size ? `Je aanpassing van ${[...changed].join(", ")} tijdens het opslaan is niet meegegaan; laat die waarde corrigeren als dat nodig is.` : "", lostText(lost)].filter(Boolean).join(" ");
    };
    let saved = false;
    try {
      if (klaar.length) { reg = await slaWaardenOp(reg, klaar, token); saved = true; }
      if (gsKlaar.length) reg = await slaGrondstoffenOp(reg, gsKlaar, token);
    } catch (e) {
      // G-H1-B1-03 (D177): nooit stil. Wat al is opgeslagen, staat vast; de rest blijft in de velden staan.
      const note = saved ? redrawSaved(klaar.map((i) => i.code)) : "";
      return melding(`${saved ? "De metingen zijn opgeslagen, de grondstoffen niet. " : ""}${(e as Error).message}${note ? `${/[.!?]$/.test((e as Error).message) ? "" : "."} ${note}` : ""}`, "fout");
    }
    const note = redrawSaved(confirmed.map((c) => c.code));
    if (note) melding(`Opgeslagen zoals je bevestigde. ${note}`, "fout"); else melding("Opgeslagen", "ok");
  }));

  afronden.addEventListener("click", bezigBij(async () => {
    const summary = completionSummary(reg, metKwaliteit);
    const stillOpen = keepScreen();
    const ok = await bevestig(summary.title, h("div", {},
      h("p", {}, summary.outcome),
      summary.deviations.length ? h("div", { class: "waarschuwing" },
        h("p", {}, `${summary.deviations.length} ${summary.deviations.length === 1 ? "opgeslagen afwijkende waarde" : "opgeslagen afwijkende waarden"}:`),
        h("ul", {}, summary.deviations.map(v => h("li", {}, `${v.code} ${v.name}: `, markeringLabel(v.marking), v.pending ? " (nog niet verstuurd)" : "")))) : null,
      !navigator.onLine || reg.lokaal || reg.velden?.some(v => v.waarde?.wacht) ? h("p", { class: "sub" }, "Nog niet alle gegevens zijn door de server bevestigd. Afronden is geen vrijgave.") : null), "Afronden");
    if (!ok) return;
    await rondAf(reg);
    melding(`${reg.stapnaam} afgerond voor ${reg.batchnummer ?? reg.lotnummer}`, "ok");
    if (stillOpen()) location.hash = `#/stap/${reg.stapcode}`;
  }));

  // Kritische besluiten alleen rechtstreeks en persoonlijk bevestigd.
  const nummer = reg.batchnummer ?? reg.lotnummer;
  const besluit = async (b: "vrijgegeven" | "herbewerken" | "afgekeurd", reden: string | null, drawAnswer: ReturnType<typeof keepAnswer>, stap?: string) => {
    if (!magBeslissen) return melding("Actuele online beslisbevoegdheid vereist", "fout");
    const r = await vraag("Persoonlijke bevestiging", [{ naam: "wachtwoord", label: "Je eigen wachtwoord", type: "password" }], "Besluit bevestigen");
    if (!r) return; // was het intussen iemand anders, dan heeft het venster dat al gemeld (D177)
    try { reg = await beslisKeuring(reg, b, reden, r.wachtwoord, stap); }
    catch (e) { melding(e instanceof GeenVerbinding ? "Geen bevestiging ontvangen. Controleer de serverstatus voordat je opnieuw beslist." : (e as Error).message, "fout"); return; }
    const outcome = b === "vrijgegeven" ? `${nummer} vrijgegeven` : b === "herbewerken" ? `${nummer}: herbewerking aangemaakt` : `${nummer} afgekeurd`;
    melding(outcome, b === "afgekeurd" ? "info" : "ok");
    await drawAnswer(reg, outcome);
  };
  vrijgeven.addEventListener("click", bezigBij(async () => {
    const drawAnswer = keepAnswer();
    const afw = reg.velden!.filter((v) => v.waarde && v.waarde.markering !== "ok").length;
    const ok = await bevestig(`${nummer} vrijgeven?`,
      `${afw ? `Let op: ${afw} ${afw === 1 ? "meting wijkt" : "metingen wijken"} af. ` : ""}Daarna kan de batch of het lot door naar de volgende stap.`, "Vrijgeven");
    if (ok) await besluit("vrijgegeven", null, drawAnswer);
  }));
  const herbewerken = h("button", { class: "knop", onclick: bezigBij(async () => {
    const stillOpen = keepScreen(), drawAnswer = keepAnswer();
    const alle = (await stappen()).filter((s) => s.niveau === reg.niveau && !s.is_lot_stap);
    if (!stillOpen()) return; // nog niets bevestigd (D181)
    const tot = alle.findIndex((s) => s.code === reg.stapcode);
    const keuze = (tot >= 0 ? alle.slice(0, tot + 1) : alle).reverse();
    const r = await vraag(`${nummer} herbewerken`, [
      { naam: "stap", label: "Terug naar stap", opties: keuze.map((s): [string, string] => [s.code, `${s.code} ${s.naam}`]), waarde: reg.stapcode },
      { naam: "reden", label: "Reden" },
    ], "Herbewerken", "De batch of het lot gaat terug naar de gekozen stap en doet daarna alle volgende stappen opnieuw.");
    if (r) await besluit("herbewerken", r.reden, drawAnswer, r.stap);
  }) }, "Herbewerken");
  const afkeuren = h("button", { class: "knop knop-gevaar", onclick: bezigBij(async () => {
    const drawAnswer = keepAnswer();
    const r = await vraag(`${nummer} afkeuren`, [{ naam: "reden", label: "Reden van afkeur" }], "Afkeuren",
      reg.batchnummer ? "Dit is het keurresultaat NOK: de batch wordt afgevoerd." : "Het lot wordt geblokkeerd.");
    if (r) await besluit("afgekeurd", r.reden, drawAnswer);
  }) }, "Afkeuren");
  const KEURING: Record<string, string> = { open: "Wacht op Kwaliteit", vrijgegeven: "Vrijgegeven", herbewerken: "Herbewerken", afgekeurd: "Afgekeurd" };
  const keuringLabel = reg.keuring
    ? h("span", { class: `label label-keuring-${reg.keuring.status}` }, KEURING[reg.keuring.status],
        reg.keuring.wacht ? " (nog niet verstuurd)" : reg.keuring.status !== "open" ? ` door ${reg.keuring.besloten_door ?? "onbekend"} · ${reg.keuring.besloten_op ? tijd(reg.keuring.besloten_op) : "beslismoment onbekend"}` : "")
    : null;

  const statusLabel = reg.lokaal
    ? h("span", { class: "label label-info" }, "Nog niet verstuurd")
    : reg.status === "afgebroken"
      ? h("span", { class: "label label-buiten_grens" }, `Afgebroken ${tijd(reg.afgerond_op)}`)
      : h("span", { class: `label label-${reg.status}` }, reg.status === "open" ? "Open" : `Afgerond ${tijd(reg.afgerond_op)}${reg.afgerond_door ? ` door ${reg.afgerond_door}` : ""}`);

  toon(
    h(
      "div",
      { class: "kop registration-head" },
      h(
        "div",
        {},
        h("p", { class: "sub" }, h("a", { href: `#/stap/${reg.stapcode}` }, reg.stapnaam)),
        h("h1", { class: "getal" }, reg.batchnummer ?? reg.lotnummer),
        // D148: een lotstap van een volgens recept gevormd lot toont het bevroren lotcontract.
        reg.control_recipe || middelen.length ? h("section", { class: "registration-context", "aria-label": "Recept en middelen" },
          reg.control_recipe?.code.startsWith("LCR-") ? h("p", { class: "control-recipe" }, h("strong", {}, `Lot-Control Recipe van lot ${reg.control_recipe.code.slice(4)}`))
          : reg.control_recipe ? h("p", { class: "control-recipe" }, h("strong", {}, `Control Recipe ${reg.control_recipe.code} · revisie ${reg.control_recipe.revisie}`),
            (reg.control_recipe.baseline === "change" ? " (gewijzigd)" : "")
            + (reg.control_recipe.actuele_revisie !== reg.control_recipe.revisie ? ` · actuele revisie ${reg.control_recipe.actuele_revisie}` : "")) : null,
          reg.control_recipe?.receptfase ? h("p", { class: "sub recepttoepassing" }, `Receptfase ${reg.control_recipe.receptfase.element_code} — ${reg.control_recipe.receptfase.element_name}${reg.control_recipe.receptfase.herhaling ? ` · ${reg.stapcode} (${reg.control_recipe.receptfase.herhaling.nummer}e)` : ""}`) : null,
          middelen.length ? h("p", {}, h("strong", {}, "Middel: "), middelen.map((m) => `${m.middel}${m.status === "blocked" ? " (geblokkeerd)" : ""}`).join(", ")) : null) : null,
        h(
          "p",
          { class: "sub" },
          `${reg.batchnummer ? "Batch" : "Lot"}${reg.product ? ` ${reg.product}` : ""}, gestart ${tijd(reg.gestart_op)} door ${reg.operator} op ${reg.pc}`,
          reg.poging && reg.poging > 1 ? `, poging ${reg.poging}` : "",
          // Afgerond door een ander of op een andere pc (ploegwissel, #55).
          reg.afgerond_door && (reg.afgerond_door !== reg.operator || reg.afgerond_pc !== reg.pc)
            ? `, afgerond door ${reg.afgerond_door}${reg.afgerond_pc ? ` op ${reg.afgerond_pc}` : ""}` : "",
        ),
        reg.status === "open" && opVloer && !reg.lokaal && sessie.operatornaam && reg.operator !== sessie.operatornaam
          ? h("p", { class: "overname" }, `Je maakt de stap af die ${reg.operator} startte. Wat jij invult en het afronden staan op jouw naam.`)
          : null,
        reg.herbewerking_start ? h("p", { class: "waarschuwing" }, `Herbewerking: ${reg.reden}`) : null,
        completionBlock ? h("p", { class: "waarschuwing" }, completionBlock) : null,
        reg.control_recipe?.vastgehouden ? h("p", { class: "waarschuwing" }, `De ploegleider houdt ${reg.batchnummer ? "deze batch" : "dit lot"} vast. Deze stap kun je afronden; een volgende stap start pas na vrijgeven.`) : null,
        reg.nageleverd_door ? h("p", { class: "sub" }, `Nageleverd van papier door ${reg.nageleverd_door}: ${reg.nageleverd_reden ?? ""}`) : null,
        reg.status === "afgebroken" ? h("p", { class: "waarschuwing" }, reg.reden ?? "Afgebroken") : null,
        reg.conflicten?.length
          ? h("p", { class: "waarschuwing" }, `Twee keer ingevuld: ${reg.conflicten.map((c) => c.code).join(", ")}. De eerste invoer telt tot er gekozen is.`)
          : null,
        reg.keuring && reg.keuring.status !== "open" && reg.keuring.reden ? h("p", { class: "sub" }, `Kwaliteit: ${reg.keuring.reden}`) : null,
      ),
      h("div", { class: "kop-rechts" }, statusLabel, keuringLabel,
        h("button", { class: "knop knop-klein", onclick: () => etiketPrinten(reg.batchnummer ?? reg.lotnummer!, reg.batchnummer ? "batch" : "lot") }, "Etiket printen")),
    ),
    !reg.batchnummer && reg.lotnummer && !reg.work_context ? lotComposition(reg.lotnummer) : null,
    startContextNotice(reg, opVloer),
    middelkeuze.length ? h("h2", { class: "tussenkop-invoer" }, "Middelen") : null,
    middelkeuze.length ? equipmentNotice : null,
    middelkeuze.length ? heldNotice : null,
    middelkeuze.length ? h("div", { class: "formulier" }, middelkeuze.map(equipmentRow)) : null,
    instructies.length ? h("h2", { class: "tussenkop-invoer" }, "Instructies") : null,
    instructies.length ? h("div", { class: "instructies" }, instructies.map(instructieRij)) : null,
    velden.length ? h("h2", { class: "tussenkop-invoer" }, "Metingen en procesparameters") : null,
    h("div", { class: "formulier" }, velden),
    materialOverview ? h("h2", { class: "tussenkop-invoer" }, "Receptmaterialen (voorgeschreven)") : null,
    materialOverview,
    grondstoffen.length ? h("h2", { class: "tussenkop-invoer" }, "Grondstoffen (werkelijk gebruikt)") : null,
    grondstoffen.length ? h("div", { class: "formulier" }, grondstoffen) : null,
    (magInvoeren || (isKwaliteit && (reg.status === "open" || keuringOpen) && metKwaliteit) || (magAfronden && reg.status === "open") || (magBeslissen && keuringOpen))
      ? h("div", { class: "balk-onder" }, h("div", {}, hint, magInvoeren || isKwaliteit ? opslaan : null, magAfronden && reg.status === "open" ? afronden : null, magBeslissen && keuringOpen ? [vrijgeven, herbewerken, afkeuren] : null)) : null,
  );
  werkBij();
  if (equipmentButtons.length) {
    watchEquipmentConnection(equipmentNotice, [...equipmentButtons, exceptionButton], reportButtons);
    void showUncertainEquipment();
    void showHeldInput();
  }
  watchLocalRegistration(reg);
  const current = vastHouden();
  onlineAgain = rechtenOnline() ? undefined : () => {
    if (!current()) return;
    if (reg.lokaal) return checkLocalRegistration?.();
    // Niets getypt of gekozen: het hele scherm, want ook corrigeren en beslissen kan nu weer. Anders alleen de melding.
    if (!unsavedWork()) return void redrawInPlace(reg);
    replaceNotice(reg);
  };
}

/** G-H1-B2-04 (D178): de bevoegdheden zijn na terugkeer van de verbinding opnieuw opgehaald; het geopende scherm volgt. */
let onlineAgain: (() => void) | undefined;
/** Eén keer per getekend scherm, langs welke weg de bevoegdheden ook terugkwamen (G-H1-B3-01). */
export function registrationOnlineAgain() { const follow = onlineAgain; onlineAgain = undefined; follow?.(); }
/** Achtergrondverversing: de medewerker blijft op dezelfde plek en in hetzelfde veld. */
function redrawInPlace(reg: Registratie) {
  const focused = document.activeElement?.closest("#scherm") ? document.activeElement.id : "", top = window.scrollY;
  teken(reg);
  if (focused && focused !== "scherm") document.getElementById(focused)?.focus({ preventScroll: true });
  window.scrollTo(0, top);
}

/** Zolang deze knoppen op het scherm staan: uit zonder verbinding, met de reden erbij (#163, D165). */
function watchEquipmentConnection(notice: HTMLElement, buttons: HTMLButtonElement[], reportButtons: HTMLElement[] = []) {
  let stop: (() => void) | undefined;
  stop = opStatus((st) => {
    if (!notice.isConnected) { stop?.(); return; }
    notice.hidden = st.verbonden;
    for (const button of buttons) button.disabled = !st.verbonden;
    // D172: alleen zonder verbinding; met verbinding kies je het middel gewoon.
    for (const button of reportButtons) button.hidden = st.verbonden;
  });
}

/** Etiket voor deze batch of dit lot. Met verbinding met product en dag; zonder alleen nummer en barcode. */
async function etiketPrinten(nummer: string, soort: "batch" | "lot") {
  const stillOpen = keepScreen();
  let info: EtiketInfo = { nummer, soort, regels: [`Geprint ${new Date().toLocaleDateString("nl-NL")}`] };
  try {
    const [g] = await stuur<{ nummer: string; soort: "batch" | "lot"; product: string | null; dag: string | null; batches: string[] }[]>(
      "GET", `/planning/etiketten?nummers=${encodeURIComponent(nummer)}`);
    if (g) info = { nummer, soort: g.soort, regels: [g.soort === "lot" ? g.batches.join(" ") : g.product ?? "", g.dag ? new Date(`${g.dag}T12:00:00`).toLocaleDateString("nl-NL") : ""].filter(Boolean) };
  } catch { /* zonder verbinding: eenvoudig etiket */ }
  if (!stillOpen()) return; // nog niets gekozen: geen venster over een ander scherm (G-H1-B6-07, D182)
  let vorige: Formaat = "printer";
  try { if (localStorage.getItem("etiketformaat") === "a4") vorige = "a4"; } catch { /* */ }
  const r = await vraag(`Etiket ${nummer}`, [{ naam: "formaat", label: "Waarop print je?", opties: FORMATEN.map((f): [string, string] => [f.id, f.naam]), waarde: vorige }],
    "Printen", "Deze pc onthoudt je keuze. Kies in het afdrukvenster de juiste printer, marges 'geen' en schaal 100%.");
  if (!r) return;
  const formaat = r.formaat as Formaat;
  try { localStorage.setItem("etiketformaat", formaat); } catch { /* */ }
  drukEtikettenAf([info], formaat);
}

// Stappenoverzicht en het werk binnen één stap.
import { wordFor } from "../../../gedeeld/notatie";
import { ApiFout, GeenVerbinding, haal, nieuwId, stuur } from "../api";
import { assertScreenOwner, assertStillPerson, isCurrentPerson, isSamePerson, otherPersonMessage, currentPerson, sessie } from "../sessie";
import { keepScreen, unsavedWork } from "../unsaved";
import { ensureRights, heeftRecht, heeftProductRecht, rechten } from "../rechten";
const enigRecht = (...codes: string[]) => heeftRecht(...codes) || !!rechten()?.products.some(p => codes.includes(p.permission));
import { lokaleRegistraties, restartStep, startStap, stappen } from "../registraties";
import type { Overzicht, Registratie, Stap, Werkvoorraad } from "../types";
import { bevestig, bezigBij, h, laden, melding, tijd, toon, vastHouden, vraag } from "../ui";
import { acties, isArchived, isRestartableStart, voegToe, type Actie } from "../wachtrij";
import { vorigeOverdrachtBlok } from "./overdracht";
import { lotComposition } from "./lot-composition";
import { phaseDiffers } from "../../../gedeeld/input-case";
import { workContextText } from "../../../gedeeld/work-context";
import { completionBlockText } from "./registration-presentation";
import { productName, startedText } from "./registratie";
import { zetScanActie } from "../scan";
import { confirmedSince, withConfirmedWork, currentWork, withHeldLots, geldig, isBlockedInPackage, leesWerkpakket, storedPcSteps, storePcSteps, vernieuwWerkpakket, toepassingsStart, type ApplicationSelection, type PakketBatch } from "../werkpakket";

/** Wat er lokaal al gebeurd is maar nog niet in de werkvoorraad van de server staat. */
async function lokaleAanpassingen() {
  const lijst = await acties();
  const gestart = new Set<string>(); // "PS3|B-2026-0001"
  const inLot = new Set<string>(); // batchnummers in een lot dat nog onderweg is
  // #169 pakket 2 (D171): eigen geweigerde starts die de operator opnieuw kan starten ("PS3|B-2026-0001"). De kopie
  // van een geweigerde start staat nooit bij Bezig (lokaleRegistraties slaat een geblokkeerde registratie over).
  const refused = new Map<string, Actie>();
  for (const a of lijst) {
    // Alleen actuele acties; een gearchiveerde start of lot verbergt geen nieuwe poging van de server (G-161-B3 P05).
    if (isArchived(a)) continue;
    const b = a.body as Record<string, unknown> | undefined;
    if (a.pad === "/registraties" && b && isRestartableStart(a)) { refused.set(`${b.stapcode}|${b.batchnummer ?? b.lotnummer}`, a); continue; }
    if (a.pad === "/registraties" && b) gestart.add(`${b.stapcode}|${b.batchnummer ?? b.lotnummer}`);
    if (a.pad === "/lots" && b) (b.batchnummers as string[]).forEach((n) => inLot.add(n));
  }
  return { gestart, inLot, refused, lokaal: await lokaleRegistraties() };
}

function pasAan(stap: Stap, w: Werkvoorraad, l: Awaited<ReturnType<typeof lokaleAanpassingen>>): Werkvoorraad {
  const afgerondLokaal = new Set(l.lokaal.filter((r) => r.status === "afgerond").map((r) => r.id));
  const open = w.open.filter((r) => !afgerondLokaal.has(r.id));
  for (const r of l.lokaal) {
    if (r.stapcode === stap.code && r.status === "open" && !open.some((o) => o.id === r.id)) open.push(r);
  }
  const wachtend = w.wachtend.filter(
    (x) => !l.gestart.has(`${stap.code}|${x.nummer}`) && !(stap.is_lot_stap && l.inLot.has(x.nummer)),
  );
  return { ...w, open, wachtend };
}

// ---------- Keuring door Kwaliteit (#64) ----------
interface KeuringRij { id: string; registratie_id: string; soort: "batch" | "lot"; nummer: string; product: string | null; product_name?: string | null; stap: string; stapnaam: string; sinds: string; te_meten: number; afwijkingen: number; recipe_phase?: { element_code: string; element_name: string } | null }

/** Wat op Kwaliteit wacht (met verbinding vers, anders de laatst bekende lijst). */
async function keuringen(stap?: string): Promise<KeuringRij[]> {
  try { return (await haal<KeuringRij[]>(`/keuringen${stap ? `?stap=${encodeURIComponent(stap)}` : ""}`)).data; } catch { return []; }
}

/** Bevinding 121: wat kan deze persoon hier zelf doen? Meten, beslissen, of alleen wachten op een ander. */
const inspectionTurn = (k: KeuringRij): "Meten" | "Beoordelen" | null =>
  k.te_meten > 0 ? (heeftProductRecht(k.product, "inspection.record") ? "Meten" : null) : heeftProductRecht(k.product, "inspection.decide") ? "Beoordelen" : null;
function keuringLijst(lijst: KeuringRij[], metStap: boolean) {
  return h("ul", { class: "lijst" }, lijst.map((k) => {
    const turn = inspectionTurn(k);
    return h("li", {}, h("a", { class: "rij", href: `#/reg/${k.registratie_id}` },
      h("div", {},
        h("div", { class: "rij-hoofd" }, k.nummer, (k.product_name ?? k.product) ? h("span", { class: "row-product" }, ` · ${k.product_name ?? k.product}`) : null),
        h("div", { class: "rij-info" }, [metStap ? k.stapnaam : null,
          k.recipe_phase && phaseDiffers(k.recipe_phase, k.stap, k.stapnaam) ? k.recipe_phase.element_name : null, `klaar sinds ${tijd(k.sinds)}`,
          k.te_meten ? `nog ${k.te_meten} ${k.te_meten === 1 ? "meting" : "metingen"}` : "alles gemeten",
          k.afwijkingen ? `${k.afwijkingen} afwijkend` : null].filter(Boolean).join(" · ")),
        turn ? null : h("div", { class: "rij-info" }, k.te_meten > 0 ? "Iemand anders van Kwaliteit meet eerst." : "Wacht op het besluit van de beoordelaar.")),
      h("span", { class: "knop knop-klein" }, turn ?? "Bekijken")));
  }));
}

/** Actuele werkvoorraad voor Kwaliteit; geen voorspellingen (D96). */
async function kwaliteitScherm() {
  const actueel = vastHouden();
  toon(h("h1", {}, "Keuringen"), laden());
  const [teKeuren, alleStappen, overzicht] = await Promise.all([
    keuringen(),
    stappen().catch(() => [] as Stap[]),
    haal<Overzicht[]>("/werkvoorraad").catch(() => ({ data: [] as Overzicht[], vers: false })),
  ]);
  if (!actueel()) return;
  const mine = teKeuren.filter((k) => inspectionTurn(k)), others = teKeuren.filter((k) => !inspectionTurn(k));
  const keuringTegels = alleStappen.filter((s) => s.soort === "keuring").map((s) => {
    const o = overzicht.data.find((x) => x.stapcode === s.code);
    const open = o?.open ?? 0, wachtend = o?.wachtend ?? 0;
    return h("a", { class: open > 0 ? "tegel bezig" : wachtend > 0 ? "tegel" : "tegel leeg", href: `#/stap/${s.code}` },
      h("span", { class: "tegel-nr" }, s.code), h("span", { class: "tegel-naam" }, s.naam),
      h("span", { class: "tegel-werk" }, wachtend > 0 ? `${wachtend} beschikbaar` : "Geen werk beschikbaar"));
  });
  toon(
    h("div", { class: "kop" }, h("div", {}, h("h1", {}, "Keuringen"),
      h("p", { class: "sub" }, "Metingen en besluiten. Een keuringsstap start je zelf voor een batch of lot dat klaarstaat.")),
      overzicht.vers ? null : h("span", { class: "label label-info" }, "Laatst bekende stand")),
    h("div", { class: "work-columns" },
      h("section", { class: "keuring-blok" }, h("h2", {}, `Nu te doen (${mine.length})`),
        mine.length ? keuringLijst(mine, true) : h("p", { class: "leeg" }, "Er is nu niets voor jou te meten of te besluiten."),
        others.length ? h("h2", {}, `Wacht op een ander (${others.length})`) : null,
        others.length ? keuringLijst(others, true) : null),
      keuringTegels.length ? h("section", {}, h("h2", {}, "Keuringsstappen"), h("div", { class: "route keuring" }, keuringTegels)) : null),
  );
}

/** #160/80 (D175): lots uit een work request die nu gevormd kunnen worden, en die nog niet compleet zijn. */
async function lotFormationCounts(): Promise<{ formable: number; notReady: number } | null> {
  if (!enigRecht("execution.lot.create")) return null;
  const list = await stuur<WrLot[]>("GET", "/lots/work-requests").catch(() => null);
  return Array.isArray(list) ? { formable: list.filter((wr) => !wr.blockers.length).length, notReady: list.filter((wr) => wr.blockers.length).length } : null;
}

/** D200: het recept bepaalt of een stap per batch of per lot loopt; staat er ander werk dan gewoon, dan zegt de kop dat. */
const levelText = (usual: string, w: Werkvoorraad) => {
  const lots = w.wachtend.some((x) => x.soort === "lot") || w.open.some((r) => !r.batchnummer), batches = w.wachtend.some((x) => x.soort === "batch") || w.open.some((r) => !!r.batchnummer);
  return lots && batches ? "Per batch of per lot, volgens het recept" : lots ? "Per lot" : batches ? "Per batch" : usual === "batch" ? "Per batch" : "Per lot";
};

export async function stappenScherm() {
  // Kwaliteit heeft een eigen startscherm (#88): zonder de aantallen per processtap.
  if (!enigRecht("execution.start","execution.record","execution.complete","execution.lot.create") && enigRecht("inspection.start","inspection.record","inspection.decide")) return kwaliteitScherm();
  const actueel = vastHouden();
  // Bevinding 18: bij verversen blijft het overzicht staan tot het nieuwe er is.
  if (!document.querySelector("#scherm [data-step-overview]")) toon(h("h1", {}, "Kies een stap"), laden());
  const pcSteps = async () => {
    try {
      const r = await haal<Stap[]>("/config/stappen?voorDezePc=true");
      if (r.vers) void storePcSteps(r.data.map((s) => s.code));
      return r;
    } catch (e) {
      // #160/59 (D175): na herladen zonder verbinding de bewaarde stappen van deze persoon op deze pc.
      const stored = e instanceof GeenVerbinding ? await storedPcSteps() : null;
      if (!stored) throw e;
      return { data: stored, vers: false };
    }
  };
  let geladen;
  try {
    geladen = await Promise.all([
      pcSteps(),
      haal<Overzicht[]>("/werkvoorraad").catch(() => ({ data: [] as Overzicht[], vers: false })),
      lokaleAanpassingen(),
      vorigeOverdrachtBlok(),
      vernieuwWerkpakket().then(async (p) => p ?? await leesWerkpakket()),
      lotFormationCounts(),
      runningDowntimes(),
    ]);
  } catch (e) {
    // #150: zonder verbinding en zonder bewaarde stappenlijst geen onafgevangen fout, maar een melding.
    if (actueel()) toon(h("h1", {}, "Kies een stap"), h("p", { class: "label-buiten_grens" },
      e instanceof GeenVerbinding ? "De stappen zijn zonder verbinding nog niet beschikbaar op deze pc. Maak verbinding en probeer het opnieuw." : (e as Error).message),
      h("button", { class: "knop", onclick: () => void stappenScherm() }, "Opnieuw proberen"));
    return;
  }
  const [{ data: alle }, overzicht, l, overdracht, pakket, lots, downtimes] = geladen;
  // #184: de aantallen zonder verbinding, met wat de server daarna op deze pc nog bevestigde.
  const countedAt = Math.max((overzicht as { requestedAt?: number }).requestedAt ?? 0, pakket?.requestedAt ?? 0);
  const confirmed = overzicht.vers ? [] : await confirmedSince(countedAt);
  if (!actueel()) return;

  const tegel = (s: Stap) => {
    const here = confirmed.filter((r) => r.stapcode === s.code), startedSince = here.filter((r) => Date.parse(r.gestart_op) > countedAt);
    const finishedSince = here.filter((r) => r.status !== "open" && !startedSince.includes(r)).length;
    const o = overzicht.data.find((x) => x.stapcode === s.code);
    const lokaalOpen = l.lokaal.filter((r) => r.stapcode === s.code && r.status === "open").length;
    const open = Math.max(0, (o?.open ?? 0) - finishedSince) + startedSince.filter((r) => r.status === "open" && !l.lokaal.some((x) => x.id === r.id)).length + lokaalOpen;
    // #160/122 en 59 (D175): dezelfde grens als in de stap zelf. Wat klaarstaat maar nu niet kan starten, telt apart; zonder
    // overzicht van de server komt het aantal uit het werkpakket.
    const ready = pakket?.batches.filter((b) => b.ready_steps?.includes(s.code) && !l.gestart.has(`${s.code}|${b.batchnummer}`)) ?? [];
    const readyLots = pakket?.lots?.filter((x) => x.step_code === s.code && !l.gestart.has(`${s.code}|${x.lotnummer}`)).length ?? 0;
    const waiting = Math.max(0, (o?.wachtend ?? (s.is_lot_stap ? 0 : ready.length + readyLots)) - startedSince.length);
    const blocked = s.is_lot_stap ? 0 : Math.min(waiting, ready.filter((b) => isBlockedInPackage(b, s.code, pakket!.version, !overzicht.vers)).length);
    const formable = s.is_lot_stap ? lots?.formable ?? 0 : 0;
    const wachtend = waiting - blocked + formable;
    const heldLots = pakket?.held_lots?.filter((x) => x.step_code === s.code).length ?? 0; // D201
    const notYet = s.is_lot_stap ? lots?.notReady ?? 0 : blocked + heldLots;
    const down = downtimes.find((x) => x.stap === s.code); // bevinding 45
    return h(
      "a",
      { class: `${open > 0 ? "tegel bezig" : wachtend > 0 ? "tegel" : "tegel leeg"}${down ? " tile-down" : ""}`, href: `#/stap/${s.code}` },
      h("span", { class: "tegel-nr" }, s.volgorde),
      h("span", { class: "tegel-naam" }, s.naam),
      down ? h("span", { class: `tile-downtime${down.categorie === "storing" ? " downtime-fault" : ""}` }, `Staat stil: ${down.oorzaaknaam}`) : null,
      h(
        "span",
        { class: "tegel-werk" },
        open > 0 ? h("b", {}, `${open} bezig`) : null,
        open > 0 && wachtend > 0 ? ", " : null,
        wachtend > 0 ? `${wachtend} beschikbaar` : null,
        open === 0 && wachtend === 0 ? "Geen werk beschikbaar" : null,
        notYet > 0 ? h("span", { class: "tile-blocked" }, s.is_lot_stap ? `${notYet} nog niet compleet` : `${notYet} kan nu niet starten`) : null,
      ),
    );
  };

  // Keuringsstappen (#80) doet Kwaliteit, op zijn eigen startscherm (#88); op de vloer staan ze niet tussen de stappen.
  const proces = alle.filter(s => s.soort !== "keuring" || enigRecht("inspection.start","inspection.record","inspection.decide"));
  const batch = proces.filter((s) => s.niveau === "batch");
  const lot = proces.filter((s) => s.niveau === "lot");
  toon(
    h("div", { class: "kop", "data-step-overview": "" }, h("h1", {}, "Kies een stap"), overzicht.vers ? null : h("span", { class: "label label-info" }, "Laatst bekende stand")),
    overdracht,
    batch.length ? h("h2", {}, "Per batch") : null,
    batch.length ? h("div", { class: "route" }, batch.map(tegel)) : null,
    lot.length ? h("h2", {}, "Per lot") : null,
    lot.length ? h("div", { class: "route lot" }, lot.map(tegel)) : null,
  );
}

// ---------- Stilstand ----------
interface Stilstand { id: string; stap: string; oorzaaknaam: string; categorie: string; toelichting: string | null; begin_op: string; wacht?: boolean }
interface Oorzaak { code: string; naam: string; categorie: string }

/** Alle lopende stilstand per stap: van de server, aangevuld met wat deze pc nog moet versturen. */
async function runningDowntimes(): Promise<Stilstand[]> {
  let lijst: Stilstand[] = [];
  try { lijst = (await haal<Stilstand[]>("/stilstand")).data; } catch { /* zonder verbinding en zonder bewaarde lijst */ }
  const wacht = await acties();
  const beeindigd = new Set(wacht.filter((a) => /^\/stilstand\/[^/]+\/einde$/.test(a.pad)).map((a) => a.pad.split("/")[2]));
  for (const a of wacht) {
    const b = a.body as { id: string; stapcode: string; oorzaak: string; oorzaaknaam?: string; toelichting: string | null; begin_op: string } | undefined;
    if (a.pad === "/stilstand" && b && !lijst.some((x) => x.id === b.id)) {
      lijst.push({ id: b.id, stap: b.stapcode, oorzaaknaam: b.oorzaaknaam ?? b.oorzaak, categorie: "", toelichting: b.toelichting, begin_op: b.begin_op, wacht: true });
    }
  }
  return lijst.filter((x) => !beeindigd.has(x.id));
}
const lopendeStilstand = async (code: string): Promise<Stilstand | null> => (await runningDowntimes()).find((x) => x.stap === code) ?? null;
const durationText = (since: string) => { const m = Math.max(0, Math.round((Date.now() - Date.parse(since)) / 60000)); return m < 60 ? `${m} min` : `${Math.floor(m / 60)} u ${m % 60} min`; };

/**
 * D187 (D160/K4, bevinding 8): één ingang voor stilstand. De stap kan ook zonder verbinding; een middel alleen met verbinding.
 * `stepDown`: voor de stap loopt al een stilstand, dan is alleen nog een middel te melden.
 */
export async function stilstandMelden(s: Stap, stepDown: boolean, opnieuw: () => void) {
  const stillOpen = keepScreen();
  if (pendingMiddel) return melding("Een eerdere middelmelding heeft nog geen bevestigd antwoord; probeer die eerst opnieuw", "info");
  // Zijn de middelen van deze pc nog onderweg, dan even wachten: anders ontbreekt de keuze voor een middel zonder uitleg.
  if (navigator.onLine && equipmentLoad?.step === s.code) await Promise.race([equipmentLoad.done, new Promise((r) => setTimeout(r, 4000))]);
  if (!stillOpen()) return;
  const targets = navigator.onLine ? equipmentTargets(s.code) : [];
  if (stepDown && !targets.length) return melding("Voor deze stap is al een stilstand gemeld", "info");
  const about = !navigator.onLine ? " Een middel melden kan alleen met verbinding."
    : equipment?.step === s.code && equipment.state === "unknown" ? " De machines van deze pc zijn nu niet op te halen; een machine melden kan zo niet."
    : equipment?.step === s.code && equipment.state === "none" ? " Aan deze pc is geen machine gekoppeld; vraag dat zo nodig aan Maintenance." : "";
  let oorzaken: Oorzaak[];
  try { oorzaken = (await haal<Oorzaak[]>("/stilstand/oorzaken")).data; } catch { return melding("De lijst met oorzaken is niet beschikbaar zonder verbinding", "fout"); }
  const groep: Record<string, string> = { storing: "Storing", wachten: "Wachten", gepland: "Gepland", overig: "Overig" };
  if (!stillOpen()) return; // nog niets bevestigd: geen venster over een ander scherm (G-H1-B5-02, D181)
  const r = await vraag(`Stilstand in ${s.naam}`, [
    ...(targets.length ? [{ naam: "wat", label: "Wat staat stil?", opties: [...(stepDown ? [] : [["step", `De hele stap ${s.naam}`] as [string, string]]),
      ...targets.map((t): [string, string] => [t.id, `Middel ${t.label}`])], waarde: stepDown ? targets[0].id : "step" }] : []),
    // Bevinding 108: niets vooraf ingevuld; anders komt de eerste oorzaak ongemerkt in de cijfers.
    { naam: "oorzaak", label: "Oorzaak", opties: [["", "Kies een oorzaak"], ...oorzaken.map((o): [string, string] => [o.code, `${groep[o.categorie] ?? o.categorie}: ${o.naam}`])], waarde: "" },
    { naam: "toelichting", label: "Toelichting", optioneel: true, hint: "Bijvoorbeeld welke machine of wat er gebeurt" },
  ], "Stilstand melden", "De stilstand loopt vanaf nu tot je hem beëindigt. Bij een storing krijgt de ploegleider een melding." + about);
  if (!r) return;
  if (r.wat && r.wat !== "step") {
    const target = targets.find((t) => t.id === r.wat)!;
    try { await target.report(r.oorzaak, r.toelichting?.trim() || null); } catch (e) { melding((e as Error).message, "fout"); }
    return;
  }
  const o = oorzaken.find((x) => x.code === r.oorzaak)!;
  await voegToe({
    omschrijving: `Stilstand ${s.code}: ${o.naam}`,
    methode: "POST",
    pad: "/stilstand",
    body: { id: nieuwId(), stapcode: s.code, oorzaak: o.code, oorzaaknaam: o.naam, toelichting: r.toelichting || null, begin_op: new Date().toISOString() },
  });
  melding("Stilstand gemeld", "ok");
  if (stillOpen()) opnieuw();
}

/** De stilstand beëindigen; ook zonder verbinding, via de wachtrij. */
async function endDowntime(st: Stilstand, s: Stap) {
  await voegToe({ omschrijving: `Stilstand ${s.code} beëindigd`, methode: "POST", pad: `/stilstand/${st.id}/einde`, body: { eind_op: new Date().toISOString() } });
}
/** Bevinding 109: rood alleen bij een storing; schoonmaken, omstellen of wachten is rustiger. */
function stilstandBlok(st: Stilstand, s: Stap, magMelden: boolean, opnieuw: () => void) {
  return h("section", { class: `stilstand-blok${st.categorie === "storing" ? " downtime-fault" : ""}`, role: "status" },
    h("div", {},
      h("h2", {}, `Stilstand: ${st.oorzaaknaam}`),
      h("p", {}, `Sinds ${tijd(st.begin_op)} (${durationText(st.begin_op)})`, st.toelichting ? ` · ${st.toelichting}` : "", ". Nieuw werk start pas als de stilstand is beëindigd."),
      st.wacht ? h("span", { class: "label label-info" }, "Nog niet verstuurd") : null),
    magMelden
      ? h("button", { class: "knop knop-hoofd", onclick: async () => {
          // D118 (#116.4): geen nieuwe eindnotitie bij processtapstilstand; herstelnotities horen bij de middelstilstand.
          // Bestaande notities blijven historie; de server neemt een notitie van oudere wachtrijen nog aan (D18).
          const stillOpen = keepScreen();
          if (!await bevestig("Stilstand beëindigen", `${s.naam} kan daarna weer verder. Wat er aan een machine is hersteld, leg je vast bij de middelstilstand.`, "Beëindigen")) return;
          await endDowntime(st, s);
          melding("Stilstand beëindigd", "ok");
          if (stillOpen()) opnieuw();
        } }, "Stilstand beëindigen")
      : null);
}

// ---------- Middelstilstand: uitsluitend online, nooit via de wachtrij ----------
interface EquipmentChoice { id:string; code:string; name:string; open_downtime_id:string|null }
type MiddelMelding={id:string;stapcode:string;equipmentId:string;oorzaak:string;toelichting:string|null};
// Alleen in geheugen, uitsluitend bij exact dezelfde persoonlijke sessie.
let pendingMiddel:{token:string|null;body:MiddelMelding}|null=null;
let middelVerzoekBezig=false;
// D187: de middelen die op deze pc nu te melden zijn, voor de ene knop Stilstand melden. Alleen in geheugen, per persoon en stap.
interface EquipmentTarget { id: string; label: string; report: (cause: string, note: string | null) => Promise<void> }
let equipment: { step: string; token: string | null; state: "none" | "ready" | "unknown"; targets: EquipmentTarget[] } | null = null;
let equipmentLoad: { step: string; done: Promise<unknown> } | null = null;
const equipmentTargets = (step: string): EquipmentTarget[] => equipment?.step === step && isSamePerson(equipment.token) ? equipment.targets : [];
export async function middelstilstandBlok(s:Stap, opnieuw:()=>void, actueel:()=>boolean):Promise<Node|null>{
  const token=sessie.token;
  equipment={step:s.code,token,state:"unknown",targets:[]};
  const geldig=()=>actueel()&&isSamePerson(token)&&heeftRecht("downtime.record");
  if(!geldig()||s.soort!=="proces")return null;
  if(pendingMiddel&&!isSamePerson(pendingMiddel.token))pendingMiddel=null;
  // G-H1-B2-02 (D178): wat is bevestigd, stopt nooit stil. Dezelfde persoon gaat door op zijn nieuwe aanmelding.
  const authorized=async()=>{
    assertScreenOwner();
    if(!isSamePerson(token))throw new Error(otherPersonMessage());
    await ensureRights();
    if(!heeftRecht("downtime.record"))throw new Error("Geen MES-bevoegdheid voor deze handeling");
    assertScreenOwner();
    return {authorization:"Bearer "+sessie.token};
  };
  const show=(text:string)=>{if(actueel())error.textContent=text;else melding(text,"fout");};
  const pad="/stilstand/middelen";
  const error=h("p",{class:"foutmelding",role:"alert"});
  const section=h("section",{class:"plan"},h("h2",{},"Machines die stilstaan"),error);
  const retry=()=>h("button",{class:"knop",onclick:opnieuw},"Vernieuwen");
  const noEquipment=()=>{equipment={step:s.code,token,state:"none",targets:[]};return null;};
  async function send(body:MiddelMelding){
    if(middelVerzoekBezig)return melding("Er loopt al een melding; wacht op het antwoord","info");
    const headers=await authorized();
    if(!navigator.onLine){show("Geen verbinding; niets in de offlinewachtrij geplaatst.");return;}
    middelVerzoekBezig=true;
    pendingMiddel={token,body};
    try{
      await stuur("POST",pad,body,headers);
      if(pendingMiddel?.body.id===body.id)pendingMiddel=null;
      melding("Middelstilstand gemeld","ok");
      if(actueel())opnieuw();
    }catch(e){
      // Bij een ontbrekend/ambigu antwoord kan de server al hebben opgeslagen.
      // Hergebruik daarom exact dezelfde UUID en payload.
      if(e instanceof ApiFout&&e.status>=400&&e.status<500&&pendingMiddel?.body.id===body.id)pendingMiddel=null;
      if(pendingMiddel?.body.id===body.id){melding("Uitkomst onzeker; probeer dezelfde melding opnieuw","fout");if(actueel())opnieuw();}
      else show((e as Error).message);
    }finally{middelVerzoekBezig=false;}
  }
  if(pendingMiddel){
    const body=pendingMiddel.body;
    section.append(h("p",{class:"sub"},"Een eerder verstuurde middelmelding heeft nog geen bevestigd antwoord (stap "+body.stapcode+")."),
      h("button",{class:"knop knop-hoofd",onclick:()=>send(body)},"Zelfde melding opnieuw proberen"));
    return section;
  }
  let choices:EquipmentChoice[];
  try{
    if(!navigator.onLine)throw new GeenVerbinding();
    choices=await stuur<EquipmentChoice[]>("GET",pad+"/keuzes?stapcode="+encodeURIComponent(s.code),undefined,{authorization:"Bearer "+token});
  }catch(e){
    if(!geldig())return null;
    // Bevinding 5: zonder verbinding is niet bekend of er een machine stilstaat; dan ook geen blok dat dat suggereert.
    if(e instanceof GeenVerbinding)return null;
    // 403: geen middelencontext voor dit werkstation. Verwacht, geen fout voor de operator;
    // de server blijft weigeren. Geen verbinding en andere fouten blijven zichtbaar.
    // Bevinding 7 en D156: niet stil verbergen; het venster Stilstand melden zegt dat er geen middel is gekoppeld.
    if(e instanceof ApiFout&&e.status===403)return noEquipment();
    error.textContent=(e as Error).message;
    section.append(retry());return section;
  }
  if(!geldig())return null;
  if(!choices.length)return noEquipment();
  equipment={step:s.code,token,state:"ready",targets:choices.filter(m=>!m.open_downtime_id).map(m=>({id:m.id,label:m.code+" — "+m.name,
    report:(cause,note)=>send({id:nieuwId(),stapcode:s.code,equipmentId:m.id,oorzaak:cause,toelichting:note})}))};
  const down=choices.filter(m=>m.open_downtime_id);
  if(!down.length)return null;
  // Bevinding 111: oorzaak, begin en duur erbij. Lukt dat niet, dan blijft de machine zelf wel zichtbaar.
  const details=await stuur<{id:string;reason_name:string;note:string|null;started_at:string}[]>("GET",pad,undefined,{authorization:"Bearer "+token}).catch(()=>[]);
  if(!geldig())return null;
  const list=h("ul",{class:"lijst"},down.map(m=>h("li",{class:"rij"},
    h("div",{},h("div",{class:"rij-hoofd"},m.name+" ("+m.code+")"),
      (d=>h("div",{class:"rij-info"},d?`${d.reason_name} · sinds ${tijd(d.started_at)} (${durationText(d.started_at)})${d.note?` · ${d.note}`:""}`:"Staat stil"))(details.find(x=>x.id===m.open_downtime_id))),
    h("button",{class:"knop",onclick:async()=>{
      const r=await vraag("Middelstilstand beëindigen",[{naam:"notitie",label:"Wat is er gedaan?",type:"tekstvak",optioneel:true,maxLengte:500}],"Beëindigen",m.name+" kan daarna weer worden gebruikt. Een technische blokkade verandert hierdoor niet.");
      if(!r)return;
      if(!navigator.onLine){show("Geen verbinding; niets in de offlinewachtrij geplaatst.");return;}
      const headers=await authorized();
      try{
        await stuur("POST",pad+"/"+m.open_downtime_id+"/einde",{notitie:r.notitie?.trim()||""},headers);
        melding("Middelstilstand beëindigd","ok");
        if(actueel())opnieuw();
      }catch(e){show((e as Error).message+" — vernieuw om de actuele stand te controleren.");}
    }},"Beëindigen"))));
  section.append(list);
  return section;
}

// ---------- Planning ----------
interface PlanItem { soort: "batch" | "lot"; nummer: string; volgorde: number; opmerking: string | null; status: "gepland" | "bezig" | "gedaan"; batches: string[] }

/** Planning van vandaag voor deze stap; zonder verbinding de laatst bekende, en anders niets. */
async function planVandaag(code: string): Promise<PlanItem[]> {
  try { return (await haal<PlanItem[]>(`/planning/vandaag?stap=${code}`)).data; } catch { return []; }
}
const STAND: Record<PlanItem["status"], string> = { gepland: "Nog doen", bezig: "Bezig", gedaan: "Gedaan" };

function planBlok(plan: PlanItem[]): Node | null {
  if (!plan.length) return null;
  return h("section", { class: "plan" },
    h("h2", {}, "Gepland voor vandaag"),
    h("ol", { class: "planlijst" }, plan.map((p) =>
      h("li", { class: `plan-${p.status}` },
        h("span", { class: "plan-nr" }, p.volgorde),
        h("span", { class: "plan-naam" }, p.nummer,
          p.batches.length ? h("span", { class: "rij-info" }, ` ${p.batches.join(", ")}`) : null,
          p.opmerking ? h("span", { class: "rij-info plan-opmerking" }, p.opmerking) : null),
        h("span", { class: "plan-stand" }, STAND[p.status])))));
}

/** Bevindingen 100 en 101: batch of lot, het product, en van wie het werk is. */
const kindText = (kind: "batch" | "lot") => h("span", { class: "row-kind" }, kind === "batch" ? "Batch " : "Lot ");
const mineFirst = (list: Registratie[]) => { const own = (r: Registratie) => !!sessie.operatornaam && r.operator === sessie.operatornaam; return [...list.filter(own), ...list.filter((r) => !own(r))]; };
function regRij(r: Registratie) {
  const other = !!sessie.operatornaam && r.operator !== sessie.operatornaam, product = productName(r), context = workContextText(r.work_context);
  return h("li", {},
    h("a", { class: "rij", href: `#/reg/${r.id}` },
      h("div", {},
        h("div", { class: "rij-hoofd" }, kindText(r.batchnummer ? "batch" : "lot"), r.batchnummer ?? r.lotnummer, product ? h("span", { class: "row-product" }, ` · ${product}`) : null),
        h("div", { class: "rij-info" }, startedText(r), other ? ` op ${r.pc}` : "", r.poging && r.poging > 1 ? ` · poging ${r.poging}` : "", r.herbewerking_start ? ` · herbewerking: ${r.reden}` : ""),
        context ? h("div", { class: "row-context" }, context) : null,
        completionBlockText(r.subject_status) ? h("p", { class: "sub" }, completionBlockText(r.subject_status)) : null),
      r.lokaal ? h("span", { class: "label label-info" }, "Nog niet verstuurd")
        // Zelfde maat, ook bij overname (#55). De persoonlijke registratie blijft ongewijzigd.
        : h("span", { class: "knop knop-klein" }, other ? "Overnemen" : "Verder invullen")),
    !r.batchnummer && r.lotnummer && !r.work_context ? lotComposition(r.lotnummer) : null);
}

type StartBlockResult = { id: string; configuration_block: boolean; paper_fallback_allowed: boolean };

/**
 * #157 (D146): een startblokkade melden. Bij een blokkade door de receptinstellingen kan een ploegleider meteen
 * doorgaan op papier vastleggen; nainvoeren kan pas als het recept van de batch is hersteld (geen achterdeur).
 */
async function reportStartBlock(batchNumber: string, stepCode: string, stepName: string, blockText: string | null, refresh: () => void) {
  const stillOpen = keepScreen(), person = currentPerson();
  const reason = blockText?.startsWith("Geen eenduidige batchtoepassing") ? "application_ambiguous" : "other";
  const answer = await vraag("Blokkade melden",
    [{ naam: "detail", label: "Toelichting", type: "tekstvak", optioneel: reason !== "other", maxLengte: 500,
       hint: reason === "other" ? "Beschrijf kort wat de start tegenhoudt." : undefined }],
    "Melden", `${batchNumber} · ${stepName}: ${blockText ?? "de start lukt niet"}`);
  if (!answer) return;
  let result: StartBlockResult;
  try {
    result = await stuur<StartBlockResult>("POST", "/start-blocks", {
      batch: batchNumber, step: stepCode, reason, detail: answer.detail?.trim() || null, pc: sessie.inhoud()?.pcId ?? null,
    });
  } catch (e) {
    melding(e instanceof GeenVerbinding ? "Melden kan alleen met verbinding. Waarschuw de ploegleider." : (e as Error).message, "fout");
    return;
  }
  if (!result.paper_fallback_allowed) {
    melding(result.configuration_block
      ? "Blokkade gemeld. Dit komt door de receptinstellingen: waarschuw de ploegleider, die kan doorgaan op papier vastleggen."
      : "Blokkade gemeld. Beheer ziet hoe vaak deze blokkade voorkomt.", "ok");
    return;
  }
  // Doorgaan op papier hoort bij wie de blokkade meldde (G-H1-B6-02, D182).
  if (!isCurrentPerson(person)) {
    melding(`De blokkade van ${stepCode} voor ${batchNumber} is gemeld door wie hiervoor was ingelogd. Doorgaan op papier is niet vastgelegd; meld de blokkade opnieuw als dat nodig is.`, "info");
    return;
  }
  // De blokkade is al gemeld: het vervolg komt ook als het scherm intussen is verlaten.
  const paper = await vraag("Doorgaan op papier",
    [{ naam: "reason", label: "Reden", type: "tekstvak", maxLengte: 500 }], "Vastleggen",
    "De blokkade komt door de receptinstellingen. Werk verder op het lege formulier van deze stap. " +
    "Nainvoeren kan pas als Process Engineering het recept van deze batch heeft hersteld.");
  if (!paper) { melding("Blokkade gemeld, zonder doorgaan op papier.", "ok"); return; }
  try {
    await stuur("POST", `/start-blocks/${result.id}/paper-fallback`, { reason: paper.reason.trim() });
    melding(`Doorgaan op papier vastgelegd voor ${batchNumber}. Gebruik het lege formulier van ${stepName}.`, "ok");
    if (stillOpen()) refresh();
  } catch (e) {
    melding((e as Error).message, "fout");
  }
}

/** Zichtbare context en uitvoerbaarheid van de toepassing in het lokale pakket. */
export function recepttoepassingContext(pakket: PakketBatch | undefined, code: string, version: number | undefined, applicationRequired = false): {
  label: string | null; blocked: boolean; selection: ApplicationSelection | null; packageRequired: boolean; phase?: { element_code: string; element_name: string };
} {
  if (!pakket) return applicationRequired
    ? { label: "Werkpakket ontbreekt. Vernieuw het pakket voordat je start.", blocked: true, selection: null, packageRequired: true }
    : { label: null, blocked: false, selection: null, packageRequired: false };
  try {
    const selection = toepassingsStart(pakket, code, version ?? 0);
    if (!selection) return { label: null, blocked: false, selection, packageRequired: true };
    const phase = pakket.steps.find(s => s.control_recipe_stap_id === selection.control_recipe_stap_id);
    const label = [phase?.element_code, phase?.element_name].filter(Boolean).join(" — ");
    return { label: `Control Recipe ${pakket.control_recipe.code} · revisie ${pakket.control_recipe.revision}` +
      (label ? ` · receptfase ${label}` : " · recepttoepassing geselecteerd"), blocked: false, selection, packageRequired: true,
      ...(phase?.element_code && phase.element_name ? { phase: { element_code: phase.element_code, element_name: phase.element_name } } : {}) };
  } catch (error) {
    return { label: (error as Error).message, blocked: true, selection: null, packageRequired: true };
  }
}

/** G-H1-B1-01 (D177): blijft staan tot iemand bij de registratie bevestigt dat de waarden zijn gecontroleerd. */
function startNotices(notices: Werkvoorraad["start_notices"]) {
  return notices?.length ? h("section", { class: "start-notices", role: "status" }, h("h2", {}, `Waarden controleren (${notices.length})`),
    h("p", { class: "waarschuwing" }, "Bij de start van deze lots golden andere grenzen of hoeveelheden dan op het scherm stonden."),
    h("ul", { class: "lijst" }, notices.map((n) => h("li", {}, h("a", { class: "rij", href: `#/reg/${n.id}` },
      h("div", {}, h("div", { class: "rij-hoofd" }, n.lotnummer)), h("span", { class: "knop knop-klein" }, "Controleren")))))) : null;
}

let latestStepDraw = 0;
let drawnList: { element: Element; code: string; person: ReturnType<typeof currentPerson> } | null = null;
/** Een nieuwere opvraag van de lijst vervangt een oudere. Mislukt de nieuwste, dan nooit blijven laden (G-H1-B5-04, D181). */
export async function stapScherm(code: string) {
  const current = vastHouden(), draw = ++latestStepDraw;
  const isLatest = () => current() && draw === latestStepDraw;
  try { await drawStep(code, isLatest); }
  catch (e) {
    if (!isLatest()) return;
    toon(h("h1", {}, code), h("p", { class: "leeg", role: "alert" }, `De lijst van deze stap kon niet worden geladen. ${(e as Error).message}`),
      h("button", { class: "knop", onclick: () => void stapScherm(code) }, "Opnieuw proberen"));
  }
}
async function drawStep(code: string, isLatest: () => boolean) {
  const actueel = vastHouden();
  // #190 (D201): bij verversen blijft de lijst van deze persoon staan tot de nieuwe er is, geen leeg scherm tussendoor.
  const shown = document.querySelector("#scherm [data-step-list]");
  if (!(shown && drawnList?.element === shown && drawnList.code === code && isCurrentPerson(drawnList.person))) toon(h("h1", {}, code), laden());
  const s = (await stappen()).find((x) => x.code === code);
  if (!s) {
    if (isLatest()) toon(h("h1", {}, "Onbekende stap"), h("a", { href: "#/stappen" }, "Terug naar de stappen"));
    return;
  }
  let w: Werkvoorraad;
  let vers = true, listRequestedAt = 0;
  try {
    const r = await haal<Werkvoorraad>(`/werkvoorraad/${code}`);
    w = r.data;
    vers = r.vers;
    listRequestedAt = r.requestedAt;
  } catch {
    w = { open: [], wachtend: [] };
    vers = false;
  }
  // #122 (D129): werkpakket vernieuwen met verbinding; zonder verbinding het bewaarde pakket. Na herladen zonder
  // verbinding staan de batches die volgens het pakket in deze stap klaarstonden weer in de lijst.
  const pakket = (vers ? await vernieuwWerkpakket() : null) ?? await leesWerkpakket();
  const pakketVan = (nummer: string) => pakket?.batches.find((b) => b.batchnummer === nummer);
  // G-H1-B2-01 (D178): per batch of lot de nieuwste van lijst en pakket.
  // #184: wat de server daarna op deze pc nog bevestigde, gaat voor.
  if (!vers) w = withConfirmedWork(currentWork(w, listRequestedAt, pakket, s), await confirmedSince(Math.max(listRequestedAt, pakket?.requestedAt ?? 0)), s);
  if (!s.is_lot_stap) w = withHeldLots(w, listRequestedAt, pakket, s);
  const localState = await lokaleAanpassingen();
  w = pasAan(s, w, localState);
  const [plan, stil, teKeuren, keuzes] = await Promise.all([planVandaag(code), lopendeStilstand(code),
    s.velden.some((v) => v.gemeten_door === "kwaliteit") ? keuringen(code) : Promise.resolve([] as KeuringRij[]),
    s.soort === "proces" && !s.is_lot_stap && vers ? uitvoeringskeuzes(code) : Promise.resolve([] as KeuzeBatch[])]);
  // Wat vandaag gepland is eerst, in de volgorde van de planning.
  const plek = new Map(plan.map((p) => [p.nummer, p.volgorde]));
  w.wachtend.sort((a, b) => (plek.get(a.nummer) ?? 1e6) - (plek.get(b.nummer) ?? 1e6));
  const eersteBatchStap = (await stappen()).filter((x) => x.niveau === "batch")[0]?.code;
  if (!isLatest()) return; // een nieuwere opvraag van deze lijst tekent zelf

  const isKeuring = s.soort === "keuring";
  // Bevinding 6: wat hier net is afgerond en nog naar de server moet, blijft zichtbaar.
  const finishedHere = localState.lokaal.filter((r) => r.stapcode === s.code && r.status === "afgerond");
  const opVloer = heeftRecht("downtime.record") && !isKeuring;
  const opnieuw = () => void stapScherm(code);
  // D187: loopt er al een stilstand voor de stap, dan blijft de knop alleen staan als er nog een middel te melden is.
  const reportButton = opVloer ? h("button", { class: "knop knop-klein", hidden: !!stil, onclick: () => stilstandMelden(s, !!stil, opnieuw) }, "Stilstand melden") : null;
  const kop = h(
    "div",
    { class: "kop", "data-step-list": code },
    h("div", {}, h("p", { class: "back-link" }, h("a", { href: "#/stappen" }, isKeuring ? "← Keuringen" : "← Alle stappen")), h("h1", {}, s.naam), h("p", { class: "sub" },
      isKeuring ? `Keuring per ${s.niveau === "batch" ? "batch" : "lot"}: starten, meten en daarna een besluit.`
        : s.is_lot_stap ? "Hier worden batches één lot. De planner of de ploegleider bepaalt welke batches in een lot gaan." : levelText(s.niveau, w),
      pakket && (pakket.batches.length || pakket.lots?.length) ? h("span", { class: "werkpakket-geldig" }, ` · Zonder verbinding verder werken kan tot ${tijd(pakket.offline_valid_until)}`) : null)),
    h("div", { class: "kop-rechts" },
      vers ? null : h("span", { class: "label label-info" }, "Laatst bekende stand"),
      reportButton),
  );

  const bezig = [
    h("h2", {}, "Bezig"),
    w.open.length ? h("ul", { class: "lijst" }, mineFirst(w.open).map(regRij))
      // Bevinding 41: zonder verbinding en zonder bewaarde lijst is "niets open" niet zeker.
      : h("p", { class: "leeg" }, !vers && !listRequestedAt ? "Zonder verbinding is niet bekend wat hier openstaat." : "Er staat niets open in deze stap."),
    ...(finishedHere.length ? [h("h2", {}, "Net afgerond, nog niet verstuurd"), h("ul", { class: "lijst" }, finishedHere.map((r) => h("li", {}, h("a", { class: "rij", href: `#/reg/${r.id}` },
      h("div", {}, h("div", { class: "rij-hoofd" }, kindText(r.batchnummer ? "batch" : "lot"), r.batchnummer ?? r.lotnummer, productName(r) ? h("span", { class: "row-product" }, ` · ${productName(r)}`) : null),
        h("div", { class: "rij-info" }, `Afgerond ${tijd(r.afgerond_op)}. De volgende stap kan starten zodra dit is verstuurd.`)), h("span", { class: "label label-info" }, "Nog niet verstuurd")))))] : []),
  ];

  // Alleen operators en ploegleiders voeren in; andere rollen kijken mee. Een keuringsstap (#80) doet alleen Kwaliteit.
  const startRecht = isKeuring ? "inspection.start" : "execution.start";
  const kanStarten = (product: string | null | undefined) => heeftProductRecht(product, startRecht);
  const waitingContext = (x: Werkvoorraad["wachtend"][number]) => recepttoepassingContext(
    x.soort === "batch" && !s.is_lot_stap ? pakketVan(x.nummer) : undefined, s.code, pakket?.version, x.recipe_application_required);
  // H1a: een bekende hold verhindert zowel klikken als scannen. De server blijft
  // leidend bij een hold die na het ophalen van de werkvoorraad is opgelegd.
  const knownHold = (x: Werkvoorraad["wachtend"][number]) =>
    x.held === true || x.soort === "batch" && pakketVan(x.nummer)?.held === true;
  const heldMessage = (x: Werkvoorraad["wachtend"][number], next: string) => `De ploegleider houdt ${x.soort === "batch" ? "deze batch" : "dit lot"} vast${x.hold_reason ? ` (${x.hold_reason})` : ""}. ${next} kan pas na vrijgeven.`;
  // De uitkomst van een start hoort bij wie startte; een ander krijgt uitleg, niet de uitkomst zelf (D180, D181).
  const explainToOther = (person: ReturnType<typeof currentPerson>, action: string, nr: string) => {
    if (isCurrentPerson(person)) return false;
    melding(`${action} van ${s.code} voor ${nr} hoorde bij wie hiervoor was ingelogd. Kijk in de lijst van deze stap hoe het werk er nu voor staat.`, "info");
    return true;
  };
  const startWaiting = async (x: Werkvoorraad["wachtend"][number], context: ReturnType<typeof recepttoepassingContext>) => {
    const person = currentPerson(), stillOpen = keepScreen();
    try {
      if (knownHold(x)) throw new Error(heldMessage(x, "Een nieuwe stap starten"));
      if (context.blocked) throw new Error(context.label ?? "Recepttoepassing ontbreekt.");
      const reg = await startStap(s.code, x.soort === "batch" ? { batchnummer: x.nummer } : { lotnummer: x.nummer }, context, x.product, x.herbewerking, x.lot_contract_required, x.start_expectation, x);
      if (stillOpen()) location.hash = `#/reg/${reg.id}`;
      else if (!explainToOther(person, "Starten", x.nummer)) melding(`${s.code} gestart voor ${x.nummer}`, "ok"); // nooit stil (G-H1-B5-08, D181)
    } catch (error) {
      if (!explainToOther(person, "Starten", x.nummer)) melding((error as Error).message, "fout");
    }
  };
  // #169 pakket 2 (D171): eigen geweigerde start opnieuw starten, alleen met verbinding.
  const refusedText = (start: Actie) => {
    const reason = (start.fout ?? "").trim().replace(/[.\s]+$/, "");
    return `De server weigerde je start${reason ? `: ${reason}` : ""}. Je kunt opnieuw starten: dat is een nieuwe start, die de server opnieuw toetst. Meetwaarden die je al had ingevoerd, staan dan klaar om te controleren; andere invoer voer je opnieuw in.`;
  };
  const refusedStartFor = (x: Werkvoorraad["wachtend"][number]) => s.is_lot_stap ? undefined : localState.refused.get(`${s.code}|${x.nummer}`);
  const restartWaiting = async (x: Werkvoorraad["wachtend"][number], start: Actie, context: ReturnType<typeof recepttoepassingContext>) => {
    const person = currentPerson(), hash = location.hash;
    // Is het scherm intussen vernieuwd, dan is de lijst van vóór de uitkomst. Staat deze stap nog open, haal haar dan opnieuw op.
    const refreshStep = () => { if (location.hash === hash && rechten() && !unsavedWork()) opnieuw(); };
    // G-H1-B4-02 (D180): de uitkomst hoort bij wie opnieuw startte; een ander krijgt uitleg, niet de uitkomst zelf.
    const forOther = () => {
      if (!explainToOther(person, "Opnieuw starten", x.nummer)) return false;
      refreshStep();
      return true;
    };
    try {
      if (knownHold(x)) throw new Error(heldMessage(x, "Een nieuwe stap starten"));
      if (context.blocked) throw new Error(context.label ?? "Recepttoepassing ontbreekt.");
      const reg = await restartStep(start, context, x.product, x.start_expectation);
      if (actueel()) location.hash = `#/reg/${reg.id}`;
      else if (!forOther()) { melding(`${s.code} opnieuw gestart voor ${x.nummer}`, "ok"); refreshStep(); } // vernieuwd of verlaten (D179)
    } catch (error) {
      if (forOther()) return;
      melding((error as Error).message, "fout");
      refreshStep();
    }
  };
  // D203: tijdens een stilstand van deze stap start er niets; één knop beëindigt de stilstand en start.
  const endAndStart = async (x: Werkvoorraad["wachtend"][number], start: () => Promise<void>) => {
    if (!stil) return start();
    if (!opVloer) return melding(`Deze stap staat stil (${stil.oorzaaknaam}). Starten kan pas als de stilstand is beëindigd.`, "fout");
    const token = sessie.token;
    if (!await bevestig("Stilstand beëindigen en starten?", `De stilstand (${stil.oorzaaknaam}, sinds ${tijd(stil.begin_op)}) eindigt nu en ${x.nummer} start.`, "Beëindigen en starten")) return;
    assertStillPerson(token);
    await endDowntime(stil, s);
    await start();
  };
  const lotRecht = enigRecht("execution.lot.create");
  let klaar: Node[];
  if (s.is_lot_stap && lotRecht) {
    const formable = vers ? await werkRequestLots() : [];
    klaar = formable.length ? formable : [h("p", { class: "leeg" }, vers ? "Er is nu geen lot om te vormen." : "Een lot vormen kan alleen met verbinding.")];
  } else if (s.is_lot_stap) klaar = [h("p", { class: "leeg" }, "Een lot vormen hoort niet bij je taken.")];
  else {
    const eerste = eersteBatchStap === s.code;
    const expired = (x: Werkvoorraad["wachtend"][number]) => !vers && !!pakketVan(x.nummer) && !geldig(pakketVan(x.nummer)!);
    // #160/122 (D175): wat nu niet kan starten, staat apart en nooit onder "Klaar om te starten".
    const cannotStart = (x: Werkvoorraad["wachtend"][number]) => !s.is_lot_stap && (knownHold(x) || waitingContext(x).blocked || expired(x));
    const rows = (list: Werkvoorraad["wachtend"]) => h(
            "ul",
            { class: "lijst" },
            list.map((x) => {
              const context = waitingContext(x);
              const held = knownHold(x);
              const refused = refusedStartFor(x);
              return h(
                "li",
                { class: "rij" },
                h("div", {}, h("div", { class: "rij-hoofd" }, kindText(x.soort), x.nummer, productName(x) ? h("span", { class: "row-product" }, ` · ${productName(x)}`) : null, plek.has(x.nummer) ? h("span", { class: "label label-plan" }, `Gepland, nr ${plek.get(x.nummer)}`) : null,
                    x.herbewerking ? h("span", { class: "label label-herbewerking" }, "Herbewerking") : null,
                    held ? h("span", { class: "label label-wacht" }, "Vastgehouden") : null,
                    refused ? h("span", { class: "label label-refused" }, "Start geweigerd") : null,
                    // D157 (voorstel 9): wie mag vasthouden en vrijgeven, gaat direct naar deze batch in Batchuitvoering.
                    held && heeftProductRecht(x.product, "execution.hold")
                      ? h("a", { class: "knop knop-klein", href: `../portaal/index.html#/productie/uitvoering/${encodeURIComponent(x.nummer)}` }, "Naar Batchuitvoering") : null,
                    expired(x) ? h("span", { class: "label label-wacht" }, "Werkpakket verlopen") : null),
                  // Bevinding 33: twee rustige regels per batch; de receptfase alleen als die iets toevoegt of de start tegenhoudt.
                  h("div", { class: "rij-info" }, [x.herbewerking ? `Terug naar deze stap: ${x.herbewerking}` : !eerste && x.sinds ? `Klaar sinds ${tijd(x.sinds)}` : null,
                    context.phase && phaseDiffers(context.phase, s.code, s.naam) ? context.phase.element_name : null, workContextText(x.work_context) || null].filter(Boolean).join(" · ")),
                  context.blocked && context.label ? h("div", { class: "rij-info recepttoepassing" }, context.label) : null,
                  held ? h("p", { class: "sub" }, heldMessage(x, "Starten")) : null,
                  refused ? h("p", { class: "sub" }, refusedText(refused)) : null,
                  x.soort === "lot" && !x.work_context ? lotComposition(x.nummer) : null),
                (() => {
                  const k = keuzes.find(b => b.batchnummer === x.nummer);
                  if (!k || !kanStarten(x.product)) return null;
                  const gemaakt = k.parameters.filter(p => p.chosen).map(p => `${p.code}: ${p.options.find(o => o.code === p.chosen)?.name ?? p.chosen}`);
                  return h("div", { class: "rij-keuze" }, gemaakt.length ? h("span", { class: "label label-plan" }, `Keuze ${gemaakt.join(", ")}`) : null,
                    h("button", { class: "knop", onclick: () => keuzeMaken(k, opnieuw) }, "Uitvoeringskeuze"));
                })(),
                !held && context.blocked && heeftProductRecht(x.product, "execution.start", "execution.record", "execution.correct")
                  ? h("button", { class: "knop", onclick: () => reportStartBlock(x.nummer, s.code, s.naam, context.label, opnieuw) }, "Blokkade melden")
                  : null,
                !kanStarten(x.product) || s.is_lot_stap || cannotStart(x) ? null : refused
                  ? h("div", { class: "rij-keuze" },
                      h("button", { class: "knop knop-hoofd", disabled: !navigator.onLine, onclick: () => endAndStart(x, () => restartWaiting(x, refused, context)) },
                        stil ? "Stilstand beëindigen en starten" : refused.restartId ? "Opnieuw proberen" : "Opnieuw starten"),
                      navigator.onLine ? null : h("span", { class: "sub" }, "Alleen met verbinding"))
                  : h(
                  "button",
                  {
                    class: "knop knop-hoofd",
                    onclick: () => endAndStart(x, () => startWaiting(x, context)),
                  },
                  stil ? "Stilstand beëindigen en starten" : isKeuring ? "Keuring starten" : "Start",
                ),
              );
            }),
          );
    const startable = w.wachtend.filter((x) => !cannotStart(x)), blocked = w.wachtend.filter(cannotStart);
    klaar = [
      h("h2", {}, "Klaar om te starten"),
      startable.length ? rows(startable)
        : blocked.length ? h("p", { class: "leeg" }, "Er is nu niets dat kan starten.")
        : h("p", { class: "leeg" }, eerste ? "Er staat vandaag geen werk klaar in deze stap. Werk voor een latere dag verschijnt op die dag. Toch iets nodig vandaag? Vraag de ploegleider." : "Nog niets klaar voor deze stap."),
      blocked.length ? h("h2", {}, `Kan nu niet starten (${blocked.length})`) : null,
      blocked.length ? rows(blocked) : null,
      // Bevinding 38: wat er voor een latere dag is uitgegeven; alleen om te weten wat er komt.
      w.planned_later?.length ? h("h2", {}, "Later gepland") : null,
      w.planned_later?.length ? h("p", { class: "sub" }, "Dit kan pas op de dag zelf starten, of als de ploegleider het naar voren haalt.") : null,
      w.planned_later?.length ? h("ul", { class: "lijst-klein" }, w.planned_later.map((x) => h("li", {}, `${new Date(`${x.planned_day}T12:00:00`).toLocaleDateString("nl-NL", { weekday: "long", day: "numeric", month: "long" })}: ${x.batch_number}${x.product_name ? ` · ${x.product_name}` : ""}`))) : null,
    ].filter(Boolean) as Node[];
  }
  if (!isLatest()) return; // de lotstap haalde nog werk op (G-H1-B6-01, D182)
  // Afgerond, maar wacht nog op de metingen en de vrijgave van Kwaliteit (#64).
  const wachtKwaliteit = teKeuren.length ? [h("h2", {}, `Wacht op Kwaliteit (${teKeuren.length})`), keuringLijst(teKeuren, false)] : [];
  // Middelstilstand mag nooit het laden van de bestaande stapregistraties blokkeren.
  const middelContainer=h("div",{});
  toon(kop, stil ? stilstandBlok(stil, s, opVloer, opnieuw) : null, middelContainer, startNotices(w.start_notices), planBlok(plan),
    // D203: links wat loopt, rechts wat kan beginnen.
    h("div", { class: "work-columns" }, h("div", {}, ...bezig, ...wachtKwaliteit), h("div", {}, ...klaar)));
  drawnList = { element: kop, code, person: currentPerson() };
  if(opVloer&&s.soort==="proces"){
    const load=middelstilstandBlok(s,opnieuw,()=>actueel()&&middelContainer.isConnected);
    equipmentLoad={step:s.code,done:load.catch(()=>null)};
    void load.then(blok=>{
      if(stil&&reportButton&&actueel())reportButton.hidden=!equipmentTargets(s.code).length;
      if(blok&&actueel()&&middelContainer.isConnected)middelContainer.replaceChildren(blok);
    }).catch(()=>{if(actueel()&&middelContainer.isConnected)middelContainer.replaceChildren(h("p",{class:"sub"},"Middelstilstand niet beschikbaar."));});
  }

  // Handscanner: een batch die bezig is openen, een batch die klaarstaat starten.
  zetScanActie(async (code) => {
    const open = w.open.find((r) => (r.batchnummer ?? r.lotnummer) === code);
    if (open) { location.hash = `#/reg/${open.id}`; return; }
    const x = w.wachtend.find((y) => y.nummer === code);
    if (!x) { melding(`${code} staat niet klaar in ${s.naam}`, "fout"); return; }
    if (!kanStarten(x.product)) { melding(`${code} staat klaar in ${s.naam}`, "info"); return; }
    // G-169-B4 P01: een batch met een eigen geweigerde start gaat via Opnieuw starten (alleen met verbinding, D171).
    const refused = refusedStartFor(x);
    if (refused) { await endAndStart(x, () => restartWaiting(x, refused, waitingContext(x))); return; }
    await endAndStart(x, () => startWaiting(x, waitingContext(x)));
  });
}

// #149 (C7 klasse 1): vooraf goedgekeurde uitvoeringskeuzes uit de Control Recipe, te kiezen vóór de start van de stap.
interface KeuzeGrens { category: string; target_value: string | null; lower_value: string | null; upper_value: string | null }
interface KeuzeParameter { code: string; name: string; unit: string | null; chosen: string | null; options: { code: string; name: string; limits: KeuzeGrens[] }[] }
interface KeuzeBatch { batch_id: string; batchnummer: string; open_change: boolean; parameters: KeuzeParameter[] }
const getalTekst = (v: string | null) => v === null ? "–" : String(Number(v)).replace(".", ",");
const SOORT_KORT: Record<string, string> = { target: "doel", operating_tolerance: "tolerantie", process_limit: "procesgrens" };
const VOLGORDE = ["target", "operating_tolerance", "process_limit"];
const grensTekst = (g: KeuzeGrens[], eenheid: string | null) => [...g].sort((a, b) => VOLGORDE.indexOf(a.category) - VOLGORDE.indexOf(b.category)).map(x => `${SOORT_KORT[x.category] ?? x.category} `
  + (x.category === "target" ? getalTekst(x.target_value) : `${getalTekst(x.lower_value)} tot ${getalTekst(x.upper_value)}`)).join(" · ") + (eenheid ? ` ${eenheid}` : "");
async function uitvoeringskeuzes(code: string): Promise<KeuzeBatch[]> {
  try { return await stuur<KeuzeBatch[]>("GET", `/control-recipe-changes/options?stap=${encodeURIComponent(code)}`); } catch { return []; }
}
async function keuzeMaken(b: KeuzeBatch, opnieuw: () => void) {
  if (b.open_change) { melding("Er loopt een wijzigingsaanvraag voor deze batch; kies na de afhandeling", "fout"); return; }
  const stillOpen = keepScreen();
  const r = await vraag(`Uitvoeringskeuze ${b.batchnummer}`, [
    ...b.parameters.map(p => ({ naam: p.code, label: `${p.name} (${p.code})`, waarde: p.chosen ?? "",
      opties: [["", p.chosen ? "Huidige keuze houden" : "Recept zoals vrijgegeven"] as [string, string],
        ...p.options.map(o => [o.code, `${o.name}: ${grensTekst(o.limits, p.unit)}`] as [string, string])], optioneel: true })),
    { naam: "opmerking", label: "Opmerking", type: "tekstvak", maxLengte: 1000, optioneel: true }],
    "Keuze vastleggen", "Alleen vooraf goedgekeurde keuzes uit het recept. De keuze geldt voor deze batch en kan tot de start van de stap nog anders.");
  if (!r) return;
  const gekozen = b.parameters.filter(p => r[p.code] && r[p.code] !== p.chosen);
  if (!gekozen.length) { melding("Geen nieuwe keuze gemaakt", "info"); return; }
  const person = currentPerson();
  let recorded = 0;
  try {
    for (const p of gekozen) {
      // Elke keuze hoort bij wie haar bevestigde (G-H1-B6-02, D182).
      if (!isCurrentPerson(person)) {
        melding(`Uitvoeringskeuze ${b.batchnummer}: ${recorded} van ${gekozen.length} keuzes zijn vastgelegd. Op deze pc is intussen iemand anders ingelogd; de rest is niet vastgelegd.`, "fout");
        return;
      }
      await stuur("POST", "/control-recipe-changes/options", { id: nieuwId(), batch_id: b.batch_id, parameter_code: p.code, option_code: r[p.code],
        remark: r.opmerking?.trim() || null });
      recorded++;
    }
    melding("Keuze vastgelegd", "ok");
  } catch (e) {
    melding(e instanceof GeenVerbinding ? "Een keuze vastleggen kan alleen met verbinding" : (e as Error).message, "fout");
  }
  if (stillOpen()) opnieuw();
}

/** Met verbinding meteen controleren of een nummer al bestaat; zonder verbinding controleert de server later. */
async function bestaatAl(pad: string): Promise<boolean> {
  try {
    await stuur("GET", pad);
    return true;
  } catch (e) {
    if (e instanceof GeenVerbinding || (e instanceof ApiFout && e.status === 404)) return false;
    return false;
  }
}

// D98/D124 (C4): ongeplande batches aanmaken is gesloten; het aanmaakformulier is verwijderd.

// #104/#105 (D130): lot uit een work request (batches met Control Recipe). Alleen met verbinding.
interface WrLot { work_request_id: string; code: string; lot_number?: string | null; product: string | null; nominal_batch_count: number; approval_required: boolean;
  batches: { batchnummer: string | null; job_order_code: string; job_status: string; ready: boolean }[]; blockers: string[] }
const WR_BLOKKADE: Record<string, string> = { job_orders_open: "Er lopen nog job orders; die moeten eerst voltooid of geannuleerd zijn.",
  no_completed_batch: "Nog geen voltooide batch.", batch_not_ready: "Een voltooide batch is nog niet klaar voor een lot.", not_open: "Al gevormd of geannuleerd.",
  rejected_batch: "Er zit een afgekeurde batch in dit lot; de planner of de ploegleider haalt die er eerst uit." };
async function werkRequestLots(): Promise<Node[]> {
  const lijst = await stuur<WrLot[]>("GET", "/lots/work-requests").catch(() => null);
  // D188: klaar, maar nog in geen lot. Een oudere server kent dit niet; dan staat er niets.
  const loose = await stuur<{ batchnummer: string; product: string; production_order_code: string }[]>("GET", "/lots/unassigned-batches").catch(() => []);
  const looseBlok = loose.length ? [h("h2", {}, "Klaar, nog geen lot gekozen"),
    h("p", { class: "sub" }, "De planner of de ploegleider kiest in welk lot deze batches gaan."),
    h("ul", { class: "lijst" }, loose.map((b) => h("li", { class: "rij" }, h("div", {}, h("div", { class: "rij-hoofd" }, b.batchnummer),
      h("div", { class: "rij-info" }, `${b.product} · order ${b.production_order_code}`)))))] : [];
  if (!lijst?.length) return looseBlok;
  const vorm = async (wr: WrLot) => {
    const stillOpen = keepScreen();
    const klaar = wr.batches.filter((b) => b.ready);
    const afwijkend = klaar.length !== wr.nominal_batch_count;
    // D190: wie zelf niet mag goedkeuren, vormt het lot met naam en wachtwoord van de ploegleider in hetzelfde venster.
    const needsApproval = afwijkend && wr.approval_required, selfApproves = heeftProductRecht(wr.product, "execution.correct");
    const r = await vraag(wr.lot_number ? `Lot ${wr.lot_number} vormen` : `Lot vormen uit ${wr.code}`, [
      // D189: meestal hoort het nummer al bij het lot; alleen zonder instelling typt de operator het.
      ...(wr.lot_number ? [] : [{ naam: "lotnummer", label: "Lotnummer", controle: (v: string) => (/^L-[0-9]{4}-[0-9]{4}$/.test(v.trim().toUpperCase()) ? null : "Formaat: L-jaar-volgnummer, bv. L-2026-0001") }]),
      ...(afwijkend ? [{ naam: "reden", label: `Reden: ${klaar.length} in plaats van ${wr.nominal_batch_count} ${wordFor(wr.nominal_batch_count, "batch", "batches")}`, controle: (v: string) => (v.trim().length < 3 ? "Geef een korte reden" : null) }] : []),
      ...(needsApproval && !selfApproves ? [{ naam: "goedkeurder", label: "Gebruikersnaam van de ploegleider" }] : []),
      ...(needsApproval ? [{ naam: "wachtwoord", label: selfApproves ? "Goedkeuren: je eigen wachtwoord" : "Wachtwoord van de ploegleider", type: "password" as const }] : []),
    ], "Lot vormen", `Batches: ${klaar.map((b) => b.batchnummer).join(", ")}.${needsApproval ? " Het recept vraagt akkoord van de ploegleider voor dit aantal. " + (selfApproves ? "Je keurt het goed op je eigen naam." : "Laat de ploegleider hier zelf naam en wachtwoord invullen. Jij vormt het lot, de ploegleider keurt goed.") : ""}`);
    if (!r) return;
    const registratieId = nieuwId(), number = wr.lot_number ?? r.lotnummer.trim().toUpperCase();
    try {
      await stuur("POST", `/lots/work-requests/${wr.work_request_id}`, { id: nieuwId(), registratieId, lotnummer: number,
        reden: afwijkend ? r.reden.trim() : null, wachtwoord: r.wachtwoord ?? null, ...(r.goedkeurder ? { goedkeurder: r.goedkeurder } : {}) });
    } catch (e) {
      return melding(e instanceof GeenVerbinding ? "Geen verbinding; een lot uit een work request vorm je met verbinding." : (e as Error).message, "fout");
    }
    melding(`Lot ${number} gevormd`, "ok");
    if (stillOpen()) location.hash = `#/reg/${registratieId}`; // niet weg van een ander scherm (G-H1-B5-01, D181)
  };
  return [h("h2", {}, "Lots om te vormen"),
    h("ul", { class: "lijst" }, lijst.map((wr) => h("li", { class: "rij" },
      h("div", {}, h("div", { class: "rij-hoofd" }, wr.lot_number ? `${wr.lot_number} (${wr.code})` : wr.code),
        h("div", { class: "rij-info" }, [wr.product, `norm ${wr.nominal_batch_count} ${wordFor(wr.nominal_batch_count, "batch", "batches")}`,
          `klaar: ${wr.batches.filter((b) => b.ready).map((b) => b.batchnummer).join(", ") || "geen"}`].filter(Boolean).join(" · ")),
        wr.blockers.length ? h("div", { class: "rij-info" }, wr.blockers.map((b) => WR_BLOKKADE[b] ?? b).join(" ")) : null),
      wr.blockers.length ? null : h("button", { class: "knop knop-hoofd", onclick: bezigBij(() => vorm(wr)) }, "Lot vormen")))), ...looseBlok];
}

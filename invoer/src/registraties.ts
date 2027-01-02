// Acties op registraties. Lokale kopie en wachtrij worden samen opgeslagen,
// na controle van de persoonlijke MES-permissions. Zo werkt invoer ook offline.
import { ApiFout, GeenVerbinding, haal, nieuwId, stuur } from "./api";
import { markeringVoorVeld, toonGetal } from "./markering";
import { assertScreenOwner, assertStillPerson, isSamePerson, notRecordedMessage, sessie } from "./sessie";
import type { Registratie, Stap, StartExpectation, VeldMetWaarde } from "./types";
import { acties, blockedRegistration, eigenActie, finishRestart, isRestartableStart, claimRestart, restartableStarts, dropEquipmentExceptions, heeftWachtende, heldInput, isArchived, markEquipmentException, refusedStart, registrationOf, queuedActions, startRefusalMessage, unsentInput, verwerk, voegToe, voegActiesToe, withQueueLock, assertCurrentTab, waitingOnlyForReview, ownPendingFor, type Actie } from "./wachtrij";

import { ensureRights, heeftProductRecht } from "./rechten";
import { assertLocalCopyUsable, bewaarEigenRegistratie, claimEquipmentRequest, clearEquipmentRequest, copyRevision, isLocalCopyStale, leesEigenRegistratie, readEquipmentRequest, registratieIdentiteit, applyServerEquipment, needsEquipmentRefresh, refreshEquipment, registrationSnapshot, STALE_COPY_MESSAGE, storeEquipmentChoice, type EquipmentRequest } from "./registratieopslag";
import { rememberConfirmedWork, bewaardeStappen, geldig, sameExpectation, usableLot, withLotContext, metWerkpakket, leesWerkpakket, toepassingsStart, type ApplicationSelection } from "./werkpakket";
let stappenCache: Stap[] | null = null;
let stappenToken: string | null = null;

/** #177 (D174): alle nog lopende invoer voor deze registratie ligt ter beoordeling bij de ploegleider. */
export const REVIEW_PENDING_MESSAGE = "Er ligt nog invoer voor deze registratie ter beoordeling bij de ploegleider (Invoer om na te kijken). Het besluit kan pas daarna.";
/** Alle stappen met hun velden (laatst bekende versie als er geen verbinding is). */
export async function stappen(): Promise<Stap[]> {
  const token = sessie.token;
  if (stappenCache && stappenToken === token) return stappenCache;
  let data: Stap[];
  try { data = (await haal<Stap[]>("/config/stappen")).data; }
  catch (e) {
    // #122: na herladen zonder verbinding de stappen uit het werkpakket.
    const bewaard = e instanceof GeenVerbinding ? await bewaardeStappen() : null;
    if (!bewaard) throw e;
    data = bewaard;
  }
  if (token !== sessie.token) throw new Error("Sessie gewijzigd");
  stappenToken = token;
  return stappenCache = data;
}

export async function stap(code: string): Promise<Stap> {
  const s = (await stappen()).find((x) => x.code === code);
  if (!s) throw new Error(`Onbekende stap ${code}`);
  return s;
}

export function vergeetConfig() {
  stappenCache = null;
  stappenToken = null;
}

/** Velden voor een nieuwe registratie, met de grenzen van het product als dat eigen grenzen heeft (D55). */
function veldenUit(s: Stap, product?: string | null): VeldMetWaarde[] {
  return s.velden
    .filter((v) => v.actief)
    .map((v) => {
      const g = (product && v.per_product?.find((x) => x.product === product)) || v;
      return {
        code: v.code,
        naam: v.naam,
        soort: v.soort,
        eenheid: v.eenheid,
        grens_min: g.grens_min,
        grens_max: g.grens_max,
        tolerantie: g.tolerantie,
        tolerantie_soort: g.tolerantie_soort,
        verplicht: v.verplicht,
        decimalen: v.decimalen,
        gemeten_door: v.gemeten_door ?? "productie",
        specification: (product && v.specification_per_product?.find((x) => x.product === product)) || null,
        waarde: null,
      };
    });
}

function lokaal(s: Stap, id: string, nummer: { batchnummer?: string; lotnummer?: string }, extra: Partial<Registratie> = {}, product?: string | null): Registratie {
  return {
    id,
    stapcode: s.code,
    stapnaam: s.naam,
    niveau: s.niveau,
    batchnummer: nummer.batchnummer ?? null,
    lotnummer: nummer.lotnummer ?? null,
    poging: null,
    herbewerking_start: false,
    reden: null,
    status: "open",
    operator: sessie.operatornaam ?? "",
    pc: sessie.pc ?? "",
    gestart_op: new Date().toISOString(),
    afgerond_op: null,
    velden: veldenUit(s, product),
    product: product ?? null,
    grondstoffen: (s.grondstoffen ?? []).map((g) => ({ ...g, gebruik: null })),
    lokaal: true,
    ...extra,
  };
}

/** Start een stap voor een batch of lot. Geeft de (lokale) registratie terug. Met herbewerking (de reden): de server
 *  maakt van deze start de herbewerking die Kwaliteit of de productiemanager heeft aangemaakt (#61). */
export async function startStap(stapcode: string, nummer: { batchnummer?: string; lotnummer?: string },
  application: { selection: ApplicationSelection | null; packageRequired: boolean }, product?: string | null, herbewerking?: string | null,
  lotContract = false, expectation?: StartExpectation | null, shown?: { work_context?: Registratie["work_context"]; product_name?: string | null }) {
  assertScreenOwner();
  const token = sessie.token;
  // G-169-B4 P01: is je eigen start van deze batch geweigerd, dan kan dat alleen via Opnieuw starten (D171), nooit als
  // gewone start in de wachtrij (ook niet via de scanner).
  const number = nummer.batchnummer ?? nummer.lotnummer;
  if ((await restartableStarts()).some((a) => {
    const b = a.body as { stapcode?: unknown; batchnummer?: unknown; lotnummer?: unknown } | undefined;
    return b?.stapcode === stapcode && (b.batchnummer ?? b.lotnummer) === number;
  })) throw new Error(RESTART_ONLY_MESSAGE);
  const { s, id, reg, selectie } = await prepareStart(stapcode, nummer, application, product, herbewerking, nieuwId());
  // #160/128 (D175) en #182 (D176): staan de receptgegevens van deze lotstap in het werkpakket, dan kan de invoer meteen. Anders is
  // er geen invoer op algemene grenzen: de pc wacht tot de server de start bevestigt.
  let applicationField = {};
  if (shown?.work_context) reg.work_context = shown.work_context;
  if (shown?.product_name) reg.product_name = shown.product_name; // product, recept en order staan zo ook zonder verbinding bovenaan
  const expected = expectationFields(expectation);
  if (lotContract && nummer.lotnummer) {
    // G-H1-B2-01 (D178): alleen receptgegevens die bij de getoonde opdracht horen; anders wachten op de server.
    const lot = usableLot(await leesWerkpakket(), nummer.lotnummer, stapcode);
    if (lot && sameExpectation(lot.expectation, expectation)) { withLotContext(reg, lot); // D177: de wegingen waarop de getoonde grenzen berusten; de server meldt het als hij intussen andere vastlegt.
      applicationField = { lot_application_id: lot.application_id, ...(lot.context?.weighing_basis?.length ? { weighing_basis: lot.context.weighing_basis } : {}) }; }
    else { reg.contextPending = true; reg.velden = []; reg.grondstoffen = []; }
  }
  await voegToe({
    omschrijving: `${stapcode} starten voor ${nummer.batchnummer ?? nummer.lotnummer}`,
    methode: "POST", pad: "/registraties", body: { id, stapcode, ...nummer, ...selectie, ...applicationField, ...expected }, registratieId: id,
  }, { registratie: reg, startRecht: s.soort === "keuring" ? "inspection.start" : "execution.start" }, token);
  return reg;
}

/** G-H1-B1-02 (D177): de start hoort bij de poging en herbewerking die de medewerker zag; de server weigert als die niet meer kloppen. */
const expectationFields = (e?: StartExpectation | null) => e ? { expected_attempt: e.attempt, expected_rework_id: e.rework_id } : {};

export const RESTART_ONLY_MESSAGE = "Je start van deze batch is geweigerd. Gebruik Opnieuw starten in de stap; dat kan alleen met verbinding.";
/** Maximale wachttijd op het antwoord bij opnieuw starten; daarna is de uitkomst onzeker (zelfde ID bij opnieuw proberen). */
const RESTART_TIMEOUT_MS = 20_000;

/** De controles op de pc vóór elke start (werkpakket, recepttoepassing, vasthouden); de server toetst daarna opnieuw. */
async function prepareStart(stapcode: string, nummer: { batchnummer?: string; lotnummer?: string },
  application: { selection: ApplicationSelection | null; packageRequired: boolean }, product: string | null | undefined,
  herbewerking: string | null | undefined, id: string) {
  const s = await stap(stapcode);
  let reg = lokaal(s, id, nummer, herbewerking ? { herbewerking_start: true, reden: herbewerking } : {}, product);
  // #122 (D129): batch met Control Recipe uit het werkpakket; zonder verbinding alleen binnen de geldigheid.
  const werkpakket = nummer.batchnummer ? await leesWerkpakket() : null;
  const pakket = werkpakket?.batches.find(b => b.batchnummer === nummer.batchnummer);
  if (application.packageRequired && !pakket)
    throw new Error("Voor deze batch ontbreekt het werkpakket. Vernieuw het pakket voordat je start.");
  const selectie = pakket && werkpakket ? toepassingsStart(pakket, stapcode, werkpakket.version) : null;
  if (selectie?.control_recipe_revisie_id !== application.selection?.control_recipe_revisie_id ||
      selectie?.control_recipe_stap_id !== application.selection?.control_recipe_stap_id)
    throw new Error("Recepttoepassing gewijzigd. Vernieuw de werkvoorraad voordat je start.");
  if (selectie && pakket && !geldig(pakket))
    throw new Error("Het werkpakket is verlopen. Vernieuw het werkpakket voordat je deze recepttoepassing start.");
  if (pakket) {
    if (!navigator.onLine && !geldig(pakket)) throw new Error("Het offline werkpakket van deze batch is verlopen. Maak verbinding om verder te gaan.");
    if (pakket.held) throw new Error("De ploegleider houdt deze batch vast. Een nieuwe stap start pas na vrijgeven.");
    reg = metWerkpakket(reg, pakket, selectie ?? undefined);
  }
  return { s, id, reg, selectie };
}

/**
 * #169 pakket 2 (D171): de eigen geweigerde start opnieuw starten. Alleen met verbinding en direct naar de server, niet via
 * de wachtrij: een nieuwe start met een nieuwe registratie, die de server volledig toetst. De geweigerde start en haar invoer
 * blijven bewaard en geblokkeerd. Bij een onzekere uitkomst blijft het nieuwe ID gereserveerd en gaat het volgende verzoek
 * met hetzelfde ID (de server neemt het maar één keer aan).
 */
export async function restartStep(start: Actie, application: { selection: ApplicationSelection | null; packageRequired: boolean },
  product?: string | null, expectation?: StartExpectation | null): Promise<Registratie> {
  assertScreenOwner();
  const token = sessie.token;
  await ensureRights();
  assertStillPerson(token);
  const identiteit = registratieIdentiteit();
  if (!navigator.onLine) throw new Error("Opnieuw starten kan alleen met verbinding.");
  if (!isRestartableStart(start)) throw new Error("Deze start kun je niet opnieuw starten.");
  const body = start.body as { stapcode?: unknown; batchnummer?: unknown; lotnummer?: unknown } | undefined;
  if (typeof body?.stapcode !== "string" || (typeof body.batchnummer !== "string") === (typeof body.lotnummer !== "string"))
    throw new Error("Deze start kun je niet opnieuw starten.");
  const nummer = typeof body.batchnummer === "string" ? { batchnummer: body.batchnummer } : { lotnummer: body.lotnummer as string };
  const s0 = await stap(body.stapcode);
  if (!heeftProductRecht(product, s0.soort === "keuring" ? "inspection.start" : "execution.start")) throw new Error("Geen MES-bevoegdheid om te starten");
  // G-169-B4 P05: eerst de eigen controles op de pc; pas daarna het ID vastleggen en versturen.
  const { selectie } = await prepareStart(body.stapcode, nummer, application, product, null, nieuwId());
  assertStillPerson(token);
  const { id, attempts } = await claimRestart(start);
  const reserved = { ...start, restartId: id };
  // Er is nog niets verstuurd: het ID komt weer vrij (G-H1-B6-03, D182).
  try { assertStillPerson(token); } catch (e) { if (attempts === 1) await finishRestart(reserved, id, "refused", attempts); throw e; }
  let detail: Registratie;
  // G-169-B4 P06: niet eindeloos wachten; zonder antwoord is de uitkomst onzeker en blijft het ID staan.
  const abort = new AbortController();
  const timer = setTimeout(() => abort.abort(), RESTART_TIMEOUT_MS);
  try {
    detail = await stuur<Registratie>("POST", "/registraties", { id, stapcode: body.stapcode, ...nummer, ...selectie, ...expectationFields(expectation) }, undefined, abort.signal);
  } catch (e) {
    // G-169-B4 P03: alleen een zekere weigering geeft het ID vrij. Een serverfout, time-out of drukte kan betekenen
    // dat de server de start (of een eerdere poging met dit ID) toch heeft aangenomen.
    // G-169-B5 Q01: een 4xx is alleen zeker als dit ID precies één keer is verstuurd. Na een onzekere eerdere poging
    // kan de server de start al hebben aangenomen en de nieuwe poging om een andere reden weigeren (zoals D165).
    const refusal = e instanceof ApiFout && e.status >= 400 && e.status < 500 && e.status !== 408 && e.status !== 429;
    if (refusal && attempts === 1) { await finishRestart(reserved, id, "refused", attempts); throw e; }
    // G-169-B6 S03: een weigering na een onzekere poging. Vraag de server of de registratie met dit ID bestaat. Bestaat zij,
    // dan is de start aangenomen; bestaat zij niet (404), dan is ze zeker niet aangenomen en komt het ID vrij.
    if (refusal) {
      let existing: Registratie | undefined;
      try { existing = await stuur<Registratie>("GET", `/registraties/${id}`, undefined, undefined, AbortSignal.timeout(RESTART_TIMEOUT_MS)); }
      catch (lookup) {
        if (lookup instanceof ApiFout && lookup.status === 404) { await finishRestart(reserved, id, "refused", attempts); throw e; }
      }
      if (existing?.id?.toLowerCase() === id.toLowerCase()) detail = existing;
      else throw new Error(`Niet zeker of de nieuwe start is aangekomen, en de server weigert nu (${e.message}). Laat de ploegleider kijken.`);
    } else throw new Error("Niet zeker of de nieuwe start is aangekomen. Probeer opnieuw; dat geldt dan als dezelfde start." +
      (e instanceof ApiFout ? ` (${e.message})` : ""));
  } finally { clearTimeout(timer); }
  // G-169-B4 P02: wat de server deed, staat vast; dat leggen we altijd vast, ook als de sessie intussen wisselde.
  await finishRestart(reserved, id, "started");
  if (!sameSession(token, identiteit)) throw new Error("Sessie gewijzigd");
  await rememberConfirmedWork(detail); // #184
  return bewaarEigenRegistratie({ ...detail, lokaal: false }, identiteit, await copyRevision(id, identiteit));
}

export interface Invoer {
  code: string;
  setting: number | null;
  gemeten: number;
}

/**
 * De middelkeuze op een (actuele) kopie toepassen; weigert als de eis of het middel daar niet meer als kandidaat
 * staat (G-161-B7 T03). Los te toetsen, onafhankelijk van welke paden offline zijn toegestaan (G-161-B8 U04).
 */
export function applyEquipmentChoice(base: Registratie, eis: string, middel: string): Registratie {
  const c = structuredClone(base);
  const keuze = c.control_recipe?.middelkeuze?.find((k) => k.eis === eis);
  if (!keuze || !keuze.kandidaten.some((k) => k.middel === middel)) throw new Error(changedCopyMessage(`middelenvereiste ${eis}`));
  keuze.gekozen = [...keuze.gekozen, middel];
  keuze.kandidaten = keuze.kandidaten.filter((k) => k.middel !== middel);
  keuze.wacht = true;
  c.lokaal = true;
  return c;
}

/** #169 pakket 3 (D172): de lokale kopie toont het gemelde middel als "nog niet verstuurd"; het telt niet als gekozen. */
export function applyEquipmentReport(base: Registratie, eis: string, middel: string): Registratie {
  const c = structuredClone(base);
  const keuze = c.control_recipe?.middelkeuze?.find((k) => k.eis === eis);
  if (!keuze || !keuze.kandidaten.some((k) => k.middel === middel)) throw new Error(changedCopyMessage(`middelenvereiste ${eis}`));
  if (keuze.gekozen.includes(middel) || keuze.gemeld?.some((g) => g.middel === middel && g.status !== "rejected"))
    throw new Error(`${middel} staat al bij ${eis}`);
  if (keuze.gekozen.length + (keuze.gemeld ?? []).filter((g) => g.status !== "rejected").length >= keuze.aantal)
    throw new Error(`Voor ${eis} is al genoeg gekozen of gemeld`);
  keuze.gemeld = [...(keuze.gemeld ?? []), { middel, status: "wacht" }];
  c.lokaal = true;
  return c;
}

/**
 * #169 pakket 3 (D172): "Werk klaar" in een lotstap zonder verbinding. De operator meldt welk middel hij heeft gebruikt.
 * Geen middelkeuze (D165): de melding gaat via de wachtrij, met de tijd van nu, en de server toetst het middel op dat moment.
 * Klopt het, dan staat het vast als gekozen; anders beoordeelt een ploegleider het. Afronden kan pas daarna, met verbinding.
 */
export async function reportEquipmentUse(reg: Registratie, eis: string, middel: string) {
  const origineel = reg;
  const token = sessie.token;
  await assertLocalCopyUsable(reg.id);
  const change = (base: Registratie) => applyEquipmentReport(base, eis, middel);
  const context = { registratie: change(reg), applyTo: change };
  await voegToe({
    omschrijving: `${reg.stapcode} ${reg.lotnummer ?? reg.batchnummer}: ${middel} gebruikt voor ${eis}`,
    methode: "POST",
    pad: `/registraties/${reg.id}/middelen/gemeld`,
    body: { id: nieuwId(), eis, middel },
    registratieId: reg.id,
  }, context, token);
  Object.assign(origineel, (context as { stored?: Registratie }).stored ?? context.registratie);
}

/** G-161-B7 T03: de actuele lokale kopie past niet meer bij het formulier. */
export const changedCopyMessage = (part: string) =>
  `Deze registratie is intussen gewijzigd (${part} bestaat niet meer of is aangepast). Je invoer is niet opgeslagen; open de registratie opnieuw.`;

/** `token`: de aanmelding van wie bevestigde; metingen en grondstoffen horen bij dezelfde persoon (G-H1-B6-03, D182). */
export async function slaWaardenOp(reg: Registratie, invoer: Invoer[], token = sessie.token) {
  const origineel = reg;
  await assertLocalCopyUsable(reg.id);
  const waarden = invoer.map((i) => ({ id: nieuwId(), veldcode: i.code, setting: i.setting, gemeten: i.gemeten }));
  const nu = new Date().toISOString();
  // G-161-B6 S02/S03: alleen deze wijziging, toegepast op de actuele lokale kopie (in de opslagtransactie).
  const change = (base: Registratie): Registratie => {
    const r = structuredClone(base);
    // G-161-B7 T03: elk ingevoerd veld moet in de actuele kopie bestaan; anders de hele invoer weigeren.
    for (const w of waarden) if (!r.velden?.some((v) => v.code === w.veldcode)) throw new Error(changedCopyMessage(`veld ${w.veldcode}`));
    r.velden = r.velden!.map((v) => {
      const w = waarden.find((x) => x.veldcode === v.code);
      if (!w) return v;
      return {
        ...v,
        waarde: {
          id: w.id,
          setting: w.setting,
          gemeten: w.gemeten,
          markering: markeringVoorVeld(v, w.setting, w.gemeten),
          gecorrigeerd: false,
          ingevoerd_op: nu,
          wacht: true,
        },
      };
    });
    r.lokaal = true;
    return r;
  };
  reg = change(reg);
  const context = { registratie: reg, applyTo: change };
  await voegToe({
    // Bevinding 105: naam en waarde, geen veldcode.
    omschrijving: `${reg.stapnaam}, ${reg.batchnummer ?? reg.lotnummer}: ${invoer.map((i) => { const v = reg.velden?.find((x) => x.code === i.code); return `${v?.naam ?? i.code} ${toonGetal(i.gemeten, v?.decimalen)}${v?.eenheid ? ` ${v.eenheid}` : ""}`; }).join(", ")}`,
    methode: "POST",
    pad: `/registraties/${reg.id}/waarden`,
    body: { waarden },
    registratieId: reg.id,
  }, context, token);
  // Het formulier krijgt de werkelijk opgeslagen kopie (actuele stand plus deze wijziging).
  reg = (context as { stored?: Registratie }).stored ?? reg;
  Object.assign(origineel, reg);
  return reg;
}

/** G-H1-B1-01 (D177): de medewerker heeft zijn waarden gecontroleerd aan de vastgelegde grenzen; alleen met verbinding. */
export async function acknowledgeStartContext(reg: Registratie): Promise<Registratie> {
  const identiteit = registratieIdentiteit(), token = sessie.token, baseRevision = await copyRevision(reg.id, identiteit);
  assertStillPerson(token);
  const answer = await stuur<Registratie>("POST", `/registraties/${reg.id}/startgegevens/bevestigen`);
  if (!sameSession(token, identiteit)) throw new Error("Sessie gewijzigd");
  return bewaarEigenRegistratie({ ...answer, lokaal: false }, identiteit, baseRevision, ownPendingFor(reg.id, ["wacht", "fout"]));
}

export interface GrondstofInvoer {
  code: string;
  partij: string;
  hoeveelheid: number | null;
}

export async function slaGrondstoffenOp(reg: Registratie, invoer: GrondstofInvoer[], token = sessie.token) {
  const origineel = reg;
  await assertLocalCopyUsable(reg.id);
  const regels = invoer.map((g) => ({ id: nieuwId(), code: g.code, partij: g.partij, hoeveelheid: g.hoeveelheid }));
  const nu = new Date().toISOString();
  const change = (base: Registratie): Registratie => {
    const c = structuredClone(base);
    for (const r of regels) if (!(c.grondstoffen ?? []).some((g) => g.code === r.code)) throw new Error(changedCopyMessage(`grondstof ${r.code}`));
    c.grondstoffen = (c.grondstoffen ?? []).map((g) => {
      const r = regels.find((x) => x.code === g.code);
      return r ? { ...g, gebruik: { id: r.id, partij: r.partij, hoeveelheid: r.hoeveelheid, gecorrigeerd: false, ingevoerd_op: nu, wacht: true } } : g;
    });
    c.lokaal = true;
    return c;
  };
  reg = change(reg);
  const context = { registratie: reg, applyTo: change };
  await voegToe({
    omschrijving: `${reg.stapnaam}, ${reg.batchnummer ?? reg.lotnummer}: ${invoer.map((g) => `${reg.grondstoffen?.find((x) => x.code === g.code)?.naam ?? g.code} partij ${g.partij}`).join(", ")}`,
    methode: "POST",
    pad: `/registraties/${reg.id}/grondstoffen`,
    body: { grondstoffen: regels },
    registratieId: reg.id,
  }, context, token);
  // Het formulier krijgt de werkelijk opgeslagen kopie (actuele stand plus deze wijziging).
  reg = (context as { stored?: Registratie }).stored ?? reg;
  Object.assign(origineel, reg);
  return reg;
}

/** Correctie van een grondstofregel door een ploegleider: alleen met verbinding. */
export async function corrigeerGrondstof(reg: Registratie, code: string, partij: string, hoeveelheid: number | null | undefined, reden: string) {
  const token = sessie.token;
  // Met het id dat je zag: heeft een ander het intussen gecorrigeerd, dan weigert de server (#85).
  const vervangt = reg.grondstoffen?.find((g) => g.code === code)?.gebruik?.id;
  const blocked = await blockedRegistration(reg.id);
  if (blocked) throw new Error(startRefusalMessage(blocked));
  const identiteit = registratieIdentiteit();
  const baseRevision = await copyRevision(reg.id, identiteit);
  assertStillPerson(token);
  const antwoord = await stuur<Registratie>("POST", `/registraties/${reg.id}/grondstoffen/${encodeURIComponent(code)}/correctie`, {
    partij,
    ...(hoeveelheid === undefined ? {} : { hoeveelheid }),
    reden,
    ...(vervangt ? { vervangt } : {}),
  });
  return settled(await bewaarEigenRegistratie({ ...antwoord, lokaal: false }, identiteit, baseRevision, ownPendingFor(reg.id)), identiteit, true);
}

/** Kritisch besluit: uitsluitend rechtstreeks, persoonlijk bevestigd, geen optimistische status. */
export async function beslisKeuring(reg: Registratie, besluit: "vrijgegeven" | "afgekeurd", reden: string | null, wachtwoord: string) {
  const token = sessie.token;
  // #177 (D174): invoer die bij de ploegleider ter beoordeling ligt, houdt het besluit tegen; zeg dat dan ook.
  if (reg.keuring && !reg.lokaal && await heeftWachtende(reg.id) && await waitingOnlyForReview(reg.id)) throw new Error(REVIEW_PENDING_MESSAGE);
  if (!reg.keuring || reg.lokaal || await heeftWachtende(reg.id)) throw new Error("Verstuur eerst alle invoer en laad de registratie opnieuw");
  const blocked = await blockedRegistration(reg.id);
  if (blocked) throw new Error(startRefusalMessage(blocked));
  if (!wachtwoord) throw new Error("Persoonlijke bevestiging vereist");
  const identiteit = registratieIdentiteit();
  const baseRevision = await copyRevision(reg.id, identiteit);
  assertStillPerson(token);
  const antwoord = await stuur<Registratie>("POST", `/keuringen/${reg.keuring.id}/besluit`, { besluit, reden, wachtwoord });
  return settled(await bewaarEigenRegistratie({ ...antwoord, lokaal: false }, identiteit, baseRevision, ownPendingFor(reg.id)), identiteit, true);
}

/** Instructie bevestigen (#121/U1): ook offline, in de wachtrij vóór het afronden; de server controleert de getoonde tekst. */
export async function bevestigInstructie(reg: Registratie, code: string) {
  const origineel = reg;
  const token = sessie.token;
  await assertLocalCopyUsable(reg.id);
  const tekst = reg.control_recipe?.instructies?.find((i) => i.code === code)?.tekst;
  if (tekst === undefined) throw new Error("Onbekende instructie");
  const moment = new Date().toISOString();
  const door = sessie.operatornaam ?? null;
  const change = (base: Registratie): Registratie => {
    const c = structuredClone(base);
    const instructie = c.control_recipe?.instructies?.find((i) => i.code === code);
    // De bevestigde tekst moet dezelfde zijn als die de server ontvangt (G-161-B7 T03).
    if (!instructie || instructie.tekst !== tekst) throw new Error(changedCopyMessage(`instructie ${code}`));
    instructie.bevestigd_op = moment;
    instructie.bevestigd_door = door;
    instructie.wacht = true;
    c.lokaal = true;
    return c;
  };
  reg = change(reg);
  const context = { registratie: reg, applyTo: change };
  await voegToe({
    omschrijving: `${reg.stapcode} ${reg.batchnummer ?? reg.lotnummer}: instructie ${code} bevestigd`,
    methode: "POST",
    pad: `/registraties/${reg.id}/instructies`,
    body: { id: nieuwId(), code, tekst },
    registratieId: reg.id,
  }, context, token);
  // Het formulier krijgt de werkelijk opgeslagen kopie (actuele stand plus deze wijziging).
  reg = (context as { stored?: Registratie }).stored ?? reg;
  Object.assign(origineel, reg);
  return reg;
}

/** Getoond bij de keuze en bij een poging zonder verbinding (#163, D165). */
export const EQUIPMENT_ONLINE_ONLY = "Een middel kiezen kan alleen met verbinding.";
const EQUIPMENT_REQUEST_TIMEOUT_MS = 20_000;
let choiceInProgress = false;
const isChosen = (reg: Registratie, eis: string, middel: string) =>
  !!reg.control_recipe?.middelkeuze?.some((k) => k.eis === eis && k.gekozen.includes(middel));
/** Kan dit verzoek in de bevestigde stand niets meer vastleggen? Keuzes worden op de server nooit ingetrokken. */
const isSettled = (reg: Registratie, request: EquipmentRequest) => {
  const choices = reg.control_recipe?.middelkeuze ?? [];
  const choice = choices.find((k) => k.eis === request.eis);
  return choices.some((k) => k.gekozen.includes(request.middel)) || (!!choice && choice.gekozen.length >= choice.aantal);
};
const uncertainMessage = (middel: string) =>
  `Geen bevestiging van de server: niet zeker of ${middel} is gekozen. Druk op "Controleer ${middel}" zodra er verbinding is.`;

/** De eigen middelkeuze waarvan de uitkomst nog niet zeker is (G-163-B1 V01); een achterhaald verzoek wordt opgeruimd. */
export async function uncertainEquipment(reg: Registratie): Promise<EquipmentRequest | undefined> {
  const identity = registratieIdentiteit();
  const request = await readEquipmentRequest(reg.id, identity);
  if (!request || !isSettled(reg, request)) return request;
  await clearEquipmentRequest(reg.id, identity, request);
  return undefined;
}

/** Eerdere invoer voor deze stap moet de server eerst kennen, van wie die ook is (D165, D166). */
function assertEarlierInputSent(queue: unknown[], registrationId: string) {
  const { waiting, held } = unsentInput(queue as Actie[], registrationId);
  if (waiting.length) throw new Error("Eerdere invoer voor deze stap is nog niet verstuurd. Probeer het zo opnieuw.");
  if (held.length) throw new Error("Eerdere invoer voor deze stap is niet verstuurd en staat nog op deze pc. Een ploegleider kan hier een uitzondering maken.");
}
// Antwoorden waarmee de server een verzoek afsluit zonder iets vast te leggen.
const NOT_APPLIED = [400, 401, 403, 404, 409, 422];

/**
 * D151/D165 (#163): middel kiezen voor een lotstap. Uitsluitend rechtstreeks en met verbinding, nooit via de wachtrij:
 * de server toetst recht, recept, gebied, capaciteit, blokkade en bezetting, en pas zijn bevestiging telt.
 *
 * Per pc loopt er één verzending tegelijk (zelfde slot als de wachtrij, over alle tabbladen). Een verzoek verdwijnt pas na
 * een vaste uitslag: bevestigd, of door de server als geweigerd vastgelegd (`outcome`), of afgewezen terwijl het de enige
 * poging was. Tot dan gaat er voor deze registratie geen andere keuze uit (G-163-B1 V01, V02; G-163-B2 N01, N02).
 */
export async function chooseEquipment(reg: Registratie, eis: string, middel: string): Promise<Registratie> {
  assertScreenOwner(); // G-H1-B2-05 (D178): vóór de toets op bevoegdheden, met dezelfde uitleg als elders
  const token = sessie.token;
  await ensureRights();
  assertStillPerson(token);
  const identity = registratieIdentiteit();
  const assertSession = () => { if (!isSamePerson(token)) throw new Error(notRecordedMessage()); };
  if (!heeftProductRecht(reg.product, "execution.record")) throw new Error("Geen MES-bevoegdheid voor deze handeling");
  if (!navigator.onLine) throw new Error(EQUIPMENT_ONLINE_ONLY);
  assertCurrentTab(); // #174 (D174)
  if (choiceInProgress) throw new Error("Er loopt al een middelkeuze; wacht op het antwoord");
  const assertNoOther = (request: EquipmentRequest | undefined) => {
    if (request && (request.eis !== eis || request.middel !== middel)) throw new Error(uncertainMessage(request.middel));
  };
  choiceInProgress = true;
  try {
    // Meteen duidelijk, ook als een ander tabblad nog op antwoord wacht.
    assertNoOther(await uncertainEquipment((await leesEigenRegistratie(reg.id, identity)) ?? reg));
    // De server moet de stap en eerdere invoer al kennen.
    await verwerk();
    const stored = await withQueueLock(async () => {
      assertSession();
      const blocked = await blockedRegistration(reg.id);
      if (blocked) throw new Error(startRefusalMessage(blocked));
      await assertLocalCopyUsable(reg.id);
      const copy = await leesEigenRegistratie(reg.id, identity);
      const local = copy ?? reg;
      const open = await uncertainEquipment(local);
      assertNoOther(open);
      if (!open && isChosen(local, eis, middel)) return local;
      // Vroege, duidelijke meldingen; de claim hieronder toetst de wachtrij opnieuw in dezelfde transactie.
      const queue = await queuedActions();
      if (!open) {
        assertEarlierInputSent(queue, reg.id);
        // Het middel moet in de actuele stand nog kandidaat zijn; de bevestiging zelf komt van de server.
        applyEquipmentChoice(local, eis, middel);
      }
      assertSession();
      let exceptions = unsentInput(queue, reg.id).exceptions;
      const request = await claimEquipmentRequest(reg.id, identity, { id: nieuwId(), eis, middel }, (current) => {
        assertEarlierInputSent(current, reg.id);
        exceptions = unsentInput(current as Actie[], reg.id).exceptions;
      });
      assertNoOther(request);
      assertSession();
      let answer: Registratie;
      try {
        answer = await stuur<Registratie>("POST", `/registraties/${reg.id}/middelen`,
          { id: request.id, eis, middel, ...(exceptions.length ? { uitzonderingen: exceptions } : {}) },
          { authorization: `Bearer ${sessie.token}` }, AbortSignal.timeout(EQUIPMENT_REQUEST_TIMEOUT_MS));
      } catch (e) {
        if (!(e instanceof ApiFout)) throw new Error(uncertainMessage(middel));
        const refusal = e.data as { outcome?: string; missing_exceptions?: string[] } | null | undefined;
        if (refusal?.outcome === "refused") {
          if (refusal.missing_exceptions?.length) await dropEquipmentExceptions(reg.id, refusal.missing_exceptions);
          await clearEquipmentRequest(reg.id, identity, request);
          throw e;
        }
        if (request.attempts === 1 && NOT_APPLIED.includes(e.status)) await clearEquipmentRequest(reg.id, identity, request);
        else if (e.status >= 500) throw new Error(uncertainMessage(middel));
        throw e;
      }
      // Het verzoek is al weg: niet zeggen dat er niets is vastgelegd (G-H1-B7-07, D183).
      if (!isSamePerson(token)) throw new Error("Sessie gewijzigd. De middelkeuze hoorde bij wie hiervoor was ingelogd. Kijk bij deze stap of het middel is gekozen.");
      if (answer?.id !== reg.id || !isChosen(answer, eis, middel)) throw new Error(uncertainMessage(middel));
      const confirmed = await storeEquipmentChoice(answer, identity, copy?.equipmentRevision);
      await clearEquipmentRequest(reg.id, identity, request);
      return confirmed;
    });
    if (!stored) throw new Error("Deze browser wordt niet ondersteund: er is niets gekozen");
    // Buiten het slot: een eventuele nieuwe opvraag houdt de wachtrij niet op (G-163-B5 T01).
    return settled(stored, identity, true);
  } finally { choiceInProgress = false; }
}

const readable = (reg: Registratie) => heeftProductRecht(reg.product, "execution.read", "inspection.read", "engineering.execution.read", "analysis.execution.read");
type Snapshot = Awaited<ReturnType<typeof registrationSnapshot>>;
/**
 * De toets voor een kopie op deze pc (D164), voor elke leesroute dezelfde (G-163-B7 W02): bestaat, leesbaar, geen keuring
 * die op de pc nog wacht, niet ongeldig, geen geweigerde start, en geen eigen regel ter beoordeling of voor een keuring.
 */
function safeLocalCopy(snap: Snapshot, id: string): { copy: Registratie; own: Actie[] } | undefined {
  const copy = snap.copy as (Registratie & { staleAfterRejection?: boolean }) | undefined;
  const queue = snap.queue as Actie[];
  // Gearchiveerde regels zijn geen lopende wijziging (G-161-B3 P04).
  const own = queue.filter(a => eigenActie(a) && !isArchived(a) && registrationOf(a) === id.toLowerCase());
  if (!copy || !readable(copy) || copy.keuring?.wacht || copy.staleAfterRejection || refusedStart(queue, id) ||
      own.some(a => a.status === "beoordeling" || /\/keuringen\//.test(a.pad))) return undefined;
  return { copy: copy as Registratie, own };
}
const PENDING_LOCAL_MESSAGE = "Op deze pc wacht nog een keuring of eigen invoer ter beoordeling voor deze registratie. Open haar opnieuw met verbinding.";
const sameSession = (token: string | null | undefined, identiteit: string) => {
  try { return isSamePerson(token) && registratieIdentiteit() === identiteit; } catch { return false; }
};
/**
 * G-163-B6 U01: de eindlezing na een nieuwe opvraag van de middelen. Kopie en wachtrij als één momentopname, twee keer;
 * alleen als beide hetzelfde exemplaar tonen, wordt dát exemplaar getoetst en teruggegeven (zoals D164). Na de laatste
 * lezing volgt geen await meer. `saved`: de server heeft het verzoek zelf al vastgelegd. Na de specifieke meldingen geldt
 * precies dezelfde toets als voor elke andere lokale kopie (`safeLocalCopy`, G-163-B7 W02).
 */
async function confirmedCopy(id: string, identiteit: string, token: string | null | undefined, saved: boolean): Promise<Registratie> {
  const savedPrefix = saved ? "Je invoer is door de server vastgelegd. " : "";
  let snap = await registrationSnapshot(id, identiteit);
  for (let attempt = 0; attempt < 5; attempt++) {
    if (!sameSession(token, identiteit)) throw new Error("Sessie gewijzigd");
    const again = await registrationSnapshot(id, identiteit);
    if (!sameSession(token, identiteit)) throw new Error("Sessie gewijzigd");
    if (JSON.stringify(again.copy ?? null) !== JSON.stringify(snap.copy ?? null)) { snap = again; continue; }
    const copy = again.copy as (Registratie & { staleAfterRejection?: boolean }) | undefined;
    const refused = refusedStart(again.queue as Actie[], id);
    if (refused) throw new Error(startRefusalMessage(refused));
    if (!copy || copy.staleAfterRejection) throw new Error(savedPrefix + STALE_COPY_MESSAGE);
    if (!readable(copy)) throw new Error("Geen MES-bevoegdheid voor deze handeling");
    const safe = safeLocalCopy(again, id);
    if (!safe) throw new Error(savedPrefix + PENDING_LOCAL_MESSAGE);
    return safe.copy;
  }
  throw new Error(savedPrefix + "De registratie verandert steeds op deze pc. Open haar opnieuw.");
}
/** Na een conflict: middelen begrensd opnieuw ophalen en daarna de getoetste actuele kopie tonen (G-163-B5 T03, B6 U01). */
async function settled(stored: Registratie, identiteit: string, saved: boolean): Promise<Registratie> {
  if (!needsEquipmentRefresh(stored)) return stored;
  const token = sessie.token;
  if (!sameSession(token, identiteit)) throw new Error("Sessie gewijzigd");
  await refreshEquipment(stored.id, identiteit, token);
  return confirmedCopy(stored.id, identiteit, token, saved);
}

/** Mag deze gebruiker een uitzondering maken (ploegleider, D166)? De server toetst het opnieuw. */
export const mayMakeEquipmentException = (reg: Registratie) => heeftProductRecht(reg.product, "execution.correct");
// Zelfde poging na een weggevallen antwoord: zelfde verzoek-id, dus geen tweede zaak.
let lastException: { key: string; id: string } | null = null;
/**
 * D166 (#163): productie mag niet stilvallen door invoer van een ander die op deze pc is tegengehouden. Een ploegleider
 * legt met reden en wachtwoord een uitzondering vast op de server; daarna houden precies deze regels de middelkeuze niet
 * meer tegen. De invoer zelf blijft staan, wordt niet verzonden en gaat niet op een andere naam.
 */
export async function makeEquipmentException(reg: Registratie, reason: string, password: string): Promise<void> {
  assertScreenOwner();
  const token = sessie.token;
  await ensureRights();
  assertStillPerson(token);
  const person = registratieIdentiteit();
  if (!mayMakeEquipmentException(reg)) throw new Error("Alleen een ploegleider kan hier een uitzondering maken");
  if (!navigator.onLine) throw new Error("Een uitzondering maken kan alleen met verbinding.");
  const rows = await heldInput(reg.id);
  if (!rows.length) return;
  const key = JSON.stringify([person, reg.id, reason, rows.map((a) => a.volgnr)]);
  if (lastException?.key !== key) lastException = { key, id: nieuwId() };
  if (!isSamePerson(token)) throw new Error(notRecordedMessage());
  let answer: { status: string; id: string };
  try {
    answer = await stuur("POST", `/registraties/${reg.id}/middelen/uitzondering`, { id: lastException.id, aantal: rows.length, reden: reason, wachtwoord: password },
      { authorization: `Bearer ${sessie.token}` }, AbortSignal.timeout(EQUIPMENT_REQUEST_TIMEOUT_MS));
  } catch (e) {
    if (e instanceof ApiFout) throw e;
    throw new Error("Geen bevestiging van de server; de uitzondering geldt nog niet. Probeer het opnieuw.");
  }
  if (answer?.status !== "recorded" || !answer.id) throw new Error("Onverwacht antwoord van de server; de uitzondering geldt nog niet");
  await markEquipmentException(rows, answer.id);
  lastException = null;
}

export async function rondAf(reg: Registratie) {
  const origineel = reg;
  const token = sessie.token;
  await assertLocalCopyUsable(reg.id);
  const moment = new Date().toISOString();
  const change = (base: Registratie): Registratie => {
    const c = structuredClone(base);
    c.status = "afgerond";
    c.afgerond_op = moment;
    c.lokaal = true;
    return c;
  };
  reg = change(reg);
  const context = { registratie: reg, applyTo: change };
  await voegToe({
    omschrijving: `${reg.stapcode} ${reg.batchnummer ?? reg.lotnummer} afronden`,
    methode: "POST",
    pad: `/registraties/${reg.id}/afronden`,
    registratieId: reg.id,
  }, context, token);
  // Het formulier krijgt de werkelijk opgeslagen kopie (actuele stand plus deze wijziging).
  reg = (context as { stored?: Registratie }).stored ?? reg;
  Object.assign(origineel, reg);
}

/** Correctie door een ploegleider: alleen met verbinding, want direct gecontroleerd. */
export async function corrigeer(reg: Registratie, veldcode: string, gemeten: number, setting: number | null | undefined, reden: string) {
  const token = sessie.token;
  const vervangt = reg.velden?.find((v) => v.code === veldcode)?.waarde?.id;
  const blocked = await blockedRegistration(reg.id);
  if (blocked) throw new Error(startRefusalMessage(blocked));
  const identiteit = registratieIdentiteit();
  const baseRevision = await copyRevision(reg.id, identiteit);
  assertStillPerson(token);
  const antwoord = await stuur<Registratie>("POST", `/registraties/${reg.id}/waarden/${veldcode}/correctie`, {
    gemeten,
    ...(setting === undefined ? {} : { setting }),
    reden,
    ...(vervangt ? { vervangt } : {}),
  });
  return settled(await bewaarEigenRegistratie({ ...antwoord, lokaal: false }, identiteit, baseRevision, ownPendingFor(reg.id)), identiteit, true);
}

/** Een conflict oplossen (#85): welke invoer blijft. Alleen met verbinding, zoals een correctie. */
export async function losConflictOp(reg: Registratie, id: string, keuze: "bestaand" | "nieuw", reden: string | null) {
  const token = sessie.token;
  const blocked = await blockedRegistration(reg.id);
  if (blocked) throw new Error(startRefusalMessage(blocked));
  const identiteit = registratieIdentiteit();
  const baseRevision = await copyRevision(reg.id, identiteit);
  assertStillPerson(token);
  const antwoord = await stuur<Registratie>("POST", `/conflicten/${id}/oplossen`, { keuze, reden });
  return settled(await bewaarEigenRegistratie({ ...antwoord, lokaal: false }, identiteit, baseRevision, ownPendingFor(reg.id)), identiteit, true);
}

/** D192/D193: toelichting of tikfout; rechtstreeks naar de server en alleen met verbinding. */
async function measurementAction(reg: Registratie, path: string, body: Record<string, unknown>) {
  const token = sessie.token, identiteit = registratieIdentiteit();
  const baseRevision = await copyRevision(reg.id, identiteit);
  assertStillPerson(token);
  const antwoord = await stuur<Registratie>("POST", `/registraties/${reg.id}/${path}`, body);
  return settled(await bewaarEigenRegistratie({ ...antwoord, lokaal: false }, identiteit, baseRevision, ownPendingFor(reg.id)), identiteit, true);
}
export const addMeasurementNote = (reg: Registratie, code: string, valueId: string, text: string) =>
  measurementAction(reg, `waarden/${encodeURIComponent(code)}/toelichting`, { id: nieuwId(), waarde_id: valueId, tekst: text });
export const reportTypingError = (reg: Registratie, code: string, valueId: string, measured: number, setting: number | undefined, reason: string) =>
  measurementAction(reg, `waarden/${encodeURIComponent(code)}/tikfout`, { id: nieuwId(), waarde_id: valueId, gemeten: measured, ...(setting === undefined ? {} : { setting }), reden: reason });
export const decideTypingError = (reg: Registratie, id: string, accept: boolean, reason: string | undefined, password: string) =>
  measurementAction(reg, `tikfouten/${id}/besluit`, { besluit: accept ? "goedkeuren" : "afwijzen", ...(reason ? { reden: reason } : {}), wachtwoord: password });
export const withdrawTypingError = (reg: Registratie, id: string) => measurementAction(reg, `tikfouten/${id}/intrekken`, {});

/**
 * Haal een registratie: van de server als dat kan en er lokaal niets meer
 * onderweg is, anders de lokale kopie.
 */
export async function registratie(id: string, retried = false): Promise<Registratie | undefined> {
  const identiteit = registratieIdentiteit();
  const token = sessie.token;
  if (token !== sessie.token) throw new Error("Sessie gewijzigd");
  const refusal = await blockedRegistration(id);
  if (refusal) throw new Error(startRefusalMessage(refusal));
  // G-161-B7 T01 / B8 U01: kopie en wachtrij als één momentopname lezen en daarop toetsen. Daarna nogmaals een
  // momentopname: alleen als die precies hetzelfde exemplaar toont, wordt dát exemplaar teruggegeven; anders wordt de
  // nieuwe stand opnieuw beoordeeld. De laatste toets geldt dus altijd de kopie die wordt teruggegeven.
  const evaluate = (snap: Snapshot) => safeLocalCopy(snap, id);
  const currentSafeCopy = async () => {
    let snap = await registrationSnapshot(id, identiteit);
    for (let attempt = 0; attempt < 5; attempt++) {
      if (token !== sessie.token) throw new Error("Sessie gewijzigd");
      const again = await registrationSnapshot(id, identiteit);
      if (token !== sessie.token) throw new Error("Sessie gewijzigd");
      if (JSON.stringify(again.copy ?? null) === JSON.stringify(snap.copy ?? null)) return evaluate(again);
      snap = again;
    }
    return undefined; // blijft wisselen: geen lokale kopie tonen
  };
  const baseRevision = await copyRevision(id, identiteit);
  try {
    const vers = await stuur<Registratie>("GET", `/registraties/${id}`);
    if (token !== sessie.token) throw new Error("Sessie gewijzigd");
    // G-161-B6 S01: nooit het vooraf gelezen exemplaar teruggeven; altijd de actuele kopie opnieuw lezen en toetsen.
    const current = await currentSafeCopy();
    if (current && current.own.some(a => a.status === "wacht" || a.status === "fout")) {
      // G-163-B6 U02, G-163-B7 W01: eigen invoer staat nog open of is geweigerd. Alleen de middelen volgen dit antwoord,
      // met of zonder markering, en alleen als de revisie van vóór de opvraag nog geldt (X01); anders markering en een
      // nieuwe opvraag. Andere velden en de wachtrij blijven ongemoeid. Daarna dezelfde toets op de actuele kopie.
      if (await applyServerEquipment(id, identiteit, vers, baseRevision, token) === "conflict") await refreshEquipment(id, identiteit, token);
      const after = await currentSafeCopy();
      if (after) return after.copy;
      if (await isLocalCopyStale(id, identiteit)) throw new Error(STALE_COPY_MESSAGE);
      throw new Error("De registratie is intussen gewijzigd. Open haar opnieuw.");
    }
    // #165 (D175): kwam er tussen de toets hierboven en het schrijven toch eigen invoer bij (ander tabblad), dan blijft de kopie
    // met die invoer staan en geldt zij, na dezelfde toets.
    let kept = false;
    const pending = ownPendingFor(id, ["wacht", "fout"]);
    const stored = await bewaarEigenRegistratie({ ...vers, lokaal: false }, identiteit, baseRevision, (queue) => (kept = pending(queue)));
    if (kept) {
      const after = await currentSafeCopy();
      if (after) return after.copy;
      if (await isLocalCopyStale(id, identiteit)) throw new Error(STALE_COPY_MESSAGE);
      throw new Error("De registratie is intussen gewijzigd. Open haar opnieuw.");
    }
    return settled(stored, identiteit, false);
  } catch (e) {
    if (token !== sessie.token) throw new Error("Sessie gewijzigd");
    const current = await currentSafeCopy();
    if (e instanceof GeenVerbinding && current) return current.copy;
    // Oude optimistische besluiten zijn geen serverbevestiging; een ongeldige kopie geeft offline de melding (G-161-B4 Q04),
    // getoetst ná de laatste momentopname (G-161-B7 T01).
    if (e instanceof GeenVerbinding && await isLocalCopyStale(id, identiteit)) throw new Error(STALE_COPY_MESSAGE);
    // Een eigen nieuw lokaal record kan nog niet bij de server bestaan.
    if (e instanceof ApiFout && e.status === 404 && current && current.copy.lokaal &&
        current.own.some(a => a.status === "wacht" && (a.pad === "/registraties" || a.pad === "/lots"))) return current.copy;
    // D175: de vraag ging weg vóór de start bij de server aankwam, en intussen heeft de server de start bevestigd (nieuwe
    // revisie van de kopie). Dan is "niet gevonden" achterhaald: één keer opnieuw vragen.
    if (!retried && e instanceof ApiFout && e.status === 404 && current && !current.copy.lokaal &&
        (await copyRevision(id, identiteit)) !== baseRevision) return registratie(id, true);
    throw e;
  }
}

/** Alleen nieuwe persoonlijke lokale kopieën, nooit oude gedeelde records. */
export async function lokaleRegistraties(): Promise<Registratie[]> {
  const identiteit = registratieIdentiteit();
  const token = sessie.token;
  const eigen = await acties();
  const ids = [...new Set(eigen.filter(a => a.status === "wacht" && a.registratieId).map(a => a.registratieId!))];
  const uit: Registratie[] = [];
  for (const id of ids) {
    const r = await leesEigenRegistratie(id, identiteit);
    if (r?.lokaal && !r.keuring?.wacht && !(r as { staleAfterRejection?: boolean }).staleAfterRejection && !(await blockedRegistration(id)) && !eigen.some(a => a.registratieId === id && (a.status === "beoordeling" || /\/keuringen\//.test(a.pad))) &&
      heeftProductRecht(r.product,"execution.read","inspection.read","engineering.execution.read","analysis.execution.read")) uit.push(r);
  }
  return token === sessie.token ? uit : [];
}

import "./stijl.css";
import { claimScreen, isCurrentPerson, onLoginElsewhere, otherPersonMessage, screenBelongsToOther, screenPerson, sessie } from "./sessie";
import { heeftRecht, magInvoer, rechtenOnline, vernieuwRechten } from "./rechten";
import { bevestig, h, laden, melding, nieuweRoute, setDialogGuard, setFailureHandler, toon, vastHouden } from "./ui";
import { unsavedWork } from "./unsaved";
import { acties, inloggenGelukt, opStatus, startWachtrij, type Status } from "./wachtrij";
import { clearWorkLists, stuur } from "./api";
import { vergeetConfig } from "./registraties";
import { explainNoPerson, loginScherm, pcScherm } from "./schermen/start";
import { stapScherm, stappenScherm } from "./schermen/werk";
import { registrationOnlineAgain, registratieScherm } from "./schermen/registratie";
import { wisWerkpakket } from "./werkpakket";
import { wachtrijScherm, zoekScherm } from "./schermen/zoek";
import { overdrachtScherm } from "./schermen/overdracht";
import { heeftMeldingen, meldingenScherm, ongelezen, startMeldingen } from "./schermen/meldingen";
import { startScanner, wisScanActie } from "./scan";
import { hulpScherm, wachtwoordWijzigen } from "./schermen/hulp";
import { volgNummers } from "../../gedeeld/nummers";
import { explainPage } from "../../gedeeld/explain";
import { mesMerk, mesVersie } from "../../gedeeld/mes-identiteit";
import { accountMenu, messagesLink, updateBar } from "../../gedeeld/topbar";

// ---------- Statusbalk ----------
let laatsteStatus: Status | null = null;

/** Hetzelfde accountmenu blijft staan zolang dezelfde persoon is ingelogd; een statusverversing sluit het dus niet. */
let accountFor = "", accountBox: HTMLElement | null = null;
function account(name: string): HTMLElement {
  if (!accountBox || accountFor !== `${sessie.token}|${name}`) {
    accountFor = `${sessie.token}|${name}`;
    accountBox = accountMenu(name, "balk-eigen-naam", [
      h("a", { class: "only-narrow", href: "#/hulp" }, "Hulp"),
      h("a", { href: "../portaal/index.html#/" }, "Alle portalen"),
      h("a", { href: "#/wachtwoord" }, "Wachtwoord wijzigen"),
      h("button", { type: "button", class: "only-narrow", onclick: () => void afmelden() }, "Afmelden")]);
  }
  return accountBox;
}

function tekenBalk() {
  const balk = document.getElementById("balk")!;
  const s = laatsteStatus;
  const route = location.hash.split("/")[1] ?? "";
  const ingelogd = sessie.geldig() && sessie.pc;

  let verbinding: HTMLElement | null = null;
  if (s && ingelogd) {
    const underReview = s.verbonden && !s.inloggenNodig && s.fout === 0 && s.wacht === 0 && s.beoordeling > 0;
    const klasse = s.verouderd || s.unsupported || s.fout > 0 || s.inloggenNodig || s.opslagProbleem ? "verbinding probleem" : !s.verbonden ? "verbinding uit" : underReview ? "verbinding review" : "verbinding";
    const tekst = s.verouderd
      // #174 (D174): een nieuwere versie is in een ander tabblad geladen; dit tabblad verstuurt niets.
      ? "Nieuwe versie: herlaad dit scherm"
      : s.unsupported
      // G-161-B3 P02: zonder Web Locks wordt niets verstuurd; invoer blijft veilig op deze pc.
      ? "Browser niet ondersteund: niets verstuurd"
      : s.inloggenNodig
      ? "Opnieuw inloggen nodig"
      // #171 (D168): de pc kon iets niet bewaren; wat de server al aannam, is niet geweigerd.
      : s.opslagProbleem
      // G-171-B1 V03: een weigering blijft zichtbaar naast het opslagprobleem.
      ? s.fout > 0 ? `Opslaan op deze pc mislukt · ${s.fout} geweigerd` : "Opslaan op deze pc mislukt"
      : s.fout > 0
        ? `${s.fout} geweigerd`
        : !s.verbonden
          ? s.wacht > 0 ? `Geen verbinding, ${s.wacht} nog te versturen` : "Geen verbinding"
          : s.wacht > 0 ? `Versturen (${s.wacht})`
            // #161: centraal bewaard, wacht op beoordeling; geen storing, dus geen rode melding.
            : underReview ? `Verbonden · ${s.beoordeling} ter beoordeling` : "Verbonden";
    verbinding = s.verouderd
      ? h("a", { class: klasse, href: location.href, title: "Herlaad het scherm met de nieuwe versie", onclick: (e: Event) => { e.preventDefault(); location.reload(); } }, h("span", {}, tekst))
      : h("a", { class: klasse, href: s.inloggenNodig ? "#/login" : "#/wachtrij", title: "Status van de verbinding en de wachtrij" }, h("span", {}, tekst));
  }

  const actief = (r: string) => (route === r || (r === "stappen" && route === "stap") ? "page" : undefined);
  const unread = () => ongelezen() ? h("span", { class: "balk-teller" }, ongelezen()) : null;

  // Breed scherm (pc, tablet, liggende telefoon): alles in de balk bovenaan. Telefoon staand (D64): bovenaan
  // alleen pc, naam en verbinding; de navigatie staat onderaan binnen duimbereik, de rest onder "Meer".
  const link = (href: string, name: string, key: string, extra = "") => h("a", { class: `bar-link ${extra}`.trim(), href, "aria-current": actief(key) }, name);
  updateBar(balk, [
    h("div", { class: "balk-naam" }, mesMerk(), sessie.pc ? h("span", { class: "balk-pc" }, sessie.pc) : null),
    // 58: de verbindingsstatus staat altijd op dezelfde plek, direct na de pc.
    verbinding,
    h("span", { class: "bar-end" }),
    ingelogd
      ? h("nav", { class: "balk-nav alleen-breed", "aria-label": "Hoofdmenu" },
          link("#/stappen", "Stappen", "stappen"),
          link("#/zoek", "Zoeken", "zoek"),
          heeftRecht("handover.read") ? link("#/overdracht", "Overdracht", "overdracht") : null,
          heeftMeldingen() ? messagesLink(unread(), route === "meldingen") : null,
          link("#/hulp", "Hulp", "hulp", "only-wide"))
      : null,
    ingelogd && sessie.operatornaam ? account(sessie.operatornaam) : null,
    ingelogd ? h("button", { type: "button", class: "bar-button only-wide", onclick: () => void afmelden() }, "Afmelden") : null,
  ]);
  tekenOnderbalk(ingelogd ? [
    h("a", { href: "#/stappen", "aria-current": actief("stappen") }, "Stappen"),
    h("a", { href: "#/zoek", "aria-current": actief("zoek") }, "Zoeken"),
    heeftRecht("handover.read") ? h("a", { href: "#/overdracht", "aria-current": actief("overdracht") }, "Overdracht") : null,
    heeftMeldingen() ? h("a", { href: "#/meldingen", "aria-current": actief("meldingen") }, "Meldingen", unread()) : null,
  ] : null, [
    h("a", { href: "#/hulp" }, "Hulp"),
    h("a", { href: "../portaal/index.html#/" }, "Alle portalen"),
    h("button", { type: "button", onclick: () => void afmelden() }, "Afmelden"),
    mesVersie(),
  ]);
}

volgNummers(document.getElementById("scherm")!);

// Het paneel "Meer" sluit bij een tik ernaast of op een directe navigatielink.
document.addEventListener("click", (e) => {
  const paneel = document.getElementById("meer-paneel");
  // Een directe navigatielink sluit het paneel meteen, ook wanneer de
  // hashchange en de nieuwe schermrender nog niet zijn afgehandeld.
  const doel = e.target instanceof Element ? e.target : null;
  if (paneel && !paneel.hidden && (!doel?.closest("#onderbalk") || doel.closest("#onderbalk > a"))) {
    paneel.hidden = true;
    document.querySelector(".meer-knop")?.setAttribute("aria-expanded", "false");
  }
});

// Een status- of meldingenupdate mag de actieve bediening niet vervangen.
// Houd de context uitsluitend in geheugen; zet het sessietoken nooit in de DOM.
let onderContext: { token: string | null; pc: string | null; hash: string } | null = null;

/** Navigatie onderaan op een staande telefoon (D64). Op bredere schermen verbergt de CSS hem. */
function tekenOnderbalk(links: (Node | null)[] | null, meer: (Node | null)[]) {
  let onder = document.getElementById("onderbalk");
  if (!links) {
    onder?.remove();
    onderContext = null;
    document.body.classList.remove("met-onderbalk");
    return;
  }
  const context = { token: sessie.token, pc: sessie.pc, hash: location.hash };
  const nieuw = links.filter((link): link is Node => link !== null);
  const paneelBestaand = onder?.querySelector<HTMLElement>(".meer-paneel");
  const knopBestaand = onder?.querySelector<HTMLButtonElement>(".meer-knop");
  if (onder && paneelBestaand && knopBestaand && onderContext &&
      onderContext.token === context.token && onderContext.pc === context.pc && onderContext.hash === context.hash) {
    // Alleen de dynamische links bijwerken (bijvoorbeeld de meldingenteller).
    // Paneel en knop blijven dezelfde DOM-nodes, inclusief openstaat en focus.
    const oud = Array.from(onder.children).filter(el => el !== paneelBestaand && el !== knopBestaand);
    if (oud.length !== nieuw.length || oud.some((el, i) => !el.isEqualNode(nieuw[i]))) {
      for (const el of oud) el.remove();
      for (const link of nieuw) onder.insertBefore(link, knopBestaand);
    }
    return;
  }
  onderContext = context;
  if (!onder) {
    onder = h("nav", { id: "onderbalk", "aria-label": "Hoofdmenu onderaan" });
    document.body.append(onder);
  }
  document.body.classList.add("met-onderbalk");
  const paneel = h("div", { class: "meer-paneel", id: "meer-paneel", hidden: true }, ...(meer.filter(Boolean) as Node[]));
  const knop = h("button", { type: "button", class: "meer-knop", "aria-expanded": "false", "aria-controls": "meer-paneel" }, "Meer") as HTMLButtonElement;
  const sluit = () => { paneel.hidden = true; knop.setAttribute("aria-expanded", "false"); };
  knop.onclick = () => {
    const open = paneel.hidden;
    paneel.hidden = !open;
    knop.setAttribute("aria-expanded", String(open));
    if (open) (paneel.querySelector("a, button") as HTMLElement | null)?.focus();
  };
  paneel.addEventListener("click", (e) => { if ((e.target as HTMLElement).closest("a, button")) sluit(); });
  paneel.addEventListener("keydown", (e) => { if (e.key === "Escape") { sluit(); knop.focus(); } });
  onder.replaceChildren(paneel, ...nieuw, knop);
}

/** Afmelden; waarschuw als er nog acties wachten (die gaan later mee met de naam van wie ze invoerde). */
async function afmelden() {
  const waiting = (await acties()).filter((a) => a.status === "wacht"), n = waiting.length;
  if (n > 0 && !(await bevestig(
    "Toch afmelden?",
    h("div", {}, h("p", {}, `Nog niet verstuurd (${n}):`),
      h("ul", {}, waiting.slice(0, 5).map((a) => h("li", {}, a.omschrijving)), n > 5 ? h("li", {}, `en nog ${n - 5}`) : null),
      h("p", {}, "Je invoer blijft op deze pc staan. Log later hier weer in om haar te versturen.")),
    "Toch afmelden", false, "Ingelogd blijven",
  ))) return;
  await wisWerkpakket();
  await clearWorkLists();
  sessie.afmelden();
  naarStartpagina();
}

/** Na afmelden naar de startpagina (inloggen voor iedereen, #82). Zonder verbinding blijft het invoerscherm staan:
 *  de startpagina laadt dan niet, het invoerscherm wel (offline), en de wachtrij blijft zichtbaar. */
function naarStartpagina() {
  if (laatsteStatus ? laatsteStatus.verbonden : navigator.onLine) location.assign("../portaal/index.html#/login");
  else location.hash = "#/login";
}

/** Overstap van de startpagina: vraag een token met deze pc erbij (/auth/pc). Lukt dat niet, dan gewoon inloggen. */
async function vanStartpagina(actueel: () => boolean): Promise<boolean> {
  const t = sessie.portaalToken();
  const pc = sessie.pc;
  const invoerToken = sessie.token;
  const hash = location.hash;
  if (!t || !pc) return false;
  try {
    const r = await stuur<{ token: string; naamKiezen: boolean; operator?: { id: string; naam: string } | null }>(
      "POST", "/auth/pc", { pc }, { authorization: `Bearer ${t}` }, AbortSignal.timeout(10_000));
    if (!actueel() || location.hash !== hash || sessie.actueelPortaalToken() !== t ||
        sessie.pc !== pc || sessie.token !== invoerToken) return false;
    sessie.token = r.token;
    sessie.operatornaam = r.operator?.naam ?? null;
    vergeetConfig();
    inloggenGelukt();
    location.hash = "#/stappen";
    return true;
  } catch {
    return false;
  }
}

// ---------- Navigatie ----------
// G-H1-B1-03 en 04 (D177): een mislukte actie is nooit stil, en een venster hoort bij wie het opende.
setFailureHandler((e) => melding(e instanceof Error && e.message ? e.message : "Er ging iets mis; er is niets opgeslagen", "fout"));
setDialogGuard(() => { const person = screenPerson(); return () => isCurrentPerson(person) ? null : otherPersonMessage(); });
const SLOW_SERVER_NOTICE_MS = 1000;
/** Sinds wanneer dit scherm op de laatst bekende stand draait (geen antwoord op de rechtenvraag). */
let staleSince: number | null = null;
async function route(rightsFresh = false) {
  nieuweRoute();
  wisScanActie();
  const [, scherm, arg] = location.hash.split("/");
  explainPage(scherm ?? "", scherm === "wachtrij" ? ["Nog niet verstuurd", "Geweigerd", "Invoer ter beoordeling"]
    : scherm === "stap" ? ["Bezig", "Overnemen", "Klaar om te starten", "Vasthouden", "Herbewerken", "Stilstand"]
    : scherm === "reg" ? ["Doel en grenzen", "Binnen grenzen", "Buiten tolerantie", "Buiten grens", "Opslaan", "Stap afronden", "Nog niet verstuurd"] : []);
  // Expliciete overstap: nooit op een oude invoersessie terugvallen, ook zonder geldige marker.
  if (scherm === "overstap") {
    sessie.wisInvoersessie();
    vergeetConfig();
    tekenBalk();
    return void (location.hash = sessie.pc ? "#/login" : "#/pc");
  }
  tekenBalk();

  // Hulp kan altijd, ook vóór het inloggen en zonder verbinding (zit in het pakket, D59).
  if (scherm === "hulp") { claimScreen(false); return hulpScherm(); }
  if (!sessie.pc && scherm !== "pc") return void (location.hash = "#/pc");
  if (scherm === "pc") { claimScreen(false); return pcScherm(); }
  if (scherm === "login" || !sessie.geldig()) {
    // Al ingelogd op de startpagina (D54)? Dan hetzelfde account op deze pc, zonder opnieuw in te loggen.
    const nogActueel = vastHouden();
    const hash = location.hash;
    if (await vanStartpagina(nogActueel)) return;
    if (!nogActueel() || location.hash !== hash) return;
    if (scherm !== "login") return void (location.hash = "#/login");
    claimScreen(false);
    return loginScherm();
  }
  if (sessie.inhoud()?.gedeeld || !sessie.heeftNaam()) {
    if (!sessie.inhoud()?.gedeeld) explainNoPerson(); // bevinding 1
    sessie.afmelden(); return void (location.hash = "#/login");
  }
  const actueel = vastHouden();
  const token = sessie.token;
  // #168 (D175): laat zien dat er gewacht wordt, in plaats van een leeg of verouderd scherm.
  const waiting = window.setTimeout(() => {
    if (actueel()) toon(h("h1", {}, "Even geduld"), h("p", { role: "status" }, "De server reageert nog niet. Zonder antwoord gaat dit scherm zo verder met de laatst bekende stand. Je invoer blijft bewaard op deze pc."));
  }, SLOW_SERVER_NOTICE_MS);
  try {
    if (!rightsFresh) await vernieuwRechten();
  } catch (e) {
    if (!actueel() || sessie.token !== token) return;
    tekenBalk();
    return toon(h("h1", {}, "Bevoegdheden niet beschikbaar"), h("p", { class: "label-buiten_grens" }, (e as Error).message),
      h("button", { class: "knop", onclick: () => void route() }, "Opnieuw proberen"),
      h("a", { href: "#/login" }, "Opnieuw inloggen"));
  } finally { clearTimeout(waiting); }
  if (!actueel() || sessie.token !== token) return;
  staleSince = rechtenOnline() ? null : Date.now();
  claimScreen();
  tekenBalk();
  // Wachtrij en eigen wachtwoord blijven bereikbaar voor dezelfde sessie.
  if (scherm !== "wachtrij" && scherm !== "wachtwoord" && !magInvoer()) {
    return toon(h("h1", {}, "Geen actuele invoerbevoegdheid"),
      h("p", {}, "Maak verbinding om je MES-bevoegdheden op te halen. Zonder geldige bevoegdheid kun je geen nieuwe invoer starten."),
      h("button", { class: "knop", onclick: () => void route() }, "Opnieuw proberen"),
      h("a", { href: "#/wachtrij" }, "Wachtrij bekijken"),
      h("a", { href: "#/login" }, "Opnieuw inloggen"));
  }

  switch (scherm) {
    case "stap": return stapScherm(decodeURIComponent(arg));
    case "reg": return registratieScherm(arg);
    case "zoek": return zoekScherm(arg ? decodeURIComponent(arg) : undefined);
    case "wachtrij": return wachtrijScherm();
    case "overdracht": return heeftRecht("handover.read") ? overdrachtScherm() : void (location.hash = "#/stappen");
    case "meldingen": return heeftMeldingen() ? meldingenScherm() : void (location.hash = "#/stappen");
    case "wachtwoord": return wachtwoordWijzigen();
    default:
      if (scherm !== "stappen") return void (location.hash = "#/stappen");
      return stappenScherm();
  }
}

/**
 * G-H1-B1-10 (D177): een openstaande lijst verversen. De lijst blijft staan en bruikbaar zolang alleen de vraag naar de
 * bevoegdheden loopt; komt daar geen antwoord op, dan verandert er niets en volgt later een nieuwe poging.
 */
let refreshing = false, refreshDue = false;
async function refreshList() {
  if (refreshing) return;
  refreshing = true;
  const hash = location.hash, token = sessie.token;
  try {
    await vernieuwRechten();
    if (hash !== location.hash || token !== sessie.token) { refreshDue = false; return; }
    if (!rechtenOnline()) { staleSince = Date.now(); refreshDue = false; return; }
    if (unsavedWork()) return; // refreshDue blijft staan
    refreshDue = false;
    await route(true);
  } catch { refreshDue = false; if (hash === location.hash) void route(); }
  finally {
    refreshing = false;
    // Kwam er tijdens het verversen iets bij (alles verstuurd), dan nog één keer; de lijst toont anders een oude stand.
    if (refreshDue && laatsteStatus?.verbonden && onList() && !unsavedWork()) void refreshList();
  }
}
/**
 * G-H1-B2-04 (D178): een open registratie zonder antwoord op de bevoegdhedenvraag, bijvoorbeeld geopend zonder verbinding. Met
 * verbinding opnieuw vragen, hoogstens elke 10 seconden; het scherm blijft staan en getypte invoer ook.
 */
let rightsAskedAt = 0, askingRights = false;
async function refreshRegistrationRights(connected: boolean) {
  if (!connected || screenBelongsToOther()) return;
  if (rechtenOnline()) return registrationOnlineAgain(); // al langs een andere weg teruggekomen
  if (askingRights || !sessie.geldig() || Date.now() - rightsAskedAt < 10_000) return;
  askingRights = true;
  try {
    await vernieuwRechten();
    if (rechtenOnline()) { rightsAskedAt = 0; staleSince = null; registrationOnlineAgain(); }
    else rightsAskedAt = Date.now();
  } catch (e) { rightsAskedAt = Date.now() + 60_000; melding((e as Error).message, "fout"); } // geweigerd: niet elke 10 seconden herhalen
  finally { askingRights = false; tekenBalk(); }
}
/**
 * Bevinding 18: een openstaande lijst haalt elke minuut de stand van de server op, als er verbinding is en er niets is gekozen of getypt.
 * De lijst blijft daarbij staan tot de nieuwe er is.
 */
const LIST_REFRESH_MS = 60_000;
window.setInterval(() => {
  if (onList() && document.visibilityState === "visible" && laatsteStatus?.verbonden && !unsavedWork() && !screenBelongsToOther()) void refreshList();
}, LIST_REFRESH_MS);
const onList = () => location.hash === "#/stappen" || location.hash.startsWith("#/stap/");

window.addEventListener("hashchange", () => { refreshDue = false; void route(); });
opStatus((s) => {
  // #168 (D175): ook na een tijdslimiet op de rechten staat hier de laatst bekende stand; hoogstens elke 10 seconden opnieuw proberen.
  const wasUit = laatsteStatus && !laatsteStatus.verbonden ||
    staleSince !== null && Date.now() - staleSince >= 10_000;
  // #160/77 (D175): is alles verstuurd terwijl een lijst openstaat, dan toont die lijst daarna de stand van de server.
  const allSent = !!laatsteStatus && laatsteStatus.wacht > 0 && s.wacht === 0;
  laatsteStatus = s;
  tekenBalk();
  // Terug online op het stappenoverzicht: verversen.
  // Staat er een venster open of is er iets gekozen, dan volgt het verversen zodra dat klaar is (G-H1-B1-06).
  if (location.hash.startsWith("#/reg/")) return void refreshRegistrationRights(s.verbonden);
  if (!onList()) return;
  if (wasUit || allSent) refreshDue = true;
  if (refreshDue && s.verbonden && !unsavedWork()) void refreshList();
});
/** Bevinding 12: de waarschuwing blijft staan zolang dit scherm van een ander is, en opslaan kan zichtbaar niet. */
function showOtherPersonNotice() {
  if (document.getElementById("other-person")) return;
  document.querySelector("#scherm .kop, #scherm h1")?.before(h("p", { id: "other-person", class: "waarschuwing", role: "alert" },
    "Dit scherm is van wie hiervoor was ingelogd. Opslaan kan niet meer. Schrijf op wat je nog nodig hebt. ",
    h("button", { type: "button", class: "knop knop-klein", onclick: () => { if (location.hash === "#/stappen") void route(); else location.hash = "#/stappen"; } }, "Naar mijn werk")));
  document.querySelectorAll<HTMLButtonElement>("#scherm .balk-onder button").forEach((b) => { b.disabled = true; });
}
// Bij een expliciete overstap wist route() de oude sessie synchroon vóór achtergrondverwerking.
void route();
startWachtrij();
// #166 (D175): in een ander tabblad ingelogd. Zonder open invoer toont dit tabblad de actuele stand; anders blijft staan wat er is
// getypt. Opslaan toetst daarna gewoon de aanmelding van nu.
onLoginElsewhere(() => {
  vergeetConfig();
  if (location.hash === "#/login") return void (location.hash = "#/stappen");
  if (!unsavedWork()) {
    // Van een ander: het oude scherm meteen weg, zodat er niets meer op te openen is.
    if (screenBelongsToOther()) toon(h("h1", {}, "Even geduld"), laden());
    return void route();
  }
  if (screenBelongsToOther()) { tekenBalk(); showOtherPersonNotice(); return melding(otherPersonMessage(), "fout"); }
  document.getElementById("other-person")?.remove(); // dezelfde persoon is terug
  document.querySelectorAll<HTMLInputElement>("#scherm input").forEach((i) => i.dispatchEvent(new Event("input")));
  // G-H1-B1-03 (D177): zelfde persoon, nieuwe aanmelding: bevoegdheden opnieuw ophalen zonder het scherm te wissen.
  // Een registratie die zonder verbinding is geopend, volgt meteen (G-H1-B3-01, D179).
  void vernieuwRechten().then(() => { if (rechtenOnline()) { staleSince = null; registrationOnlineAgain(); } })
    .catch((e) => melding((e as Error).message, "fout")).finally(tekenBalk);
});
startMeldingen(tekenBalk);
startScanner();

if ("serviceWorker" in navigator && import.meta.env.PROD) {
  navigator.serviceWorker.register("/invoer/sw.js", { scope: "/invoer/" }).catch(() => {});
}

import { VERSIE } from "../../gedeeld/versie";
import { mesMerk } from "../../gedeeld/mes-identiteit";
import { accountMenu, messagesLink } from "../../gedeeld/topbar";
import "./stijl.css";
import { h, melding, nieuweRoute, setKeepScroll, toon } from "../../gedeeld/ui";
import { wachtwoordFormulier } from "../../gedeeld/wachtwoord";
import { formatDurationMinutes } from "../../gedeeld/notatie";
import { ApiFout, haal, portalenVoor, PORTALEN, zichtbareOnderdelen,  sessie, stuur, tegelsVoor, vernieuwRechten, rechten, magDisplay, magEtiketten, magNalevering, bestemmingenVoor, markeerPortalkeuze, heeftRecht, heeftProductRecht, magMiddelenbeheer, magReceptconcept } from "./basis";
import { openTasks } from "./start-tasks";
import * as kwaliteit from "./kwaliteit/schermen";
import * as productie from "./productie/schermen";
import * as beheer from "./beheer/schermen";
import * as planning from "./planning/schermen";
import { werkvrijgave, batchBezetting } from "./planning/werkvrijgave";
import { offlineInvoer } from "./productie/offlineinvoer";
import { receptwijzigingen } from "./productie/receptwijzigingen";
import { batchuitvoering } from "./productie/batchuitvoering";
import * as engineering from "./engineering/schermen";
import { middelen } from "./maintenance/middelen";
import { equipmentCard, equipmentList } from "./maintenance/middelkaart";
import { capaciteiten, werkstationkoppelingen, middelstilstand } from "./maintenance/inzetbaarheid";
import { scopemapping } from "./beheer/scopemapping";
import { stopWandscherm } from "./wandscherm";
import { volgExcelKnoppen } from "./excelplaats";
import { volgStappenlijsten } from "./stappenkeuze";
import { volgNummers } from "../../gedeeld/nummers";
import { heeftMeldingen, meldingenScherm, messageCounter, refreshMessages, stopMeldingen } from "./meldingen";
import { etikettenScherm } from "./etiketten";
import { certificaat } from "./kwaliteit/certificaat";
import { specificaties } from "./kwaliteit/specificaties";
import { inspectionWaitTimes } from "./kwaliteit/wait-times";
import { formulieren, nalevering } from "./nalevering";
import { HULP_ROLLEN, hulpBlad, hulpVoor, type HelpKey } from "../../gedeeld/hulp";
import "../../gedeeld/hulp.css";

import { explainPage } from "../../gedeeld/explain";
import { PAGE_ABOUT } from "./page-about";

/** Bevinding 120: welke begrippen op welke pagina uitleg krijgen. Alleen woorden die daar niet vanzelf spreken. */
const EXPLAIN: Record<string, Parameters<typeof explainPage>[1]> = {
  "maintenance/middelen": ["Middel", "Machine", "Middelklasse"],
  "maintenance/capaciteiten": ["Capaciteit", "Middelklasse"],
  "maintenance/middelkaart": ["Middel", "Technische status", "Stilstand"],
  "maintenance/middelstilstand": ["Stilstand", "Technische status"],
  "engineering/recepten": ["Master Recipe", "Control Recipe", "Revisie", "Procesgrens", "Bedieningstolerantie", "Specificatiegrens", "Lotnorm", "Middelklasse"],
  "engineering/beoordelingen": ["Master Recipe", "Revisie"],
  "engineering/receptwijzigingen": ["Control Recipe", "Revisie"],
  "engineering/regelkaarten": ["Regelgrens", "Procesgrens"],
  "kwaliteit/beoordelen": ["Vrijgave door Kwaliteit", "Herbewerken", "Afwijking"],
  "kwaliteit/regelkaarten": ["Regelgrens", "Specificatiegrens"],
  "kwaliteit/afwijkingen": ["Afwijking", "Procesgrens", "Bedieningstolerantie"],
  "kwaliteit/herbewerkingen": ["Herbewerken"],
  "kwaliteit/receptwijzigingen": ["Control Recipe", "Revisie"],
  "productie/receptwijzigingen": ["Control Recipe", "Revisie"],
  "productie/uitvoering": ["Control Recipe", "Vasthouden", "Bezetting"],
  "productie/offline-invoer": ["Invoer om na te kijken", "Geweigerd"],
  "productie/middelstilstand": ["Stilstand", "Technische status"],
  "planning/producten": ["Control Recipe", "Lot"],
  "planning/capaciteit": ["Capaciteit"],
  "planning/werkvrijgave": ["Productieorder", "Lot", "Lotnorm", "Bezetting", "Werkuitgifte", "Control Recipe"],
  "planning/batch": ["Bezetting", "Middelklasse", "Control Recipe", "Werkuitgifte"],
};

// ---------- Vaste balk en menu (D203) ----------
/** Het portaal waar iemand het laatst was: bij Meldingen, Hulp en Wachtwoord blijft dat menu staan. */
let lastPortal = "", barKey = "", menuKey = "", menuCounts: (() => void)[] = [];
const menuButton = h("button", { class: "menu-knop bar-button", type: "button", "aria-expanded": "false", "aria-controls": "menu", onclick: () => openMenu(!document.body.classList.contains("menu-open")) }, "Menu");
/** Op een tablet en telefoon staat het menu dicht achter een knop, zodat de inhoud meteen zichtbaar is (#44). */
function openMenu(open: boolean) {
  document.body.classList.toggle("menu-open", open);
  menuButton.setAttribute("aria-expanded", String(open));
  menuButton.textContent = open ? "Menu sluiten" : "Menu";
}
document.addEventListener("click", (e) => {
  const el = e.target as Element;
  if (!menuButton.contains(el) && (!el.closest("#menu") || el.closest("a"))) openMenu(false);
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape" && document.body.classList.contains("menu-open")) { openMenu(false); menuButton.focus(); }
});
const logOut = () => { sessie.afmelden(); location.hash = "#/login"; };

/** Naam, Meldingen, Hulp en Afmelden staan op elke pagina op dezelfde plek. */
function drawBar(active: string) {
  const bar = document.getElementById("topbar")!, person = sessie.geldig();
  const key = person ? `${sessie.token}|${heeftMeldingen()}|${!!rechten()?.personal}` : "";
  const brand = h("a", { class: "merk", href: "#/", title: "Startpagina" }, mesMerk());
  if (key !== barKey || !bar.childNodes.length) {
    barKey = key;
    if (!person) bar.replaceChildren(h("span", { class: "merk" }, mesMerk()));
    else bar.replaceChildren(menuButton, brand, h("span", { class: "bar-end" }),
      ...(heeftMeldingen() ? [messagesLink(messageCounter(), false)] : []),
      h("a", { class: "bar-link only-wide", href: "#/hulp" }, "Hulp"),
      accountMenu(sessie.naam, "", [
        h("a", { class: "only-narrow", href: "#/hulp" }, "Hulp"),
        ...(rechten()?.personal ? [h("a", { href: "#/wachtwoord" }, "Wachtwoord wijzigen")] : []),
        h("button", { type: "button", class: "only-narrow", onclick: logOut }, "Afmelden")]),
      h("button", { type: "button", class: "bar-button only-wide", onclick: logOut }, "Afmelden"));
  }
  for (const a of bar.querySelectorAll(".bar-link[href]")) {
    if (a.getAttribute("href") === `#/${active}`) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current");
  }
  if (person) void refreshMessages();
}

/** Links staan alleen de onderdelen van het gekozen portaal; een ander portaal kies je op de startpagina. */
async function tekenMenu(actiefPortaal: string, actiefOnderdeel: string) {
  drawBar(actiefPortaal);
  const menu = document.getElementById("menu")!;
  const known = bestemmingenVoor();
  const chosen = known.find((p) => p.id === actiefPortaal);
  if (chosen) lastPortal = chosen.id;
  if (actiefPortaal === "start") lastPortal = "";
  const p = chosen ?? known.find((x) => x.id === lastPortal);
  const visible = sessie.geldig() && !!rechten() && actiefPortaal !== "start";
  menu.hidden = !visible;
  document.body.classList.toggle("has-menu", visible);
  if (!visible) { menuKey = ""; menuCounts = []; return menu.replaceChildren(); }
  const parts = p ? zichtbareOnderdelen(p) : [];
  const key = [sessie.token, p?.id, ...parts.map((o) => o.pad)].join("|");
  if (key !== menuKey) {
    menuKey = key;
    menuCounts = [];
    menu.replaceChildren(
      ...(rechten()?.personal ? [h("a", { class: "menu-all", href: "#/" }, "← Alle portalen")] : []),
      ...(p ? [h("div", { class: "menu-groep" },
        h("a", { class: "menu-portaal", href: p.href, "data-portaal": p.id }, p.naam),
        parts.length ? h("ul", {}, parts.map((o) => {
          const teller = h("span", { class: "teller" });
          if (o.teller) menuCounts.push(() => void o.teller!().then((n) => { teller.textContent = n > 0 ? String(n) : ""; }).catch(() => {}));
          return h("li", {}, h("a", { href: `#/${p.id}/${o.pad}`, "data-part": o.pad }, h("span", {}, o.naam), teller));
        })) : null)] : []));
  }
  for (const a of menu.querySelectorAll<HTMLElement>(".menu-groep a")) {
    const here = !!chosen && (a.dataset.part ? a.dataset.part === actiefOnderdeel : !actiefOnderdeel);
    if (here) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current");
  }
  for (const count of menuCounts) count();
}

// ---------- Inloggen ----------
function loginScherm() {
  const naam = h("input", { id: "gebruikersnaam", type: "text", autocomplete: "username", required: true }) as HTMLInputElement;
  const ww = h("input", { id: "wachtwoord", type: "password", autocomplete: "current-password", required: true }) as HTMLInputElement;
  const fout = h("p", { class: "foutmelding", role: "alert" });
  const testaccounts = h("div", { class: "testaccounts" });
  toon(
    h("div", { class: "inlog mes-aanmeldkaart" },
      h("p", { class: "mes-aanmeldmerk" }, "MES · Manufacturing Execution System"),
      h("h1", {}, "Inloggen"),
      h("p", { class: "sub" }, "Met je eigen account. Daarna kies je een MES-portaal."),
      h("form", {
        onsubmit: async (e: Event) => {
          e.preventDefault();
          fout.textContent = "";
          try {
            const r = await stuur<{ token: string; rol: string; wachtwoordWijzigen?: boolean }>("POST", "/auth/login", { gebruikersnaam: naam.value.trim(), wachtwoord: ww.value });
            // Tijdelijk wachtwoord (#76, D61): eerst een eigen wachtwoord; het tijdelijke token wordt niet bewaard.
            if (r.wachtwoordWijzigen) return wachtwoordScherm({ token: r.token, wachtwoord: ww.value });
            sessie.token = r.token;
            // Staat de pagina al op #/, dan volgt geen hashchange: zelf opnieuw routeren.
            if (location.hash === "#/") void route();
            else location.hash = "#/";
          } catch (e) {
            fout.textContent =
              e instanceof ApiFout && e.status === 401 ? "Onjuiste gebruikersnaam of wachtwoord." : (e as Error).message;
          }
        },
      },
        h("label", { for: "gebruikersnaam" }, "Gebruikersnaam", naam),
        h("label", { for: "wachtwoord" }, "Wachtwoord", ww),
        fout,
        h("button", { class: "knop knop-hoofd", type: "submit" }, "Inloggen")),
      testaccounts),
  );
  naam.focus();
  // In een testomgeving: de testaccounts onder het formulier (nooit in een echte installatie, D28).
  haal<{ test: boolean; testaccounts: { naam: string; wat: string }[] }>("/auth/omgeving").then((o) => {
    if (!o.test) return;
    testaccounts.replaceChildren(h("p", { class: "sub" }, "Testomgeving met fictieve gegevens. Testaccounts, wachtwoord steeds demo:"),
      h("table", { class: "tabel compact" }, h("tbody", {}, o.testaccounts.map((t) => h("tr", {}, h("td", {}, h("strong", {}, t.naam)), h("td", {}, t.wat))))));
  }).catch(() => {});
}

// ---------- Eigen wachtwoord (#76, D61) ----------
/** Met tijdelijk: direct na een inlog met een tijdelijk wachtwoord. Zonder: zelf wijzigen vanuit het menu. */
function wachtwoordScherm(tijdelijk?: { token: string; wachtwoord: string }) {
  // Vanuit het menu een gewone pagina met kop; na een tijdelijk wachtwoord de smalle kolom van het inlogscherm.
  toon(
    h("div", { class: tijdelijk ? "inlog mes-aanmeldkaart" : "wachtwoord-pagina" },
      tijdelijk ? h("p", { class: "mes-aanmeldmerk" }, "MES · Manufacturing Execution System") : null,
      h("h1", {}, tijdelijk ? "Kies een eigen wachtwoord" : "Wachtwoord wijzigen"),
      h("p", { class: "sub" }, tijdelijk
        ? "Je hebt een tijdelijk wachtwoord van de beheerder gekregen. Kies nu een wachtwoord dat alleen jij weet; daarna ga je verder."
        : "Je nieuwe wachtwoord geldt voor het invoerscherm en de portalen."),
      wachtwoordFormulier({
        metHuidig: !tijdelijk, knop: tijdelijk ? "Opslaan en verder" : "Wachtwoord opslaan",
        opslaan: async (huidig, nieuw) => {
          const r = await stuur<{ token: string }>("POST", "/auth/wachtwoord", { huidig: tijdelijk ? tijdelijk.wachtwoord : huidig, nieuw }, tijdelijk?.token);
          sessie.token = r.token;
          melding("Je wachtwoord is opgeslagen", "ok");
          location.hash = "#/";
        },
      })),
  );
  (document.getElementById(tijdelijk ? "ww-nieuw" : "ww-huidig") as HTMLInputElement | null)?.focus();
}

// ---------- Startpagina (D54) ----------
function startScherm() {
  const tegels = tegelsVoor(sessie.rol);
  // Maar één bestemming (bijvoorbeeld een operator: alleen het invoerscherm): meteen daarheen.
  if (tegels.length === 1 && tegels[0].id === "invoer") {
    markeerPortalkeuze("invoer");
    return void location.assign(tegels[0].href);
  }
  const todo = h("section", { class: "blok start-taken", "aria-busy": "true" }, h("h2", {}, "Te doen"), h("p", { class: "sub" }, "Ophalen…"));
  void openTasks().then(({ tasks, complete, any }) => {
    if (!todo.isConnected) return;
    if (!any) { todo.closest(".start-layout")?.classList.add("tiles-only"); return todo.remove(); }
    todo.removeAttribute("aria-busy");
    // 156: ook zeggen als er niets te doen is; een lijst die niet compleet is, zegt dat er eerlijk bij.
    todo.replaceChildren(h("h2", {}, "Te doen"),
      tasks.length ? h("ul", { class: "taken" }, tasks.map((t) => h("li", {}, h("a", { href: t.href }, h("strong", { class: "getal" }, t.count), h("span", {}, t.text))))) : complete ? h("p", {}, "Er wacht nu niets op jou.") : "",
      complete ? "" : h("p", { class: "sub", role: "status" }, "Een deel van de lijst kon niet worden opgehaald. ", h("button", { class: "knop knop-klein", type: "button", onclick: startScherm }, "Opnieuw proberen")));
  });
  toon(
    h("div", { class: "kop" }, h("div", {}, h("h1", {}, `Welkom, ${sessie.naam}`))),
    tegels.length
      ? h("div", { class: "start-layout" }, todo, h("section", {}, h("h2", {}, "Kies waar je wilt werken"), h("ul", { class: "startpagina" }, tegels.map((t) =>
          h("li", {}, h("a", {
            class: `starttegel starttegel-${t.id}`, href: t.href, "data-portaal": t.id,
            // Kwaliteit neemt de inlog alleen mee als ze zelf voor het invoerscherm kiest (lab-pc, D58); zie invoer/src/sessie.ts.
            onclick: () => markeerPortalkeuze(t.id),
          }, h("strong", {}, t.naam), h("span", {}, t.uitleg)))))))
      // Windows-hertest 6.1, bevinding 36 en 155: een autorisatiebeheerder hoeft geen autorisatiebeheerder te bellen.
      : heeftRecht("authorization.request", "authorization.approve", "authorization.revoke")
        ? h("section", { class: "blok" }, h("h2", {}, "Rechten geef je niet in dit scherm"),
            h("p", {}, "Jij bepaalt mee wie wat mag in het MES. Dat werk zit bewust niet in de portalen: het gebeurt in een apart, afgeschermd programma dat IT voor je klaarzet. Een aanvraag en de goedkeuring komen altijd van twee verschillende personen."),
            h("p", {}, "Heb je dat programma nog niet, of werkt het niet? Vraag IT om toegang tot het rechtenbeheer. In de testversie op een laptop zit het niet."))
        : h("p", { class: "leeg" }, "Je account heeft nog geen rechten in het MES. Vraag de autorisatiebeheerder om rechten voor jouw werk."),
    h("p", { class: "sub start-help" }, h("a", { href: "#/hulp" }, "Hulp bij jouw werk"), ", ook om af te drukken."),
  );
}

// ---------- Hulp per rol (D59) ----------
/** De hulp die past bij wat iemand mag; de oude rol van een account zegt daar te weinig over (D209). */
function ownHelp(): HelpKey {
  const r = sessie.rol as HelpKey;
  // "analist" is ook de oude rol van MES-accounts die later een eigen soort werk kregen.
  if (r !== "analist" && HULP_ROLLEN.includes(r)) return r;
  if (heeftRecht("authorization.request", "authorization.approve", "authorization.revoke")) return "autorisatie";
  if (magMiddelenbeheer() || heeftProductRecht("resource.status.manage")) return "onderhoud";
  if (magReceptconcept() || heeftProductRecht("recipe.review.engineering", "recipe.release")) return "engineer";
  return HULP_ROLLEN.includes(r) ? r : "operator";
}
function hulpScherm(gekozen?: string) {
  const rol = gekozen && HULP_ROLLEN.includes(gekozen as HelpKey) ? gekozen as HelpKey : ownHelp();
  const keuze = h("select", { id: "hulp-rol", onchange: (e: Event) => { location.hash = `#/hulp/${(e.target as HTMLSelectElement).value}`; } },
    HULP_ROLLEN.map((r) => h("option", { value: r, selected: r === rol }, ((t) => t[0].toUpperCase() + t.slice(1))(hulpVoor(r).titel.replace(/^Hulp voor (de |het )?/, "")))));
  toon(hulpBlad(rol, VERSIE, h("div", { class: "hulp-keuze" },
    h("label", { class: "filter", for: "hulp-rol" }, "Hulp voor", keuze),
    h("button", { class: "knop", type: "button", onclick: () => window.print() }, "Afdrukken"))));
}

function volgtScherm(naam: string) {
  toon(h("div", { class: "kop" }, h("div", {}, h("h1", {}, `Portaal ${naam}`), h("p", { class: "sub" }, "Dit portaal wordt in een volgende stap gebouwd."))),
    h("p", { class: "leeg" }, "Tot die tijd: het lotpaspoort en de analyses staan in het portaal Kwaliteit; invoer en correcties in het invoerscherm."));
}


// D99: alleen actief stilstanddisplay; geen oude productie-/kwaliteitswandschermen.
async function beperktDisplay() {
  const hash = location.hash, token = sessie.token;
  const actueel = () => location.hash === hash && sessie.token === token;
  try {
    const rows = await haal<{ stap: string; stapnaam: string; oorzaaknaam: string; begin_op: string; minuten: number }[]>("/stilstand");
    if (!actueel()) return;
    toon(h("h1", {}, "Actieve stilstand"),
      rows.length ? h("ul", {}, rows.map(r => h("li", {}, [r.stap, r.stapnaam, r.oorzaaknaam, formatDurationMinutes(r.minuten)].join(" · "))))
        : h("p", {}, "Geen actieve stilstand."),
      h("button", { class: "knop", onclick: () => void route() }, "Vernieuwen"));
  } catch (e) {
    if (actueel()) toon(h("p", { class: "foutmelding" }, (e as Error).message));
  }
}

// ---------- Navigatie ----------
async function route() {
  nieuweRoute();
  const [, portaal = "", onderdeel = "", arg, arg2] = location.hash.split("/");
  if (!sessie.geldig()) {
    stopWandscherm();
    stopMeldingen();
    await tekenMenu("", "");
    return loginScherm();
  }
  const pageKey = `${portaal}/${onderdeel ?? ""}`;
  explainPage(pageKey, EXPLAIN[pageKey], (arg ? PAGE_ABOUT[`${pageKey}/*`] : undefined) ?? PAGE_ABOUT[pageKey]);
  stopWandscherm();
  stopMeldingen();
  const routeHash = location.hash;
  const routeToken = sessie.token;
  const actueel = () => location.hash === routeHash && sessie.token === routeToken;
  // Balk en menu blijven staan terwijl de bevoegdheden worden opgehaald; bij een andere persoon gaan ze eerst weg.
  if (!barKey.startsWith(`${sessie.token}|`)) { lastPortal = ""; document.getElementById("topbar")!.replaceChildren(h("span", { class: "merk" }, mesMerk())); barKey = ""; menuKey = ""; document.getElementById("menu")!.replaceChildren(); }
  toon(h("p", { class: "sub" }, "Bevoegdheden ophalen…"));
  try {
    if (!(await vernieuwRechten()) || !actueel()) return;
  } catch (e) {
    if (!actueel()) return;
    await tekenMenu("", "");
    toon(h("p", { class: "foutmelding", role: "alert" }, (e as Error).message),
      h("button", { class: "knop", onclick: () => void route() }, "Opnieuw proberen"));
    return;
  }
  if (!rechten()?.personal) {
    if (!magDisplay()) {
      await tekenMenu("", "");
      return toon(h("p", { class: "leeg" }, "Geen actuele displaybevoegdheid."));
    }
    if (portaal !== "wandscherm" || onderdeel) return void (location.hash = "#/wandscherm");
    await tekenMenu("wandscherm", "");
    return beperktDisplay();
  }
  if (portaal === "wandscherm") return void (location.hash = "#/");
  if (portaal === "etiketten" && magEtiketten()) {
    await tekenMenu("", "");
    return etikettenScherm(onderdeel, arg);
  }
  if (portaal === "meldingen" && heeftMeldingen()) {
    await tekenMenu("meldingen", "");
    return meldingenScherm(onderdeel === "alle");
  }
  // Nainvoeren na papier en lege formulieren (#75, D60): ploegleider en beheerder.
  if (portaal === "nainvoeren" && magNalevering()) {
    await tekenMenu("nainvoeren", "");
    return onderdeel === "formulier" ? formulieren(arg) : nalevering();
  }
  if (portaal === "wachtwoord") {
    await tekenMenu("", "");
    return wachtwoordScherm();
  }
  if (portaal === "hulp") {
    await tekenMenu("hulp", "");
    return hulpScherm(onderdeel);
  }
  if (!portaal || portaal === "start") {
    await tekenMenu("start", "");
    return startScherm();
  }
  const toegestaan = portalenVoor(sessie.rol);
  if (!toegestaan.length) return void (location.hash = "#/");
  const p = toegestaan.find((x) => x.id === portaal);
  if (!p) return void (location.hash = "#/");
  if (!p.klaar) { await tekenMenu(p.id, ""); return volgtScherm(p.naam); }
  const zichtbaar = zichtbareOnderdelen(p);
  const deel = onderdeel || zichtbaar[0]?.pad || "";
  const alias = p.id === "productie" && ["stap","batch","lot"].includes(deel) ? "overzicht"
    : p.id === "kwaliteit" && deel === "certificaat" ? "lotpaspoort"
    : p.id === "kwaliteit" && deel === "batch" ? "beoordelen"
    : p.id === "planning" && deel === "batch" ? "werkvrijgave" : deel;
  // De technische status staat sinds D209 bij de lijst van middelen.
  if (p.id === "maintenance" && deel === "status") return void location.replace("#/maintenance/middelkaart");
  // "Trend per veld" is vervangen door de regelkaart (D154); oude bladwijzers komen daar uit.
  if (p.id === "kwaliteit" && deel === "trend") return void location.replace(arg ? `#/kwaliteit/regelkaarten/${arg}` : "#/kwaliteit/regelkaarten");
  if (!zichtbaar.some(o => o.pad === alias)) return void (location.hash = "#/"+p.id);
  const a = arg ? decodeURIComponent(arg) : undefined;
  if (p.id === "maintenance") {
    await tekenMenu(p.id, deel);
    if (!actueel()) return;
    switch (deel) {
      case "middelkaart": return a ? equipmentCard(a) : equipmentList();
      case "middelen": return middelen(a);
      case "capaciteiten": return capaciteiten();
      case "werkstations": return werkstationkoppelingen();
      case "middelstilstand": return middelstilstand();
      default: return void (location.hash = "#/maintenance");
    }
  }
  if (p.id === "engineering") {
    await tekenMenu(p.id, deel);
    if (!actueel()) return;
    return engineering.scherm(deel, a);
  }
  if (p.id === "productie") {
    await tekenMenu(p.id, ["stap", "batch", "lot"].includes(deel) ? "overzicht" : deel);
    switch (deel) {
      case "overzicht": return productie.werkvoorraad();
      case "stap": return a ? productie.stap(a) : productie.werkvoorraad();
      case "doorlooptijden": return productie.doorlooptijden();
      case "week": return productie.perWeek();
      case "correcties": return productie.correcties();
      case "offline-invoer": return offlineInvoer();
      case "receptwijzigingen": return receptwijzigingen();
      case "uitvoering": return batchuitvoering(a);
      case "overdracht": return productie.overdracht(a);
      case "stilstand": return productie.stilstand();
      case "middelstilstand": if (actueel()) return middelstilstand(); return;
      case "batch": return a ? kwaliteit.batch(a) : productie.werkvoorraad();
      case "lot": return a ? kwaliteit.lotpaspoort(a) : productie.werkvoorraad();
      default: return void (location.hash = "#/productie");
    }
  }
  if (p.id === "planning") {
    const stuk = deel;
    await tekenMenu(p.id, stuk === "batch" ? "werkvrijgave" : stuk);
    const [, , , a1, a2] = location.hash.split("/").map(decodeURIComponent);
    switch (stuk) {
      case "week": return planning.week(a1, a2);
      case "dag": return planning.dag(a1, a2);
      case "overzicht": return planning.overzicht(a1);
      case "route": return planning.route(a1);
      case "producten": return planning.producten(a1);
      case "capaciteit": return planning.capaciteit(a1);
      case "werkvrijgave": return werkvrijgave();
      case "batch": return batchBezetting(a1);
      default: return void (location.hash = "#/planning");
    }
  }
  if (p.id === "beheer") {
    const stuk = deel;
    await tekenMenu(p.id, stuk);
    switch (stuk) {
      case "stappen": return beheer.stappen(a);
      // Accounts en Operators zijn samen Medewerkers (#87); oude bladwijzers komen daar uit.
      case "accounts": return beheer.accounts();
      case "scopemapping": if (actueel()) return scopemapping(); return;
      case "operators": return beheer.personeel();
      case "grondstoffen": return beheer.grondstoffen();
      case "ploegen": return beheer.ploegen();
      case "oorzaken": return beheer.oorzaken();
      case "pcs": return beheer.pcs();
      case "logboek": return beheer.logboek();
      case "startblokkades": return beheer.startBlocks();
      case "server": return beheer.server();
      default: return void (location.hash = "#/beheer");
    }
  }
  await tekenMenu(p.id, ["batch"].includes(deel) ? "beoordelen" : deel === "certificaat" ? "lotpaspoort" : deel);
  switch (deel) {
    case "overzicht": return kwaliteit.overzicht();
    case "beoordelen": return kwaliteit.beoordelen();
    case "lotpaspoort": return kwaliteit.lotpaspoort(a);
    case "grondstoffen": return kwaliteit.grondstoffen(a);
    case "regelkaarten": return kwaliteit.regelkaarten(a, "kwaliteit");
    case "certificaat": return certificaat(a ?? "", arg2);
    case "batch": return a ? kwaliteit.batch(a) : kwaliteit.beoordelen();
    case "afwijkingen": return kwaliteit.afwijkingen();
    case "herbewerkingen": return kwaliteit.herbewerkingen();
    case "wachttijden": return inspectionWaitTimes();
    case "specificaties": return specificaties(a);
    case "receptwijzigingen": return receptwijzigingen();
    default: location.hash = `#/${p.id}`;
  }
}

setKeepScroll();
volgExcelKnoppen(document.getElementById("scherm")!);
volgStappenlijsten(document.getElementById("scherm")!);
volgNummers(document.getElementById("scherm")!);
window.addEventListener("hashchange", () => void route());
// Bij afdrukken (lotpaspoort) alles uitklappen.
window.addEventListener("beforeprint", () => document.querySelectorAll("details").forEach((d) => (d.open = true)));
void route();
// Bij een besluit vernieuwt het scherm zelf; de teller in het menu ververst bij de volgende navigatie.
void PORTALEN;

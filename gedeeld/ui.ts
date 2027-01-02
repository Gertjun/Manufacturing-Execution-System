// Kleine hulpjes om schermen op te bouwen zonder framework.
// Tekst gaat altijd via textContent, nooit als HTML.

type Kind = Node | string | number | null | undefined | false;
type Attrs = Record<string, string | number | boolean | ((e: Event) => void) | undefined | null>;

export function h<K extends keyof HTMLElementTagNameMap>(tag: K, attrs: Attrs = {}, ...kinderen: (Kind | Kind[])[]) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith("on") && typeof v === "function") el.addEventListener(k.slice(2), metBezig(el, k.slice(2), v as (e: Event) => unknown));
    else if (k === "class") el.className = String(v);
    else if (v === true) el.setAttribute(k, "");
    else el.setAttribute(k, String(v));
  }
  for (const kind of kinderen.flat()) {
    if (kind === null || kind === undefined || kind === false) continue;
    el.append(kind instanceof Node ? kind : document.createTextNode(String(kind)));
  }
  return el;
}

/** Een getalveld in Nederlandse notatie (bevinding 125): het toont een komma en neemt komma of punt aan. `value` blijft de exacte tekst
 *  met een punt, zoals de server haar verwacht; lezen en vullen gaat dus gewoon via `value`.
 *  "1.500" kan duizendvijfhonderd of anderhalf zijn: dat weigert het veld, met uitleg. */
export function decimalField<T extends HTMLInputElement>(input: T, negative = true): T {
  const native = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!;
  const start = native.get!.call(input) as string;
  Object.defineProperty(input, "value", {
    configurable: true,
    get: () => (native.get!.call(input) as string).trim().replace(",", "."),
    set: (v: string) => native.set!.call(input, String(v).replace(".", ",")),
  });
  input.setAttribute("inputmode", "decimal");
  input.setAttribute("pattern", `(?![+\\-]?[1-9]\\d{0,2}(?:\\.\\d{3})+$)${negative ? "[+\\-]?" : ""}\\d+(?:[.,]\\d+)?`);
  input.setAttribute("value", start.replace(".", ","));
  input.dataset.decimal = "";
  return input;
}

/** Bevinding 131: een veld dat niet klopt, zegt dat bij het veld en in gewoon Nederlands, in welke taal de browser ook staat. */
const flagged = new Set<HTMLInputElement>();
const clearFlags = () => { for (const el of flagged) el.setCustomValidity(""); flagged.clear(); };
function invalidMessage(el: HTMLInputElement): string {
  const v = el.validity, typed = (el.value ?? "").trim(), number = el.dataset.decimal !== undefined || ["decimal", "numeric"].includes(el.inputMode) || el.type === "number";
  if (v.valueMissing) return el.tagName === "SELECT" || el.type === "radio" ? "Maak een keuze" : el.type === "checkbox" ? "Vink dit aan om verder te gaan" : /^(date|time|datetime-local)$/.test(el.type) ? "Kies een datum of tijd" : "Vul dit veld in";
  if (v.rangeUnderflow) return `Minimaal ${el.min}`;
  if (v.rangeOverflow) return `Hoogstens ${el.max}`;
  if (v.tooLong) return `Gebruik hoogstens ${el.maxLength} tekens`;
  if (v.tooShort) return `Gebruik minstens ${el.minLength} tekens`;
  if (number && /\.\d{3}$/.test(typed)) return "Gebruik geen punt voor duizendtallen: typ 1500, of 1,5 voor anderhalf";
  if (number) return "Vul een getal in, bijvoorbeeld 82,5";
  return el.title || "Dit klopt nog niet; kijk na wat je hebt ingevuld";
}
if (typeof document !== "undefined") {
  document.addEventListener("invalid", (e) => {
    const el = e.target as HTMLInputElement;
    if (el.validity.customError) return;
    const message = invalidMessage(el);
    el.setCustomValidity(message);
    flagged.add(el);
  }, true);
  for (const type of ["input", "change", "click"]) document.addEventListener(type, clearFlags, true);
  document.addEventListener("keydown", (e) => { if (e.key === "Enter") clearFlags(); }, true);
}

/** Herkenbare, native uitklapbediening; toetsenbord en toegankelijkheidsstatus blijven browsergestuurd. */
export function disclosure(label: string, ...content: (Kind | Kind[])[]): HTMLDetailsElement {
  return h("details", { class: "mes-disclosure" },
    h("summary", {}, h("span", { class: "mes-disclosure-label" }, label)),
    h("div", { class: "mes-disclosure-content" }, ...content));
}

/** Geeft een klik- of verzendfunctie een promise terug, dan is de knop "bezig" tot die klaar is. */
function metBezig(el: HTMLElement, soort: string, fn: (e: Event) => unknown): EventListener {
  if (soort !== "click" && soort !== "submit") return fn as EventListener;
  return (e: Event) => {
    const r = fn(e);
    if (!(r instanceof Promise)) return;
    reportFailure(r);
    const knop = soort === "click" ? el : ((e as SubmitEvent).submitter ?? el.querySelector("button[type=submit], button:not([type])"));
    if (knop instanceof HTMLButtonElement) bezigTijdens(knop, r);
  };
}

/** G-H1-B1-03 (D177): een actie die mislukt zonder eigen melding, is nooit stil. Alleen als een app dit instelt. */
let failureHandler: ((e: unknown) => void) | undefined;
export function setFailureHandler(fn: typeof failureHandler) { failureHandler = fn; }
function reportFailure(work: Promise<unknown>) { if (failureHandler) work.catch((e) => failureHandler?.(e)); }

/** Zet een knop op "bezig" zolang het werk loopt: niet nogmaals te klikken of te verzenden (geen dubbele invoer),
 *  na 0,4 s een lopende streep onderin (gedeeld/knoppen.css), en voor schermlezers aria-busy en aria-disabled.
 *  De knop wordt niet "disabled" gemaakt, zodat een scherm dat zelf bepaalt of een knop uit staat, niet in de war raakt. */
export function bezigTijdens<T>(knop: HTMLButtonElement, werk: Promise<T>): Promise<T> {
  if (knop.classList.contains("knop-bezig")) return werk;
  blokkeerBezig();
  knop.classList.add("knop-bezig");
  knop.setAttribute("aria-busy", "true");
  knop.setAttribute("aria-disabled", "true");
  const klaar = () => {
    knop.classList.remove("knop-bezig");
    knop.removeAttribute("aria-busy");
    knop.removeAttribute("aria-disabled");
  };
  werk.then(klaar, klaar);
  return werk;
}

/** Voor knoppen met addEventListener: knop.addEventListener("click", bezigBij(async () => { … })). */
export function bezigBij(fn: (e: Event) => unknown): EventListener {
  return (e: Event) => {
    const r = fn(e);
    if (r instanceof Promise) { reportFailure(r); if (e.currentTarget instanceof HTMLButtonElement) bezigTijdens(e.currentTarget, r); }
  };
}

// Eén keer: klikken op een bezige knop en verzenden met een bezige knop worden tegengehouden,
// nog vóór de eigen klikfunctie van het scherm (capture op document).
let geblokkeerd = false;
function blokkeerBezig() {
  if (geblokkeerd) return;
  geblokkeerd = true;
  document.addEventListener("click", (e) => {
    if ((e.target as Element | null)?.closest?.(".knop-bezig")) { e.preventDefault(); e.stopImmediatePropagation(); }
  }, true);
  document.addEventListener("submit", (e) => {
    const f = e.target as HTMLFormElement;
    if (f.querySelector?.(".knop-bezig")) { e.preventDefault(); e.stopImmediatePropagation(); }
  }, true);
}

// Elke navigatie krijgt een volgnummer. Een scherm dat nog aan het laden was
// toen er verder werd geklikt, mag het nieuwe scherm niet overschrijven.
let routeTeller = 0;
/** Tot het eerste tekenen na een navigatie: dan gaat de markering naar het nieuwe scherm. */
let freshRoute = true;
export function nieuweRoute() {
  routeTeller++;
  focusSpot = null;
  freshRoute = true;
}
/** Aan het begin van een scherm aanroepen; geeft een controle "ben ik nog actueel?". */
export function vastHouden(): () => boolean {
  const mijn = routeTeller;
  return () => mijn === routeTeller;
}

let afterShow: ((screen: HTMLElement) => void) | undefined;
/** Wordt aangeroepen nadat een scherm is getekend (uitleg van begrippen, bevinding 120). */
export function setAfterShow(fn: (screen: HTMLElement) => void) { afterShow = fn; }

/** Plek van de toetsenbordmarkering: welk onderdeel, in welke regel, en het hoeveelste als er meer gelijke zijn. */
interface FocusSpot { key: string; index: number }
let focusSpot: FocusSpot | null = null;
if (typeof document !== "undefined") document.addEventListener("pointerdown", () => { focusSpot = null; }, true);
const FOCUSABLE = "a[href],button,input,select,textarea,summary";
const spotKey = (el: Element) => [el.tagName, el.id, el.getAttribute("aria-label") ?? "", el.matches("input,select,textarea") ? el.getAttribute("name") ?? "" : (el.textContent ?? "").trim(),
  (el.closest("li,tr")?.textContent ?? "").trim().slice(0, 24)].join("|");
/** Alleen wie met het toetsenbord werkt houdt zijn plek (D202); voor muis en scanner verandert er niets. */
function currentSpot(): FocusSpot | null {
  const el = document.activeElement, screen = document.getElementById("scherm");
  if (!el || !screen?.contains(el) || !el.matches(FOCUSABLE) || !el.matches(":focus-visible")) return null;
  const key = spotKey(el);
  return { key, index: [...screen.querySelectorAll(FOCUSABLE)].filter((x) => spotKey(x) === key).indexOf(el) };
}
function returnToSpot(spot: FocusSpot): boolean {
  const same = [...document.querySelectorAll<HTMLElement>("#scherm :is(" + FOCUSABLE + ")")].filter((x) => spotKey(x) === spot.key);
  const el = same[spot.index] ?? same[0];
  if (!el) return false;
  el.focus({ preventScroll: true });
  return document.activeElement === el;
}

/**
 * Punt 82 (D209): na opslaan tekent een pagina zichzelf opnieuw; wie naar beneden was geschoven, blijft dan op die plek.
 * Alleen voor dezelfde pagina met dezelfde titel, en alleen als een app dit instelt (de portalen).
 */
let keepsScroll = false, scrollSpot: { title: string; top: number } | null = null;
export function setKeepScroll() {
  keepsScroll = true;
  for (const type of ["wheel", "touchstart", "keydown"]) document.addEventListener(type, () => { scrollSpot = null; }, { capture: true, passive: true });
}

export function toon(...inhoud: (Node | null | undefined | false)[]) {
  const scherm = document.getElementById("scherm")!;
  // Tekent hetzelfde scherm zich opnieuw, dan blijft de markering staan waar iemand met het toetsenbord was.
  focusSpot = currentSpot() ?? focusSpot;
  const top = window.scrollY, title = () => scherm.querySelector("h1")?.textContent ?? "";
  if (freshRoute) scrollSpot = null;
  else if (keepsScroll && top > 0 && !scrollSpot) scrollSpot = { title: title(), top };
  scherm.replaceChildren(...(inhoud.filter(Boolean) as Node[]));
  afterShow?.(scherm);
  // Wie met het toetsenbord in de vaste balk of het menu staat, blijft daar als alleen het scherm ververst (D203).
  const inBar = !freshRoute && !!document.activeElement?.closest(".topbar, #menu");
  freshRoute = false;
  if (inBar) return window.scrollTo(0, top);
  if (focusSpot && returnToSpot(focusSpot)) {
    focusSpot = null;
    window.scrollTo(0, top);
    return;
  }
  scherm.focus({ preventScroll: true });
  const spot = scrollSpot?.title === title() ? scrollSpot : null;
  window.scrollTo(0, spot?.top ?? 0);
  // Tijdens het laden is de pagina nog te kort; het volgende tekenen probeert het opnieuw.
  if (spot && window.scrollY >= spot.top) scrollSpot = null;
}

/** Opent een venster; na sluiten staat de markering weer op de knop, ook als het scherm intussen opnieuw is getekend. */
function openDialog(d: HTMLDialogElement) {
  const spot = currentSpot() ?? focusSpot;
  document.body.append(d);
  if (spot) d.addEventListener("close", () => {
    const at = document.activeElement;
    if (at && at !== document.body && at.id !== "scherm") return;
    // Is het scherm nog aan het laden, dan zet het volgende tekenen de markering terug.
    if (!returnToSpot(spot)) focusSpot = spot;
  });
  d.showModal();
}

let toastTimer: number | undefined;
/** Hoe lang een melding blijft staan (W12-UX01): bevestiging 5 s, informatie 10 s, fout 15 s. */
const TOAST_DURATION = { ok: 5000, info: 10000, fout: 15000 } as const;
/** Korte melding onderin, met een knop Sluiten. Blijft staan zolang de muis erop staat of een knop focus heeft.
 *  Met `ongedaan` komt er een knop "Ongedaan maken" bij. Alleen voor acties die je makkelijk terugdraait (D50). */
export function melding(tekst: string, soort: "ok" | "fout" | "info" = "info", ongedaan?: () => unknown) {
  let el = document.getElementById("melding");
  if (!el) {
    el = h("div", { id: "melding", role: "status", "aria-live": "polite" });
    document.body.append(el);
  }
  const m = el;
  m.className = `melding melding-${soort} zichtbaar met-actie`;
  m.replaceChildren(h("span", {}, tekst));
  const verberg = () => { clearTimeout(toastTimer); m.classList.remove("zichtbaar", "met-actie"); };
  const duur = Math.max(TOAST_DURATION[soort], ongedaan ? 6000 : 0);
  const start = () => { clearTimeout(toastTimer); toastTimer = window.setTimeout(verberg, duur); };
  const pause = () => clearTimeout(toastTimer);
  const knoppen: HTMLElement[] = [];
  if (ongedaan) knoppen.push(h("button", { class: "melding-knop", type: "button", onclick: () => { verberg(); return ongedaan(); } }, "Ongedaan maken"));
  knoppen.push(h("button", { class: "toast-close", type: "button", "aria-label": "Melding sluiten", title: "Sluiten", onclick: verberg }, "×"));
  for (const k of knoppen) { k.onfocus = pause; k.onblur = start; }
  m.onmouseenter = pause;
  m.onmouseleave = start;
  m.append(...knoppen);
  start();
}

/**
 * G-H1-B1-04 (D177): een scherm kan bij het openen van een venster vastleggen voor wie het is. Klopt dat bij bevestigen niet
 * meer, dan geldt het venster als "Terug" en krijgt de medewerker de melding. Zonder instelling (portaal) verandert er niets.
 */
let dialogGuard: (() => () => string | null) | undefined;
export function setDialogGuard(open: typeof dialogGuard) { dialogGuard = open; }
function confirmed(d: HTMLDialogElement, refusal: (() => string | null) | undefined): boolean {
  if (d.returnValue !== "ja") return false;
  const message = refusal?.() ?? null;
  if (message) melding(message, "fout");
  return !message;
}

/** Modaal venster; geeft true bij bevestigen. */
/** `safe` geeft de veilige keuze een eigen naam en de nadruk (bevinding 63). */
export function bevestig(titel: string, inhoud: Node | string, knop: string, gevaar = false, safe?: string): Promise<boolean> {
  const refusal = dialogGuard?.();
  return new Promise((ok) => {
    const d = h(
      "dialog",
      { class: "venster" },
      h("h2", {}, titel),
      typeof inhoud === "string" ? h("p", {}, inhoud) : inhoud,
      h(
        "div",
        { class: "knoppen" },
        h("button", { class: safe ? "knop knop-hoofd" : "knop knop-stil", onclick: () => d.close("nee") }, safe ?? "Terug"),
        h("button", { class: safe ? "knop" : gevaar ? "knop knop-gevaar" : "knop knop-hoofd", onclick: () => d.close("ja") }, knop),
      ),
    );
    d.addEventListener("close", () => {
      ok(confirmed(d, refusal));
      d.remove();
    });
    openDialog(d);
  });
}

/** Minder gebruikte handelingen van een regel achter één knop Meer (D203). Sluit met Escape, na een keuze of bij een klik ernaast. */
export function moreMenu(about: string, items: (Node | string | null | undefined | false)[]): HTMLElement | null {
  const shown = items.filter(Boolean) as Node[];
  if (!shown.length) return null;
  const menu = h("details", { class: "more-menu" }, h("summary", { class: "knop knop-klein", "aria-label": `Meer voor ${about}` }, "Meer"),
    h("div", { class: "more-menu-items", onclick: () => { menu.open = false; } }, shown)) as HTMLDetailsElement;
  const outside = (e: Event) => { if (!menu.isConnected || !menu.contains(e.target as Node)) menu.open = false; };
  // In een lijst die zelf schuift, komt het geopende menu in beeld.
  menu.addEventListener("toggle", () => { if (menu.open) menu.querySelector(".more-menu-items")!.scrollIntoView({ block: "nearest" }); });
  menu.addEventListener("toggle", () => menu.open ? document.addEventListener("pointerdown", outside) : document.removeEventListener("pointerdown", outside));
  menu.addEventListener("keydown", (e) => { if ((e as KeyboardEvent).key === "Escape" && menu.open) { menu.open = false; menu.querySelector("summary")!.focus(); } });
  return menu;
}

/**
 * Formulier in een venster dat pas sluit als het opslaan is gelukt (D209). Lukt het niet, dan staat de reden in het venster
 * en blijft staan wat er is ingevuld. Geeft true na opslaan.
 */
export interface FormField { label: string; input: HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement; hint?: string }
export function formDialog(title: string, fields: FormField[], button: string, save: () => Promise<unknown>, explain?: Node | string): Promise<boolean> {
  return new Promise((done) => {
    const error = h("p", { class: "foutmelding", role: "alert" });
    let saved = false;
    const submit = h("button", { class: "knop knop-hoofd", type: "submit" }, button);
    const form = h("form", { class: "vraag", onsubmit: async (e: Event) => {
      e.preventDefault();
      error.textContent = "";
      try { await save(); saved = true; d.close(); } catch (x) { error.textContent = (x as Error).message; }
    } }, explain ? h("p", { class: "sub wide" }, explain) : null, fields.map((f) => {
      f.input.setAttribute("aria-label", f.label);
      const box = f.input instanceof HTMLInputElement && f.input.type === "checkbox";
      return h("label", { class: box ? "check-label" : undefined }, box ? [f.input, h("span", {}, f.label)] : [h("span", {}, f.label), f.input], f.hint ? h("small", { class: "noot" }, f.hint) : null);
    }), error, h("div", { class: "knoppen" }, h("button", { class: "knop knop-stil", type: "button", onclick: () => d.close() }, "Terug"), submit)) as HTMLFormElement;
    const d = h("dialog", { class: "venster" }, h("h2", {}, title), form);
    d.addEventListener("close", () => { d.remove(); done(saved); });
    openDialog(d);
  });
}

/** Venster met invoervelden; geeft de ingevulde waarden terug, of null. */
export interface VraagVeld {
  naam: string;
  label: string;
  type?: string;
  /** Keuzelijst; waarde en tekst gelijk, of [waarde, tekst]. */
  opties?: (string | [string, string])[];
  /** Ingevulde beginwaarde. */
  waarde?: string;
  /** Mag leeg blijven. */
  optioneel?: boolean;
  /** Korte uitleg onder het veld. */
  hint?: string;
  /** Extra controle; geeft een foutmelding terug of null. */
  controle?: (waarde: string) => string | null;
  /** Hoogstens zoveel tekens (bij type "tekstvak": een vak van een paar regels). */
  maxLengte?: number;
}

export function vraag(titel: string, velden: VraagVeld[], knop: string, uitleg?: string) {
  const refusal = dialogGuard?.();
  return new Promise<Record<string, string> | null>((ok) => {
    const invoer: Record<string, HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement> = {};
    const vorm = h(
      "form",
      { method: "dialog", class: "vraag" },
      velden.map((v) => {
        const el = v.opties
          ? h("select", { id: `v-${v.naam}`, required: !v.optioneel },
              v.opties.map((o) => { const [w, t] = Array.isArray(o) ? o : [o, o]; return h("option", { value: w, selected: w === v.waarde }, t); }))
          : v.type === "tekstvak"
          ? h("textarea", { id: `v-${v.naam}`, rows: 4, required: !v.optioneel, maxlength: v.maxLengte })
          : h("input", { id: `v-${v.naam}`, type: v.type ?? "text", required: !v.optioneel, autocomplete: "off", inputmode: v.type === "getal" ? "decimal" : undefined });
        if (v.type === "getal") el.setAttribute("type", "text");
        if (v.maxLengte && el instanceof HTMLInputElement) el.maxLength = v.maxLengte;
        if (v.waarde !== undefined && !v.opties) (el as HTMLInputElement).value = v.waarde;
        invoer[v.naam] = el;
        return h("label", { for: `v-${v.naam}`, class: v.type === "tekstvak" ? "wide" : undefined }, h("span", {}, v.label, v.optioneel ? h("span", { class: "noot" }, " (mag leeg)") : null), el,
          v.hint ? h("small", { class: "noot" }, v.hint) : null);
      }),
    );
    if (uitleg) vorm.prepend(h("p", { class: "sub" }, uitleg));
    const d = h(
      "dialog",
      { class: velden.length > 5 ? "venster venster-lang" : "venster" }, // bevinding 115
      h("h2", {}, titel),
      vorm,
      h(
        "div",
        { class: "knoppen" },
        h("button", { class: "knop knop-stil", onclick: () => d.close("nee") }, velden.length > 5 ? "Annuleren" : "Terug"),
        h(
          "button",
          {
            class: "knop knop-hoofd",
            onclick: () => {
              for (const v of velden) {
                const el = invoer[v.naam] as HTMLInputElement;
                el.setCustomValidity("");
                if (v.type === "getal" && el.value.trim() !== "" && !/^-?\d+([.,]\d+)?$/.test(el.value.trim())) el.setCustomValidity("Vul een getal in, bijvoorbeeld 82,5");
                else if (v.controle && el.value.trim() !== "") el.setCustomValidity(v.controle(el.value.trim()) ?? "");
              }
              if ((vorm as HTMLFormElement).reportValidity()) d.close("ja");
            },
          },
          knop,
        ),
      ),
    );
    d.addEventListener("close", () => {
      ok(confirmed(d, refusal) ? Object.fromEntries(Object.entries(invoer).map(([k, el]) => [k, el.value.trim()])) : null);
      d.remove();
    });
    openDialog(d);
  });
}

export function tijd(iso: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  const vandaag = new Date().toDateString() === d.toDateString();
  return vandaag
    ? d.toLocaleTimeString("nl-NL", { hour: "2-digit", minute: "2-digit" })
    : d.toLocaleString("nl-NL", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
}

/** Datum en tijd voluit, voor dossiers en historie: "6 dec 2026, 14:05" (W07-UX09). */
export function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return "";
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? iso
    : d.toLocaleString("nl-NL", { day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" });
}

/** Begin en eind; op dezelfde dag staat de datum er één keer (bevinding 72). */
export function formatPeriod(start: string | null | undefined, end: string | null | undefined): string {
  if (!start || !end) return [formatDateTime(start), formatDateTime(end)].filter(Boolean).join(" – ");
  const a = new Date(start), b = new Date(end);
  if (a.toDateString() !== b.toDateString()) {
    const from = a.getFullYear() === b.getFullYear() ? a.toLocaleString("nl-NL", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }) : formatDateTime(start);
    return `${from} – ${formatDateTime(end)}`;
  }
  return `${formatDateTime(start)} – ${b.toLocaleTimeString("nl-NL", { hour: "2-digit", minute: "2-digit" })}`;
}

export function laden(tekst = "Laden…") {
  return h("p", { class: "laden" }, tekst);
}

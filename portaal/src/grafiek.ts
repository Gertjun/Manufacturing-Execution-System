// Twee grafieken, met de hand in SVG: afwijkingen per week (gestapelde staven)
// en de trend van één veld door de tijd. Kleur betekent status: oranje = buiten
// tolerantie, rood = buiten grens. Elke status heeft ook een eigen vorm en een
// legenda, zodat kleur nooit de enige drager is.
import { wordFor } from "../../gedeeld/notatie";
import { h } from "../../gedeeld/ui";
import { perAs, perTekst, type Per } from "./resolutie";

const NS = "http://www.w3.org/2000/svg";
type A = Record<string, string | number>;
function s<K extends keyof SVGElementTagNameMap>(tag: K, attrs: A = {}, ...kinderen: (SVGElement | string)[]) {
  const el = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs)) el.setAttribute(k, String(v));
  for (const k of kinderen) el.append(typeof k === "string" ? document.createTextNode(k) : k);
  return el;
}

export const KLEUR = { ok: "var(--reeks-1)", tol: "var(--status-waarschuwing)", grens: "var(--status-kritiek)" };

function tooltip() {
  const tip = h("div", { class: "tip", role: "tooltip" });
  tip.hidden = true;
  return {
    el: tip,
    toon(x: number, y: number, regels: (string | Node)[], kader: DOMRect) {
      tip.replaceChildren(...regels.map((r) => (typeof r === "string" ? h("div", {}, r) : r)));
      tip.hidden = false;
      const links = Math.min(x + 14, kader.width - tip.offsetWidth - 4);
      tip.style.left = `${Math.max(4, links)}px`;
      tip.style.top = `${Math.max(4, y - tip.offsetHeight - 10)}px`;
    },
    verberg() { tip.hidden = true; },
  };
}

/** Mooie asindeling: ongeveer n stappen, ronde getallen. */
function schaalStappen(min: number, max: number, n = 5): number[] {
  if (min === max) { min -= 1; max += 1; }
  const ruw = (max - min) / n;
  const macht = 10 ** Math.floor(Math.log10(ruw));
  const stap = [1, 2, 2.5, 5, 10].map((f) => f * macht).find((x) => x >= ruw)!;
  const uit: number[] = [];
  let v = Math.floor(min / stap) * stap;
  uit.push(Number(v.toFixed(10)));
  while (v < max - stap * 0.001) { v += stap; uit.push(Number(v.toFixed(10))); } // de bovenste streep ligt altijd boven het maximum
  return uit;
}

const getal = (n: number) => n.toLocaleString("nl-NL", { maximumFractionDigits: 2 });
const datumKort = (d: Date) => d.toLocaleDateString("nl-NL", { day: "numeric", month: "short" });

// ---------------------------------------------------------------------------
export interface Week { week: string; waarden: number; buiten_tolerantie: number; buiten_grens: number }

/** Gestapelde staven per week. Met `kies` is elke week te kiezen (klik, Enter of spatie), bijvoorbeeld voor de lijst eronder (#59). */
export function afwijkingenPerWeek(weken: Week[], kies?: (week: string) => void, per: Per = "week"): HTMLElement {
  const B = 760, H = 260, m = { l: 44, r: 12, t: 12, b: 34 };
  const bw = B - m.l - m.r, bh = H - m.t - m.b;
  const max = Math.max(1, ...weken.map((w) => w.buiten_tolerantie + w.buiten_grens));
  const ticks = schaalStappen(0, max, 4).filter((t) => Number.isInteger(t));
  const top = ticks[ticks.length - 1];
  const y = (v: number) => m.t + bh - (v / top) * bh;
  const kolom = bw / Math.max(1, weken.length);
  const breedte = Math.min(28, kolom * 0.6);

  // Met kies zijn de weken knoppen; een "img" zou die verbergen voor schermlezers.
  const svg = s("svg", { viewBox: `0 0 ${B} ${H}`, role: kies ? "group" : "img", "aria-label": `Afwijkingen per ${per}, gestapeld naar soort` });
  const elke = Math.ceil(weken.length / 14); // hooguit ongeveer 14 teksten onder de as
  svg.append(arcering());
  for (const t of ticks) {
    svg.append(s("line", { x1: m.l, x2: B - m.r, y1: y(t), y2: y(t), class: t === 0 ? "as" : "raster" }));
    svg.append(s("text", { x: m.l - 8, y: y(t) + 4, "text-anchor": "end", class: "as-tekst" }, String(t)));
  }
  const tip = tooltip();
  const doel = s("g");
  weken.forEach((w, i) => {
    const x = m.l + i * kolom + (kolom - breedte) / 2;
    const tol = w.buiten_tolerantie, gr = w.buiten_grens;
    // Grens onderaan (het ernstigste), tolerantie erboven; 2px ruimte tussen de delen.
    if (gr > 0) svg.append(s("path", { d: staafPad(x, y(gr), breedte, y(0) - y(gr), tol === 0), fill: "url(#arcering-kritiek)", stroke: "var(--grens)", "stroke-width": 1 }));
    if (tol > 0) {
      const onder = y(gr) - (gr > 0 ? 2 : 0);
      svg.append(s("path", { d: staafPad(x, y(gr + tol), breedte, onder - y(gr + tol), true), fill: "var(--mes-grafiek-tol)", stroke: "var(--tol)", "stroke-width": 1 }));
    }
    if (tol + gr > 0 && weken.length <= 40) svg.append(s("text", { x: x + breedte / 2, y: y(gr + tol) - 5, "text-anchor": "middle", class: "as-tekst" }, String(tol + gr)));
    if (i % elke === 0) svg.append(s("text", { x: x + breedte / 2, y: H - m.b + 18, "text-anchor": "middle", class: "as-tekst" }, perAs(w.week, per)));
    const kiesbaar = !!kies && tol + gr > 0;
    const vlak = s("rect", {
      x: m.l + i * kolom, y: m.t, width: kolom, height: bh, fill: "transparent", tabindex: 0,
      ...(kiesbaar ? { class: "kiesbaar", role: "button" } : {}),
      "aria-label": `${perTekst(w.week, per)}: ${tol} buiten tolerantie, ${gr} buiten grens${kiesbaar ? ". Kies voor de lijst" : ""}`,
    });
    if (kiesbaar) {
      const kiesDeze = () => {
        svg.querySelectorAll(".gekozen").forEach((x) => { x.classList.remove("gekozen"); x.removeAttribute("aria-pressed"); });
        vlak.classList.add("gekozen");
        vlak.setAttribute("aria-pressed", "true");
        kies!(w.week);
      };
      vlak.addEventListener("click", kiesDeze);
      vlak.addEventListener("keydown", (ev) => { if ((ev as KeyboardEvent).key === "Enter" || (ev as KeyboardEvent).key === " ") { ev.preventDefault(); kiesDeze(); } });
    }
    const toon = (ev: MouseEvent | FocusEvent) => {
      const kader = kaderEl.getBoundingClientRect();
      const px = ev instanceof MouseEvent ? ev.clientX - kader.left : ((x + breedte) / B) * kader.width;
      const py = ev instanceof MouseEvent ? ev.clientY - kader.top : (y(gr + tol) / H) * kader.height;
      tip.toon(px, py, [h("strong", {}, perTekst(w.week, per)), `${tol} buiten tolerantie`, `${gr} buiten grens`, `${w.waarden} ${wordFor(w.waarden, "meting", "metingen")}`], kader);
    };
    vlak.addEventListener("mousemove", toon);
    vlak.addEventListener("focus", toon);
    vlak.addEventListener("mouseleave", () => tip.verberg());
    vlak.addEventListener("blur", () => tip.verberg());
    doel.append(vlak);
  });
  svg.append(doel);
  const kaderEl = h("div", { class: "grafiek" },
    h("div", { class: "legenda" },
      h("span", {}, h("i", { class: "blokje reeks-tol", "aria-hidden": "true" }), "Buiten tolerantie"),
      h("span", {}, h("i", { class: "blokje arcering-kritiek", "aria-hidden": "true" }), "Buiten grens (gearceerd)")),
    svg as unknown as Node, tip.el);
  return kaderEl;
}

/** Arcering voor het ernstigste deel van een staaf (buiten grens, storing): rood met witte schuine strepen,
 *  zodat het ook zonder kleurenzien te onderscheiden is van oranje. Zelfde id in elke grafiek; inhoud is gelijk. */
function arcering() {
  const defs = s("defs");
  const p = s("pattern", { id: "arcering-kritiek", width: 6, height: 6, patternUnits: "userSpaceOnUse", patternTransform: "rotate(45)" });
  p.append(s("rect", { width: 6, height: 6, style: "fill: var(--mes-grafiek-grens)" }));
  p.append(s("rect", { width: 2, height: 6, style: "fill: var(--vlak)" }));
  defs.append(p);
  return defs;
}

/** Staaf met afgeronde bovenkant (4px), vlak op de basislijn. */
function staafPad(x: number, y: number, b: number, hoogte: number, rondBoven: boolean) {
  const r = rondBoven ? Math.min(4, hoogte, b / 2) : 0;
  return `M${x},${y + hoogte}V${y + r}Q${x},${y} ${x + r},${y}H${x + b - r}Q${x + b},${y} ${x + b},${y + r}V${y + hoogte}Z`;
}

/** Legenda: eerst de vormen van de punten, daarna eventueel de lijnen (klasse = lijnstijl). */
function legenda(items: [keyof typeof KLEUR, string][], lijnen: [string, string][] = []) {
  return h(
    "div",
    { class: "legenda" },
    items.map(([k, tekst]) => h("span", {}, vormIcoon(k), tekst)),
    lijnen.map(([kl, tekst]) => h("span", {}, h("i", { class: `leg-lijn ${kl}`, "aria-hidden": "true" }), tekst)),
  );
}

function vormIcoon(k: keyof typeof KLEUR) {
  const svg = s("svg", { viewBox: "0 0 12 12", width: 12, height: 12, "aria-hidden": "true" });
  svg.append(vorm(k, 6, 6, 5));
  return svg as unknown as Node;
}

/** Ok = rondje, buiten tolerantie = driehoek, buiten grens = ruit. */
function vorm(k: keyof typeof KLEUR, x: number, y: number, r: number) {
  if (k === "tol") return s("path", { d: `M${x},${y - r}L${x + r},${y + r * 0.8}L${x - r},${y + r * 0.8}Z`, fill: KLEUR.tol });
  if (k === "grens") return s("path", { d: `M${x},${y - r}L${x + r},${y}L${x},${y + r}L${x - r},${y}Z`, fill: KLEUR.grens });
  return s("circle", { cx: x, cy: y, r: r * 0.75, fill: KLEUR.ok });
}

// ---------------------------------------------------------------------------
// Productie: liggende gestapelde staven (wachten + bewerken per stap) en
// staande staven met één reeks (aantal per week).

export interface Deel { naam: string; waarde: number; klasse: string }

/** Eén liggende staaf per rij, opgebouwd uit delen (samen één geheel). */
export function liggendeStaven(rijen: { label: string; delen: Deel[]; tip: string[] }[], eenheid: (n: number) => string, legendaItems: { naam: string; klasse: string }[], vasteStappen?: number[], titel = "Doorlooptijd per stap"): HTMLElement {
  const rij = 26, B = 760;
  const max = Math.max(1, ...rijen.map((r) => r.delen.reduce((a, d) => a + d.waarde, 0)));
  // Bevinding 37/113: ruimte rechts voor het langste eindlabel ("11 d 10 u 54 min"), zodat een lange duur niet wordt afgekapt.
  const longestEndLabel = Math.max(0, ...rijen.map((r) => eenheid(r.delen.reduce((a, d) => a + Math.max(0, d.waarde), 0)).length));
  const m = { l: 150, r: Math.max(70, Math.ceil(longestEndLabel * 7 + 12)), t: 4, b: 26 };
  const H = m.t + rijen.length * rij + m.b;
  // Met vaste stappen (bv. 30 of 60 minuten) een as die voor tijd logisch leest.
  let ticks: number[];
  if (vasteStappen) {
    const stap = vasteStappen.find((x) => max / x <= 6) ?? vasteStappen[vasteStappen.length - 1];
    ticks = [];
    for (let v = 0; v < max + stap; v += stap) ticks.push(v);
  } else ticks = schaalStappen(0, max, 5);
  const top = ticks[ticks.length - 1];
  const X = (v: number) => m.l + (v / top) * (B - m.l - m.r);
  const svg = s("svg", { viewBox: `0 0 ${B} ${H}`, role: "img", "aria-label": titel });
  svg.append(arcering());
  for (const t of ticks) {
    svg.append(s("line", { x1: X(t), x2: X(t), y1: m.t, y2: H - m.b, class: t === 0 ? "as" : "raster" }));
    svg.append(s("text", { x: X(t), y: H - 8, "text-anchor": "middle", class: "as-tekst" }, eenheid(t)));
  }
  const tip = tooltip();
  rijen.forEach((r, i) => {
    const y = m.t + i * rij + 5, hoogte = rij - 10;
    svg.append(s("text", { x: m.l - 10, y: y + hoogte / 2 + 4, "text-anchor": "end", class: "as-tekst rij-label" }, r.label));
    let x = 0;
    r.delen.forEach((d, j) => {
      if (d.waarde <= 0) return;
      const laatste = j === r.delen.length - 1 || r.delen.slice(j + 1).every((z) => z.waarde <= 0);
      const x0 = X(x) + (x > 0 ? 2 : 0), x1 = X(x + d.waarde);
      const rr = laatste ? Math.min(4, (x1 - x0) / 2) : 0;
      svg.append(s("path", { class: d.klasse, d: `M${x0},${y}H${x1 - rr}Q${x1},${y} ${x1},${y + rr}V${y + hoogte - rr}Q${x1},${y + hoogte} ${x1 - rr},${y + hoogte}H${x0}Z` }));
      x += d.waarde;
    });
    svg.append(s("text", { x: X(x) + 6, y: y + hoogte / 2 + 4, class: "as-tekst" }, eenheid(x)));
    const vlak = s("rect", { x: 0, y: m.t + i * rij, width: B, height: rij, fill: "transparent", tabindex: 0, "aria-label": `${r.label}: ${r.tip.join(", ")}` });
    const toon = (ev: MouseEvent | FocusEvent) => {
      const kader = kaderEl.getBoundingClientRect();
      const px = ev instanceof MouseEvent ? ev.clientX - kader.left : (X(x) / B) * kader.width;
      const py = ev instanceof MouseEvent ? ev.clientY - kader.top : ((y + 20) / H) * kader.height;
      tip.toon(px, py, [h("strong", {}, r.label), ...r.tip], kader);
    };
    vlak.addEventListener("mousemove", toon);
    vlak.addEventListener("focus", toon);
    vlak.addEventListener("mouseleave", () => tip.verberg());
    vlak.addEventListener("blur", () => tip.verberg());
    svg.append(vlak);
  });
  const kaderEl = h("div", { class: "grafiek" },
    h("div", { class: "legenda" }, legendaItems.map((l) => h("span", {}, h("i", { class: `blokje ${l.klasse}`, "aria-hidden": "true" }), l.naam))),
    svg as unknown as Node, tip.el);
  return kaderEl;
}

/** Staande staven, één reeks (geen legenda nodig: de titel noemt de reeks). */
export function staven(punten: { week: string; waarde: number; tip: string[] }[], naam: string, per: Per = "week"): HTMLElement {
  const B = 760, H = 220, m = { l: 40, r: 12, t: 12, b: 30 };
  const bw = B - m.l - m.r, bh = H - m.t - m.b;
  const max = Math.max(1, ...punten.map((p) => p.waarde));
  const ticks = schaalStappen(0, max, 4).filter((t) => Number.isInteger(t));
  const top = ticks[ticks.length - 1];
  const Y = (v: number) => m.t + bh - (v / top) * bh;
  const kolom = bw / Math.max(1, punten.length), breedte = Math.min(28, kolom * 0.6);
  const svg = s("svg", { viewBox: `0 0 ${B} ${H}`, role: "img", "aria-label": naam });
  for (const t of ticks) {
    svg.append(s("line", { x1: m.l, x2: B - m.r, y1: Y(t), y2: Y(t), class: t === 0 ? "as" : "raster" }));
    svg.append(s("text", { x: m.l - 8, y: Y(t) + 4, "text-anchor": "end", class: "as-tekst" }, String(t)));
  }
  const tip = tooltip();
  punten.forEach((p, i) => {
    const x = m.l + i * kolom + (kolom - breedte) / 2;
    if (p.waarde > 0) svg.append(s("path", { class: "reeks-1", d: staafPad(x, Y(p.waarde), breedte, Y(0) - Y(p.waarde), true) }));
    if (i % Math.ceil(punten.length / 14) === 0) svg.append(s("text", { x: x + breedte / 2, y: H - 10, "text-anchor": "middle", class: "as-tekst" }, perAs(p.week, per)));
    const vlak = s("rect", { x: m.l + i * kolom, y: m.t, width: kolom, height: bh, fill: "transparent", tabindex: 0, "aria-label": p.tip.join(", ") });
    const toon = (ev: MouseEvent | FocusEvent) => {
      const kader = kaderEl.getBoundingClientRect();
      const px = ev instanceof MouseEvent ? ev.clientX - kader.left : ((x + breedte) / B) * kader.width;
      const py = ev instanceof MouseEvent ? ev.clientY - kader.top : (Y(p.waarde) / H) * kader.height;
      tip.toon(px, py, p.tip.map((t, j) => (j === 0 ? h("strong", {}, t) : t)), kader);
    };
    vlak.addEventListener("mousemove", toon);
    vlak.addEventListener("focus", toon);
    vlak.addEventListener("mouseleave", () => tip.verberg());
    vlak.addEventListener("blur", () => tip.verberg());
    svg.append(vlak);
  });
  const kaderEl = h("div", { class: "grafiek" }, svg as unknown as Node, tip.el);
  return kaderEl;
}

// ---------------------------------------------------------------------------
// Regelkaart (D203/D207): punten in volgorde, gemiddelde, regelgrenzen (3 sigma) op een grijs vlak en de vastgelegde grens.
// Eén teken per punt: stip, of ruit bij een signaal. Rood alleen als de meting buiten de grens ligt.
const GAP_DAYS = 7;
export interface RkPunt { tijd: string; nummer: string; waarde: number; signaal: number | null; gemeten?: number; setting?: number | null; markering?: string; limit_min?: number | null; limit_max?: number | null; registration_id?: string }
interface ChartOptions { title: string; unit: string; signed?: boolean; measuredOnly?: boolean; origin?: string | null }
interface Limits { min: number | null; max: number | null }
const LABEL_GAP = 19;
/** Labels rechts van de grafiek mogen nooit over elkaar staan: schuif ze uit elkaar, binnen de tekening. */
export function spreadLabels(ys: number[], gap: number, top: number, bottom: number): number[] {
  const order = ys.map((y, i) => ({ y, i })).sort((a, b) => a.y - b.y || a.i - b.i);
  for (let n = 1; n < order.length; n++) order[n].y = Math.max(order[n].y, order[n - 1].y + gap);
  for (let n = order.length - 1, max = bottom; n >= 0; n--) { order[n].y = Math.min(order[n].y, max); max = order[n].y - gap; }
  for (let n = 0, min = top; n < order.length; n++) { order[n].y = Math.max(order[n].y, min); min = order[n].y + gap; }
  const out: number[] = [];
  order.forEach((o) => { out[o.i] = o.y; });
  return out;
}

export function regelkaartGrafiek(punten: RkPunt[], k: { gemiddelde: number | null; sigma: number | null; bovengrens: number | null; ondergrens: number | null },
  recorded: Limits[] | undefined, o: ChartOptions): HTMLElement {
  const num = (n: number) => (o.signed && n > 0 ? "+" : "") + getal(n).replace(/^-/, "−");
  const isOut = (p: RkPunt) => p.markering === "buiten_grens", isTol = (p: RkPunt) => p.markering === "buiten_tolerantie";
  const same = (side: "min" | "max") => { const v = (recorded ?? []).map((r) => r[side]); return v.length > 0 && v.every((x) => x === v[0]) ? v[0] : undefined; };
  // Wisselt de grens vaak (verschillende producten door elkaar), dan maken losse streepjes de kaart onleesbaar.
  const changes = (side: "min" | "max") => (recorded ?? []).filter((r, i, all) => i > 0 && r[side] !== all[i - 1][side]).length;
  const manyLimits = Math.max(changes("min"), changes("max")) > 6;
  const limitsShown = manyLimits ? [] : recorded ?? [];
  const waarden = punten.map((p) => p.waarde);
  const extra = [k.bovengrens, k.ondergrens, ...limitsShown.flatMap((r) => [r.min, r.max])].filter((x): x is number => x !== null && Number.isFinite(x));
  // Een grens die heel ver weg ligt, zou de kaart plat maken.
  const near = k.sigma ? extra.filter((x) => Math.abs(x - (k.gemiddelde ?? 0)) < 8 * k.sigma!) : extra;
  const ticks = schaalStappen(Math.min(...waarden, ...near), Math.max(...waarden, ...near), 5);
  const y0 = ticks[0], y1 = ticks[ticks.length - 1];
  const inside = (v: number) => v >= y0 && v <= y1;
  const limitsOutside = limitsShown.some((r) => (r.min !== null && !inside(r.min)) || (r.max !== null && !inside(r.max)));
  const limitsDrawn = limitsShown.some((r) => (r.min !== null && inside(r.min)) || (r.max !== null && inside(r.max)));
  const lines: { v: number; cls: string; text: string; name: string }[] = [];
  const line = (v: number | null | undefined, cls: string, name: string) => { if (v !== null && v !== undefined && inside(v)) lines.push({ v, cls, name, text: `${name} ${num(v)}` }); };
  line(k.bovengrens, "rk-grens", "Regelgrens"); line(same("max") === undefined || manyLimits ? null : same("max"), "rk-spec", "Grens");
  line(k.gemiddelde, "rk-midden", "Gemiddeld"); line(same("min") === undefined || manyLimits ? null : same("min"), "rk-spec", "Grens"); line(k.ondergrens, "rk-grens", "Regelgrens");
  const gaps = punten.flatMap((p, i) => {
    const days = i ? Math.floor((Date.parse(p.tijd) - Date.parse(punten[i - 1].tijd)) / 86_400_000) : 0;
    return days >= GAP_DAYS ? [{ i, days }] : [];
  });
  const originIndex = o.origin ? punten.findIndex((p) => p.registration_id === o.origin) : -1;
  const tip = tooltip();
  const plot = h("div", { class: "chart-plot" });
  const values = h("p", { class: "sub chart-values" }, lines.map((l) => l.text).join(" · "));

  const draw = (B: number) => {
    const narrow = B < 560, H = narrow ? 320 : 430;
    const m = { l: 52, r: narrow ? 12 : 140, t: 14, b: 34 };
    const X = (i: number) => m.l + (punten.length < 2 ? 0.5 : i / (punten.length - 1)) * (B - m.l - m.r);
    const Y = (v: number) => m.t + (1 - (v - y0) / (y1 - y0)) * (H - m.t - m.b);
    const svg = s("svg", { viewBox: `0 0 ${B} ${H}`, role: "img", "aria-label": o.title, class: "regelkaart" });
    const left = m.l, right = B - m.r;
    if (k.bovengrens !== null && k.ondergrens !== null) {
      const top = Y(Math.min(k.bovengrens, y1)), bottom = Y(Math.max(k.ondergrens, y0));
      svg.append(s("rect", { x: left, width: right - left, y: top, height: Math.max(0, bottom - top), class: "rk-band" }));
    }
    for (const t of ticks) {
      svg.append(s("line", { x1: left, x2: right, y1: Y(t), y2: Y(t), class: "raster" }));
      svg.append(s("text", { x: left - 8, y: Y(t) + 4, "text-anchor": "end", class: "as-tekst" }, num(t)));
    }
    const labelY = spreadLabels(lines.map((l) => Y(l.v)), LABEL_GAP, m.t, H - m.b);
    lines.forEach((l, i) => {
      svg.append(s("line", { x1: left, x2: right, y1: Y(l.v), y2: Y(l.v), class: l.cls }));
      if (!narrow) svg.append(s("text", { x: right + 10, y: labelY[i] + 5, class: `rk-label ${l.cls}-label` }, l.text));
    });
    // D194: per meting de grens die toen is vastgelegd; gelijke grenzen achter elkaar vormen één lijn.
    for (const side of ["max", "min"] as const) {
      if (same(side) !== undefined) continue;
      for (let i = 0; i < limitsShown.length;) {
        let j = i; while (j + 1 < limitsShown.length && limitsShown[j + 1][side] === limitsShown[i][side]) j++;
        const v = limitsShown[i][side];
        if (v !== null && inside(v)) {
          const x1 = i ? (X(i - 1) + X(i)) / 2 : left, x2 = j < limitsShown.length - 1 ? (X(j) + X(j + 1)) / 2 : right;
          svg.append(s("line", { x1, x2, y1: Y(v), y2: Y(v), class: "rk-spec" }));
        }
        i = j + 1;
      }
    }
    const stapD = Math.max(1, Math.ceil(punten.length / (narrow ? 4 : 7)));
    let last = "";
    for (let i = 0; i < punten.length; i += stapD) {
      const text = datumKort(new Date(punten[i].tijd));
      if (text !== last) svg.append(s("text", { x: X(i), y: H - 10, "text-anchor": "middle", class: "as-tekst" }, text));
      last = text;
    }
    // De punten staan op volgorde, niet op schaal van tijd (103): een lange onderbreking krijgt daarom een eigen streep.
    for (const { i, days } of gaps) {
      const x = (X(i - 1) + X(i)) / 2, mark = s("line", { x1: x, x2: x, y1: m.t, y2: H - m.b, class: "rk-gap" });
      mark.append(s("title", {}, `${days} dagen zonder meting`));
      svg.append(mark);
    }
    if (punten.length > 1) svg.append(s("path", { d: punten.map((p, i) => `${i ? "L" : "M"}${X(i).toFixed(1)},${Y(p.waarde).toFixed(1)}`).join(""), class: "rk-lijn" }));
    const points: SVGElement[] = [];
    punten.forEach((p, i) => {
      const x = X(i), y = Y(p.waarde), state = isOut(p) ? " rk-out" : isTol(p) ? " rk-tol" : "";
      if (i === originIndex) svg.append(s("circle", { cx: x, cy: y, r: 14, class: "rk-origin" }));
      svg.append(p.signaal ? s("path", { d: `M${x},${y - 7}L${x + 7},${y}L${x},${y + 7}L${x - 7},${y}Z`, class: "rk-signaal" + state })
        : s("circle", { cx: x, cy: y, r: 4.5, class: "rk-punt" + state }));
      const text: (string | Node)[] = [h("strong", {}, p.nummer), new Date(p.tijd).toLocaleString("nl-NL", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }),
        o.signed && typeof p.gemeten === "number" ? `Gemeten ${getal(p.gemeten)}${o.unit} (${num(p.waarde)})` : `Gemeten ${num(p.waarde)}${o.unit}`, ...limitTip(recorded?.[i], num, o.unit),
        isOut(p) ? "Buiten de grens" : isTol(p) ? "Buiten de tolerantie" : p.markering === "ok" ? "Binnen de grens" : "Beoordeling onbekend",
        ...(p.signaal ? [h("strong", { class: "tip-signaal" }, `Signaal: regel ${p.signaal}`)] : [])];
      // Eén stop met Tab voor de hele kaart; de pijltjes lopen langs de metingen (D202).
      const raak = s("circle", { cx: x, cy: y, r: 12, class: "raakvlak", role: "img", tabindex: i === punten.length - 1 ? 0 : -1,
        "aria-label": text.map((l) => (typeof l === "string" ? l : l.textContent)).join(", ") });
      const showTip = (e: MouseEvent | FocusEvent) => {
        const kader = houder.getBoundingClientRect(), own = raak.getBoundingClientRect();
        const [px, py] = e instanceof MouseEvent ? [e.clientX, e.clientY] : [own.right, own.top];
        tip.toon(px - kader.left, py - kader.top, text, kader);
      };
      raak.addEventListener("mouseenter", showTip);
      raak.addEventListener("focus", showTip);
      raak.addEventListener("mouseleave", () => tip.verberg());
      raak.addEventListener("blur", () => tip.verberg());
      raak.addEventListener("keydown", (e) => {
        const key = (e as KeyboardEvent).key, to = key === "ArrowLeft" ? i - 1 : key === "ArrowRight" ? i + 1 : key === "Home" ? 0 : key === "End" ? punten.length - 1 : null;
        if (to === null || !points[to]) return;
        e.preventDefault();
        raak.setAttribute("tabindex", "-1"); points[to].setAttribute("tabindex", "0"); points[to].focus();
      });
      points.push(raak);
      svg.append(raak);
    });
    plot.replaceChildren(svg);
    values.hidden = !narrow;
  };

  const mark = (d: "dot" | "diamond", state = "") => {
    const icon = s("svg", { viewBox: "0 0 14 14", "aria-hidden": "true" });
    icon.append(d === "dot" ? s("circle", { cx: 7, cy: 7, r: 4.5, class: "rk-punt" + state }) : s("path", { d: "M7,0L14,7L7,14L0,7Z", class: "rk-signaal" + state }));
    return icon as unknown as Node;
  };
  const has = (test: (p: RkPunt) => boolean) => punten.some(test);
  const key = (show: boolean, icon: Node, text: string) => show ? h("span", {}, icon, text) : null;
  const dash = (cls: string) => h("span", { class: cls, "aria-hidden": "true" });
  const origin = originIndex >= 0 ? punten[originIndex] : null;
  const houder = h("div", { class: "grafiek" }, plot, tip.el, values,
    h("div", { class: "legenda chart-legend regelkaart" },
      key(true, mark("dot"), punten.some((p) => p.markering && p.markering !== "ok") || limitsDrawn ? "Binnen de grens" : "Meting"),
      key(has((p) => isOut(p) && !p.signaal), mark("dot", " rk-out"), "Buiten de grens"),
      key(has((p) => isTol(p) && !p.signaal), mark("dot", " rk-tol"), "Buiten de tolerantie"),
      key(has((p) => !!p.signaal && !isOut(p)), mark("diamond"), "Signaal: het proces verandert"),
      key(has((p) => !!p.signaal && isOut(p)), mark("diamond", " rk-out"), "Buiten de grens én een signaal"),
      key(gaps.length > 0, dash("rk-leg-gap"), `${GAP_DAYS} dagen of langer geen meting`)),
    h("p", { class: "sub" }, [
      origin ? `De blauwe cirkel is de meting waar je vandaan kwam: ${origin.nummer}.` : null,
      k.bovengrens !== null && k.ondergrens !== null ? "Grijs vlak: normale spreiding van dit proces." : null,
      manyLimits ? "De grens verschilt per meting en staat daarom niet op de kaart." : null,
      limitsOutside ? "Een grens ligt zo ver van de metingen dat hij buiten de kaart valt." : null,
      "De punten staan op volgorde van meten.",
    ].filter(Boolean).join(" ")));
  let width = 0;
  const fit = () => { const w = Math.round(plot.clientWidth); if (w > 0 && Math.abs(w - width) > 2) { width = w; draw(w); } };
  draw(900);
  // De kaart gebruikt de hele breedte; letters en tekens blijven daarbij even groot (127, 147).
  if (typeof ResizeObserver !== "undefined") new ResizeObserver(fit).observe(plot);
  return houder;
}
function limitTip(r: Limits | undefined, num: (n: number) => string, unit: string): string[] {
  if (!r || (r.min === null && r.max === null)) return [];
  return ["Grens: " + (r.min !== null && r.max !== null ? `${num(r.min)} tot ${num(r.max)}` : r.min !== null ? `minimaal ${num(r.min)}` : `maximaal ${num(r.max!)}`) + unit];
}

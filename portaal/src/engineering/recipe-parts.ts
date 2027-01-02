// De onderdelen van één receptrevisie: links de lijst, rechts het gekozen onderdeel (D208, punten 65 en 66).
import { h } from "../../../gedeeld/ui";

export interface PartState { key: string; title: string; text: string; warnings: string[] }
export interface RecipeParts {
  nav: HTMLElement;
  /** Eén onderdeel; alleen het gekozen onderdeel is zichtbaar. */
  view(key: string, title: string, ...content: (Node | null)[]): HTMLElement;
  report(states: PartState[]): void;
  select(key: string, focus?: boolean): void;
  reset(): void;
  afterLoad(fn: () => void): void;
}
const ORDER = ["procedure", "formule", "parameters", "instructies", "middelen", "lot", "keuzes", "specificaties", "schaling", "moc"];
/** Het laatst gekozen onderdeel per revisie; blijft staan na opslaan. */
const chosen = new Map<string, string>();

export function recipeParts(versionId: string): RecipeParts {
  const nav = h("nav", { class: "recipe-nav", "aria-label": "Onderdelen van het recept" });
  const states = new Map<string, PartState>(), fresh = new Set<string>();
  let views = new Map<string, HTMLElement>(), pending: (() => void) | null = null;
  const selected = () => chosen.get(versionId) ?? "procedure";
  function draw() {
    nav.replaceChildren(...ORDER.map((key) => states.get(key)).filter((x): x is PartState => !!x).map((x) =>
      h("button", { type: "button", "data-part": x.key, "aria-current": x.key === selected() ? "true" : undefined, onclick: () => parts.select(x.key, true) },
        h("strong", {}, x.title), h("span", {}, x.text),
        x.warnings.length ? h("span", { class: "part-warning" }, `⚠ ${x.warnings.join("; ")}`) : null)));
  }
  const parts: RecipeParts = {
    nav,
    view(key, title, ...content) {
      const heading = h("h2", { tabindex: -1 }, title);
      const el = h("section", { class: "recipe-section", "data-part-view": key, hidden: key !== selected() }, heading, ...content.filter((x): x is Node => !!x));
      views.set(key, el);
      return el;
    },
    report(next) {
      next.forEach((x) => { states.set(x.key, x); fresh.add(x.key); }); draw();
      if (pending && ORDER.every((key) => fresh.has(key))) { const fn = pending; pending = null; requestAnimationFrame(fn); }
    },
    select(key, focus = false) {
      chosen.set(versionId, key);
      views.forEach((el, k) => { el.hidden = k !== key; });
      draw();
      nav.querySelector<HTMLElement>(`[data-part="${key}"]`)?.focus({ preventScroll: true });
      if (focus && nav.getBoundingClientRect().bottom < 0) window.scrollTo({ top: 0 });
    },
    reset() { views = new Map(); fresh.clear(); },
    afterLoad(fn) { pending = fn; },
  };
  return parts;
}

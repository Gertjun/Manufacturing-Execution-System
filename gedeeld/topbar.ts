// De vaste balk bovenaan (D203): in elk portaal en op het invoerscherm dezelfde onderdelen, in dezelfde volgorde.
import { h } from "./ui";
import { mesGebruiker, mesVersie } from "./mes-identiteit";

const SVG = "http://www.w3.org/2000/svg";
function bell(): SVGElement {
  const svg = document.createElementNS(SVG, "svg");
  for (const [k, v] of Object.entries({ class: "bar-icon", viewBox: "0 0 24 24", width: "20", height: "20", "aria-hidden": "true" })) svg.setAttribute(k, v);
  const path = document.createElementNS(SVG, "path");
  path.setAttribute("d", "M12 3a6 6 0 0 0-6 6v4.5L4.5 17h15L18 13.5V9a6 6 0 0 0-6-6ZM10 20h4M12 1.5V3");
  svg.append(path);
  return svg;
}

/** Meldingen: bel, woord en het aantal ongelezen. Op een telefoon valt het woord weg voor het oog, niet voor een schermlezer. */
export function messagesLink(counter: Node | null, current: boolean) {
  return h("a", { class: "bar-link bar-messages", href: "#/meldingen", "aria-current": current ? "page" : undefined },
    bell(), h("span", { class: "bar-word" }, "Meldingen"), counter);
}

/** De naam opent een klein menu met wat bij het eigen account hoort; de versie staat onderaan. */
export function accountMenu(name: string, className: string, items: Node[]) {
  const panel = h("div", { class: "account-panel", id: "account-panel", hidden: true }, ...items, mesVersie());
  const button = h("button", { type: "button", class: "bar-link account-button", "aria-expanded": "false", "aria-controls": "account-panel" }, mesGebruiker(name, className));
  const box = h("div", { class: "account" }, button, panel);
  const open = (yes: boolean) => { panel.hidden = !yes; button.setAttribute("aria-expanded", String(yes)); };
  button.onclick = () => open(!!panel.hidden);
  panel.addEventListener("click", (e) => { if ((e.target as Element).closest("a, button")) open(false); });
  box.addEventListener("keydown", (e) => { if (e.key === "Escape" && !panel.hidden) { open(false); button.focus(); } });
  // Ook dicht als iemand met Tab verdergaat of ernaast klikt.
  box.addEventListener("focusout", (e) => { if (e.relatedTarget && !box.contains(e.relatedTarget as Node)) open(false); });
  return box;
}
if (typeof document !== "undefined") document.addEventListener("click", (e) => {
  for (const box of document.querySelectorAll<HTMLElement>(".account")) {
    if (box.contains(e.target as Node)) continue;
    box.querySelector<HTMLElement>(".account-panel")!.hidden = true;
    box.querySelector(".account-button")!.setAttribute("aria-expanded", "false");
  }
});

/** Werkt de balk bij zonder te vervangen wat gelijk bleef: een open menu en de toetsenbordmarkering blijven staan. */
export function updateBar(bar: HTMLElement, parts: (Node | null)[]) {
  const next = parts.filter((p): p is Node => p !== null);
  next.forEach((node, i) => {
    const old = bar.childNodes[i];
    if (!old) bar.append(node);
    else if (old !== node && !old.isEqualNode(node)) old.replaceWith(node);
  });
  while (bar.childNodes.length > next.length) bar.lastChild!.remove();
}

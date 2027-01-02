// Een lange lijst schuift in haar eigen vak, zodat titel, knoppen en kolomkoppen in beeld blijven (schermregel "Eén scherm", D203/D209).
// Het vak vult wat er onder de kop nog over is. Op een telefoon en op papier geldt de grens niet (stijl.css).
import { h } from "../../gedeeld/ui";

const lists = new Set<HTMLElement>();
/** Punt 82: na opslaan staat de lijst weer waar je was. Per pagina, zolang het portaal open is. */
const positions = new Map<string, number>();
const MIN_HEIGHT = 320;
function fit(list: HTMLElement) {
  if (!list.isConnected) return void lists.delete(list);
  const box = list.querySelector<HTMLElement>(".tabel-kader");
  if (!box) return;
  // Eerst zonder grens meten: wat de pagina naast de lijst nodig heeft, gaat van de schermhoogte af.
  list.style.setProperty("--list-height", "none");
  const page = document.documentElement.scrollHeight, height = box.offsetHeight;
  if (page > window.innerHeight) list.style.setProperty("--list-height", `${Math.max(MIN_HEIGHT, window.innerHeight - (page - height))}px`);
}
window.addEventListener("resize", () => lists.forEach(fit));

export function longList(content: Node): HTMLElement {
  const list = h("div", { class: "long-list" }, content);
  lists.add(list);
  const page = location.hash;
  requestAnimationFrame(() => {
    fit(list);
    const box = list.querySelector<HTMLElement>(".tabel-kader");
    if (!box) return;
    box.scrollTop = positions.get(page) ?? 0;
    box.addEventListener("scroll", () => { if (list.isConnected) positions.set(page, box.scrollTop); }, { passive: true });
  });
  return list;
}

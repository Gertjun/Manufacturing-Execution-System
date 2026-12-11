// H6-082: current lot members, read only through the existing all-member-scoped endpoint.
import { stuur } from "../api";
import { sessie } from "../sessie";
import { disclosure, h } from "../ui";

export function lotComposition(lotNumber: string): HTMLDetailsElement {
  const panel = h("div", { "aria-live": "polite" });
  const details = disclosure("Lotsamenstelling", panel);
  details.classList.add("lot-composition");
  const token = sessie.token;
  const route = location.hash;
  let generation = 0;
  details.addEventListener("toggle", () => {
    const request = ++generation;
    panel.replaceChildren();
    if (!details.open || !token || token !== sessie.token || route !== location.hash) return;
    panel.append(h("p", { class: "sub" }, "Samenstelling ophalen…"));
    const current = () => generation === request && details.open && details.isConnected &&
      token === sessie.token && route === location.hash;
    void (async () => {
      try {
        // Deliberately no haal() fallback, offline storage or queued action.
        const data = await stuur<{ lotnummer: string; batches: string[] }>("GET", `/lots/${encodeURIComponent(lotNumber)}`);
        if (!current()) return;
        if (!data || data.lotnummer !== lotNumber || !Array.isArray(data.batches) ||
          data.batches.some(n => typeof n !== "string" || !n.trim()) ||
          new Set(data.batches).size !== data.batches.length) throw new Error("Onbewezen samenstelling");
        panel.replaceChildren(
          h("p", { class: "sub" }, "Actuele samenstelling volgens de server; geen historisch vormingsbewijs."),
          data.batches.length
            ? h("ul", {}, data.batches.map(n => h("li", {}, n)))
            : h("p", { class: "sub" }, "Geen batchleden in de beschikbare gegevens."));
      } catch {
        if (current()) panel.replaceChildren(h("p", { class: "sub" },
          "Samenstelling niet beschikbaar. Maak verbinding of controleer je leesbevoegdheid; sluit en open opnieuw om te verversen."));
      }
    })();
  });
  return details;
}

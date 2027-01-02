// H6-082: current lot members, read only through the existing all-member-scoped endpoint.
import { genealogyPanel } from "../../../gedeeld/genealogy";
import { rechten } from "../rechten";
import { stuur } from "../api";
import { sessie } from "../sessie";
import { disclosure, h } from "../ui";

export function lotComposition(lotNumber: string): HTMLDetailsElement {
  const panel = h("div", { "aria-live": "polite" });
  const details = disclosure("Lotsamenstelling", panel);
  details.classList.add("lot-composition");
  details.addEventListener("toggle", () => {
    panel.replaceChildren();
    if (!details.open || !sessie.token) return;
    panel.append(genealogyPanel({
      number: lotNumber, token: () => sessie.token, scope: rechten,
      active: () => details.open,
      fetch: signal => stuur("GET", `/lots/${encodeURIComponent(lotNumber)}/genealogy`, undefined, undefined, signal),
    }));
  });
  return details;
}

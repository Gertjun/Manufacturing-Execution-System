// Meldingen: wat iemand in deze rol moet weten (waarde buiten de grens, beoordeling, keurresultaat, afwijkend lot).
// De teller in de vaste balk ververst elke minuut; een nieuwe melding verschijnt ook even onderin beeld.
import { h, laden, melding as toast, toon, vastHouden } from "../../gedeeld/ui";
import { haal, sessie, stuur, magMeldingen } from "./basis";
import { afgekapt, fout, kop } from "./kwaliteit/schermen";

export interface Melding {
  id: string; soort: string; ernst: "info" | "let_op" | "kritiek"; tekst: string;
  batchnummer: string | null; lotnummer: string | null; hal: string | null; aangemaakt_op: string; gelezen: boolean;
}
interface Antwoord { ongelezen: number; meldingen: Melding[] }

export const heeftMeldingen = magMeldingen;

const ERNST: Record<Melding["ernst"], { teken: string; tekst: string }> = {
  kritiek: { teken: "!", tekst: "Belangrijk" },
  let_op: { teken: "!", tekst: "Let op" },
  info: { teken: "i", tekst: "Ter info" },
};

let teller: HTMLElement | null = null;
let gezien = new Set<string>();
let timer: number | undefined;
let eersteKeer = true;

/** Teller voor in de vaste balk; refreshMessages vult hem en herhaalt dat elke minuut. */
export function messageCounter(): HTMLElement {
  return teller = h("span", { class: "teller", "aria-label": "ongelezen meldingen" });
}

export async function refreshMessages() {
  clearTimeout(timer);
  if (!heeftMeldingen() || !sessie.geldig()) return;
  const token = sessie.token;
  try {
    const r = await haal<Antwoord>("/meldingen?ongelezen=true&limiet=20");
    if (sessie.token !== token || !heeftMeldingen()) return;
    if (teller) teller.textContent = r.ongelezen ? String(r.ongelezen) : "";
    const nieuw = r.meldingen.filter((m) => !gezien.has(m.id));
    if (!eersteKeer && nieuw.length) toast(nieuw.length === 1 ? `Nieuwe melding: ${nieuw[0].tekst}` : `${nieuw.length} nieuwe meldingen`, nieuw.some((m) => m.ernst === "kritiek") ? "fout" : "info");
    r.meldingen.forEach((m) => gezien.add(m.id));
    eersteKeer = false;
  } catch { /* volgende keer opnieuw */ }
  timer = window.setTimeout(refreshMessages, 60_000);
}

export function stopMeldingen() {
  clearTimeout(timer);
  gezien = new Set();
  eersteKeer = true;
}

function link(m: Melding): string | null {
  // 79: een stilstand heeft geen batch of lot; de lijst met stilstanden toont haar.
  if (m.soort === "storing") return "#/productie/stilstand";
  if (m.soort === "recept_afgewezen") return "#/engineering/recepten";
  if (m.soort === "vervroegd") return "#/planning/werkvrijgave";
  // D204: werk voor Kwaliteit opent de lijst waar het te doen staat.
  if (["keuring", "keuring_klaar", "meting_te_laat", "wacht_kwaliteit"].includes(m.soort)) return "#/kwaliteit/beoordelen";
  if (m.lotnummer) return `#/kwaliteit/lotpaspoort/${m.lotnummer}`;
  if (m.batchnummer) return `#/kwaliteit/batch/${m.batchnummer}`;
  return null;
}

export async function meldingenScherm(alle = false) {
  const actueel = vastHouden();
  toon(kop("Meldingen"), laden());
  let r: Antwoord;
  try { r = await haal<Antwoord>(`/meldingen?limiet=200${alle ? "" : "&ongelezen=true"}`); } catch (e) { return fout(e); }
  if (!actueel()) return;
  if (teller) teller.textContent = r.ongelezen ? String(r.ongelezen) : "";
  const opnieuw = () => meldingenScherm(alle);
  const gelezen = async (group: Melding[]) => {
    try { for (const m of group.filter((x) => !x.gelezen)) await stuur("POST", `/meldingen/${m.id}/gelezen`); opnieuw(); } catch (e) { toast((e as Error).message, "fout"); }
  };
  const tijd = (iso: string) => new Date(iso).toLocaleString("nl-NL", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
  // 78: meldingen van dezelfde soort over dezelfde batch of hetzelfde lot staan samen op één regel, met de nieuwste voorop.
  const groups = new Map<string, Melding[]>();
  for (const m of r.meldingen) {
    const about = m.batchnummer ?? m.lotnummer, key = about ? `${m.soort} ${about}` : m.id;
    groups.set(key, [...(groups.get(key) ?? []), m]);
  }
  toon(
    kop("Meldingen", "Alleen wat voor jou van belang is. Een melding over open werk verdwijnt vanzelf als het werk is gedaan.",
      h("div", { class: "knoppen-klein" },
        h("a", { class: `knop ${alle ? "knop-stil" : "knop-chosen"}`, href: "#/meldingen", "aria-current": alle ? undefined : "page" }, `Ongelezen (${r.ongelezen})`),
        h("a", { class: `knop ${alle ? "knop-chosen" : "knop-stil"}`, href: "#/meldingen/alle", "aria-current": alle ? "page" : undefined }, "Alle"),
        r.ongelezen ? h("button", { class: "knop knop-stil", type: "button", onclick: async () => {
          try { const x = await stuur<{ gelezen: number }>("POST", "/meldingen/alles-gelezen"); toast(`${x.gelezen} gelezen`, "ok"); opnieuw(); } catch (e) { toast((e as Error).message, "fout"); }
        } }, "Alles gelezen") : null)),
    afgekapt(r.meldingen.length, 200, "meldingen", alle ? "Bekijk de ongelezen meldingen apart." : "Zet meldingen die je gezien hebt op gelezen."),
    r.meldingen.length
      ? h("ul", { class: "meldingen" }, [...groups.values()].map((group) => {
          const m = group[0], l = link(m), read = group.every((x) => x.gelezen);
          return h("li", { class: `melding-rij ernst-${m.ernst}${read ? " gelezen" : ""}` },
            h("span", { class: "melding-teken", "aria-hidden": "true" }, ERNST[m.ernst].teken),
            h("div", {},
              h("p", { class: "melding-tekst" }, h("span", { class: "melding-ernst" }, `${ERNST[m.ernst].tekst}: `), m.tekst),
              h("p", { class: "sub" }, tijd(m.aangemaakt_op), m.hal ? `, ${m.hal}` : ""),
              group.slice(1).map((x) => h("p", { class: "sub" }, `Eerder, ${tijd(x.aangemaakt_op)}: ${x.tekst}`))),
            h("div", { class: "knoppen-klein" },
              l ? h("a", { class: "knop knop-klein", href: l, onclick: () => { for (const x of group) if (!x.gelezen) void stuur("POST", `/meldingen/${x.id}/gelezen`).catch(() => {}); } }, "Bekijken") : null,
              read ? null : h("button", { class: "knop knop-klein knop-stil", type: "button", onclick: () => gelezen(group) }, "Gelezen")));
        }))
      : h("p", { class: "leeg" }, alle ? "Geen meldingen in de laatste 30 dagen." : "Geen ongelezen meldingen."),
  );
}

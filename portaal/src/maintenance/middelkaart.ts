// Middelkaart (D187, D160/K5): alles over één middel op één plek. Alleen lezen; geen werkorders of onderhoudsplanning.
import { h, toon, vastHouden } from "../../../gedeeld/ui";
import { formatExactDecimal as dec } from "../../../gedeeld/notatie";
import { haal, sessie } from "../basis";
import { kop, tabel } from "../kwaliteit/schermen";

interface Option { id: string; code: string; name: string; location: string | null }
interface Card {
  id: string; code: string; name: string; location: string[] | null;
  status: { status: "unknown" | "blocked" | "available"; reason?: string; created_at?: string; created_by_name?: string } | null;
  classes: { code: string; name: string }[] | null;
  properties: { code: string; name: string; value: string | null; unit: string; reason: string | null; created_at: string | null; capacity: boolean }[] | null;
  assets: { code: string; name: string; valid_from: string; valid_until: string | null }[] | null;
  workstations: { name: string; opened_at: string; closed_at: string | null }[] | null;
  status_history: { revision: number; status: string; reason: string; created_at: string; created_by_name: string }[] | null;
  downtime: { id: string; started_at: string; ended_at: string | null; minutes: number | null; step_code: string; reason_name: string; category: string; note: string | null; end_note: string | null; operator: string | null }[] | null;
}
const STATUS: Record<string, string> = { unknown: "Onbekend", blocked: "Geblokkeerd", available: "Beschikbaar" };
const LIMIT = 500;
const when = (v: string | null | undefined) => v ? new Date(v).toLocaleString("nl-NL", { dateStyle: "short", timeStyle: "short" }) : "—";
const duration = (m: number | null) => m === null ? "loopt nog" : m < 60 ? `${m} min` : `${Math.floor(m / 60)} u ${m % 60} min`;
/** Begin van een gekozen dag in lokale tijd; `next` geeft het begin van de dag erna. */
const dayStart = (v: string, next = false) => { const [y, m, d] = v.split("-").map(Number); return new Date(y, m - 1, d + (next ? 1 : 0)).toISOString(); };
// De gekozen periode blijft staan zolang het portaal open is.
const period = { from: "", until: "" };
let generation = 0;

const section = (title: string, ...nodes: (Node | false | null)[]) => h("section", { class: "blok mes-kaart-structuur" }, h("h2", {}, title), nodes);
const list = <T>(rows: T[] | null, empty: string, draw: (rows: T[]) => Node) =>
  rows === null ? h("p", { class: "sub" }, "Geen inzage met je huidige bevoegdheden.") : rows.length ? draw(rows) : h("p", { class: "leeg" }, empty);

export async function equipmentCard(id?: string) {
  const mine = ++generation, route = vastHouden(), token = sessie.token, hash = location.hash;
  const current = () => mine === generation && route() && token === sessie.token && hash === location.hash;
  toon(kop("Middelkaart"), h("p", { class: "sub" }, "Middelen ophalen…"));
  try {
    const options = await haal<Option[]>("/resources/cards");
    if (!current()) return;
    const choice = h("select", { id: "equipment-choice", onchange: (e: Event) => { const v = (e.target as HTMLSelectElement).value; location.hash = "#/maintenance/middelkaart" + (v ? "/" + v : ""); } },
      h("option", { value: "" }, "Kies een middel"), options.map((o) => h("option", { value: o.id, selected: o.id === id }, `${o.code} — ${o.name}${o.location ? ` (${o.location})` : ""}`)));
    const day = (name: "from" | "until", label: string) => h("label", { class: "filter", for: "period-" + name }, label,
      h("input", { id: "period-" + name, type: "date", value: period[name], onchange: (e: Event) => { period[name] = (e.target as HTMLInputElement).value; void equipmentCard(id); } }));
    const filters = h("div", { class: "filters" }, h("label", { class: "filter breed", for: "equipment-choice" }, "Middel", choice),
      id ? day("from", "Historie vanaf") : null, id ? day("until", "Historie tot en met") : null);
    const head = kop("Middelkaart", "Gegevens, status en stilstand van één middel. Alleen lezen.");
    if (!id) return toon(head, filters, h("p", { class: "leeg" }, "Kies een middel om de kaart te openen."));
    const query = new URLSearchParams();
    if (period.from) query.set("from", dayStart(period.from));
    if (period.until) query.set("until", dayStart(period.until, true));
    const c = await haal<Card>(`/resources/equipment/${encodeURIComponent(id)}/card${query.size ? "?" + query : ""}`);
    if (!current()) return;
    const running = c.downtime?.filter((d) => !d.ended_at) ?? [];
    const cut = (rows: unknown[] | null) => rows?.length === LIMIT ? h("p", { class: "sub" }, `De nieuwste ${LIMIT} regels. Kies een kortere periode voor de rest.`) : null;
    toon(head, filters,
      section(`${c.code} — ${c.name}`,
        h("p", { class: "sub" }, (c.location ?? []).join(" › ") || "Geen plaats vastgelegd"),
        c.status ? h("p", {}, "Technische status: ", h("strong", {}, STATUS[c.status.status]), c.status.created_at ? ` sinds ${when(c.status.created_at)} door ${c.status.created_by_name}: ${c.status.reason}` : " — nog nooit vastgelegd")
          : h("p", { class: "sub" }, "Technische status: geen inzage met je huidige bevoegdheden."),
        running.length ? h("p", { class: "waarschuwing" }, running.map((d) => `Stilstand sinds ${when(d.started_at)}: ${d.reason_name}`).join(" · ")) : null,
        c.classes ? h("p", {}, "Middelklasse: ", c.classes.length ? c.classes.map((x) => `${x.code} — ${x.name}`).join(", ") : "geen") : null),
      section("Eigenschappen en capaciteit", list(c.properties, "Geen eigenschappen vastgelegd.", (rows) => tabel(["Eigenschap", "Waarde", "Eenheid", "Capaciteit", "Vastgelegd", "Reden"],
        rows.map((p) => [`${p.code} — ${p.name}`, p.value === null ? "Onbekend" : dec(p.value), p.unit, p.capacity ? "Ja" : "Nee", when(p.created_at), p.reason])))),
      section("Stilstand", cut(c.downtime), list(c.downtime, "Geen stilstand geregistreerd in deze periode.", (rows) => tabel(["Begin", "Einde", "Duur", "Stap", "Oorzaak", "Toelichting", "Wat is er gedaan", "Gemeld door"],
        rows.map((d) => [when(d.started_at), when(d.ended_at), duration(d.minutes), d.step_code, d.reason_name, d.note, d.end_note, d.operator])))),
      section("Statushistorie", cut(c.status_history), list(c.status_history, "Geen statuswijzigingen in deze periode.", (rows) => tabel(["Tijd", "Status", "Reden", "Medewerker"],
        rows.map((s) => [when(s.created_at), STATUS[s.status], s.reason, s.created_by_name])))),
      section("Machines en pc's", h("h3", {}, "Gekoppelde machines"), list(c.assets, "Geen machine gekoppeld.", (rows) => tabel(["Machine", "Vanaf", "Tot"], rows.map((a) => [`${a.code} — ${a.name}`, when(a.valid_from), when(a.valid_until)]))),
        h("h3", {}, "Gekoppelde pc's"), list(c.workstations, "Geen pc gekoppeld.", (rows) => tabel(["Pc", "Vanaf", "Tot"], rows.map((w) => [w.name, when(w.opened_at), when(w.closed_at)])))));
  } catch (e) {
    if (current()) toon(kop("Middelkaart"), h("p", { class: "foutmelding", role: "alert" }, (e as Error).message), h("button", { class: "knop", onclick: () => equipmentCard(id) }, "Opnieuw proberen"));
  }
}

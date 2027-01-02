// Middelen en status (D187, D209): de lijst van middelen met hun stand, en de middelkaart met alles over één middel.
// Geen werkorders of onderhoudsplanning.
import { disclosure, formatDateTime, h, laden, toon } from "../../../gedeeld/ui";
import { longList } from "../long-list";
import { formatDurationMinutes, formatExactDecimal as dec, readableUnit, wordFor } from "../../../gedeeld/notatie";
import { haal, magMiddelenbeheer, magMiddelenstatus, magMiddelstilstand, stuur } from "../basis";
import { figureTiles, kop, tabel } from "../kwaliteit/schermen";
import { byCode, cardLink, edit, failed, guard, section, select, statusTag, STATUS, text, value, type Downtime, type Status } from "./shared";

interface Option { id: string; code: string; name: string; location: string | null }
interface StatusRow { id: string; code: string; name: string; revision: number; status: Status; reason: string | null; created_at: string | null; created_by_name: string | null; can_manage: boolean }
interface Card {
  id: string; code: string; name: string; location: string[] | null;
  status: { status: Status; reason?: string; created_at?: string; created_by_name?: string } | null;
  classes: { code: string; name: string }[] | null;
  properties: { code: string; name: string; value: string | null; unit: string; reason: string | null; created_at: string | null; capacity: boolean }[] | null;
  assets: { code: string; name: string; valid_from: string; valid_until: string | null }[] | null;
  workstations: { name: string; opened_at: string; closed_at: string | null }[] | null;
  status_history: { revision: number; status: Status; reason: string; created_at: string; created_by_name: string }[] | null;
  downtime: { id: string; started_at: string; ended_at: string | null; minutes: number | null; step_code: string; reason_name: string; category: string; note: string | null; end_note: string | null; operator: string | null }[] | null;
}
const LIMIT = 500;
const NO_ACCESS = "Dit mag je niet inzien.";
const when = (v: string | null | undefined) => formatDateTime(v) || "";
/** Begin van een gekozen dag in lokale tijd; `next` geeft het begin van de dag erna. */
const dayStart = (v: string, next = false) => { const [y, m, d] = v.split("-").map(Number); return new Date(y, m - 1, d + (next ? 1 : 0)).toISOString(); };
// De gekozen periode blijft staan zolang het portaal open is.
const period = { from: "", until: "" };

function changeStatus(row: StatusRow, current: () => boolean, refresh: () => Promise<void>) {
  const next: Status[] = row.status === "blocked" ? ["available"] : row.status === "available" ? ["blocked"] : ["blocked", "available"];
  const status = select("Nieuwe technische status", next.map((x) => ({ id: x, label: STATUS[x] }))), reason = text("Reden", "", 2000);
  if (next.length === 1) status.input.value = next[0];
  return edit(`Technische status van ${row.code} ${row.name}`, [status, reason],
    () => stuur("POST", `/resources/equipment/${row.id}/status`, { expected_revision: row.revision, status: value(status), reason: value(reason) }), current, refresh,
    { explain: "Geblokkeerd of onbekend: er kan geen nieuw werk op dit middel starten. Beschikbaar zetten vervangt geen veiligheidscontrole." });
}
const statusButton = (row: StatusRow, current: () => boolean, refresh: () => Promise<void>, small = true) =>
  h("button", { class: `knop${small ? " knop-klein" : ""}`, type: "button", onclick: () => changeStatus(row, current, refresh) }, row.status === "unknown" ? "Status vastleggen" : "Status wijzigen");

const LIST = "Middelen en status";
export async function equipmentList(): Promise<void> {
  const current = guard();
  toon(kop(LIST), laden());
  try {
    const [items, statuses] = await Promise.all([haal<Option[]>("/resources/cards"), magMiddelenstatus() ? haal<StatusRow[]>("/resources/statuses") : Promise.resolve(null)]);
    // Stilstand heeft een eigen recht; lukt alleen dat niet, dan blijft de rest staan.
    let stops: Downtime[] | null = null, stopsFailed = false;
    if (magMiddelstilstand()) try { stops = await haal<Downtime[]>("/stilstand/middelen"); } catch { stopsFailed = true; }
    if (!current()) return;
    const state = new Map((statuses ?? []).map((x) => [x.id, x])), down = new Map((stops ?? []).map((x) => [x.equipment_id, x]));
    const count = (s: Status) => (statuses ?? []).filter((x) => x.status === s).length;
    const unknown = count("unknown"), blocked = count("blocked");
    const rank = (x: Option) => { const s = state.get(x.id)?.status; return s === "unknown" ? 0 : s === "blocked" ? 1 : down.has(x.id) ? 2 : 3; };
    const rows = byCode(items).sort((a, b) => rank(a) - rank(b));
    const attention = rows.some((x) => rank(x) < 2 && state.get(x.id)?.can_manage);
    toon(kop(LIST, "Klik op een middel voor zijn gegevens, zijn geschiedenis en om de status te wijzigen.", h("button", { class: "knop", onclick: () => equipmentList() }, "Vernieuwen")),
      statuses || stops ? figureTiles([
        statuses ? { value: unknown, text: "zonder technische status", tone: unknown ? "attention" : undefined } : null,
        statuses ? { value: blocked, text: "geblokkeerd", tone: blocked ? "attention" : undefined } : null,
        stops ? { value: stops.length, text: wordFor(stops.length, "staat stil", "staan stil"), tone: stops.length ? "attention" : undefined, href: "#/maintenance/middelstilstand" } : null,
        statuses ? { value: count("available"), text: "beschikbaar" } : null]) : null,
      // Bevinding 6 (D196): onbekend telt niet als beschikbaar; zeg wat er dan moet gebeuren.
      unknown ? h("p", { class: "blok let-op-blok", role: "status" }, "⚠ ", `${unknown} ${wordFor(unknown, "middel heeft", "middelen hebben")} nog geen technische status. Daarmee kan geen nieuw werk worden uitgegeven. Controleer elk middel en leg de status vast; werk dat al is uitgegeven, loopt door.`) : null,
      stopsFailed ? h("p", { class: "sub", role: "status" }, "De stilstand kon niet worden opgehaald. Druk op Vernieuwen om het opnieuw te proberen.") : null,
      longList(rows.length ? tabel(["Middel", "Naam", "Locatie", ...(statuses ? ["Technische status"] : []), ...(stops ? ["Stilstand"] : []), ...(statuses ? ["Reden", "Sinds", "Door"] : []), ...(attention ? [""] : [])],
        rows.map((x) => {
          const s = state.get(x.id), d = down.get(x.id);
          return [cardLink(x), x.name, x.location, ...(statuses ? [s ? statusTag(s.status) : ""] : []),
            ...(stops ? [d ? h("strong", { class: "attention-text" }, `Staat stil: ${d.reason_name}`) : ""] : []),
            ...(statuses ? [s?.reason ?? "", when(s?.created_at), s?.created_by_name ?? ""] : []),
            ...(attention ? [s?.can_manage && s.status !== "available" ? statusButton(s, current, equipmentList) : ""] : [])];
        }), "compact") : h("p", { class: "leeg" }, "Nog geen middelen.")));
  } catch (e) { if (current()) failed(LIST, e, () => equipmentList()); }
}

const list = <T>(rows: T[] | null, empty: string, draw: (rows: T[]) => Node) =>
  rows === null ? h("p", { class: "sub" }, NO_ACCESS) : rows.length ? draw(rows) : h("p", { class: "leeg" }, empty);
const cut = (rows: unknown[] | null) => rows?.length === LIMIT ? h("p", { class: "sub" }, `De nieuwste ${LIMIT} regels. Kies een kortere periode voor de rest.`) : null;

export async function equipmentCard(id: string): Promise<void> {
  const current = guard(), refresh = () => equipmentCard(id);
  toon(kop("Middel"), laden());
  try {
    const query = new URLSearchParams();
    if (period.from) query.set("from", dayStart(period.from));
    if (period.until) query.set("until", dayStart(period.until, true));
    const [c, statuses, stops] = await Promise.all([haal<Card>(`/resources/equipment/${encodeURIComponent(id)}/card${query.size ? "?" + query : ""}`),
      magMiddelenstatus() ? haal<StatusRow[]>("/resources/statuses").catch(() => []) : Promise.resolve([]),
      magMiddelstilstand() ? haal<Downtime[]>("/stilstand/middelen").catch(() => []) : Promise.resolve([])]);
    if (!current()) return;
    const row = statuses.find((x) => x.id === id), running = stops.filter((x) => x.equipment_id === id);
    const machines = c.assets?.filter((a) => !a.valid_until), pcs = c.workstations?.filter((w) => !w.closed_at);
    const formerMachines = c.assets?.filter((a) => a.valid_until) ?? [], formerPcs = c.workstations?.filter((w) => w.closed_at) ?? [];
    const fact = (label: string, ...content: (Node | string | null)[]) => [h("dt", {}, label), h("dd", {}, ...content)];
    const day = (name: "from" | "until", label: string) => h("label", { class: "filter", for: "period-" + name }, label,
      h("input", { id: "period-" + name, type: "date", value: period[name], onchange: (e: Event) => { period[name] = (e.target as HTMLInputElement).value; void refresh(); } }));
    toon(h("p", { class: "terug" }, h("a", { href: "#/maintenance/middelkaart" }, "Alle middelen")),
      kop(`${c.code} — ${c.name}`, (c.location ?? []).join(" › ") || "Nog geen locatie vastgelegd", row?.can_manage ? statusButton(row, current, refresh, false) : null),
      c.status?.status === "unknown" ? h("p", { class: "blok let-op-blok", role: "status" }, "⚠ Dit middel heeft nog geen technische status. Er kan geen nieuw werk op worden uitgegeven.") : null,
      running.length ? h("p", { class: "blok let-op-blok", role: "status" }, "⚠ ", running.map((d) => `Staat stil sinds ${when(d.started_at)}: ${d.reason_name}${d.note ? ` (${d.note})` : ""}`).join(" · ")) : null,
      h("div", { class: "split-even" },
        section("Gegevens", magMiddelenbeheer() ? h("a", { href: "#/maintenance/middelen" }, "Naar Middelen beheren") : null, h("dl", { class: "facts" },
          fact("Technische status", ...(c.status ? [statusTag(c.status.status), c.status.created_at ? h("div", { class: "sub" }, `${c.status.reason} · ${c.status.created_by_name}, ${when(c.status.created_at)}`) : null] : [NO_ACCESS])),
          fact("Klasse", c.classes ? c.classes.map((x) => x.name).join(", ") || "Nog geen klasse: een recept kan dit middel niet kiezen" : NO_ACCESS),
          fact("Machine", machines ? machines.map((a) => `${a.code} — ${a.name}, sinds ${when(a.valid_from)}`).join(" · ") || "Geen machine gekoppeld" : NO_ACCESS),
          fact("Pc", pcs ? pcs.map((w) => w.name).join(", ") || "Geen pc gekoppeld" : NO_ACCESS))),
        section("Eigenschappen en capaciteit", null, list(c.properties, "Nog geen eigenschappen vastgelegd.", (rows) => tabel(["Eigenschap", "Waarde", "Eenheid", "Vastgelegd", "Reden"],
          rows.map((p) => [h("span", {}, p.name, p.capacity ? h("span", { class: "etiket card-tag" }, "telt mee bij het plannen") : null), p.value === null ? "Onbekend" : dec(p.value), readableUnit(p.unit), when(p.created_at), p.reason]), "compact")))),
      h("section", { class: "blok" }, h("div", { class: "kop" }, h("h2", {}, "Geschiedenis"), h("div", { class: "filters" }, day("from", "Vanaf"), day("until", "Tot en met"))),
        h("div", { class: "split-even card-history" },
          h("section", {}, h("h3", {}, "Stilstand"), cut(c.downtime), list(c.downtime, "Geen stilstand in deze periode.", (rows) => tabel(["Begin", "Duur", "Stap", "Oorzaak", "Toelichting", "Wat is er gedaan", "Gemeld door"],
            rows.map((d) => [when(d.started_at), d.minutes === null ? "loopt nog" : formatDurationMinutes(d.minutes), d.step_code, d.reason_name, d.note, d.end_note, d.operator]), "compact"))),
          h("section", {}, h("h3", {}, "Technische status"), cut(c.status_history), list(c.status_history, "Geen wijzigingen in deze periode.", (rows) => tabel(["Sinds", "Status", "Reden", "Door"],
            rows.map((s) => [when(s.created_at), statusTag(s.status), s.reason, s.created_by_name]), "compact")))),
        formerMachines.length || formerPcs.length ? disclosure("Eerdere machines en pc's", tabel(["Wat", "Naam", "Vanaf", "Tot"], [...formerMachines.map((a) => ["Machine", `${a.code} — ${a.name}`, when(a.valid_from), when(a.valid_until)]),
          ...formerPcs.map((w) => ["Pc", w.name, when(w.opened_at), when(w.closed_at)])], "compact")) : null));
  } catch (e) { if (current()) failed("Middel", e, refresh); }
}

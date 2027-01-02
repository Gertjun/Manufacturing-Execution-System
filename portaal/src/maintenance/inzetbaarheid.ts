// Eigenschappen en capaciteit, pc's bij middelen en stilstand van middelen (D118, D209).
import { formatDurationMinutes, formatExactDecimal, readableUnit, wordFor } from "../../../gedeeld/notatie";
import { longList } from "../long-list";
import { decimalField, disclosure, formatDateTime, h, laden, toon, type FormField } from "../../../gedeeld/ui";
import { haal, magMiddelenbeheer, magMiddelenstatus, magMiddelstilstand, magWerkstationbeheer, stuur } from "../basis";
import { kop, tabel } from "../kwaliteit/schermen";
import { byCode, cardLink, edit, failed, guard, options, refused, select, text, value, type Downtime, type Item } from "./shared";

type Property = Item & { quantity_kind_id: string; measurement_unit_id: string; unit: string };
interface Capability { id: string; equipment_id: string; property_definition_id: string; revision: number | null; value: string | null; reason: string | null; created_at: string | null; capacity: boolean }
interface Capabilities { global: boolean; equipment: Item[]; properties: Property[]; capabilities: Capability[] }
interface References { quantity_kinds: Item[]; units: (Item & { quantity_kind_id: string; symbol: string })[] }
// Waarden blijven tekst, ook op mobiele toetsenborden: lange getallen verliezen anders cijfers.
function decimal(label: string, start = "", hint?: string): FormField {
  const field = text(label, start, 256, hint);
  decimalField(field.input as HTMLInputElement);
  return field;
}
const date = (v: string | null) => formatDateTime(v) || "";

const CAPACITY = "Eigenschappen en capaciteit";
export async function capaciteiten(): Promise<void> {
  const current = guard();
  if (!magMiddelenbeheer()) return refused(CAPACITY, "Je mag de eigenschappen van middelen niet beheren.");
  toon(kop(CAPACITY), laden());
  try {
    const c = await haal<Capabilities>("/resources/capabilities");
    if (!current()) return;
    const refs = c.global ? await haal<References>("/resources/property-references") : null;
    if (!current()) return;
    const change = (title: string, fields: FormField[], save: () => Promise<unknown>, explain?: string, button?: string) =>
      edit(title, fields, async () => { if (!magMiddelenbeheer()) throw new Error("Je mag dit niet meer beheren."); await save(); }, current, capaciteiten, { explain, button });
    const own = (id: string) => c.capabilities.filter((x) => x.equipment_id === id);
    const equipment = byCode(c.equipment);
    // Punt 166: een waarde die niet als capaciteit is aangewezen, telt niet mee bij het plannen. Dat staat hier, en het toevoegen vraagt ernaar.
    const without = equipment.filter((e) => !own(e.id).some((x) => x.capacity));
    const add = (chosen?: Item) => {
      const e = select("Middel", options(equipment)), p = select("Eigenschap", c.properties.map((x) => ({ id: x.id, label: `${x.name} (${readableUnit(x.unit)})` }))), amount = decimal("Waarde"), why = text("Reden", "", 2000, "Bijvoorbeeld: typeplaatje of gemeten."),
        capacity = select("Is dit de capaciteit van het middel?", [{ id: "yes", label: "Ja, gebruik deze waarde bij het plannen" }, { id: "no", label: "Nee, alleen vastleggen" }], "Een middel zonder capaciteit is niet te kiezen als het recept een minimale capaciteit vraagt.");
      let created: string | null = null;
      return change(chosen ? `Eigenschap van ${chosen.code} ${chosen.name}` : "Eigenschap aan middel toevoegen", [...(chosen ? [] : [e]), p, amount, why, capacity], async () => {
        // Lukt alleen het aanwijzen niet, dan legt een tweede poging de waarde niet nog eens vast.
        created ??= (await stuur<{ id: string }>("POST", "/resources/capabilities", { equipment_id: chosen?.id ?? value(e), property_definition_id: value(p), value: value(amount), reason: value(why) })).id;
        if (value(capacity) === "yes") try { await stuur("POST", `/resources/capabilities/${created}/capacity`, { expected_revision: 1 }); }
          catch (x) { throw new Error(`De waarde is vastgelegd, maar aanwijzen als capaciteit lukte niet: ${(x as Error).message}`); }
      });
    };
    const define = () => {
      const code = text("Code", "", 100, "Ligt daarna vast."), name = text("Naam"), kind = select("Grootheid", options(refs!.quantity_kinds)), unit = select("Eenheid", []);
      kind.input.addEventListener("change", () => unit.input.replaceChildren(h("option", { value: "" }, "Maak een keuze"),
        ...refs!.units.filter((x) => x.quantity_kind_id === value(kind)).map((x) => h("option", { value: x.id }, `${readableUnit(x.symbol)} (${x.name})`))));
      return change("Soort eigenschap toevoegen", [code, name, kind, unit], () => stuur("POST", "/resources/properties", { code: value(code), name: value(name), quantity_kind_id: value(kind), measurement_unit_id: value(unit) }));
    };
    const revise = (x: Capability, e: Item, p?: Property) => { const amount = decimal(`Waarde (${readableUnit(p?.unit)})`, x.value ?? ""), why = text("Reden", "", 2000);
      return change(`${p?.name ?? "Eigenschap"} van ${e.code} ${e.name}`, [amount, why], () => stuur("POST", `/resources/capabilities/${x.id}/revisions`, { expected_revision: x.revision, value: value(amount), reason: value(why) }), "De oude waarde blijft bewaard."); };
    const designate = (x: Capability, e: Item) => change(`Capaciteit van ${e.code} ${e.name}`, [], () => stuur("POST", `/resources/capabilities/${x.id}/capacity`, { expected_revision: x.revision }), "Deze waarde telt dan mee bij het plannen. Dit kun je niet terugdraaien; de waarde zelf kun je wel wijzigen.", "Aanwijzen als capaciteit");
    const small = (label: string, run: () => unknown) => h("button", { class: "knop knop-klein", type: "button", onclick: () => void run() }, label);
    const rows = [...equipment].sort((a, b) => Number(without.includes(b)) - Number(without.includes(a))).flatMap((e): (Node | string | null)[][] => {
      const mine = own(e.id), first = (i: number) => i ? "" : cardLink(e), name = (i: number) => i ? "" : e.name;
      if (!mine.length) return [[cardLink(e), e.name, "Nog niets vastgelegd", "", "", h("span", { class: "attention-text" }, "Ontbreekt"), "", c.properties.length ? small("Toevoegen", () => add(e)) : ""]];
      return mine.map((x, i) => {
        const p = c.properties.find((y) => y.id === x.property_definition_id);
        return [first(i), name(i), p?.name ?? "Onbekend", x.value === null ? "Onbekend" : formatExactDecimal(x.value), readableUnit(p?.unit), x.capacity ? "Ja" : without.includes(e) ? h("span", { class: "attention-text" }, "Nog niet aangewezen") : "Nee", x.reason,
          h("div", { class: "row-actions" }, !x.capacity && x.revision !== null ? small("Aanwijzen", () => designate(x, e)) : null, x.revision !== null ? small("Waarde wijzigen", () => revise(x, e, p)) : null)];
      });
    });
    const n = without.length;
    toon(kop(CAPACITY, "Wat elk middel aankan. De planning kijkt alleen naar de waarde die als capaciteit is aangewezen.", equipment.length && c.properties.length ? h("button", { class: "knop knop-hoofd", type: "button", onclick: () => void add() }, "Eigenschap toevoegen") : null),
      n ? h("p", { class: "blok let-op-blok", role: "status" }, "⚠ ", `${n} ${wordFor(n, "middel heeft", "middelen hebben")} geen capaciteit: ${without.slice(0, 8).map((e) => e.code).join(", ")}${n > 8 ? " en meer" : ""}. Vraagt een recept een minimale capaciteit, dan kan de planner zo'n middel niet gebruiken.`) : null,
      longList(rows.length ? tabel(["Middel", "Naam", "Eigenschap", "Waarde", "Eenheid", "Capaciteit", "Reden", ""], rows, "compact") : h("p", { class: "leeg" }, "Nog geen middelen.")),
      h("div", { class: "blok" }, disclosure(`Soorten eigenschappen (${c.properties.length})`, c.properties.length ? tabel(["Code", "Naam", "Eenheid"], c.properties.map((p) => [p.code, p.name, readableUnit(p.unit)]), "compact") : h("p", { class: "leeg" }, "Nog geen soorten eigenschappen."),
        refs ? h("p", {}, h("button", { class: "knop", type: "button", onclick: () => void define() }, "Soort eigenschap toevoegen")) : null)));
  } catch (e) { if (current()) failed(CAPACITY, e, capaciteiten); }
}

interface Workstation { id: string; name: string; location: string | null; active: boolean }
interface Assignment { id: string; pc_id: string; equipment_id: string; opened_at: string; opened_by_name: string; open_reason: string; closed_at: string | null; closed_by_name: string | null; close_reason: string | null }
interface Workstations { workstations: Workstation[]; equipment: Item[]; assignments: Assignment[] }
const PCS = "Pc's bij middelen";
export async function werkstationkoppelingen(): Promise<void> {
  const current = guard();
  if (!magWerkstationbeheer()) return refused(PCS, "Je mag pc's niet aan middelen koppelen.");
  toon(kop(PCS), laden());
  try {
    const c = await haal<Workstations>("/resources/workstations");
    if (!current()) return;
    const active = c.workstations.filter((p) => p.active);
    const allowed = async (save: () => Promise<unknown>) => { if (!magWerkstationbeheer()) throw new Error("Je mag dit niet meer beheren."); await save(); };
    const attach = () => {
      const pc = select("Pc", active.map((p) => ({ id: p.id, label: p.name + (p.location ? ` — ${p.location}` : "") }))), eq = select("Middel", []), reason = text("Reden", "", 2000);
      pc.input.addEventListener("change", () => {
        const linked = new Set(c.assignments.filter((a) => a.pc_id === value(pc) && a.closed_at === null).map((a) => a.equipment_id));
        eq.input.replaceChildren(h("option", { value: "" }, "Maak een keuze"), ...options(c.equipment.filter((e) => !linked.has(e.id))).map((e) => h("option", { value: e.id }, e.label)));
      });
      return edit("Pc aan een middel koppelen", [pc, eq, reason], () => allowed(() => stuur("POST", "/resources/workstation-assignments", { pc_id: value(pc), equipment_id: value(eq), reason: value(reason) })), current, werkstationkoppelingen);
    };
    const pcName = (id: string) => { const p = c.workstations.find((x) => x.id === id); return p ? p.name + (p.active ? "" : " (uit)") : "Onbekend"; };
    const equipmentName = (id: string) => { const e = c.equipment.find((x) => x.id === id); return e ? `${e.code} — ${e.name}` : "Onbekend"; };
    const open = c.assignments.filter((a) => !a.closed_at), closed = c.assignments.filter((a) => a.closed_at);
    toon(kop(PCS, "Bij welke middelen een pc staat. Alleen voor die middelen kan een operator op die pc stilstand melden.", active.length && c.equipment.length ? h("button", { class: "knop knop-hoofd", type: "button", onclick: () => void attach() }, "Pc koppelen") : null),
      open.length ? tabel(["Pc", "Middel", "Sinds", "Door", "Reden", ""], open.map((a) => [h("strong", {}, pcName(a.pc_id)), equipmentName(a.equipment_id), date(a.opened_at), a.opened_by_name, a.open_reason,
        h("button", { class: "knop knop-klein", type: "button", onclick: () => { const why = text("Reden", "", 2000); void edit(`${pcName(a.pc_id)} loskoppelen van ${equipmentName(a.equipment_id)}`, [why],
          () => allowed(() => stuur("POST", `/resources/workstation-assignments/${a.id}/close`, { reason: value(why) })), current, werkstationkoppelingen, { button: "Loskoppelen" }); } }, "Loskoppelen")]), "compact")
        : h("p", { class: "leeg" }, "Er is nog geen pc aan een middel gekoppeld."),
      closed.length ? h("div", { class: "blok" }, disclosure(`Eerdere koppelingen (${closed.length})`, tabel(["Pc", "Middel", "Van", "Tot", "Losgekoppeld door", "Reden"], closed.map((a) => [pcName(a.pc_id), equipmentName(a.equipment_id), date(a.opened_at), date(a.closed_at), a.closed_by_name, a.close_reason]), "compact"))) : null);
  } catch (e) { if (current()) failed(PCS, e, werkstationkoppelingen); }
}

const DOWN = "Stilstand van middelen";
export async function middelstilstand(): Promise<void> {
  const current = guard();
  if (!magMiddelstilstand()) return refused(DOWN, "Je mag de stilstand niet inzien.");
  toon(kop(DOWN), laden());
  try {
    const rows = await haal<Downtime[]>("/stilstand/middelen");
    if (!current()) return;
    const minutes = (iso: string) => Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 60000));
    const mayOpen = magMiddelenbeheer() || magMiddelenstatus();
    toon(kop(DOWN, "Middelen die op dit moment stilstaan. Melden en beëindigen doet de operator op het invoerscherm.", h("button", { class: "knop", onclick: middelstilstand }, "Vernieuwen")),
      rows.length ? tabel(["Middel", "Naam", "Oorzaak", "Sinds", "Duur", "Stap", "Pc", "Gemeld door", "Toelichting"], rows.map((x) => [mayOpen ? cardLink({ id: x.equipment_id, code: x.equipment_code }) : h("strong", {}, x.equipment_code), x.equipment_name, x.reason_name,
        date(x.started_at), formatDurationMinutes(minutes(x.started_at)), x.step_name, x.workstation, x.operator, x.note]), "compact")
        : h("p", { class: "leeg" }, "Er staat nu geen middel stil."));
  } catch (e) { if (current()) failed(DOWN, e, middelstilstand); }
}

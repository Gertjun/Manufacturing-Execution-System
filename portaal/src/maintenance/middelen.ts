// Middelen beheren (D209): per onderdeel één lijst. Links kies je middelen, locaties, klassen of machines.
import { disclosure, formatDateTime, h, laden, moreMenu, toon, type FormField } from "../../../gedeeld/ui";
import { longList } from "../long-list";
import { haal, magMiddelenbeheer, stuur } from "../basis";
import { kop, tabel } from "../kwaliteit/schermen";
import { byCode, cardLink, edit, failed, guard, options, refused, section, select, text, value, type Item as BaseItem } from "./shared";

interface Item extends BaseItem { change_no: number }
interface Hierarchy extends Item { level: string; parent_id: string | null }
interface Equipment extends Item { hierarchy_id: string }
interface AssetAssignment { id: string; equipment_id: string; physical_asset_id: string; valid_from: string; valid_until: string | null }
interface Catalog {
  global: boolean; hierarchy: Hierarchy[]; equipment: Equipment[]; classes: Item[]; assets: Item[];
  class_assignments: { id: string; equipment_id: string; equipment_class_id: string }[];
  asset_assignments: AssetAssignment[];
}
const TITLE = "Middelen beheren";
const LEVELS = ["enterprise", "site", "area", "cell", "unit"];
// 119: gewone namen voor de niveaus; de codes in de database blijven ISA-95.
const LEVEL_NAME: Record<string, string> = { enterprise: "Bedrijf", site: "Fabriek", area: "Gebied", cell: "Lijn of cel", unit: "Installatie" };
/** Elke locatie direct onder de locatie waar ze bij hoort; zonder zichtbare bovenliggende locatie staat ze bovenaan. */
function tree(all: Hierarchy[]): { node: Hierarchy; depth: number }[] {
  const ids = new Set(all.map((x) => x.id)), out: { node: Hierarchy; depth: number }[] = [], seen = new Set<string>();
  const walk = (node: Hierarchy, depth: number) => { if (seen.has(node.id)) return; seen.add(node.id); out.push({ node, depth }); for (const child of byCode(all.filter((x) => x.parent_id === node.id))) walk(child, depth + 1); };
  for (const root of byCode(all.filter((x) => !x.parent_id || !ids.has(x.parent_id)))) walk(root, 0);
  return out;
}
const nameOf = (items: BaseItem[], id: string) => items.find((x) => x.id === id)?.name ?? "Mag je niet inzien";
/** Tijdveld in plaatselijke tijd, met nu als voorstel. */
function time(label: string): FormField {
  const now = new Date();
  return { label, input: h("input", { type: "datetime-local", required: true, value: new Date(now.getTime() - now.getTimezoneOffset() * 60000).toISOString().slice(0, 16) }) };
}
const iso = (f: FormField) => new Date(value(f)).toISOString();

export async function middelen(part = "middelen"): Promise<void> {
  const current = guard();
  if (!magMiddelenbeheer()) return refused(TITLE, "Je mag de middelen niet beheren.");
  toon(kop(TITLE), laden());
  try {
    const c = await haal<Catalog>("/resources/");
    if (!current()) return;
    const refresh = () => middelen(part);
    const change = (title: string, fields: FormField[], method: string, path: string, body: () => object, explain?: string) =>
      edit(title, fields, async () => { if (!magMiddelenbeheer()) throw new Error("Je mag de middelen niet meer beheren."); await stuur(method, path, body()); }, current, refresh, { explain });
    const button = (label: string, run: () => unknown, main = false) => h("button", { class: main ? "knop knop-hoofd" : "knop knop-klein", type: "button", onclick: () => void run() }, label);
    const rename = (path: string, x: Item) => button("Naam wijzigen", () => { const n = text("Naam", x.name); return change(`Naam van ${x.code}`, [n], "PATCH", `/resources/${path}/${x.id}`, () => ({ name: value(n), expected_change_no: x.change_no })); });
    const create = (path: string, title: string, hint: string) => button(title, () => { const code = text("Code", "", 100, "Ligt daarna vast."), name = text("Naam"); return change(title, [code, name], "POST", `/resources/${path}`, () => ({ code: value(code), name: value(name) }), hint); }, true);
    const classesOf = (id: string) => c.class_assignments.filter((x) => x.equipment_id === id).map((x) => x.equipment_class_id);
    const openAt = (id: string) => c.asset_assignments.filter((x) => x.equipment_id === id && !x.valid_until);
    const addClass = (x: Equipment) => {
      const free = c.classes.filter((k) => !classesOf(x.id).includes(k.id));
      return free.length ? button("Klasse koppelen", () => { const k = select("Klasse", options(byCode(free))); return change(`Klasse van ${x.code} ${x.name}`, [k], "POST", "/resources/class-assignments", () => ({ equipment_id: x.id, equipment_class_id: value(k) }), "Een recept vraagt om een klasse. Een koppeling kun je niet meer weghalen."); }) : null;
    };
    const attach = (title: string, fixed: { equipment?: Equipment; asset?: Item }) => button(title, () => {
      const e = select("Middel", options(byCode(c.equipment))), a = select("Machine", options(byCode(c.assets))), start = time("Vanaf");
      return change(title, [...(fixed.equipment ? [] : [e]), ...(fixed.asset ? [] : [a]), start], "POST", "/resources/asset-assignments",
        () => ({ equipment_id: fixed.equipment?.id ?? value(e), physical_asset_id: fixed.asset?.id ?? value(a), valid_from: iso(start) }), fixed.equipment ? `Welke machine staat er bij ${fixed.equipment.name}?` : fixed.asset ? `Bij welk middel staat ${fixed.asset.name}?` : undefined);
    });
    const detach = (x: AssetAssignment) => button("Machine loskoppelen", () => { const end = time("Tot"); return change(`${nameOf(c.assets, x.physical_asset_id)} loskoppelen`, [end], "POST", `/resources/asset-assignments/${x.id}/close`, () => ({ valid_until: iso(end) }), `Staat sinds ${formatDateTime(x.valid_from)} bij ${nameOf(c.equipment, x.equipment_id)}. De geschiedenis blijft bewaard.`); });
    const addPlace = () => {
      const code = text("Code", "", 100, "Ligt daarna vast."), name = text("Naam"), level = select("Soort", (c.global ? LEVELS : LEVELS.slice(3)).map((x) => ({ id: x, label: LEVEL_NAME[x] }))), parent = select("Hoort bij", []);
      level.input.addEventListener("change", () => {
        const i = LEVELS.indexOf(value(level));
        parent.input.replaceChildren(h("option", { value: "" }, i === 0 ? "Geen" : "Maak een keuze"), ...options(c.hierarchy.filter((x) => x.level === LEVELS[i - 1])).map((x) => h("option", { value: x.id }, x.label)));
        parent.input.required = i !== 0;
      });
      return change("Locatie toevoegen", [code, name, level, parent], "POST", "/resources/hierarchy", () => ({ code: value(code), name: value(name), level: value(level), parent_id: value(parent) || null }));
    };
    const places = c.hierarchy.filter((x) => ["area", "cell", "unit"].includes(x.level));
    const addEquipment = () => { const code = text("Code", "", 100, "Ligt daarna vast."), name = text("Naam"), place = select("Locatie", options(places));
      return change("Middel toevoegen", [code, name, place], "POST", "/resources/equipment", () => ({ code: value(code), name: value(name), hierarchy_id: value(place) }), "Koppel daarna een klasse en leg de technische status vast; pas dan kan er werk op."); };
    const former = c.asset_assignments.filter((x) => x.valid_until);
    const parts: Record<string, { name: string; count: number; draw: () => Node }> = {
      middelen: { name: "Middelen", count: c.equipment.length, draw: () => section("Middelen", places.length ? button("Middel toevoegen", addEquipment, true) : null,
        c.equipment.length ? longList(tabel(["Middel", "Naam", "Locatie", "Klasse", "Machine", ""], byCode(c.equipment).map((x) => [cardLink(x), x.name, nameOf(c.hierarchy, x.hierarchy_id),
          classesOf(x.id).map((k) => nameOf(c.classes, k)).join(", ") || h("span", { class: "attention-text" }, "Nog geen klasse"), openAt(x.id).map((a) => nameOf(c.assets, a.physical_asset_id)).join(", "),
          moreMenu(x.code, [rename("equipment", x), addClass(x), c.global && c.assets.length ? attach("Machine koppelen", { equipment: x }) : null, ...openAt(x.id).map(detach)])]), "compact")) : h("p", { class: "leeg" }, "Nog geen middelen.")) },
      locaties: { name: "Locaties", count: c.hierarchy.length, draw: () => section("Locaties", c.global || c.hierarchy.some((x) => ["area", "cell"].includes(x.level)) ? button("Locatie toevoegen", addPlace, true) : null,
        c.hierarchy.length ? h("div", { class: "tabel-kader" }, h("table", { class: "tabel compact" }, h("thead", {}, h("tr", {}, ["Code", "Naam", "Soort", ""].map((x) => h("th", { scope: "col" }, x)))),
          h("tbody", {}, tree(c.hierarchy).map(({ node: x, depth }) => h("tr", {}, h("td", {}, h("span", { class: "tree-node", "data-depth": depth }, x.code)), h("td", {}, x.name), h("td", {}, LEVEL_NAME[x.level] ?? x.level), h("td", { class: "row-end" }, rename("hierarchy", x))))))) : h("p", { class: "leeg" }, "Nog geen locaties.")) },
      klassen: { name: "Klassen", count: c.classes.length, draw: () => section("Klassen", c.global ? create("classes", "Klasse toevoegen", "Een soort middel, bijvoorbeeld Menger. Recepten vragen om een klasse.") : null,
        c.classes.length ? tabel(["Klasse", "Naam", "Middelen", ...(c.global ? [""] : [])], byCode(c.classes).map((x) => [h("strong", {}, x.code), x.name,
          byCode(c.equipment.filter((e) => classesOf(e.id).includes(x.id))).map((e) => e.code).join(", ") || "Nog geen", ...(c.global ? [rename("classes", x)] : [])]), "compact") : h("p", { class: "leeg" }, "Nog geen klassen.")) },
      machines: { name: "Machines", count: c.assets.length, draw: () => section("Machines", c.global ? create("assets", "Machine toevoegen", "Het echte apparaat, met zijn eigen nummer als code.") : null,
        c.assets.length ? tabel(["Machine", "Naam", "Staat bij", "Sinds", ""], byCode(c.assets).map((x) => {
          const open = c.asset_assignments.filter((a) => a.physical_asset_id === x.id && !a.valid_until);
          return [h("strong", {}, x.code), x.name, open.map((a) => nameOf(c.equipment, a.equipment_id)).join(", ") || "Nergens", open.map((a) => formatDateTime(a.valid_from)).join(", "),
            moreMenu(x.code, [c.global ? rename("assets", x) : null, c.global && !open.length && c.equipment.length ? attach("Machine koppelen", { asset: x }) : null, ...open.map(detach)])];
        }), "compact") : h("p", { class: "leeg" }, "Nog geen machines. Een machine is het echte apparaat dat bij een middel staat; vastleggen mag, maar hoeft niet."),
        former.length ? disclosure("Eerdere koppelingen", tabel(["Machine", "Middel", "Vanaf", "Tot"], former.map((x) => [nameOf(c.assets, x.physical_asset_id), nameOf(c.equipment, x.equipment_id), formatDateTime(x.valid_from), formatDateTime(x.valid_until)]), "compact")) : null) },
    };
    const chosen = parts[part] ? part : "middelen";
    toon(kop(TITLE, c.global ? "Een middel is een vaste plek in de productie, zoals Menger 3. Een machine is het apparaat dat er nu staat." : "Je ziet alleen de middelen en locaties die je mag beheren."),
      h("div", { class: "beheer-indeling" },
        h("nav", { class: "stappenlijst", "aria-label": "Onderdelen" }, Object.entries(parts).map(([key, p]) => h("a", { href: `#/maintenance/middelen/${key}`, "aria-current": key === chosen ? "page" : undefined }, h("span", { class: "part-name" }, p.name), h("span", { class: "part-count" }, String(p.count))))),
        parts[chosen].draw()));
  } catch (e) { if (current()) failed(TITLE, e, () => middelen(part)); }
}

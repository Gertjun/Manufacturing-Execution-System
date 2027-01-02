import { formDialog, h, laden, melding, toon, vastHouden } from "../../../gedeeld/ui";
import { haal, stuur, sessie, magScopemapping } from "../basis";
import { kop, tabel } from "../kwaliteit/schermen";

interface Target { id:string; code:string; name:string }
interface Mapping {
  areas:Target[];
  equipment:(Target & { hierarchy_id:string })[];
  area_scopes:{id:string;area_code:string;hierarchy_id:string}[];
  equipment_scopes:{id:string;equipment_code:string;equipment_id:string}[];
}
// Punt 155 en 163 (D209): in gewone woorden. Een recht kan een code noemen; hier staat welk gebied of middel dat is.
const TITLE = "Rechten per gebied en middel";
let generation = 0;
export async function scopemapping(): Promise<void> {
  const mine = ++generation, route = vastHouden(), token = sessie.token, hash = location.hash;
  const current = () => mine === generation && route() && token === sessie.token && hash === location.hash;
  if (!magScopemapping()) return toon(kop(TITLE), h("p", { class: "leeg", role: "alert" }, "Je mag dit niet beheren."));
  toon(kop(TITLE), laden());
  try {
    const c = await haal<Mapping>("/resources/scopes");
    if (!current()) return;
    const block = (kind: "areas" | "equipment", title: string, what: string, targets: Target[], mappings: { code: string; target: string }[]) => {
      const free = targets.filter((t) => !mappings.some((m) => m.target === t.id));
      const add = async () => {
        const code = h("input", { type: "text", required: true, maxlength: 100, autocomplete: "off" }), sure = h("input", { type: "checkbox", required: true });
        const target = h("select", { required: true }, h("option", { value: "" }, "Maak een keuze"), free.map((t) => h("option", { value: t.id }, `${t.code} — ${t.name}`)));
        const saved = await formDialog(`Code koppelen aan een ${what}`, [{ label: "Code uit het recht", input: code, hint: "Precies zoals hij in het recht staat." }, { label: kind === "areas" ? "Gebied" : "Middel", input: target },
          { label: "Ik heb de code en de keuze gecontroleerd", input: sure }], "Koppelen", async () => {
          if (!current() || !magScopemapping()) throw new Error("Je mag dit niet meer beheren.");
          await stuur("POST", "/resources/scopes/" + kind, kind === "areas" ? { area_code: code.value.trim(), hierarchy_id: target.value } : { equipment_code: code.value.trim(), equipment_id: target.value });
        }, "Een koppeling is niet te wijzigen of te verwijderen. Bestaande rechten met deze code gelden er meteen voor.");
        if (saved && current()) { melding("Code gekoppeld", "ok"); await scopemapping(); }
      };
      return h("section", { class: "blok" }, h("div", { class: "kop" }, h("h2", {}, title), free.length ? h("button", { class: "knop", type: "button", onclick: () => void add() }, "Code koppelen") : null),
        mappings.length ? tabel(["Code uit het recht", kind === "areas" ? "Gebied" : "Middel", "Naam"], mappings.map((m) => { const t = targets.find((x) => x.id === m.target); return [h("strong", {}, m.code), t?.code ?? "Onbekend", t?.name ?? ""]; }), "compact")
          : h("p", { class: "leeg" }, `Nog geen ${what} gekoppeld. Rechten met een code werken dan nog nergens.`));
    };
    toon(kop(TITLE, "Een recht kan voor één gebied of één middel gelden. Het recht noemt dan een code; hier leg je vast welk gebied of middel dat is. Dit geeft zelf geen rechten."),
      h("div", { class: "split-even" },
        block("areas", "Gebieden", "gebied", c.areas, c.area_scopes.map((x) => ({ code: x.area_code, target: x.hierarchy_id }))),
        block("equipment", "Middelen", "middel", c.equipment, c.equipment_scopes.map((x) => ({ code: x.equipment_code, target: x.equipment_id })))));
  } catch (e) { if (current()) toon(kop(TITLE), h("p", { class: "foutmelding", role: "alert" }, (e as Error).message), h("button", { class: "knop", onclick: scopemapping }, "Opnieuw proberen")); }
}

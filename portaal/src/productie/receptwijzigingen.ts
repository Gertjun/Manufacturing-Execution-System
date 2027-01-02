import { disclosure, formatDateTime, h, toon, vastHouden, melding, vraag, laden } from "../../../gedeeld/ui";
import { haal, stuur, heeftProductRecht } from "../basis";
import { kop as pageHeading, tabel } from "../kwaliteit/schermen";
import { formatExactDecimal as dec, readableUnit } from "../../../gedeeld/notatie";

// #120.6 (D124/C7): gecontroleerde wijzigingen van een gestarte Control Recipe. Eén scherm voor
// aanvragers (Manufacturing Operations) en goedkeurders (Process Engineering, Kwaliteit). Alles wat
// mag, bepaalt de database: klasse, vereiste goedkeuringen, vingerafdruk en of een onderdeel nog
// niet is uitgevoerd. Matrix in docs/mes/CONTROL-RECIPE-EXECUTION.md §15; klasse 1 en 2 in §17 (#149):
// een aanpasbare instructie (klasse 2) is direct actief; uitvoeringskeuzes (klasse 1) maakt de uitvoerder in het invoerscherm.

type Rol = "engineering" | "quality";
type Waarde = Record<string, string | null>;
interface Besluit { role: Rol; decision: "approved" | "rejected"; by: string; at: string; reason: string | null }
interface Aanvraag { id: string; batchnummer: string; batch_id: string; job_order_code: string; control_recipe_code: string; base_revision: number;
  mbr_revision: number; change_class: number; item_kind: string; item_code: string; limit_category: string | null; element_code: string | null;
  processtap_code: string | null; unit: string | null; old_value: Waarde; new_value: Waarde; reason: string; required_approvals: Rol[];
  fingerprint: string; requested_by: string; requested_at: string; status: string; closed_by: string | null; closed_at: string | null;
  closed_reason: string | null; own: boolean; result_revision: number | null; decisions: Besluit[]; can_decide: Rol[] }
interface Batch { batch_id: string; batchnummer: string; job_order_code: string; product_code: string; control_recipe_code: string;
  current_revision: number; open_change_id: string | null }
interface Kandidaat { id: string; code: string; revision: number; name: string }
interface Onderdeel { item_kind: string; item_code: string; limit_category: string | null; label: string; change_class: number;
  required_approvals: Rol[]; unit: string | null; old_value: Waarde; element_code: string | null; processtap_code: string | null;
  executed: boolean; candidates: Kandidaat[] | null }
interface Context { batch_id: string; control_recipe_code: string; revision: number; baseline: string; in_execution: boolean;
  open_change_id: string | null; items: Onderdeel[] }

const tijd = (t: string | null) => formatDateTime(t);
const SOORT: Record<string, string> = { target: "Doelwaarde", operating_tolerance: "Bedieningstolerantie", process_limit: "Procesgrens",
  specification_limit: "Specificatiegrens", statistical_control_limit: "Statistische regelgrens" };
const ROL: Record<Rol, string> = { engineering: "Process Engineering", quality: "Kwaliteit" };
const STATUS: Record<string, string> = { requested: "Wacht op goedkeuring", activated: "Doorgevoerd", rejected: "Afgewezen",
  withdrawn: "Ingetrokken", superseded: "Vervangen door aangepaste aanvraag", expired: "Vervallen: het recept was intussen veranderd" };
const KLASSE: Record<number, string> = { 1: "1, keuze binnen het recept", 2: "2, instructietekst zonder gevolg voor het product",
  3: "3, proceswaarde of geplande hoeveelheid", 4: "4, gevolg voor de kwaliteit of ander materiaal", 5: "5, niet te wijzigen" };

const onderdeelNaam = (kind: string, code: string, cat: string | null) =>
  kind === "parameter_limit" ? `${code} · ${SOORT[cat ?? ""] ?? cat}` : kind === "material_quantity" ? `${code} · geplande hoeveelheid`
  : kind === "instruction" ? `${code} · instructietekst` : kind === "execution_option" ? `${code} · uitvoeringskeuze` : `${code} · materiaal`;
function waardeTekst(kind: string, w: Waarde, eenheid: string | null, kandidaten?: Kandidaat[] | null): string {
  const e = eenheid ? " " + readableUnit(eenheid) : "";
  if (kind === "instruction") return w.text ?? "";
  if (kind === "execution_option") {
    const grenzen = (w.limits ?? w) as unknown as Record<string, Waarde>;
    const delen = Object.entries(grenzen).filter(([, v]) => v && typeof v === "object")
      .map(([cat, v]) => `${SOORT[cat] ?? cat} ${v.target_value != null ? dec(v.target_value) : `${v.lower_value != null ? dec(v.lower_value) : "–"} tot ${v.upper_value != null ? dec(v.upper_value) : "–"}`}${e}`);
    return (w.option_name ? `keuze ${w.option_name}: ` : "") + delen.join(" · ");
  }
  if (kind === "parameter_limit") {
    if (w.target_value != null) return dec(w.target_value) + e;
    return `${w.lower_value != null ? dec(w.lower_value) : "–"} tot ${w.upper_value != null ? dec(w.upper_value) : "–"}${e}`;
  }
  if (kind === "material_quantity") return (w.quantity != null ? dec(w.quantity) : "") + e;
  const k = kandidaten?.find(x => x.id === w.material_version_id);
  return k ? `${k.code} rev. ${k.revision}` : "materiaalversie " + String(w.material_version_id ?? "").slice(0, 8);
}

/** Vraag de nieuwe waarde in de vorm van het onderdeel. Decimalen met punt of komma; exact als tekst naar de server. */
async function nieuweWaarde(o: Pick<Onderdeel, "item_kind" | "item_code" | "limit_category" | "unit" | "old_value" | "candidates" | "change_class">,
  titel: string, reden?: string): Promise<{ waarde: Waarde; reden: string; klasse: number; wachtwoord: string } | null> {
  const getal = (naam: string, label: string, oud: string | null | undefined) => oud == null ? [] :
    [{ naam, label: `${label} (nu ${oud}${o.unit ? " " + readableUnit(o.unit) : ""})`, type: "getal" }];
  const velden = o.item_kind === "instruction"
    ? [{ naam: "text", label: "Nieuwe instructietekst", type: "tekstvak", maxLengte: 10000, waarde: o.old_value.text ?? "" }]
    : o.item_kind === "parameter_limit"
    ? [...getal("target_value", "Nieuwe doelwaarde", o.old_value.target_value), ...getal("lower_value", "Nieuwe ondergrens", o.old_value.lower_value),
       ...getal("upper_value", "Nieuwe bovengrens", o.old_value.upper_value)]
    : o.item_kind === "material_quantity"
    ? getal("quantity", "Nieuwe geplande hoeveelheid", o.old_value.quantity)
    : [{ naam: "material_version_id", label: "Vervangend materiaal (zelfde eenheid)",
         opties: [["", "Maak een keuze"] as [string, string], ...(o.candidates ?? []).map(k => [k.id, `${k.code} rev. ${k.revision} · ${k.name}`] as [string, string])] }];
  const r = await vraag(titel, [...velden,
    { naam: "klasse", label: "Klasse van de wijziging", opties: [["", "Maak een keuze"], ...[2, 3, 4].map(k => [String(k), KLASSE[k]] as [string, string])],
      waarde: String(o.change_class), hint: "Past de klasse niet bij de wijziging, dan wordt er niets aangevraagd." },
    { naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000, waarde: reden },
    { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], "Aanvragen",
    "Een afwijkende meting of ander materiaalgebruik leg je gewoon vast bij de uitvoering; dat is geen receptwijziging.");
  if (!r) return null;
  const komma = (v: string | undefined) => v === undefined || v === "" ? null : v.replace(",", ".");
  const waarde: Waarde = o.item_kind === "instruction" ? { text: r.text } : o.item_kind === "parameter_limit"
    ? { target_value: komma(r.target_value), lower_value: komma(r.lower_value), upper_value: komma(r.upper_value) }
    : o.item_kind === "material_quantity" ? { quantity: komma(r.quantity) ?? "" } : { material_version_id: r.material_version_id };
  return { waarde, reden: r.reden, klasse: Number(r.klasse), wachtwoord: r.wachtwoord };
}

export async function receptwijzigingen(alleen_open = true, batch_id?: string): Promise<void> {
  const actueel = vastHouden();
  const kop = pageHeading("Wijzigingen Control Recipe");
  toon(kop, laden());
  const aanvrager = heeftProductRecht("control_recipe.change.request");
  try {
    const [aanvragen, batches, ctx] = await Promise.all([
      haal<Aanvraag[]>("/control-recipe-changes?open=" + String(alleen_open)),
      aanvrager ? haal<Batch[]>("/control-recipe-changes/batches") : Promise.resolve([] as Batch[]),
      batch_id ? haal<Context>("/control-recipe-changes/batches/" + batch_id) : Promise.resolve(null)]);
    if (!actueel()) return;
    const opnieuw = () => actueel() ? receptwijzigingen(alleen_open, batch_id) : undefined;
    const fout = (e: unknown) => { if (actueel()) melding((e as Error).message, "fout"); };

    const aanvragenVoor = async (b: Context, o: Onderdeel, vervangt?: Aanvraag) => {
      const r = await nieuweWaarde(o, (vervangt ? "Aanvraag aanpassen · " : "Wijziging aanvragen · ") + onderdeelNaam(o.item_kind, o.item_code, o.limit_category), vervangt?.reason);
      if (!r) return;
      try {
        const uit = await stuur<{ status: string; revision?: number }>("POST", "/control-recipe-changes", { id: crypto.randomUUID(), batch_id: b.batch_id, item_kind: o.item_kind, item_code: o.item_code,
          limit_category: o.limit_category, change_class: r.klasse, new_value: r.waarde, reason: r.reden, supersedes_id: vervangt?.id ?? null, password: r.wachtwoord });
        melding(uit.status === "activated" ? `Aangepast: nieuwe revisie ${uit.revision}`
          : vervangt ? "Aangepaste aanvraag ingediend; opnieuw goedkeuren" : "Wijziging aangevraagd", "ok");
        await opnieuw();
      } catch (e) { fout(e); }
    };
    const beslis = async (a: Aanvraag, rol: Rol, goed: boolean) => {
      const r = await vraag(`${goed ? "Goedkeuren" : "Afwijzen"} namens ${ROL[rol]}`, [
        ...(goed ? [] : [{ naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000 }]),
        { naam: "wachtwoord", label: "Je wachtwoord (bevestiging)", type: "password" }], goed ? "Goedkeuren" : "Afwijzen",
        `${a.batchnummer} · ${onderdeelNaam(a.item_kind, a.item_code, a.limit_category)}: ${waardeTekst(a.item_kind, a.old_value, a.unit)} → ${waardeTekst(a.item_kind, a.new_value, a.unit)}. `
        + "Je beslist over precies deze aanvraag; is ze intussen aangepast, dan wordt je besluit geweigerd.");
      if (!r) return;
      try {
        const uit = await stuur<{ status: string; revision?: number; reason?: string }>("POST", `/control-recipe-changes/${a.id}/${goed ? "approve" : "reject"}`,
          goed ? { role: rol, fingerprint: a.fingerprint, password: r.wachtwoord } : { role: rol, fingerprint: a.fingerprint, reason: r.reden, password: r.wachtwoord });
        melding(uit.status === "activated" ? `Geactiveerd: nieuwe revisie ${uit.revision}` : uit.status === "expired" ? "Vervallen: " + uit.reason
          : uit.status === "rejected" ? "Aanvraag afgewezen" : "Goedgekeurd; wacht op de andere goedkeuring", uit.status === "expired" ? "fout" : "ok");
        await opnieuw();
      } catch (e) { fout(e); }
    };
    const intrekken = async (a: Aanvraag) => {
      const r = await vraag("Aanvraag intrekken", [{ naam: "reden", label: "Reden", type: "tekstvak", maxLengte: 2000 }], "Intrekken");
      if (!r) return;
      try { await stuur("POST", `/control-recipe-changes/${a.id}/withdraw`, { reason: r.reden }); melding("Aanvraag ingetrokken", "ok"); await opnieuw(); }
      catch (e) { fout(e); }
    };
    const aanpassen = async (a: Aanvraag) => {
      try {
        const c = await haal<Context>("/control-recipe-changes/batches/" + a.batch_id);
        const o = c.items.find(x => x.item_kind === a.item_kind && x.item_code === a.item_code && x.limit_category === a.limit_category);
        if (o) await aanvragenVoor(c, o, a); else melding("Dit onderdeel is niet meer wijzigbaar", "fout");
      } catch (e) { fout(e); }
    };

    const roles = (list: Rol[]) => list.map(r => ROL[r]).join(" en ");
    const kaart = (a: Aanvraag) => h("section", { class: "blok receptwijziging offline-zaak", "data-id": a.id },
      h("div", { class: "case-main" },
        h("h2", {}, `${a.batchnummer} · ${onderdeelNaam(a.item_kind, a.item_code, a.limit_category)}`),
        h("p", { class: "wijziging-waarden" }, h("strong", {}, "Van "), waardeTekst(a.item_kind, a.old_value, a.unit), h("strong", {}, " naar "), waardeTekst(a.item_kind, a.new_value, a.unit)),
        h("p", {}, `Reden: ${a.reason}`),
        h("p", { class: "sub" }, `Aangevraagd door ${a.requested_by} op ${tijd(a.requested_at)}. Goedkeuring nodig: ${a.required_approvals.length ? roles(a.required_approvals) : "geen, het recept staat dit toe"}.`),
        a.decisions.length ? h("ul", { class: "besluiten" }, a.decisions.map(d =>
          h("li", {}, `${ROL[d.role]}: ${d.decision === "approved" ? "goedgekeurd" : "afgewezen"} door ${d.by} op ${tijd(d.at)}${d.reason ? `. Reden: ${d.reason}` : ""}`))) : null,
        a.status !== "requested" ? h("p", { class: "sub" }, `${STATUS[a.status]}${a.closed_by ? " door " + a.closed_by : ""} op ${tijd(a.closed_at)}`
          + `${a.result_revision ? `, nieuwe revisie ${a.result_revision}` : ""}${a.closed_reason ? `. ${a.closed_reason}` : ""}`) : null,
        disclosure("Technische gegevens", h("p", {}, `${a.control_recipe_code} revisie ${a.base_revision} · Master Recipe revisie ${a.mbr_revision} · klasse ${a.change_class}`
          + `${a.element_code ? " · receptfase " + a.element_code : ""}${a.processtap_code ? " · processtap " + a.processtap_code : ""}`))),
      h("div", { class: "case-side" }, h("p", {}, h("strong", { class: a.status === "requested" ? "attention-text" : undefined }, STATUS[a.status] ?? a.status)),
        a.status === "requested" && (a.can_decide.length || a.own) ? h("div", { class: "case-buttons" },
          a.can_decide.flatMap(rol => [
            h("button", { class: "knop knop-hoofd", onclick: () => beslis(a, rol, true) }, `Goedkeuren (${ROL[rol]})`),
            h("button", { class: "knop", onclick: () => beslis(a, rol, false) }, `Afwijzen (${ROL[rol]})`)]),
          a.own ? [h("button", { class: "knop", onclick: () => aanpassen(a) }, "Aanpassen"),
                   h("button", { class: "knop", onclick: () => intrekken(a) }, "Intrekken")] : []) : null));

    const contextBlok = (c: Context, b?: Batch) => h("section", { class: "blok", id: "wijziging-context" },
      h("h2", {}, `Wat wil je wijzigen in ${b?.batchnummer ?? c.control_recipe_code}?`),
      c.open_change_id ? h("p", { class: "attention-text", role: "status" }, "Er loopt al een aanvraag voor deze batch. Pas die aan of trek haar in.") : null,
      tabel(["Onderdeel", "Nu", "Stap", "Goedkeuring door", ""], c.items.map(o => [
        onderdeelNaam(o.item_kind, o.item_code, o.limit_category),
        waardeTekst(o.item_kind, o.old_value, o.unit, o.candidates),
        o.processtap_code ?? "Hele batch",
        o.required_approvals.length ? roles(o.required_approvals) : "Niet nodig",
        o.executed ? h("span", { class: "sub" }, "Al uitgevoerd of bezig")
          : c.open_change_id ? "" : h("button", { class: "knop", onclick: () => aanvragenVoor(c, o) }, "Wijzigen")])));

    const picker = h("select", { id: "change-batch", onchange: () => receptwijzigingen(alleen_open, picker.value || undefined) },
      h("option", { value: "" }, "Kies een batch"), batches.map(b => h("option", { value: b.batch_id, selected: b.batch_id === batch_id },
        `${b.batchnummer} · ${b.product_code}${b.open_change_id ? " · aanvraag loopt" : ""}`))) as HTMLSelectElement;
    toon(pageHeading("Wijzigingen Control Recipe", "Het recept van een batch die al loopt wijzigen. Het Master Recipe verandert niet.",
        h("button", { class: "knop", onclick: () => receptwijzigingen(!alleen_open, batch_id) }, alleen_open ? "Ook gesloten tonen" : "Alleen open tonen")),
      h("h2", { class: "tussenkop" }, alleen_open ? "Open aanvragen" : "Alle aanvragen"),
      aanvragen.length ? h("div", { class: "case-list" }, aanvragen.map(kaart)) : h("p", { class: "leeg" }, alleen_open ? "Er zijn geen open aanvragen." : "Er zijn geen aanvragen."),
      aanvrager ? h("div", {}, h("h2", { class: "tussenkop" }, "Nieuwe aanvraag"),
        batches.length ? h("div", { class: "filters" }, h("label", { class: "filter", for: "change-batch" }, "Lopende batch", picker))
          : h("p", { class: "leeg" }, "Er loopt geen batch waarvan je het recept mag wijzigen.")) : null,
      ctx ? contextBlok(ctx, batches.find(b => b.batch_id === batch_id)) : null);
  } catch (e) {
    if (actueel()) toon(kop, h("p", { class: "foutmelding", role: "alert" }, (e as Error).message));
  }
}

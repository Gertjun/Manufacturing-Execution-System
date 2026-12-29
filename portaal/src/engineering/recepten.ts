// 113.3: Master Recipes als lijst, met één pagina per revisie (D208). Geen impliciete kopie van receptinhoud, vrijgave of
// historische mutaties; kopiëren is een bewuste keuze per revisie (W46-02-I) en legt de herkomst vast.
import { disclosure, h, laden, melding, moreMenu, toon, vastHouden, vraag, type VraagVeld } from "../../../gedeeld/ui"; // naam-ok: bestaande namen uit gedeeld
import { haal, stuur, sessie, magReceptconcept } from "../basis";
import { kop, tabel } from "../kwaliteit/schermen";
import { STATUS, latestRound, loadCatalog, loadProduct, nextStep, statusLabel, type Product, type ProductRecipes, type Recipe, type Version } from "./catalog";
import { procedurePane } from "./procedure";
import { contentPane } from "./inhoud";
import { mocPane } from "./moc";
import { recipeParts } from "./recipe-parts";
import { type ReviewReasonEvidence, reviewRejectionReasons } from "./moc-presentatie";

const filter = { product: "", search: "" };
const recipeLink = (v: Version) => `#/engineering/recepten/${v.id}`;
const textFields = (v?: Version): VraagVeld[] => [ // naam-ok: bestaand type
  { naam: "name", label: "Naam", waarde: v?.name, maxLengte: 250 },
  { naam: "description", label: "Beschrijving", type: "tekstvak", waarde: v?.description, maxLengte: 10000, optioneel: true }];

export async function recepten(versionId?: string) {
  const validRoute = vastHouden(), token = sessie.token, hash = location.hash;
  const current = () => validRoute() && sessie.token === token && location.hash === hash;
  if (!magReceptconcept()) return;
  toon(kop("Master Recipes"), laden());
  let catalog: ProductRecipes[];
  try { catalog = await loadCatalog((p) => p.can_edit); }
  catch (e) { if (current()) toon(h("p", { class: "foutmelding", role: "alert" }, (e as Error).message), h("button", { class: "knop", onclick: () => recepten(versionId) }, "Opnieuw proberen")); return; }
  if (!current()) return;
  if (versionId) {
    const group = catalog.find((g) => g.recipes.some((r) => r.versions.some((v) => v.id === versionId)));
    if (group) return recipePage(group, versionId, current);
    toon(h("p", { class: "terug" }, h("a", { href: "#/engineering/recepten" }, "Master Recipes")), kop("Recept niet gevonden", "Dit recept bestaat niet, of je mag het niet beheren."));
    return;
  }
  recipeList(catalog, current);
}

/** Vraagt de gegevens, slaat op en opent daarna de nieuwe of gewijzigde revisie. */
async function saveForm(title: string, fields: VraagVeld[], button: string, explain: string | undefined, current: () => boolean, run: (r: Record<string, string>) => Promise<void>) { // naam-ok: bestaand type
  const r = await vraag(title, fields, button, explain);
  if (!r || !current() || !magReceptconcept()) return;
  try { await run(r); } catch (e) { if (current()) melding((e as Error).message, "fout"); }
}
async function openVersion(product: Product, match: (r: Recipe) => boolean) {
  const group = await loadProduct(product);
  const recipe = group.recipes.find(match);
  const latest = recipe && [...recipe.versions].sort((a, b) => b.revision - a.revision)[0];
  if (latest) location.hash = recipeLink(latest);
}

function recipeList(catalog: ProductRecipes[], current: () => boolean) {
  const products = catalog.map((g) => g.product);
  const picker = h("select", { id: "recipe-product", "aria-label": "Product" }, h("option", { value: "" }, "Alle producten"),
    products.map((p) => h("option", { value: p.id, selected: p.id === filter.product }, `${p.code} – ${p.name}`)));
  const search = h("input", { type: "search", id: "recipe-search", placeholder: "Code, naam of stand", value: filter.search, autocomplete: "off" });
  const list = h("div", {});
  const order = ["draft", "in_review", "approved"];
  function render() {
    filter.product = picker.value; filter.search = search.value;
    const term = search.value.trim().toLocaleLowerCase("nl-NL");
    const rows = catalog.filter((g) => !picker.value || g.product.id === picker.value).flatMap((g) => g.recipes.flatMap((r) => r.versions.map((v) => ({ g, r, v }))))
      .filter(({ g, r, v }) => [g.product.code, g.product.name, r.code, v.name, `revisie ${v.revision}`, STATUS[v.lifecycle_status]].join(" ").toLocaleLowerCase("nl-NL").includes(term))
      // Waar nog iets mee moet gebeuren staat bovenaan.
      .sort((a, b) => Number(order.includes(b.v.lifecycle_status)) - Number(order.includes(a.v.lifecycle_status)) || a.r.code.localeCompare(b.r.code, "nl", { numeric: true }) || b.v.revision - a.v.revision);
    list.replaceChildren(rows.length
      ? tabel(["Recept", "Revisie", "Naam", "Product", "Stand", "Wat nu"], rows.map(({ g, r, v }) => [
          h("a", { class: "sterk", href: recipeLink(v), "aria-label": `${r.code} revisie ${v.revision}` }, r.code), String(v.revision), v.name, g.product.name,
          statusLabel(v.lifecycle_status), nextStep(v.lifecycle_status, latestRound(g.rounds, v))]))
      : h("p", { class: "leeg" }, products.length ? "Geen recepten gevonden." : "Er zijn geen producten waarvan jij de recepten mag beheren."));
  }
  picker.addEventListener("change", render); search.addEventListener("input", render);
  const create = () => saveForm("Nieuw recept", [
    { naam: "product", label: "Product", opties: [["", "Kies een product"], ...products.map((p) => [p.id, `${p.code} – ${p.name}`] as [string, string])], waarde: picker.value },
    { naam: "code", label: "Receptcode", maxLengte: 100 }, ...textFields()], "Aanmaken", "Je begint met een leeg concept. Verder bouwen op een bestaand recept? Open dat recept en kies Kopiëren.", current, async (r) => {
    await stuur("POST", "/recipes/", { product_id: r.product, code: r.code, name: r.name, description: r.description });
    melding("Recept aangemaakt", "ok");
    const product = products.find((p) => p.id === r.product);
    if (product) await openVersion(product, (x) => x.code === r.code);
  });
  toon(kop("Master Recipes", null,
      products.length ? h("label", { class: "filter", for: "recipe-product" }, "Product", picker) : null,
      products.length ? h("label", { class: "filter", for: "recipe-search" }, "Zoeken", search) : null,
      products.length ? h("button", { class: "knop knop-hoofd", type: "button", onclick: () => create() }, "Nieuw recept") : null), list);
  render();
}

/** Eén revisie: links de onderdelen, rechts het gekozen onderdeel. */
function recipePage(first: ProductRecipes, versionId: string, current: () => boolean) {
  const root = h("div", { class: "recipe-page" });
  const parts = recipeParts(versionId);
  let generation = 0;
  function draw(group: ProductRecipes, records: Set<string>) {
    const g = ++generation, active = () => current() && g === generation;
    const recipe = group.recipes.find((r) => r.versions.some((v) => v.id === versionId));
    const v = recipe?.versions.find((x) => x.id === versionId);
    if (!recipe || !v) { root.replaceChildren(h("p", { class: "leeg" }, "Deze revisie bestaat niet meer.")); return; }
    const versions = [...recipe.versions].sort((a, b) => b.revision - a.revision), latest = versions[0], draft = v.lifecycle_status === "draft";
    const round = latestRound(group.rounds, v);
    const refresh = async () => {
      if (!active()) return;
      const open = new Set(Array.from(root.querySelectorAll<HTMLDetailsElement>("details[data-record-key][open]")).map((e) => e.dataset.recordKey!));
      const scroll = window.scrollY;
      try {
        const next = await loadProduct(group.product);
        if (!active()) return;
        parts.afterLoad(() => window.scrollTo({ top: scroll }));
        draw(next, open);
      } catch (e) { if (active()) melding((e as Error).message, "fout"); }
    };
    const copy = (path: string, body: (r: Record<string, string>) => object, done: string, code?: string) => async (r: Record<string, string>) => {
      await stuur("POST", path, body(r)); melding(done, "ok"); await openVersion(group.product, (x) => (code ? x.code === code : x.code === r.code));
    };
    const copyRevision = () => saveForm(`Kopiëren als nieuwe revisie van ${recipe.code}`, textFields(v), "Kopie maken", "Je krijgt een concept met dezelfde inhoud. Goedkeuringen gaan niet mee.", active,
      copy(`/recipes/versions/${v.id}/copy`, (r) => ({ expected_change_no: v.change_no, expected_revision: latest.revision, name: r.name, description: r.description }), "Kopie gemaakt als nieuwe revisie", recipe.code));
    const copyRecipe = () => saveForm("Kopiëren als nieuw recept", [{ naam: "code", label: "Receptcode", maxLengte: 100 }, ...textFields(v)], "Kopie maken", "Je krijgt een concept met dezelfde inhoud. Goedkeuringen gaan niet mee.", active,
      copy(`/recipes/versions/${v.id}/copy`, (r) => ({ expected_change_no: v.change_no, new_code: r.code, name: r.name, description: r.description }), "Kopie gemaakt als nieuw recept"));
    const emptyRevision = () => saveForm("Nieuwe lege revisie", textFields(latest), "Aanmaken", "Een lege revisie begint zonder inhoud. Wil je verder bouwen, kies dan Kopiëren.", active,
      copy(`/recipes/${recipe.id}/versions`, (r) => ({ expected_revision: latest.revision, name: r.name, description: r.description }), "Nieuwe revisie aangemaakt", recipe.code));
    const rename = () => saveForm("Naam en beschrijving wijzigen", textFields(v), "Opslaan", undefined, active, async (r) => {
      await stuur("PATCH", `/recipes/versions/${v.id}`, { expected_change_no: v.change_no, name: r.name, description: r.description });
      melding("Receptgegevens opgeslagen", "ok"); await refresh();
    });
    const item = (text: string, run: () => unknown) => h("button", { type: "button", class: "knop", onclick: () => { void run(); } }, text);
    const revisions = h("select", { id: "recipe-revision", onchange: () => { location.hash = `#/engineering/recepten/${revisions.value}`; } },
      versions.map((x) => h("option", { value: x.id, selected: x.id === v.id }, `Revisie ${x.revision} (${(STATUS[x.lifecycle_status] ?? x.lifecycle_status).toLocaleLowerCase("nl")})`))) as HTMLSelectElement;
    // 70: afgewezen? Dan staat bovenaan wat er mis is, wie het zei en wat er nu moet gebeuren.
    const rejection = h("div", {});
    if (round?.rejected_domains?.length && draft) {
      void haal<ReviewReasonEvidence & { decisions: { decided_at?: string; reviewer_id?: string }[]; labels?: Record<string, string> }>(`/recipes/reviews/${encodeURIComponent(round.round_id)}`).then((dossier) => {
        if (!active()) return;
        rejection.replaceChildren(h("section", { class: "blok recipe-rejection", role: "status" }, h("h2", {}, `Afgewezen in ronde ${round.round_no}. Pas het recept aan en dien het opnieuw in.`),
          h("ul", {}, reviewRejectionReasons(round, dossier).map((reason) => h("li", {}, reason)))));
      }).catch(() => { if (active()) rejection.replaceChildren(h("p", { class: "sub" }, "De reden van de afwijzing kon niet worden opgehaald.")); });
    }
    const productVersions = group.recipes.flatMap((r) => r.versions.map((x) => ({ id: x.id, label: `${r.code} revisie ${x.revision} – ${x.name} (${(STATUS[x.lifecycle_status] ?? x.lifecycle_status).toLocaleLowerCase("nl")})` })));
    parts.reset();
    const body = h("div", { class: "recipe-body" },
      procedurePane(v, active, refresh, parts, records),
      contentPane(v, group.product.id, active, refresh, productVersions, parts, records),
      mocPane(v, versions, active, refresh, parts));
    root.dataset.changeNo = String(v.change_no);
    root.replaceChildren(
      h("p", { class: "terug" }, h("a", { href: "#/engineering/recepten" }, "Master Recipes")),
      kop(`${recipe.code} · revisie ${v.revision}`,
        h("span", { class: "fact-line" }, statusLabel(v.lifecycle_status), h("span", {}, v.name), h("span", {}, group.product.name),
          nextStep(v.lifecycle_status, round) ? h("span", {}, nextStep(v.lifecycle_status, round)) : null),
        versions.length > 1 ? h("label", { class: "filter", for: "recipe-revision" }, "Revisie", revisions) : null,
        draft ? h("button", { type: "button", class: "knop knop-hoofd", onclick: () => parts.select("moc") }, "Indienen ter beoordeling") : h("button", { type: "button", class: "knop knop-hoofd", onclick: () => copyRevision() }, "Kopiëren om te wijzigen"),
        moreMenu(`${recipe.code} revisie ${v.revision}`, [draft ? item("Naam en beschrijving", rename) : null, draft ? item("Kopiëren als nieuwe revisie", copyRevision) : null, item("Kopiëren als nieuw recept", copyRecipe), item("Nieuwe lege revisie", emptyRevision)])),
      rejection,
      v.description ? h("p", { class: "sub recipe-description" }, v.description) : "",
      h("div", { class: "recipe-layout" }, parts.nav, h("section", { class: "blok engineering-kaart recipe-content" }, body)),
      h("div", { class: "recipe-technical" }, disclosure("Technische gegevens",
        h("p", {}, `Wijzigingsteller ${v.change_no} · revisie-ID ${v.id}`),
        v.copied_from ? h("p", { class: "copy-origin" }, `Kopie van ${v.copied_from.code} revisie ${v.copied_from.revision} (wijzigingsteller ${v.copied_from.change_no})`) : null)));
    toon(root);
  }
  draw(first, new Set());
}

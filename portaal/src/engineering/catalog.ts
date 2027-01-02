// Alle recepten en beoordelingsrondes van de producten waar deze persoon over gaat; gedeeld door Overzicht, Master Recipes en Receptbeoordelingen (D208).
import { h } from "../../../gedeeld/ui";
import { haal } from "../basis";
import { reviewDomains, type ReviewInboxRow } from "./moc-presentatie";

export interface Product { id: string; code: string; name: string; can_edit: boolean; can_review: boolean }
export interface Version { id: string; revision: number; name: string; description: string; change_no: number; lifecycle_status: string;
  copied_from?: { code: string; revision: number; change_no: number } }
export interface Recipe { id: string; code: string; versions: Version[] }
export interface Round extends ReviewInboxRow { master_recipe_id: string; recipe_code: string; revision: number; name: string }
export interface ProductRecipes { product: Product; recipes: Recipe[]; rounds: Round[] | null }

export const STATUS: Record<string, string> = { draft: "Concept", in_review: "Ter beoordeling", approved: "Goedgekeurd, nog vrij te geven", released: "Vrijgegeven", superseded: "Vervangen", withdrawn: "Ingetrokken" };
export const statusLabel = (status: string) => h("span", { class: `label recipe-status-${status}` }, STATUS[status] ?? status);
export const domainList = (domains: string[]) => domains.map((d) => reviewDomains[d] ?? d).join(", ");

export async function loadProduct(product: Product): Promise<ProductRecipes> {
  const id = encodeURIComponent(product.id);
  const [recipes, rounds] = await Promise.all([product.can_edit ? haal<Recipe[]>(`/recipes/?product_id=${id}`) : Promise.resolve([]),
    haal<Round[]>(`/recipes/reviews?product_id=${id}`).catch(() => null)]);
  return { product, recipes, rounds };
}
export async function loadCatalog(use: (p: Product) => boolean): Promise<ProductRecipes[]> {
  return Promise.all((await haal<Product[]>("/recipes/products")).filter(use).map(loadProduct));
}
/** De laatste ronde van een revisie; null als er geen is of de stand intussen is veranderd. */
export function latestRound(rounds: Round[] | null, v: Version): Round | null {
  const row = (rounds ?? []).filter((x) => x.recipe_version_id === v.id).sort((a, b) => b.round_no - a.round_no)[0];
  return row && row.lifecycle_status === v.lifecycle_status && (v.lifecycle_status !== "in_review" || row.change_no === v.change_no) ? row : null;
}
/** Wie er nu iets moet doen met deze revisie. */
export function nextStep(status: string, round: Round | null): string {
  if (status === "in_review" && round) {
    const pending = round.required_reviews.filter((d) => !round.approved_domains.includes(d));
    const mine = round.my_pending_domains.filter((d) => pending.includes(d));
    return mine.length ? `Jij beoordeelt namens ${domainList(mine)}` : `Wacht op ${domainList(pending)}`;
  }
  if (status === "draft") return round?.rejected_domains?.length ? `Afgewezen door ${domainList(round.rejected_domains)}: aanpassen en opnieuw indienen` : "Afmaken en indienen";
  if (status === "approved") return "Formeel vrijgeven";
  return "";
}

// H4 (45, 60, 96): dezelfde regel met recept, order en lot in het portaal en op het invoerscherm.
export interface WorkContext { product: string | null; product_name: string | null; recipe: string | null; recipe_name: string | null; recipe_revision: number | null; order: string | null; lot: string | null }
export const workContextText = (c: WorkContext | null | undefined, options: { product?: boolean; lot?: boolean } = {}): string => !c ? "" : [
  options.product && c.product ? c.product : null,
  c.recipe ? `Recept ${c.recipe} revisie ${c.recipe_revision}` : null,
  c.order ? `Order ${c.order}` : null,
  options.lot && c.lot ? `Lot ${c.lot}` : null,
].filter(Boolean).join(" · ");

import { Type } from "@fastify/type-provider-typebox";
import { lees, type Db } from "../db.js";

/** H4 (45, 60, 96): product, recept met revisie en productieorder bij een batch; alleen om te tonen. */
export const WorkContext = Type.Object({
  product: Type.Union([Type.String(), Type.Null()]), product_name: Type.Union([Type.String(), Type.Null()]),
  recipe: Type.Union([Type.String(), Type.Null()]), recipe_name: Type.Union([Type.String(), Type.Null()]), recipe_revision: Type.Union([Type.Integer(), Type.Null()]),
  order: Type.Union([Type.String(), Type.Null()]), lot: Type.Union([Type.String(), Type.Null()]),
}, { description: "Product, recept met revisie, productieorder en lot van de batch, om te tonen (H4)" });

/** Vult work_context bij rijen die de persoon al mag zien, op batchnummer of op het nummer van een rechtstreeks lot (D199). Andere rijen blijven zoals ze zijn. */
export async function withWorkContext<T extends object>(db: Db, rows: T[], numberOf: (row: T) => string | null | undefined): Promise<T[]> {
  const numbers = [...new Set(rows.map(numberOf).filter((n): n is string => !!n))];
  if (!numbers.length) return rows;
  const found = await lees<Record<string, string | number | null>>(db, "SELECT * FROM batch_work_context($1::text[])", [numbers]);
  const context = new Map(found.map((x) => [x.batch_number, { product: x.product_code, product_name: x.product_name, recipe: x.recipe_code,
    recipe_name: x.recipe_name, recipe_revision: x.recipe_revision, order: x.order_code, lot: x.lot_number }]));
  return rows.map((row) => { const c = context.get(numberOf(row) ?? ""); return c ? { ...row, work_context: c } : row; });
}

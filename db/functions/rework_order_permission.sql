-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.rework_order_permission(p_actor uuid, p_batch uuid, p_lot uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT CASE WHEN p_batch IS NOT NULL AND p_lot IS NULL THEN
   EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND
     (authorization_permits(p_actor,'inspection.rework.order',NULL,b.product_id,NULL)
      OR authorization_permits(p_actor,'operations.rework.order',NULL,b.product_id,NULL)))
 WHEN p_lot IS NOT NULL AND p_batch IS NULL THEN
   EXISTS (SELECT 1 FROM lot WHERE id=p_lot)
   AND (
     (authorization_permits(p_actor,'inspection.rework.order',NULL,lot_product(p_lot),NULL)
      AND NOT EXISTS (SELECT 1 FROM lot_scope_products(p_lot) b WHERE true AND NOT authorization_permits(p_actor,'inspection.rework.order',NULL,b.product_id,NULL)))
     OR
     (authorization_permits(p_actor,'operations.rework.order',NULL,lot_product(p_lot),NULL)
      AND NOT EXISTS (SELECT 1 FROM lot_scope_products(p_lot) b WHERE true AND NOT authorization_permits(p_actor,'operations.rework.order',NULL,b.product_id,NULL)))
   )
 ELSE false END
$function$;

ALTER FUNCTION rework_order_permission(uuid,uuid,uuid) SET search_path=pg_catalog,fabriek,pg_temp;

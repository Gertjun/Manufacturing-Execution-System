-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.gewicht_per_item(p_product uuid, p_stap uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    SELECT p.batchgewicht_kg * CASE WHEN product_step_level(p.id, s.id) = 'lot' THEN product_lot_batches(p.id) ELSE 1 END
      FROM product p, processtap s WHERE p.id = p_product AND s.id = p_stap
$function$;

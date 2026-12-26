-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Hoeveel batches er in een lot gaan: de lotnorm uit het recept; 1 voor een recept dat rechtstreeks een lot maakt; zonder recept 4.
CREATE FUNCTION product_lot_batches(p_product uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN v.id IS NOT NULL AND recipe_is_direct_lot(v.id) THEN 1
                ELSE coalesce((SELECT l.nominal_batch_count FROM recipe_lot_rule l WHERE l.recipe_version_id=v.id),4) END
      FROM (SELECT product_recipe_version(p_product) AS id) v
$$;

REVOKE ALL ON FUNCTION product_lot_batches(uuid) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- #193 (D201): het niveau van een stap en de lotnorm volgens het nu geldende recept van het product. Alleen voor de capaciteitsschatting (K9).
CREATE FUNCTION product_recipe_version(p_product uuid) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.recipe_version_id FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id
     WHERE m.product_id=p_product AND r.recipe_version_id=recipe_effective_release(m.id,now(),now())
     ORDER BY r.effective_from DESC,r.released_at DESC LIMIT 1
$$;

REVOKE ALL ON FUNCTION product_recipe_version(uuid) FROM PUBLIC;

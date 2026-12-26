-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION product_step_level(p_product uuid,p_step uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT min(b.execution_level) FROM recipe_step_binding b WHERE b.recipe_version_id=product_recipe_version(p_product) AND b.processtap_id=p_step),
                    (SELECT s.niveau FROM processtap s WHERE s.id=p_step))
$$;

REVOKE ALL ON FUNCTION product_step_level(uuid,uuid) FROM PUBLIC;

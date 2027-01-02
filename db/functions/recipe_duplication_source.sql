-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Smalle persoonlijke leestoegang tot het herkomstbewijs.
CREATE FUNCTION recipe_duplication_source(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v
      JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT to_jsonb(o) INTO result FROM recipe_duplication_origin o WHERE o.recipe_version_id=p_version;
    RETURN result;
END $$;

REVOKE ALL ON FUNCTION recipe_duplication_source(uuid) FROM PUBLIC;

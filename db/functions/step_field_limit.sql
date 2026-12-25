-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De algemene stapgrens (per product als die er is), uitsluitend als voorstel voor de engineer.
CREATE FUNCTION step_field_limit(p_field uuid,p_product uuid) RETURNS TABLE(lower_limit numeric,upper_limit numeric)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN vp.veld_id IS NULL THEN v.grens_min ELSE vp.grens_min END,CASE WHEN vp.veld_id IS NULL THEN v.grens_max ELSE vp.grens_max END
      FROM veld v LEFT JOIN veld_product vp ON vp.veld_id=v.id AND vp.product_id=p_product WHERE v.id=p_field
$$;

REVOKE ALL ON FUNCTION step_field_limit(uuid,uuid),registration_by_recipe(uuid),registration_field_limits(uuid,uuid),recipe_field_limit_state(uuid,uuid,uuid),
    recipe_parameter_limit_clears_reason(),recipe_set_field_limit(uuid,integer,uuid,uuid,text,numeric,numeric,text,text) FROM PUBLIC;

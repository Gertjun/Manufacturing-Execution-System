-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_step_equipment(p_rev uuid,p_stap uuid)
RETURNS TABLE(requirement_code text,element_code text,equipment_id uuid,equipment_code text,status text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT * FROM control_recipe_equipment_for_scope(p_rev,control_recipe_step_scope(p_rev,p_stap))
$$;

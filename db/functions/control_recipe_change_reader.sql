-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_change_reader(p_actor uuid,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT control_recipe_change_permits(p_actor,'control_recipe.change.request',p_job)
        OR control_recipe_change_permits(p_actor,'control_recipe.change.approve.engineering',p_job)
        OR control_recipe_change_permits(p_actor,'control_recipe.change.approve.quality',p_job)
$$;

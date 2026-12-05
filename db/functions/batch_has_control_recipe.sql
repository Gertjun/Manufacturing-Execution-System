-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Uitvoering volgens de Control Recipe: er is een Control Recipe met minstens één gekoppelde stap.
CREATE FUNCTION batch_has_control_recipe(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch) AND s.processtap_id IS NOT NULL)
$$;

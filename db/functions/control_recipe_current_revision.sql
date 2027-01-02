-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Actuele revisie van de Control Recipe van een batch (laatste revisie).
CREATE FUNCTION control_recipe_current_revision(p_batch uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.id FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.batch_id=p_batch ORDER BY r.revision DESC LIMIT 1
$$;

REVOKE ALL ON FUNCTION control_recipe_current_revision(uuid),control_recipe_start_findings(uuid),control_recipe_start_baseline(uuid,uuid),control_recipe_execution_guard() FROM PUBLIC;

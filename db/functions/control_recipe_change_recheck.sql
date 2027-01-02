-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Hercontrole vóór activering: batch in uitvoering, basisrevisie nog actueel, onderdeel niet uitgevoerd.
CREATE FUNCTION control_recipe_change_recheck(p_change uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE c control_recipe_change%ROWTYPE;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    IF (SELECT status FROM job_order WHERE id=c.job_order_id)<>'in_execution' THEN RETURN 'Batch is niet meer in uitvoering'; END IF;
    IF control_recipe_current_revision(c.batch_id) IS DISTINCT FROM c.base_revision_id THEN RETURN 'Control Recipe is intussen gewijzigd'; END IF;
    IF control_recipe_change_executed(c.batch_id,control_recipe_change_target(c.base_revision_id,c.item_kind,c.item_code,c.limit_category)) THEN
        RETURN 'Onderdeel is intussen in uitvoering genomen';
    END IF;
    RETURN NULL;
END $$;

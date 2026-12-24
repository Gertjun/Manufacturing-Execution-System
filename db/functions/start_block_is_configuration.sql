-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een blokkade door instellingen: de batch heeft een Control Recipe en de actuele revisie legt voor deze
-- processtap niet precies één receptfase per batch vast. Zelfde regel als het invoerscherm en de nalevering.
CREATE OR REPLACE FUNCTION start_block_is_configuration(p_batch uuid, p_step uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT batch_has_control_recipe(p_batch)
       AND (SELECT count(*) FROM control_recipe_step s
             WHERE s.revision_id=control_recipe_current_revision(p_batch)
               AND s.processtap_id=p_step AND s.execution_level='batch')<>1
$$;

REVOKE ALL ON FUNCTION start_block_is_configuration(uuid,uuid), start_block_report_create(text,text,text,text,uuid),
    paper_fallback_create(uuid,text), start_block_overview(integer) FROM PUBLIC;

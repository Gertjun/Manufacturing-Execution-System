-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Elementcodes die bij een stap horen: de gekoppelde receptfase(n) en alle hogere niveaus daarboven.
CREATE FUNCTION control_recipe_step_scope(p_rev uuid,p_stap uuid) RETURNS text[]
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE up AS (
        SELECT e.id,e.parent_id,e.code FROM control_recipe_step s JOIN recipe_procedural_element e ON e.id=s.procedural_element_id
         WHERE s.revision_id=p_rev AND s.processtap_id=p_stap
        UNION
        SELECT e.id,e.parent_id,e.code FROM up JOIN recipe_procedural_element e ON e.id=up.parent_id)
    SELECT coalesce(array_agg(DISTINCT code ORDER BY code),'{}') FROM up
$$;

REVOKE ALL ON FUNCTION control_recipe_step_scope(uuid,uuid),control_recipe_step_instructions(uuid),control_recipe_step_equipment(uuid,uuid),
    control_recipe_instruction_confirm(uuid,uuid,text,text,timestamptz,uuid,uuid),control_recipe_completion_guard(),batch_execution_hold_guard(),
    batch_hold_set(uuid,uuid,text,text),batch_hold_release(uuid,uuid,text,text),control_recipe_phases_complete(uuid),
    control_recipe_job_end(uuid,text,uuid,text),control_recipe_progress(),control_recipe_batch_rejected(),control_recipe_batch_end(),control_recipe_state(uuid),
    control_recipe_execution_state_json(uuid),control_recipe_execution_state(uuid),control_recipe_execution_overview() FROM PUBLIC;

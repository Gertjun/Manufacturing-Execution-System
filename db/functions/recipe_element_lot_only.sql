-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.recipe_element_lot_only(p_element uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    WITH RECURSIVE sub AS (
        SELECT id FROM recipe_procedural_element WHERE id=p_element
        UNION ALL
        SELECT e.id FROM recipe_procedural_element e JOIN sub ON e.parent_id=sub.id
    )
    -- D199: bij een rechtstreeks lot plant de planner wel middelen en personeel voor de lotfasen.
    SELECT p_element IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element e JOIN recipe_direct_lot d ON d.recipe_version_id=e.recipe_version_id WHERE e.id=p_element)
       AND EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id)
       AND NOT EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id
                        WHERE b.execution_level IS DISTINCT FROM 'lot')
$function$;

COMMENT ON FUNCTION recipe_element_lot_only(uuid) IS
'D148: true when the recipe element only covers lot-level phases, so its requirements are not planned per job order.';
REVOKE ALL ON FUNCTION recipe_element_lot_only(uuid) FROM PUBLIC;

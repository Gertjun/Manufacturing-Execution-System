-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_transition_batch_projection(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE protected_elements AS (
        SELECT e.id,e.parent_id,e.code
        FROM recipe_procedural_element e
        LEFT JOIN recipe_step_binding b ON b.recipe_version_id=e.recipe_version_id AND b.procedural_element_id=e.id
        WHERE e.recipe_version_id=p_version AND e.kind='phase' AND b.execution_level IS DISTINCT FROM 'lot'
        UNION
        SELECT e.id,e.parent_id,e.code FROM recipe_procedural_element e
        JOIN protected_elements p ON p.parent_id=e.id WHERE e.recipe_version_id=p_version
    ), lot_elements AS (
        -- Keep unclassified and empty branches in the comparison.
        SELECT e.id,e.parent_id,e.code FROM recipe_procedural_element e
        JOIN recipe_step_binding b ON b.recipe_version_id=e.recipe_version_id AND b.procedural_element_id=e.id
        WHERE e.recipe_version_id=p_version AND e.kind='phase' AND b.execution_level='lot'
        UNION
        SELECT e.id,e.parent_id,e.code FROM recipe_procedural_element e
        JOIN lot_elements l ON l.parent_id=e.id
        WHERE e.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM protected_elements p WHERE p.id=e.id)
    ), rows AS (
        SELECT c.* FROM recipe_comparison_rows(p_version) c
        WHERE CASE c.entity
            WHEN 'master_recipe_version' THEN false
            WHEN 'recipe_lot_formation' THEN false
            WHEN 'recipe_lot_parameter_scale' THEN false
            WHEN 'recipe_procedural_element' THEN
                NOT EXISTS (SELECT 1 FROM lot_elements l WHERE l.code=c.item_key)
            WHEN 'recipe_dependency' THEN
                NOT EXISTS (SELECT 1 FROM lot_elements l WHERE l.code=c.content->>'successor_code')
            WHEN 'recipe_parameter_limit' THEN
                NOT EXISTS (SELECT 1 FROM recipe_parameter p JOIN lot_elements l ON l.id=p.procedural_element_id
                            WHERE p.recipe_version_id=p_version AND p.code=c.content->>'parameter_code')
            WHEN 'recipe_parameter_binding' THEN
                NOT EXISTS (SELECT 1 FROM recipe_parameter p JOIN lot_elements l ON l.id=p.procedural_element_id
                            WHERE p.recipe_version_id=p_version AND p.code=c.content->>'parameter_code')
            ELSE
                NOT EXISTS (SELECT 1 FROM lot_elements l WHERE l.code=c.content->>'element_code')
        END
    )
    SELECT coalesce(jsonb_agg(to_jsonb(rows) ORDER BY area,entity,item_key,content),'[]'::jsonb) FROM rows
$$;

REVOKE ALL ON FUNCTION recipe_transition_batch_projection(uuid),lot_transition_batch_release_check(uuid,uuid) FROM PUBLIC;

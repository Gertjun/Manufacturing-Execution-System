-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Middelen- en personeelsvereisten die alleen lotfasen raken, horen niet bij de planning van een job order
-- (een batch voert ze niet uit); het lot toetst ze zelf (D148).
CREATE OR REPLACE FUNCTION recipe_element_lot_only(p_element uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE sub AS (
        SELECT id FROM recipe_procedural_element WHERE id=p_element
        UNION ALL
        SELECT e.id FROM recipe_procedural_element e JOIN sub ON e.parent_id=sub.id
    )
    SELECT p_element IS NOT NULL
       AND EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id)
       AND NOT EXISTS (SELECT 1 FROM sub JOIN recipe_step_binding b ON b.procedural_element_id=sub.id
                        WHERE b.execution_level IS DISTINCT FROM 'lot')
$$;

COMMENT ON FUNCTION recipe_element_lot_only(uuid) IS
'D148: true when the recipe element only covers lot-level phases, so its requirements are not planned per job order.';
REVOKE ALL ON FUNCTION recipe_element_lot_only(uuid) FROM PUBLIC;

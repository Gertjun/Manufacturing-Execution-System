-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Volgorde van de receptfasen volgens de procedureboom.
CREATE FUNCTION recipe_phase_order(p_version uuid) RETURNS TABLE(phase_id uuid,phase_no integer)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE tree AS (
        SELECT id,kind,ARRAY[position] AS positions FROM recipe_procedural_element WHERE recipe_version_id=p_version AND parent_id IS NULL
        UNION ALL
        SELECT e.id,e.kind,t.positions||e.position FROM recipe_procedural_element e JOIN tree t ON t.id=e.parent_id WHERE e.recipe_version_id=p_version)
    SELECT id,(row_number() OVER (ORDER BY positions))::integer FROM tree WHERE kind='phase'
$$;

REVOKE ALL ON FUNCTION recipe_phase_order(uuid) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_occurrence_scope(p_step uuid) RETURNS text[]
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE up AS (
        SELECT e.id,e.parent_id,e.code,e.recipe_version_id
          FROM control_recipe_step s JOIN recipe_procedural_element e ON e.id=s.procedural_element_id
          JOIN control_recipe_revision r ON r.id=s.revision_id AND r.recipe_version_id=e.recipe_version_id
         WHERE s.id=p_step
        UNION
        SELECT e.id,e.parent_id,e.code,e.recipe_version_id FROM up
          JOIN recipe_procedural_element e ON e.id=up.parent_id AND e.recipe_version_id=up.recipe_version_id)
    SELECT coalesce(array_agg(DISTINCT code ORDER BY code),'{}') FROM up
$$;

REVOKE ALL ON FUNCTION control_recipe_occurrence_scope(uuid),control_recipe_equipment_for_scope(uuid,text[]),control_recipe_registration_equipment(uuid) FROM PUBLIC;

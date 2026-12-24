-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_occurrence_route(p_revision uuid)
RETURNS TABLE(control_recipe_step_id uuid,occurrence_id uuid,processtap_id uuid,element_code text,plek integer,required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE tree AS (
        SELECT e.id,e.recipe_version_id,ARRAY[e.position] AS pad
          FROM recipe_procedural_element e
          JOIN control_recipe_revision r ON r.recipe_version_id=e.recipe_version_id
         WHERE r.id=p_revision AND e.parent_id IS NULL
        UNION ALL
        SELECT e.id,e.recipe_version_id,t.pad||e.position
          FROM tree t JOIN recipe_procedural_element e ON e.parent_id=t.id AND e.recipe_version_id=t.recipe_version_id
    )
    SELECT s.id,s.procedural_element_id,s.processtap_id,s.element_code,
           row_number() OVER (ORDER BY t.pad,s.procedural_element_id)::integer,s.required
      FROM control_recipe_step s JOIN tree t ON t.id=s.procedural_element_id
     WHERE s.revision_id=p_revision AND s.processtap_id IS NOT NULL
$$;

COMMENT ON FUNCTION control_recipe_occurrence_route(uuid) IS
'Positie per gekoppelde toepassing in exact één revisie; geen groepering per processtap, geen fallback. Niveau en afhankelijkheden nog niet uitvoerbaar.';
REVOKE ALL ON FUNCTION control_recipe_occurrence_route(uuid),control_recipe_occurrence_attempts(uuid) FROM PUBLIC;

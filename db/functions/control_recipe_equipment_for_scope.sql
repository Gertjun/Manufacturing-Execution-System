-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_equipment_for_scope(p_rev uuid,p_scope text[])
RETURNS TABLE(requirement_code text,element_code text,equipment_id uuid,equipment_code text,status text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT q.code,e.code,(x->>'equipment_id')::uuid,x->>'equipment_code',
           coalesce((SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=(x->>'equipment_id')::uuid
                      ORDER BY h.revision DESC LIMIT 1),'available')
      FROM control_recipe_revision v CROSS JOIN LATERAL jsonb_array_elements(v.equipment) x
      JOIN recipe_equipment_requirement q ON q.recipe_version_id=v.recipe_version_id AND q.code=x->>'requirement_code'
      JOIN recipe_procedural_element e ON e.id=q.procedural_element_id
     WHERE v.id=p_rev AND e.code=ANY(p_scope)
$$;

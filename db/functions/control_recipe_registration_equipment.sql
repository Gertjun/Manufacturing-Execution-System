-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_registration_equipment(p_reg uuid)
RETURNS TABLE(requirement_code text,element_code text,equipment_id uuid,equipment_code text,status text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT m.* FROM control_recipe_execution_link l
      JOIN stapregistratie a ON a.id=l.stapregistratie_id
      LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
      CROSS JOIN LATERAL control_recipe_equipment_for_scope(l.revision_id,
          CASE WHEN e.execution_link_id IS NOT NULL THEN control_recipe_occurrence_scope(e.control_recipe_step_id)
               ELSE control_recipe_step_scope(l.revision_id,a.processtap_id) END) m
     WHERE l.stapregistratie_id=p_reg
$$;

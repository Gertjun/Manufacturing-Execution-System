-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_step_instructions(p_reg uuid)
RETURNS TABLE(code text,element_code text,phase boolean,pos integer,text text,confirmation_required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT i->>'code',i->>'element_code',
           CASE WHEN e.execution_link_id IS NOT NULL THEN i->>'element_code'=x.element_code
                ELSE EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=l.revision_id AND s.processtap_id=r.processtap_id
                    AND s.element_code=i->>'element_code') END,
           (i->>'position')::integer,i->>'text',(i->>'confirmation_required')::boolean
      FROM stapregistratie r JOIN control_recipe_execution_link l ON l.stapregistratie_id=r.id
      JOIN control_recipe_revision v ON v.id=l.revision_id
      LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
      LEFT JOIN control_recipe_step x ON x.id=e.control_recipe_step_id
      CROSS JOIN LATERAL jsonb_array_elements(v.instructions) i
     WHERE r.id=p_reg AND i->>'element_code'=ANY(CASE WHEN e.execution_link_id IS NOT NULL THEN control_recipe_occurrence_scope(e.control_recipe_step_id)
                  ELSE control_recipe_step_scope(l.revision_id,r.processtap_id) END)
$$;

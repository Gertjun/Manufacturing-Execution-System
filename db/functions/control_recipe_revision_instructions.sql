-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Instructies van een stap in een revisie (receptfase en hogere niveaus), zoals control_recipe_step_instructions.
CREATE FUNCTION control_recipe_revision_instructions(p_rev uuid,p_stap uuid)
RETURNS TABLE(code text,element_code text,phase boolean,pos integer,text text,confirmation_required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT i->>'code',i->>'element_code',
           EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=v.id AND s.processtap_id=p_stap AND s.element_code=i->>'element_code'),
           (i->>'position')::integer,i->>'text',(i->>'confirmation_required')::boolean
      FROM control_recipe_revision v CROSS JOIN LATERAL jsonb_array_elements(v.instructions) i
     WHERE v.id=p_rev AND i->>'element_code'=ANY(control_recipe_step_scope(p_rev,p_stap))
$$;

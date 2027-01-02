-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION lot_contract_step_instructions(p_reg uuid)
RETURNS TABLE(code text,element_code text,phase boolean,pos integer,text text,confirmation_required boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT i->>'code',i->>'element_code',i->>'element_code'=e.code,(i->>'position')::integer,i->>'text',
           coalesce((i->>'confirmation_required')::boolean,false)
      FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
      JOIN recipe_procedural_element e ON e.id=a.recipe_occurrence_id
      CROSS JOIN LATERAL jsonb_array_elements(coalesce(lot_contract_registration_requirements(p_reg)->'instructions','[]'::jsonb)) i
     WHERE t.registration_id=p_reg
$$;

COMMENT ON FUNCTION lot_contract_step_instructions(uuid) IS
'D148: frozen instructions of the lot phase of one exact lot registration, shaped as control_recipe_step_instructions.';

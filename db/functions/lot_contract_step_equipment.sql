-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bevroren middelenvereisten van de lotfase van een registratie (fase en hogere niveaus).
CREATE FUNCTION lot_contract_step_equipment(p_reg uuid)
RETURNS TABLE(requirement_code text,element_code text,description text,equipment_class_id uuid,equipment_class_code text,
    required_count integer,minimum_capacity numeric,capacity_unit_id uuid,capacity_property_definition_id uuid)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT q->>'code',q->>'element_code',q->>'description',(q->>'equipment_class_id')::uuid,q->>'equipment_class_code',
           (q->>'required_count')::integer,(q->>'minimum_capacity')::numeric,(q->>'capacity_unit_id')::uuid,
           (q->>'capacity_property_definition_id')::uuid
      FROM jsonb_array_elements(coalesce(lot_contract_registration_requirements(p_reg)->'equipment_requirements','[]'::jsonb)) q
$$;

COMMENT ON FUNCTION lot_contract_step_equipment(uuid) IS
'D151: frozen equipment requirements of the lot phase of one exact lot registration.';
REVOKE ALL ON FUNCTION lot_contract_step_equipment(uuid),lot_contract_equipment_problem(uuid,text,uuid),
    lot_contract_equipment_options(uuid),lot_contract_equipment_select(uuid,uuid,text,text,timestamptz,uuid,uuid) FROM PUBLIC;

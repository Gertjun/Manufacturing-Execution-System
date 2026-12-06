-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Vereisten met keuzes en kandidaten voor het invoerscherm.
CREATE FUNCTION lot_contract_equipment_options(p_reg uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('requirement_code',q.requirement_code,'element_code',q.element_code,
        'description',q.description,'required_count',q.required_count,
        'chosen',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name)
                ORDER BY e.code) FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id
                WHERE u.registration_id=p_reg AND u.requirement_code=q.requirement_code),'[]'::jsonb),
        'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name,
                'problem',lot_contract_equipment_problem(p_reg,q.requirement_code,e.id)) ORDER BY e.code)
                FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=q.equipment_class_id
                WHERE NOT EXISTS (SELECT 1 FROM lot_contract_equipment_use u WHERE u.registration_id=p_reg AND u.equipment_id=e.id)),'[]'::jsonb))
        ORDER BY q.requirement_code),'[]'::jsonb)
      FROM lot_contract_step_equipment(p_reg) q
$$;

COMMENT ON FUNCTION lot_contract_equipment_options(uuid) IS
'D151: per frozen lot equipment requirement the chosen equipment and the candidates with the reason they cannot be chosen.';

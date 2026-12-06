-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- control_recipe_field: eerst het bevroren lotcontract (D148), anders de Control Recipe van de batch.
CREATE OR REPLACE FUNCTION control_recipe_field(p_reg uuid,p_veld uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    -- D148: een lotregistratie met bevroren lotcontract gebruikt haar eigen lotgrenzen.
    SELECT lot_contract_field(p_reg,p_veld) WHERE EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg)
    UNION ALL
    SELECT jsonb_build_object('revision_id',p.revision_id,'parameter_id',p.id,'parameter_code',p.code,'unit',p.unit,
        'target_value',(SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category='target'),
        'operating_lower',o.lower_value,'operating_upper',o.upper_value,'process_lower',pr.lower_value,'process_upper',pr.upper_value,
        'specification_lower',sp.lower_value,'specification_upper',sp.upper_value,'statistical_lower',st.lower_value,'statistical_upper',st.upper_value)
      FROM control_recipe_registration_parameters(p_reg) p
      LEFT JOIN control_recipe_parameter_limit o ON o.parameter_id=p.id AND o.category='operating_tolerance'
      LEFT JOIN control_recipe_parameter_limit pr ON pr.parameter_id=p.id AND pr.category='process_limit'
      LEFT JOIN control_recipe_parameter_limit sp ON sp.parameter_id=p.id AND sp.category='specification_limit'
      LEFT JOIN control_recipe_parameter_limit st ON st.parameter_id=p.id AND st.category='statistical_control_limit'
     WHERE p.veld_id=p_veld AND NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg)
$$;

REVOKE ALL ON FUNCTION control_recipe_field(uuid,uuid),control_recipe_markering(numeric,jsonb),control_recipe_measurement_json(uuid),
    control_recipe_measurement_record(),control_recipe_registration(uuid) FROM PUBLIC;

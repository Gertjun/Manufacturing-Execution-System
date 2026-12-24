-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Receptwaarden van een veld in een bepaalde revisie (zoals control_recipe_field, zonder registratie).
CREATE FUNCTION control_recipe_revision_field(p_rev uuid,p_veld uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('parameter_code',p.code,'unit',p.unit,
        'target_value',(SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category='target'),
        'operating_lower',o.lower_value,'operating_upper',o.upper_value,'process_lower',pr.lower_value,'process_upper',pr.upper_value,
        'specification_lower',sp.lower_value,'specification_upper',sp.upper_value,'statistical_lower',st.lower_value,'statistical_upper',st.upper_value)
      FROM control_recipe_parameter p
      LEFT JOIN control_recipe_parameter_limit o ON o.parameter_id=p.id AND o.category='operating_tolerance'
      LEFT JOIN control_recipe_parameter_limit pr ON pr.parameter_id=p.id AND pr.category='process_limit'
      LEFT JOIN control_recipe_parameter_limit sp ON sp.parameter_id=p.id AND sp.category='specification_limit'
      LEFT JOIN control_recipe_parameter_limit st ON st.parameter_id=p.id AND st.category='statistical_control_limit'
     WHERE p.revision_id=p_rev AND p.veld_id=p_veld
$$;

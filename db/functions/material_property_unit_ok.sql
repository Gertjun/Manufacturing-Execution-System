-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION material_property_unit_ok(p_kind text,p_unit uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT k.value_semantics='ratio' AND ARRAY[d.length_exp,d.mass_exp,d.time_exp,d.current_exp,d.temperature_exp,d.amount_exp,d.luminous_exp]::integer[]
              = CASE p_kind WHEN 'density' THEN ARRAY[-3,1,0,0,0,0,0] WHEN 'molar_mass' THEN ARRAY[0,1,0,0,0,-1,0] END
      FROM measurement_unit u JOIN quantity_kind k ON k.id=u.quantity_kind_id JOIN quantity_dimension d ON d.id=k.dimension_id WHERE u.id=p_unit),false)
$$;

REVOKE ALL ON FUNCTION material_property_unit_ok(text,uuid),material_property_guard(),unit_catalog_set_coherent_factor(uuid,integer,numeric,numeric,text),
    unit_catalog_coherent_factors(),material_property_append(uuid,text,integer,numeric,uuid,text,text),material_property_list(),
    recipe_scaling_material_input_guard(),recipe_save_scaling_input_material(uuid,integer,uuid,uuid,text,uuid,text,uuid),
    recipe_scaling_rule_problem(uuid,uuid),control_recipe_coherent_factor(uuid),
    control_recipe_rule_evaluate(uuid,uuid,uuid,numeric,numeric,uuid,jsonb),control_recipe_rule_results(uuid,numeric),
    control_recipe_calculation_copy(),control_recipe_calculations_read(uuid) FROM PUBLIC;

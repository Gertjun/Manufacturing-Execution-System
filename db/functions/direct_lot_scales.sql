-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Berekende grenzen en hoeveelheden van een rechtstreeks lot: vast, met de lothoeveelheid mee, of later op een weging van dit lot.
CREATE FUNCTION direct_lot_scales(p_version uuid,p_quantity numeric) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH formula AS (SELECT reference_quantity FROM recipe_formula WHERE recipe_version_id=p_version),
    limits AS (
        SELECT s.*,l.target_value,l.lower_value,l.upper_value,s.basis='measured_mass' AS deferred,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN p_quantity END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN f.reference_quantity ELSE s.reference_mass END AS reference,
               CASE s.basis WHEN 'fixed' THEN 'fixed' ELSE 'linear' END AS scaling
          FROM recipe_lot_parameter_scale s JOIN recipe_parameter_limit l
            ON (l.recipe_version_id,l.parameter_id,l.category)=(s.recipe_version_id,s.parameter_id,s.category) CROSS JOIN formula f
         WHERE s.recipe_version_id=p_version
    ), quantities AS (
        SELECT s.*,m.code,m.quantity,m.unit,s.basis='measured_mass' AS deferred,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN p_quantity END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'lot_quantity' THEN f.reference_quantity ELSE s.reference_mass END AS reference,
               CASE s.basis WHEN 'fixed' THEN 'fixed' ELSE 'linear' END AS scaling
          FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id CROSS JOIN formula f
         WHERE s.recipe_version_id=p_version
    )
    SELECT jsonb_build_object(
        'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('rule_id',id,'basis',basis,'actual',actual,'reference',reference,'unit_id',mass_unit_id,
                'sources','[]'::jsonb,'category',category,
                'target',CASE WHEN NOT deferred THEN control_recipe_scale(target_value,scaling,actual,reference) END,
                'lower',CASE WHEN NOT deferred THEN control_recipe_scale(lower_value,scaling,actual,reference) END,
                'upper',CASE WHEN NOT deferred THEN control_recipe_scale(upper_value,scaling,actual,reference) END,
                'rounding',CASE WHEN basis='fixed' THEN 'unchanged' ELSE 'half_away_from_zero_6' END,'deferred',deferred)
                ORDER BY parameter_id,category) FROM limits),'[]'::jsonb),
        'quantities',coalesce((SELECT jsonb_agg(jsonb_build_object('material_requirement_id',material_requirement_id,'code',code,'basis',basis,
                'aggregation',aggregation,'deferred',deferred,'source_quantity',quantity,'unit',unit,'actual',actual,'reference',reference,
                'quantity',CASE WHEN NOT deferred THEN control_recipe_scale(quantity,scaling,actual,reference) END) ORDER BY code) FROM quantities),'[]'::jsonb))
$$;

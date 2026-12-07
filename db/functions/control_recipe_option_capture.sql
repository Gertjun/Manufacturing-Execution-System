-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_option_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE prev uuid;
BEGIN
    IF NEW.baseline='release' THEN
        INSERT INTO control_recipe_execution_option(revision_id,recipe_execution_option_id,parameter_code,element_code,code,name,limits)
        SELECT NEW.id,o.id,p.code,e.code,o.code,o.name,
            (SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                    'source_target',x.t::text,'source_lower',x.lo::text,'source_upper',x.hi::text,
                    'target_value',control_recipe_scale(x.t,l.scaling,NEW.planned_quantity,NEW.reference_quantity)::text,
                    'lower_value',control_recipe_scale(x.lo,l.scaling,NEW.planned_quantity,NEW.reference_quantity)::text,
                    'upper_value',control_recipe_scale(x.hi,l.scaling,NEW.planned_quantity,NEW.reference_quantity)::text) ORDER BY l.category)
               FROM recipe_parameter_limit l
               CROSS JOIN LATERAL (SELECT CASE WHEN l.category='target' THEN o.target_value END AS t,
                    CASE l.category WHEN 'operating_tolerance' THEN o.tolerance_lower WHEN 'process_limit' THEN o.process_lower END AS lo,
                    CASE l.category WHEN 'operating_tolerance' THEN o.tolerance_upper WHEN 'process_limit' THEN o.process_upper END AS hi) x
              WHERE l.recipe_version_id=o.recipe_version_id AND l.parameter_id=o.parameter_id AND l.category IN ('target','operating_tolerance','process_limit'))
          FROM recipe_execution_option o JOIN recipe_parameter p ON p.id=o.parameter_id
          LEFT JOIN recipe_procedural_element e ON e.id=p.procedural_element_id
         WHERE o.recipe_version_id=NEW.recipe_version_id;
    ELSE
        SELECT id INTO prev FROM control_recipe_revision WHERE control_recipe_id=NEW.control_recipe_id AND revision<NEW.revision ORDER BY revision DESC LIMIT 1;
        INSERT INTO control_recipe_execution_option(revision_id,recipe_execution_option_id,parameter_code,element_code,code,name,limits)
        SELECT NEW.id,recipe_execution_option_id,parameter_code,element_code,code,name,limits FROM control_recipe_execution_option WHERE revision_id=prev;
    END IF;
    RETURN NULL;
END $$;

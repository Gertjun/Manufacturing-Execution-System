-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Receptwaarden van een eerdere meting (voor correcties) in dezelfde vorm als control_recipe_field.
CREATE FUNCTION control_recipe_measurement_json(p_waarde uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT to_jsonb(m) - ARRAY['waarde_id','recorded_at'] FROM control_recipe_measurement m WHERE m.waarde_id=p_waarde
$$;

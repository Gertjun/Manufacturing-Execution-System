-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Omrekening naar en van de samenhangende SI-eenheid met de laatste SI-factor; ontbreekt die, dan blokkade.
CREATE FUNCTION control_recipe_coherent_factor(p_unit uuid) RETURNS measurement_unit_coherent_factor
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE f measurement_unit_coherent_factor%ROWTYPE;
BEGIN
    SELECT * INTO f FROM measurement_unit_coherent_factor WHERE unit_id=p_unit AND created_at<=clock_timestamp() ORDER BY revision DESC LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'Eenheid % heeft geen SI-factor', (SELECT symbol FROM measurement_unit WHERE id=p_unit) USING ERRCODE='23514'; END IF;
    RETURN f;
END $$;

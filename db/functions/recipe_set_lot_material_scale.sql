-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_set_lot_material_scale(p_version uuid,p_expected integer,p_requirement uuid,
    p_basis text,p_mass_parameter uuid,p_mass_unit uuid,p_reference_mass numeric,p_aggregation text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM recipe_material_requirement WHERE recipe_version_id=p_version AND id=p_requirement) THEN
        RAISE EXCEPTION 'Onbekend receptmateriaal binnen deze versie' USING ERRCODE='23503';
    END IF;
    RETURN jsonb_build_object('change_no',recipe_save_lot_material_scale(p_version,p_expected,p_requirement,
        p_basis,p_mass_parameter,p_mass_unit,p_reference_mass,p_aggregation));
END $$;

COMMENT ON FUNCTION recipe_set_lot_material_scale(uuid,integer,uuid,text,uuid,uuid,numeric,text) IS
'D151: personal Process Engineering entry for the lot basis of one material requirement in a lot phase.';

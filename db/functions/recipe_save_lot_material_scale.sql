-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_lot_material_scale(p_version uuid,p_expected integer,p_requirement uuid,
    p_basis text,p_mass_parameter uuid,p_mass_unit uuid,p_reference_mass numeric,p_aggregation text)
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_basis IS NULL THEN
        DELETE FROM recipe_lot_material_scale WHERE recipe_version_id=p_version AND material_requirement_id=p_requirement;
    ELSE
        INSERT INTO recipe_lot_material_scale(recipe_version_id,material_requirement_id,basis,
            mass_parameter_id,mass_unit_id,reference_mass,aggregation)
        VALUES (p_version,p_requirement,p_basis,p_mass_parameter,p_mass_unit,p_reference_mass,p_aggregation)
        ON CONFLICT (recipe_version_id,material_requirement_id) DO UPDATE SET
            basis=excluded.basis,mass_parameter_id=excluded.mass_parameter_id,mass_unit_id=excluded.mass_unit_id,
            reference_mass=excluded.reference_mass,aggregation=excluded.aggregation;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $$;

REVOKE ALL ON FUNCTION recipe_save_lot_material_scale(uuid,integer,uuid,text,uuid,uuid,numeric,text),
    recipe_set_lot_material_scale(uuid,integer,uuid,text,uuid,uuid,numeric,text) FROM PUBLIC;

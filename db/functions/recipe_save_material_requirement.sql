-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_material_requirement(p_version uuid,p_expected integer,p_id uuid,p_formula_id uuid,p_procedural_element_id uuid,p_material_version_id uuid,p_code text,p_direction text,p_quantity numeric,p_unit text,p_scaling text,p_measurement_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_material_requirement(recipe_version_id,formula_id,procedural_element_id,material_version_id,code,direction,quantity,unit,scaling,measurement_unit_id)
   VALUES(p_version,p_formula_id,p_procedural_element_id,p_material_version_id,p_code,p_direction,p_quantity,p_unit,p_scaling,p_measurement_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_material_requirement SET formula_id=p_formula_id,procedural_element_id=p_procedural_element_id,material_version_id=p_material_version_id,code=p_code,direction=p_direction,quantity=p_quantity,unit=p_unit,scaling=p_scaling,measurement_unit_id=p_measurement_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

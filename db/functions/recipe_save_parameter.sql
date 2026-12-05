-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_parameter(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,p_name text,p_data_type text,p_unit text,p_frequency text,p_required boolean,p_responsible_activity text,p_critical boolean,p_measurement_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_parameter(recipe_version_id,procedural_element_id,code,name,data_type,unit,frequency,required,responsible_activity,critical,measurement_unit_id)
   VALUES(p_version,p_procedural_element_id,p_code,p_name,p_data_type,p_unit,p_frequency,p_required,p_responsible_activity,p_critical,p_measurement_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_parameter SET procedural_element_id=p_procedural_element_id,code=p_code,name=p_name,data_type=p_data_type,unit=p_unit,frequency=p_frequency,required=p_required,responsible_activity=p_responsible_activity,critical=p_critical,measurement_unit_id=p_measurement_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_parameter_limit(p_version uuid,p_expected integer,p_id uuid,p_parameter_id uuid,p_data_type text,p_category text,p_target_value numeric,p_lower_value numeric,p_upper_value numeric,p_scaling text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_parameter_limit(recipe_version_id,parameter_id,data_type,category,target_value,lower_value,upper_value,scaling)
   VALUES(p_version,p_parameter_id,p_data_type,p_category,p_target_value,p_lower_value,p_upper_value,p_scaling) RETURNING id INTO target;
 ELSE
   UPDATE recipe_parameter_limit SET parameter_id=p_parameter_id,data_type=p_data_type,category=p_category,target_value=p_target_value,lower_value=p_lower_value,upper_value=p_upper_value,scaling=p_scaling
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

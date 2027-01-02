-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_execution_option(p_version uuid,p_expected integer,p_id uuid,p_parameter_id uuid,p_code text,p_name text,p_values jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; v jsonb:=coalesce(p_values,'{}'::jsonb);
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF jsonb_typeof(v)<>'object' OR EXISTS (SELECT 1 FROM jsonb_object_keys(v) k
            WHERE k NOT IN ('target_value','tolerance_lower','tolerance_upper','process_lower','process_upper')) THEN
        RAISE EXCEPTION 'Onbekende waarden voor een uitvoeringskeuze' USING ERRCODE='22023';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO recipe_execution_option(recipe_version_id,parameter_id,code,name,target_value,tolerance_lower,tolerance_upper,process_lower,process_upper)
        VALUES (p_version,p_parameter_id,btrim(p_code),p_name,recipe_execution_option_number(v,'target_value'),recipe_execution_option_number(v,'tolerance_lower'),
            recipe_execution_option_number(v,'tolerance_upper'),recipe_execution_option_number(v,'process_lower'),recipe_execution_option_number(v,'process_upper'))
        RETURNING id INTO target;
    ELSE
        UPDATE recipe_execution_option SET parameter_id=p_parameter_id,code=btrim(p_code),name=p_name,target_value=recipe_execution_option_number(v,'target_value'),
            tolerance_lower=recipe_execution_option_number(v,'tolerance_lower'),tolerance_upper=recipe_execution_option_number(v,'tolerance_upper'),
            process_lower=recipe_execution_option_number(v,'process_lower'),process_upper=recipe_execution_option_number(v,'process_upper')
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

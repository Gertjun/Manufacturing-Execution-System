-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_parameter_binding(p_version uuid,p_expected integer,p_id uuid,p_parameter_id uuid,p_veld_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_parameter_binding(recipe_version_id,parameter_id,veld_id,veld_processtap_id,veld_code,veld_naam,veld_soort)
        SELECT p_version,p_parameter_id,p_veld_id,f.processtap_id,'-','-','-' FROM veld f WHERE f.id=p_veld_id
        RETURNING id INTO target;
        IF target IS NULL THEN RAISE EXCEPTION 'Invoerveld bestaat niet of is niet actief' USING ERRCODE='23514'; END IF;
    ELSE
        UPDATE recipe_parameter_binding SET parameter_id=p_parameter_id,veld_id=p_veld_id
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

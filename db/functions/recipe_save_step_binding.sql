-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bij een rechtstreeks lot loopt elke stap per lot.
CREATE OR REPLACE FUNCTION fabriek.recipe_save_step_binding(p_version uuid, p_expected integer, p_id uuid, p_procedural_element_id uuid, p_processtap_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_step_binding(recipe_version_id,procedural_element_id,processtap_id,processtap_code,processtap_naam,execution_level)
        VALUES(p_version,p_procedural_element_id,p_processtap_id,'-','-',(SELECT CASE WHEN recipe_is_direct_lot(p_version) THEN 'lot' ELSE niveau END FROM processtap WHERE id=p_processtap_id)) RETURNING id INTO target;
    ELSE
        UPDATE recipe_step_binding SET procedural_element_id=p_procedural_element_id,processtap_id=p_processtap_id,execution_level=CASE WHEN processtap_id IS DISTINCT FROM p_processtap_id THEN (SELECT CASE WHEN recipe_is_direct_lot(p_version) THEN 'lot' ELSE niveau END FROM processtap WHERE id=p_processtap_id) ELSE execution_level END
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $function$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.recipe_save_lot_formation(p_version uuid, p_expected integer, p_step_binding uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE current_no integer;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_step_binding IS NOT NULL AND recipe_is_direct_lot(p_version) THEN
        RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; er worden geen batches samengevoegd' USING ERRCODE='23514';
    END IF;
    IF p_step_binding IS NULL THEN
        DELETE FROM recipe_lot_formation WHERE recipe_version_id=p_version;
    ELSE
        INSERT INTO recipe_lot_formation(recipe_version_id,step_binding_id) VALUES (p_version,p_step_binding)
        ON CONFLICT (recipe_version_id) DO UPDATE SET step_binding_id=excluded.step_binding_id;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN current_no+1;
END $function$;

REVOKE ALL ON FUNCTION recipe_save_lot_formation(uuid,integer,uuid),
    recipe_save_lot_parameter_scale(uuid,integer,uuid,text,text,uuid,uuid,numeric,text),
    recipe_lot_contract_blockers(uuid) FROM PUBLIC;

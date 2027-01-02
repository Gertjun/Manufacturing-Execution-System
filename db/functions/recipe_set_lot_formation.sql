-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Process Engineering legt de vormingsfase en per lotgrens de grondslag vast (D140, D148).
CREATE OR REPLACE FUNCTION recipe_set_lot_formation(p_version uuid,p_expected integer,p_step_binding uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_step_binding IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM recipe_step_binding WHERE id=p_step_binding AND recipe_version_id=p_version AND execution_level='lot') THEN
        RAISE EXCEPTION 'Kies een lotfase van deze receptversie' USING ERRCODE='23503';
    END IF;
    RETURN jsonb_build_object('change_no',recipe_save_lot_formation(p_version,p_expected,p_step_binding));
END $$;

COMMENT ON FUNCTION recipe_set_lot_formation(uuid,integer,uuid) IS
'D148: personal Process Engineering entry to designate (or clear) the lot formation phase of a draft recipe version.';
REVOKE ALL ON FUNCTION recipe_set_lot_formation(uuid,integer,uuid),
    recipe_set_lot_parameter_scale(uuid,integer,uuid,text,text,uuid,uuid,numeric,text) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De ploeg van receptbeheer kiest per receptfase batch of lot. Grondslagen die bij het andere niveau horen vervallen; de engineer kiest nieuwe.
CREATE FUNCTION recipe_set_step_level(p_version uuid,p_expected integer,p_binding uuid,p_level text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; b recipe_step_binding%ROWTYPE;
BEGIN
    IF p_level IS NULL OR p_level NOT IN ('batch','lot') THEN RAISE EXCEPTION 'Kies per batch of per lot' USING ERRCODE='22023'; END IF;
    current_no:=recipe_lock_draft(p_version,p_expected);
    SELECT * INTO b FROM recipe_step_binding WHERE id=p_binding AND recipe_version_id=p_version;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    IF recipe_is_direct_lot(p_version) AND p_level<>'lot' THEN
        RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; elke stap loopt per lot' USING ERRCODE='23514';
    END IF;
    IF p_level<>'lot' AND EXISTS (SELECT 1 FROM processtap WHERE id=b.processtap_id AND is_lot_stap) THEN
        RAISE EXCEPTION 'Processtap % voegt batches samen en loopt altijd per lot',b.processtap_code USING ERRCODE='23514';
    END IF;
    IF b.execution_level IS DISTINCT FROM p_level THEN
        IF p_level='batch' THEN
            DELETE FROM recipe_lot_formation WHERE recipe_version_id=p_version AND step_binding_id=b.id;
            DELETE FROM recipe_lot_parameter_scale x USING recipe_parameter p
             WHERE x.recipe_version_id=p_version AND p.id=x.parameter_id AND p.procedural_element_id=b.procedural_element_id;
            DELETE FROM recipe_lot_material_scale x USING recipe_material_requirement m
             WHERE x.recipe_version_id=p_version AND m.id=x.material_requirement_id AND m.procedural_element_id=b.procedural_element_id;
        END IF;
        UPDATE recipe_step_binding SET execution_level=p_level WHERE id=b.id;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',b.id,'change_no',current_no+1);
END $$;

REVOKE ALL ON FUNCTION recipe_set_step_level(uuid,integer,uuid,text) FROM PUBLIC;

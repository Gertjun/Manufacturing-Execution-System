-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Wisselen kan alleen in een concept. Bij rechtstreekse lots loopt elke gekoppelde stap per lot, ongeacht hoe die stap elders loopt (K7-A).
CREATE FUNCTION recipe_set_direct_lot(p_version uuid,p_expected integer,p_direct boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer;
BEGIN
    IF p_direct IS NULL THEN RAISE EXCEPTION 'Kies met batches of rechtstreeks een lot' USING ERRCODE='22004'; END IF;
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_direct IS DISTINCT FROM recipe_is_direct_lot(p_version) THEN
        IF p_direct THEN
            -- Lotnorm, vormingsfase en grondslagen op batches bestaan hier niet; de engineer kiest zelf nieuwe grondslagen.
            DELETE FROM recipe_lot_rule WHERE recipe_version_id=p_version;
            DELETE FROM recipe_lot_formation WHERE recipe_version_id=p_version;
            DELETE FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version AND (basis='batch_count' OR aggregation='sum_participating_batches');
            DELETE FROM recipe_lot_material_scale WHERE recipe_version_id=p_version AND (basis='batch_count' OR aggregation='sum_participating_batches');
            INSERT INTO recipe_direct_lot(recipe_version_id) VALUES (p_version);
            UPDATE recipe_step_binding SET execution_level='lot' WHERE recipe_version_id=p_version AND execution_level IS DISTINCT FROM 'lot';
        ELSE
            DELETE FROM recipe_direct_lot WHERE recipe_version_id=p_version;
            UPDATE recipe_step_binding b SET execution_level=s.niveau FROM processtap s
             WHERE s.id=b.processtap_id AND b.recipe_version_id=p_version AND b.execution_level IS DISTINCT FROM s.niveau;
            -- Grondslagen van fasen die weer per batch lopen vervallen, net als die op de lothoeveelheid.
            DELETE FROM recipe_lot_parameter_scale x USING recipe_parameter p LEFT JOIN recipe_step_binding b
                ON b.recipe_version_id=p.recipe_version_id AND b.procedural_element_id=p.procedural_element_id
             WHERE x.recipe_version_id=p_version AND p.id=x.parameter_id AND (x.basis='lot_quantity' OR b.execution_level IS DISTINCT FROM 'lot');
            DELETE FROM recipe_lot_material_scale x USING recipe_material_requirement m LEFT JOIN recipe_step_binding b
                ON b.recipe_version_id=m.recipe_version_id AND b.procedural_element_id=m.procedural_element_id
             WHERE x.recipe_version_id=p_version AND m.id=x.material_requirement_id AND (x.basis='lot_quantity' OR b.execution_level IS DISTINCT FROM 'lot');
        END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('change_no',current_no+1);
END $$;

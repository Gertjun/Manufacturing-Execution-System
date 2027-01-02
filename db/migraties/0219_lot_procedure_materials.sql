-- WP5.3: partial material requirements, not actual consumption or lot scaling.
SET search_path=fabriek,public;

CREATE FUNCTION lot_procedure_materials(p_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE st jsonb; v_version uuid; v_revision control_recipe_revision%ROWTYPE; v_formula recipe_formula%ROWTYPE; result jsonb;
BEGIN
    st:=lot_procedure_structure(p_release,p_revision);
    IF st->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RETURN jsonb_build_object('scope','materials_only','release_id',p_release,'revision_id',p_revision,
            'blockers',st->'blockers','materials',NULL);
    END IF;
    SELECT recipe_version_id INTO v_version FROM recipe_release WHERE id=p_release;
    SELECT * INTO v_formula FROM recipe_formula WHERE recipe_version_id=v_version;
    IF p_revision IS NOT NULL THEN
        SELECT * INTO v_revision FROM control_recipe_revision WHERE id=p_revision;
    END IF;
    WITH RECURSIVE applicable AS (
        SELECT (x->>'occurrence_id')::uuid AS occurrence_id,e.id,e.parent_id,e.code
        FROM jsonb_array_elements(st->'lot_steps') x
        JOIN recipe_procedural_element e ON e.id=(x->>'occurrence_id')::uuid AND e.recipe_version_id=v_version
        UNION
        SELECT a.occurrence_id,e.id,e.parent_id,e.code FROM applicable a
        JOIN recipe_procedural_element e ON e.id=a.parent_id AND e.recipe_version_id=v_version
    ), scope_elements AS (
        SELECT DISTINCT id,code FROM applicable
    ), materials AS (
        SELECT m.*,a.code AS element_code FROM scope_elements a
        JOIN recipe_material_requirement m ON m.recipe_version_id=v_version AND m.procedural_element_id=a.id
    ), findings AS (
        SELECT 'unallocated_material_scope' AS code WHERE EXISTS (
            SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=v_version AND m.procedural_element_id IS NULL
        ) OR (p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM control_recipe_material m WHERE m.revision_id=p_revision AND m.element_code IS NULL
        ))
        UNION ALL SELECT 'unproven_material_unit' WHERE EXISTS (
            SELECT 1 FROM materials m LEFT JOIN material_definition_version v ON v.id=m.material_version_id
            LEFT JOIN measurement_unit u ON u.id=m.measurement_unit_id
            WHERE v.id IS NULL OR u.id IS NULL OR v.measurement_unit_id IS DISTINCT FROM m.measurement_unit_id
                OR v.unit IS DISTINCT FROM m.unit OR u.symbol IS DISTINCT FROM m.unit
        )
        UNION ALL SELECT 'unsupported_material_scaling' WHERE EXISTS (
            SELECT 1 FROM materials m JOIN recipe_scaling_binding b ON b.recipe_version_id=v_version AND b.material_requirement_id=m.id
        ) OR (p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM materials m JOIN control_recipe_material cm ON cm.revision_id=p_revision AND cm.recipe_material_requirement_id=m.id
            WHERE cm.scaling NOT IN ('fixed','linear')
        ))
        UNION ALL SELECT 'unproven_material_reference' WHERE EXISTS (SELECT 1 FROM materials m WHERE m.scaling='linear')
            AND (v_formula.id IS NULL OR v_formula.reference_unit_id IS NULL OR v_formula.reference_quantity IS NULL
                OR (p_revision IS NOT NULL AND (v_revision.reference_quantity IS DISTINCT FROM v_formula.reference_quantity
                    OR v_revision.reference_unit_id IS DISTINCT FROM v_formula.reference_unit_id
                    OR v_revision.measurement_unit_id IS DISTINCT FROM v_formula.reference_unit_id
                    OR v_revision.rounding IS DISTINCT FROM 'linear_round_half_away_from_zero_6')))
        UNION ALL SELECT 'material_snapshot_identity_mismatch' WHERE p_revision IS NOT NULL AND (
            EXISTS (SELECT 1 FROM scope_elements a WHERE
                (SELECT coalesce(array_agg(m.id ORDER BY m.id),'{}'::uuid[]) FROM materials m WHERE m.procedural_element_id=a.id)
                IS DISTINCT FROM
                (SELECT coalesce(array_agg(cm.recipe_material_requirement_id ORDER BY cm.recipe_material_requirement_id),'{}'::uuid[])
                FROM control_recipe_material cm WHERE cm.revision_id=p_revision AND cm.element_code=a.code))
            OR EXISTS (SELECT 1 FROM control_recipe_material cm WHERE cm.revision_id=p_revision AND cm.element_code IS NOT NULL
                AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element e WHERE e.recipe_version_id=v_version AND e.code=cm.element_code))
        )
        UNION ALL SELECT 'material_snapshot_source_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM materials m LEFT JOIN control_recipe_material cm ON cm.revision_id=p_revision AND cm.recipe_material_requirement_id=m.id
            WHERE cm.id IS NULL OR (cm.code,cm.material_version_id,cm.direction,cm.scaling,cm.source_quantity,cm.unit,cm.measurement_unit_id,cm.element_code)
            IS DISTINCT FROM (m.code,m.material_version_id,m.direction,m.scaling,m.quantity,m.unit,m.measurement_unit_id,m.element_code)
        )
        UNION ALL SELECT 'material_snapshot_value_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM materials m JOIN control_recipe_material cm ON cm.revision_id=p_revision AND cm.recipe_material_requirement_id=m.id
            WHERE CASE WHEN cm.scaling IN ('fixed','linear') AND cm.scaling=m.scaling
                THEN cm.quantity IS DISTINCT FROM control_recipe_scale(m.quantity,m.scaling,v_revision.planned_quantity,v_revision.reference_quantity)
                ELSE false END
        )
    )
    SELECT jsonb_build_object('scope','materials_only','release_id',p_release,'revision_id',p_revision,
        'blockers',coalesce((SELECT jsonb_agg(code ORDER BY code) FROM findings),'[]'::jsonb),
        'materials',jsonb_build_object('structure',st->'structure',
            'applications',coalesce((SELECT jsonb_agg(jsonb_build_object('path',x->'path',
                'materials',coalesce((SELECT jsonb_agg(jsonb_build_object(
                    'code',m.code,'element_code',m.element_code,'material_version_id',m.material_version_id,
                    'direction',m.direction,'source_quantity',m.quantity,'unit',m.unit,'measurement_unit_id',m.measurement_unit_id,
                    'scaling',m.scaling,'linear_reference',CASE WHEN m.scaling='linear' THEN jsonb_build_object(
                        'quantity',v_formula.reference_quantity,'unit_id',v_formula.reference_unit_id,
                        'rounding','linear_round_half_away_from_zero_6') END)
                    ORDER BY m.element_code,m.code)
                    FROM applicable a JOIN materials m ON m.procedural_element_id=a.id
                    WHERE a.occurrence_id=(x->>'occurrence_id')::uuid),'[]'::jsonb)) ORDER BY ord)
                FROM jsonb_array_elements(st->'lot_steps') WITH ORDINALITY AS steps(x,ord)),'[]'::jsonb)))
        INTO result;
    RETURN result;
END $$;

CREATE FUNCTION lot_procedure_materials_compare(p_norm_release uuid,p_batch_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n jsonb; b jsonb; v_status text;
BEGIN
    n:=lot_procedure_materials(p_norm_release,NULL);
    b:=lot_procedure_materials(p_batch_release,p_revision);
    IF p_revision IS NULL OR n->'blockers' IS DISTINCT FROM '[]'::jsonb OR b->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        v_status:='unproven_source';
    ELSIF n->'materials' IS DISTINCT FROM b->'materials' THEN
        v_status:='materials_differ';
    ELSE
        v_status:='materials_match';
    END IF;
    RETURN jsonb_build_object('status',v_status,'scope','materials_only','formation_authorized',false,'norm',n,'batch',b);
END $$;

COMMENT ON FUNCTION lot_procedure_materials(uuid,uuid) IS
'Partial explicit lot material requirements with exact material version and unit, fixed/linear batch evidence. Unallocated requirements block; inherited requirements are not additive. No consumption, lot scaling or formation approval.';
COMMENT ON FUNCTION lot_procedure_materials_compare(uuid,uuid,uuid) IS
'Partial material comparison only, source quantities compared rather than applied batch amounts; no lot formation permission.';
REVOKE ALL ON FUNCTION lot_procedure_materials(uuid,uuid),lot_procedure_materials_compare(uuid,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION lot_procedure_materials(uuid,uuid),lot_procedure_materials_compare(uuid,uuid,uuid) FROM mes_app;
    END IF;
END $$;

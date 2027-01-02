-- WP5.3: compare fixed/linear parameter source semantics, not lot scaling or authorization.
SET search_path=fabriek,public;

CREATE FUNCTION lot_procedure_parameters(p_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE st jsonb; v_version uuid; v_revision control_recipe_revision%ROWTYPE; v_formula recipe_formula%ROWTYPE;
    result jsonb;
BEGIN
    st:=lot_procedure_structure(p_release,p_revision);
    IF st->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RETURN jsonb_build_object('scope','parameters_only','release_id',p_release,'revision_id',p_revision,
            'blockers',st->'blockers','parameters',NULL);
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
    ), parameters AS (
        SELECT p.*,a.code AS element_code,pb.id AS binding_id,pb.veld_id,pb.veld_processtap_id,pb.veld_code,
            pb.veld_naam,pb.veld_soort,pb.veld_eenheid,pb.veld_decimalen
        FROM scope_elements a JOIN recipe_parameter p ON p.recipe_version_id=v_version AND p.procedural_element_id=a.id
        LEFT JOIN recipe_parameter_binding pb ON pb.recipe_version_id=v_version AND pb.parameter_id=p.id
    ), limits AS (
        SELECT l.* FROM recipe_parameter_limit l JOIN parameters p ON p.id=l.parameter_id
        WHERE l.recipe_version_id=v_version
    ), findings AS (
        SELECT 'missing_parameter_binding' AS code WHERE EXISTS (SELECT 1 FROM parameters p WHERE p.binding_id IS NULL)
        UNION ALL SELECT 'unproven_numeric_unit' WHERE EXISTS (
            SELECT 1 FROM parameters p LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id
            WHERE p.data_type IN ('decimal','integer') AND (u.id IS NULL OR p.unit IS DISTINCT FROM u.symbol
                OR p.veld_eenheid IS DISTINCT FROM u.symbol)
        )
        UNION ALL SELECT 'binding_scope_mismatch' WHERE EXISTS (
            SELECT 1 FROM parameters p LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=v_version AND sb.procedural_element_id=p.procedural_element_id
            WHERE p.binding_id IS NOT NULL AND (sb.processtap_id IS NULL OR sb.processtap_id IS DISTINCT FROM p.veld_processtap_id)
        )
        UNION ALL SELECT 'unsupported_scaling_rule' WHERE EXISTS (
            SELECT 1 FROM limits l JOIN recipe_scaling_binding b ON b.recipe_version_id=v_version AND b.parameter_limit_id=l.id
        ) OR (p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM parameters p JOIN control_recipe_parameter cp ON cp.revision_id=p_revision AND cp.recipe_parameter_id=p.id
            JOIN control_recipe_parameter_limit cl ON cl.parameter_id=cp.id WHERE cl.scaling NOT IN ('fixed','linear')
        ))
        UNION ALL SELECT 'unproven_linear_reference' WHERE EXISTS (SELECT 1 FROM limits l WHERE l.scaling='linear')
            AND (v_formula.id IS NULL OR v_formula.reference_unit_id IS NULL OR v_formula.reference_quantity IS NULL
                OR (p_revision IS NOT NULL AND (v_revision.reference_quantity IS DISTINCT FROM v_formula.reference_quantity
                    OR v_revision.reference_unit_id IS DISTINCT FROM v_formula.reference_unit_id
                    OR v_revision.measurement_unit_id IS DISTINCT FROM v_formula.reference_unit_id
                    OR v_revision.rounding IS DISTINCT FROM 'linear_round_half_away_from_zero_6')))
        UNION ALL SELECT 'parameter_snapshot_identity_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM scope_elements a WHERE
              (SELECT coalesce(array_agg(p.id ORDER BY p.id),'{}'::uuid[]) FROM parameters p WHERE p.procedural_element_id=a.id)
              IS DISTINCT FROM
              (SELECT coalesce(array_agg(cp.recipe_parameter_id ORDER BY cp.recipe_parameter_id),'{}'::uuid[])
                FROM control_recipe_parameter cp WHERE cp.revision_id=p_revision AND cp.element_code=a.code)
        )
        UNION ALL SELECT 'parameter_snapshot_content_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM parameters p LEFT JOIN control_recipe_parameter cp ON cp.revision_id=p_revision AND cp.recipe_parameter_id=p.id
            WHERE cp.id IS NULL OR (cp.code,cp.name,cp.data_type,cp.unit,cp.measurement_unit_id,cp.required,cp.critical,
                cp.element_code,cp.veld_id,cp.veld_code,cp.veld_processtap_id)
            IS DISTINCT FROM (p.code,p.name,p.data_type,p.unit,p.measurement_unit_id,p.required,p.critical,
                p.element_code,p.veld_id,p.veld_code,p.veld_processtap_id)
        )
        UNION ALL SELECT 'limit_snapshot_identity_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM parameters p JOIN control_recipe_parameter cp ON cp.revision_id=p_revision AND cp.recipe_parameter_id=p.id
            WHERE (SELECT coalesce(array_agg(l.id ORDER BY l.id),'{}'::uuid[]) FROM limits l WHERE l.parameter_id=p.id)
            IS DISTINCT FROM (SELECT coalesce(array_agg(cl.recipe_parameter_limit_id ORDER BY cl.recipe_parameter_limit_id),'{}'::uuid[])
                FROM control_recipe_parameter_limit cl WHERE cl.parameter_id=cp.id)
        )
        UNION ALL SELECT 'limit_snapshot_source_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM limits l JOIN control_recipe_parameter cp ON cp.revision_id=p_revision AND cp.recipe_parameter_id=l.parameter_id
            JOIN control_recipe_parameter_limit cl ON cl.parameter_id=cp.id AND cl.recipe_parameter_limit_id=l.id
            WHERE (cl.category,cl.scaling,cl.source_target,cl.source_lower,cl.source_upper)
                IS DISTINCT FROM (l.category,l.scaling,l.target_value,l.lower_value,l.upper_value)
        )
        UNION ALL SELECT 'limit_snapshot_value_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM limits l JOIN control_recipe_parameter cp ON cp.revision_id=p_revision AND cp.recipe_parameter_id=l.parameter_id
            JOIN control_recipe_parameter_limit cl ON cl.parameter_id=cp.id AND cl.recipe_parameter_limit_id=l.id
            WHERE CASE WHEN cl.scaling IN ('fixed','linear') AND cl.scaling=l.scaling THEN
                (cl.target_value,cl.lower_value,cl.upper_value) IS DISTINCT FROM (
                    control_recipe_scale(l.target_value,l.scaling,v_revision.planned_quantity,v_revision.reference_quantity),
                    control_recipe_scale(l.lower_value,l.scaling,v_revision.planned_quantity,v_revision.reference_quantity),
                    control_recipe_scale(l.upper_value,l.scaling,v_revision.planned_quantity,v_revision.reference_quantity))
                ELSE false END
        )
    )
    SELECT jsonb_build_object('scope','parameters_only','release_id',p_release,'revision_id',p_revision,
        'blockers',coalesce((SELECT jsonb_agg(code ORDER BY code) FROM findings),'[]'::jsonb),
        'parameters',jsonb_build_object('structure',st->'structure',
            'applications',coalesce((SELECT jsonb_agg(jsonb_build_object('path',x->'path',
                'parameters',coalesce((SELECT jsonb_agg(jsonb_build_object(
                    'code',p.code,'name',p.name,'element_code',p.element_code,'data_type',p.data_type,
                    'unit',p.unit,'measurement_unit_id',p.measurement_unit_id,'frequency',p.frequency,
                    'responsible_activity',p.responsible_activity,'required',p.required,'critical',p.critical,
                    'binding',jsonb_build_object('field_id',p.veld_id,'step_id',p.veld_processtap_id,'code',p.veld_code,
                        'name',p.veld_naam,'kind',p.veld_soort,'unit',p.veld_eenheid,'decimals',p.veld_decimalen),
                    'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                        'source_target',l.target_value,'source_lower',l.lower_value,'source_upper',l.upper_value,
                        'linear_reference',CASE WHEN l.scaling='linear' THEN jsonb_build_object(
                            'quantity',v_formula.reference_quantity,'unit_id',v_formula.reference_unit_id,
                            'rounding','linear_round_half_away_from_zero_6') END) ORDER BY l.category)
                        FROM limits l WHERE l.parameter_id=p.id),'[]'::jsonb))
                    ORDER BY p.element_code,p.code)
                    FROM applicable a JOIN parameters p ON p.procedural_element_id=a.id
                    WHERE a.occurrence_id=(x->>'occurrence_id')::uuid),'[]'::jsonb)) ORDER BY ord)
                FROM jsonb_array_elements(st->'lot_steps') WITH ORDINALITY AS steps(x,ord)),'[]'::jsonb)))
        INTO result;
    RETURN result;
END $$;

CREATE FUNCTION lot_procedure_parameters_compare(p_norm_release uuid,p_batch_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n jsonb; b jsonb; v_status text;
BEGIN
    n:=lot_procedure_parameters(p_norm_release,NULL);
    b:=lot_procedure_parameters(p_batch_release,p_revision);
    IF p_revision IS NULL OR n->'blockers' IS DISTINCT FROM '[]'::jsonb OR b->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        v_status:='unproven_source';
    ELSIF n->'parameters' IS DISTINCT FROM b->'parameters' THEN
        v_status:='parameters_differ';
    ELSE
        v_status:='parameters_match';
    END IF;
    RETURN jsonb_build_object('status',v_status,'scope','parameters_only','formation_authorized',false,'norm',n,'batch',b);
END $$;

COMMENT ON FUNCTION lot_procedure_parameters(uuid,uuid) IS
'Partial source semantics and exact fixed/linear batch snapshot verification. No complex-rule support or proof of actual lot scaling, compatibility or formation authorization.';
COMMENT ON FUNCTION lot_procedure_parameters_compare(uuid,uuid,uuid) IS
'Partial parameter comparison only; source values compared rather than applied batch amounts, no lot formation permission.';
REVOKE ALL ON FUNCTION lot_procedure_parameters(uuid,uuid),lot_procedure_parameters_compare(uuid,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION lot_procedure_parameters(uuid,uuid),lot_procedure_parameters_compare(uuid,uuid,uuid) FROM mes_app;
    END IF;
END $$;

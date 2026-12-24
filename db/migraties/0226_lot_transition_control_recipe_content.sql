-- D141: prove that the frozen batch snapshot preserves its own dispatch baseline.
SET search_path=fabriek,public;

CREATE FUNCTION lot_transition_control_recipe_content(p_revision uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH items(kind, content) AS (
        SELECT 'step',to_jsonb(s)-ARRAY['id','revision_id']
        FROM control_recipe_step s WHERE s.revision_id=p_revision
        UNION ALL
        SELECT 'parameter',to_jsonb(p)-ARRAY['id','revision_id']
        FROM control_recipe_parameter p WHERE p.revision_id=p_revision
        UNION ALL
        SELECT 'limit',(to_jsonb(l)-ARRAY['id','parameter_id'])
            || jsonb_build_object('recipe_parameter_id',p.recipe_parameter_id)
        FROM control_recipe_parameter p JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id
        WHERE p.revision_id=p_revision
        UNION ALL
        SELECT 'material',to_jsonb(m)-ARRAY['id','revision_id']
        FROM control_recipe_material m WHERE m.revision_id=p_revision
        UNION ALL
        SELECT 'personnel',to_jsonb(q)-ARRAY['id','revision_id','planned_user_ids']
        FROM control_recipe_personnel_requirement q WHERE q.revision_id=p_revision
        UNION ALL
        SELECT 'execution_option',to_jsonb(o)-ARRAY['id','revision_id']
        FROM control_recipe_execution_option o WHERE o.revision_id=p_revision
        UNION ALL
        SELECT 'calculation',to_jsonb(c)-ARRAY['id','revision_id']
        FROM control_recipe_calculation c WHERE c.revision_id=p_revision
    )
    SELECT jsonb_build_object(
        'planned_quantity',r.planned_quantity,'measurement_unit_id',r.measurement_unit_id,
        'reference_quantity',r.reference_quantity,'reference_unit_id',r.reference_unit_id,'rounding',r.rounding,
        'instructions',r.instructions,
        'items',coalesce((SELECT jsonb_agg(to_jsonb(items) ORDER BY kind,content) FROM items),'[]'::jsonb))
    FROM control_recipe_revision r WHERE r.id=p_revision
$$;

CREATE FUNCTION lot_transition_control_recipe_check(p_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH source AS (
        SELECT current.id AS revision_id, baseline.id AS baseline_id, baseline.recipe_version_id,
               cr.batch_id, cr.id AS control_recipe_id
        FROM control_recipe_revision current
        JOIN control_recipe cr ON cr.id=current.control_recipe_id
        CROSS JOIN LATERAL (
            SELECT r.* FROM control_recipe_revision r
            WHERE r.control_recipe_id=cr.id AND r.baseline='release' AND r.revision<=current.revision
            ORDER BY r.revision DESC LIMIT 1
        ) baseline
        JOIN job_dispatch d ON d.id=baseline.job_dispatch_id AND d.job_order_id=cr.job_order_id
                           AND d.batch_id=cr.batch_id AND d.recipe_release_id=baseline.recipe_release_id
                           AND d.planned_quantity=baseline.planned_quantity AND d.measurement_unit_id=baseline.measurement_unit_id
        JOIN recipe_formula f ON f.recipe_version_id=baseline.recipe_version_id
                             AND f.reference_quantity=baseline.reference_quantity AND f.reference_unit_id=baseline.reference_unit_id
        WHERE current.id=p_revision AND current.recipe_release_id=p_release
          AND baseline.recipe_release_id=p_release AND baseline.recipe_version_id=current.recipe_version_id
          AND lot_transition_control_recipe_structure_check(p_release,current.id)
          AND lot_transition_control_recipe_structure_check(p_release,baseline.id)
    ), expected(kind, identity, parent) AS (
        SELECT 'parameter',p.id,NULL::uuid FROM source s JOIN recipe_parameter p USING (recipe_version_id)
        UNION ALL
        SELECT 'limit',l.id,l.parameter_id FROM source s JOIN recipe_parameter_limit l USING (recipe_version_id)
        UNION ALL
        SELECT 'material',m.id,NULL FROM source s JOIN recipe_material_requirement m USING (recipe_version_id)
        UNION ALL
        SELECT 'personnel',q.id,NULL FROM source s JOIN recipe_personnel_requirement q USING (recipe_version_id)
        UNION ALL
        SELECT 'execution_option',o.id,NULL FROM source s JOIN recipe_execution_option o USING (recipe_version_id)
    ), captured(kind, identity, parent) AS (
        SELECT 'parameter',p.recipe_parameter_id,NULL::uuid
        FROM source s JOIN control_recipe_parameter p ON p.revision_id=s.baseline_id
        UNION ALL
        SELECT 'limit',l.recipe_parameter_limit_id,p.recipe_parameter_id
        FROM source s JOIN control_recipe_parameter p ON p.revision_id=s.baseline_id
        JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id
        UNION ALL
        SELECT 'material',m.recipe_material_requirement_id,NULL
        FROM source s JOIN control_recipe_material m ON m.revision_id=s.baseline_id
        UNION ALL
        SELECT 'personnel',q.recipe_personnel_requirement_id,NULL
        FROM source s JOIN control_recipe_personnel_requirement q ON q.revision_id=s.baseline_id
        UNION ALL
        SELECT 'execution_option',o.recipe_execution_option_id,NULL
        FROM source s JOIN control_recipe_execution_option o ON o.revision_id=s.baseline_id
    ), expected_calculations AS (
        SELECT b.rule_id,CASE WHEN b.parameter_limit_id IS NOT NULL THEN 'parameter_limit' ELSE 'material_requirement' END AS target_kind,
               coalesce(p.code,m.code) AS target_code
        FROM source s JOIN recipe_scaling_binding b USING (recipe_version_id)
        LEFT JOIN recipe_parameter_limit l ON l.id=b.parameter_limit_id
        LEFT JOIN recipe_parameter p ON p.id=l.parameter_id
        LEFT JOIN recipe_material_requirement m ON m.id=b.material_requirement_id
    ), captured_calculations AS (
        SELECT c.rule_id,c.target_kind,c.target_code
        FROM source s JOIN control_recipe_calculation c ON c.revision_id=s.baseline_id
    ), expected_instructions AS (
        SELECT coalesce(jsonb_agg(jsonb_build_object('code',i.code,'element_code',e.code,'position',i.position,
            'text',i.instruction_text,'confirmation_required',i.confirmation_required,'adjustable',a.instruction_id IS NOT NULL)
            ORDER BY e.code,i.position),'[]'::jsonb) AS instructions
        FROM source s JOIN recipe_instruction i USING (recipe_version_id)
        JOIN recipe_procedural_element e ON e.id=i.procedural_element_id
        LEFT JOIN recipe_instruction_adjustment a ON a.recipe_version_id=s.recipe_version_id AND a.instruction_id=i.id
    ), execution_snapshots AS (
        SELECT DISTINCT l.revision_id,x.id IS NOT NULL AS exact_step
        FROM source s JOIN stapregistratie a ON a.batch_id=s.batch_id
        LEFT JOIN control_recipe_execution_link l ON l.stapregistratie_id=a.id
        LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
        LEFT JOIN control_recipe_step x ON x.id=e.control_recipe_step_id AND x.revision_id=l.revision_id
                                        AND x.processtap_id=a.processtap_id AND x.execution_level='batch'
    ), result AS (
        SELECT CASE
            WHEN NOT EXISTS (SELECT 1 FROM source) THEN 'unproven_batch_snapshot'
            WHEN EXISTS ((TABLE expected EXCEPT ALL TABLE captured) UNION ALL (TABLE captured EXCEPT ALL TABLE expected))
              OR EXISTS ((TABLE expected_calculations EXCEPT ALL TABLE captured_calculations)
                         UNION ALL (TABLE captured_calculations EXCEPT ALL TABLE expected_calculations))
              OR EXISTS (SELECT 1 FROM source s JOIN control_recipe_revision r ON r.id=s.baseline_id
                         CROSS JOIN expected_instructions e WHERE r.instructions IS DISTINCT FROM e.instructions)
                THEN 'incomplete_dispatch_snapshot'
            WHEN EXISTS (SELECT 1 FROM source s WHERE lot_transition_control_recipe_content(s.revision_id)
                       IS DISTINCT FROM lot_transition_control_recipe_content(s.baseline_id))
                THEN 'batch_snapshot_content_differs'
            WHEN EXISTS (SELECT 1 FROM execution_snapshots x WHERE NOT x.exact_step)
                THEN 'unproven_executed_batch_snapshot'
            WHEN EXISTS (
                SELECT 1 FROM source s CROSS JOIN execution_snapshots x
                LEFT JOIN control_recipe_revision r ON r.id=x.revision_id
                WHERE r.control_recipe_id IS DISTINCT FROM s.control_recipe_id
                   OR lot_transition_control_recipe_content(x.revision_id)
                       IS DISTINCT FROM lot_transition_control_recipe_content(s.baseline_id)
            ) THEN 'executed_batch_snapshot_content_differs'
            ELSE 'batch_snapshot_content_matches'
        END AS status
    )
    SELECT jsonb_build_object('status',result.status,'dispatch_baseline_id',(SELECT baseline_id FROM source)) FROM result
$$;

COMMENT ON FUNCTION lot_transition_control_recipe_check(uuid,uuid) IS
'Check frozen CR semantics against the exact earlier dispatch baseline. Combine with the D141 release comparison. Planned resource assignments are not recipe requirements.';
REVOKE ALL ON FUNCTION lot_transition_control_recipe_content(uuid),lot_transition_control_recipe_check(uuid,uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION work_request_lot_procedure_check(p_request uuid,p_transition_evidence uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    norm_release uuid;
    original_release uuid;
    original_comparison jsonb;
    candidate_status text;
    batch_row record;
    comparison jsonb;
    batches jsonb:='[]'::jsonb;
    blockers text[]:='{}';
    participating_releases uuid[]:='{}';
    seen uuid[]:='{}';
BEGIN
    SELECT norm_recipe_release_id INTO norm_release
      FROM work_request WHERE id=p_request AND status='planned' AND lot_id IS NULL;
    IF NOT FOUND THEN
        blockers:=array_append(blockers,'request_not_open');
    ELSIF p_transition_evidence IS NOT NULL THEN
        candidate_status:=work_request_lot_transition_status(p_request,p_transition_evidence)->>'status';
        IF candidate_status IS DISTINCT FROM 'current_candidate' THEN
            blockers:=array_append(blockers,coalesce(candidate_status,'unproven_transition'));
        ELSE
            SELECT selected_release_id INTO norm_release FROM work_request_lot_transition_evidence
             WHERE id=p_transition_evidence;
        END IF;
    END IF;

    IF candidate_status='current_candidate' THEN
        SELECT norm_recipe_release_id INTO original_release FROM work_request WHERE id=p_request;
        original_comparison:=lot_transition_batch_release_check(original_release,norm_release);
        IF original_comparison->>'status' IS DISTINCT FROM 'batch_release_content_matches' THEN
            blockers:=array_append(blockers,'transition_batch_release_unproven');
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM recipe_release r WHERE r.id=norm_release
              AND NOT EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(r.recipe_version_id))
        ) THEN
            blockers:=array_append(blockers,'unproven_selected_lot_contract');
        END IF;
    END IF;

    IF norm_release IS NULL OR lot_procedure_structure(norm_release,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_norm_release');
    END IF;
    FOR batch_row IN SELECT * FROM work_request_lot_batch_evidence(p_request) ORDER BY sequence_no,job_code LOOP
        comparison:=NULL;
        IF batch_row.batch_id=ANY(seen) THEN
            blockers:=array_append(blockers,'duplicate_batch');
        END IF;
        IF batch_row.batch_id IS NOT NULL THEN
            seen:=array_append(seen,batch_row.batch_id);
        END IF;
        IF batch_row.ready IS DISTINCT FROM true THEN
            blockers:=array_append(blockers,'batch_not_ready');
        ELSE
            participating_releases:=array_append(participating_releases,batch_row.recipe_release_id);
            IF candidate_status='current_candidate' THEN
                comparison:=jsonb_build_object(
                    'release',lot_transition_batch_release_check(batch_row.recipe_release_id,norm_release),
                    'snapshot',lot_transition_control_recipe_check(batch_row.recipe_release_id,batch_row.revision_id));
                IF comparison->'release'->>'status' IS DISTINCT FROM 'batch_release_content_matches' THEN
                    blockers:=array_append(blockers,'participant_batch_release_unproven');
                END IF;
                IF comparison->'snapshot'->>'status' IS DISTINCT FROM 'batch_snapshot_content_matches' THEN
                    blockers:=array_append(blockers,'participant_batch_snapshot_unproven');
                END IF;
            ELSE
                comparison:=lot_procedure_compare(norm_release,batch_row.recipe_release_id,batch_row.revision_id);
                IF comparison->>'status' IS DISTINCT FROM 'projections_match' THEN
                    blockers:=array_append(blockers,'batch_projections_unproven');
                END IF;
            END IF;
        END IF;
        batches:=batches||jsonb_build_array(jsonb_build_object('batch_id',batch_row.batch_id,
            'job_code',batch_row.job_code,'revision_id',batch_row.revision_id,'ready',batch_row.ready,'comparison',comparison));
    END LOOP;
    -- Equal projections against the norm do not establish compatibility between participants.
    IF EXISTS (
        WITH participating_versions AS (
            SELECT DISTINCT recipe_version_id
            FROM recipe_release
            WHERE id=ANY(participating_releases)
        )
        SELECT 1
        FROM recipe_compatibility_rule AS rule
        JOIN participating_versions AS source ON source.recipe_version_id=rule.recipe_version_id
        JOIN participating_versions AS target ON target.recipe_version_id=rule.other_recipe_version_id
    ) THEN
        blockers:=array_append(blockers,'participating_revision_incompatibility');
    END IF;
    IF jsonb_array_length(batches)=0 THEN
        blockers:=array_append(blockers,'no_participating_batch');
    END IF;

    RETURN jsonb_build_object('status',CASE WHEN cardinality(blockers)=0 THEN 'projections_match' ELSE 'blocked' END,
        'formation_authorized',false,'norm_release_id',norm_release,'transition_status',candidate_status,
        'transition_batch_release',original_comparison,
        'blockers',to_jsonb(ARRAY(SELECT DISTINCT x FROM unnest(blockers) AS x ORDER BY x)),'batches',batches);
END $$;

CREATE OR REPLACE FUNCTION work_request_lot_contract_preview(p_request uuid,p_transition_evidence uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE procedure_check jsonb; scale_check jsonb; selected_release uuid;
    batch_projection jsonb;
BEGIN
    procedure_check:=work_request_lot_procedure_check(p_request,p_transition_evidence);
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    IF p_transition_evidence IS NULL THEN
        scale_check:=work_request_lot_formation_limits(p_request,selected_release,p_before);
    ELSIF procedure_check->>'transition_status'='current_candidate' THEN
        SELECT coalesce(jsonb_agg(jsonb_build_object('batch_id',e.batch_id,'revision_id',e.revision_id,
                   'release_comparison',e.comparison->'release',
                   'batch_snapshot_matches',e.comparison->'snapshot'->>'status'='batch_snapshot_content_matches',
                   'batch_snapshot',e.comparison->'snapshot') ORDER BY e.position),'[]'::jsonb) INTO batch_projection
        FROM jsonb_array_elements(procedure_check->'batches') WITH ORDINALITY AS item(batch,position)
        CROSS JOIN LATERAL (
            SELECT item.batch->'batch_id' AS batch_id,item.batch->'revision_id' AS revision_id,
                   item.batch->'comparison' AS comparison,item.position
        ) e
        WHERE (item.batch->>'ready')::boolean;
    END IF;
    RETURN jsonb_build_object('formation_authorized',false,'procedure',procedure_check,
                              'transition_batch_release',procedure_check->'transition_batch_release','transition_batches',batch_projection,'scale',scale_check);
END $$;

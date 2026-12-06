-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De kandidaat bevriest de berekende grenzen van alle lotgrondslagen (D148).
CREATE OR REPLACE FUNCTION work_request_lot_contract_candidate_locked(p_request uuid,p_transition_evidence uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE preview jsonb; procedure_check jsonb; selected_release uuid; selected_version uuid;
    selected_round uuid; formation jsonb; formation_occurrence uuid; structure jsonb;
    requirements jsonb; parameters jsonb; materials jsonb; scale_rules jsonb; parameter_identities jsonb;
    formation_rule_count integer; scale_result jsonb; formation_limits jsonb;
    source_evidence jsonb; candidate jsonb; blockers text[]:='{}';
BEGIN
    preview:=work_request_lot_contract_check_locked(p_request,p_transition_evidence,p_before);
    procedure_check:=preview->'procedure';
    IF procedure_check->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',coalesce(procedure_check->'blockers',jsonb_build_array('unproven_procedure')));
    END IF;
    IF p_before IS NULL OR NOT isfinite(p_before) OR p_before>statement_timestamp() THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('invalid_measurement_cutoff'));
    END IF;
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    SELECT r.recipe_version_id,r.round_id INTO selected_version,selected_round
        FROM recipe_release r JOIN recipe_review_round q ON (q.id,q.recipe_version_id)=(r.round_id,r.recipe_version_id)
        WHERE r.id=selected_release;
    IF selected_version IS NULL OR EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(selected_version)) THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('unproven_formation_contract'));
    END IF;
    SELECT to_jsonb(f)||jsonb_build_object('occurrence_id',b.procedural_element_id,
               'step_id',b.processtap_id,'step_code',b.processtap_code),b.procedural_element_id
      INTO formation,formation_occurrence
      FROM recipe_lot_formation f JOIN recipe_step_binding b
        ON (b.recipe_version_id,b.id)=(f.recipe_version_id,f.step_binding_id)
      WHERE f.recipe_version_id=selected_version AND b.execution_level='lot';
    structure:=lot_procedure_structure(selected_release,NULL);
    IF formation IS NULL OR structure->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(structure->'lot_steps') AS s(item)
                      WHERE s.item->>'occurrence_id'=formation_occurrence::text
                        AND s.item->>'source_step_id'=formation->>'step_binding_id') THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('unproven_formation_identity'));
    END IF;
    source_evidence:=work_request_lot_transition_sources(p_request);
    requirements:=lot_procedure_requirements(selected_release,NULL);
    parameters:=lot_procedure_parameters(selected_release,NULL);
    materials:=lot_procedure_materials(selected_release,NULL);
    parameter_identities:=lot_procedure_parameter_identities(selected_release);
    IF parameter_identities IS NULL THEN
        blockers:=array_append(blockers,'unproven_lot_parameter_identities');
    END IF;
    IF requirements->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_requirements');
    END IF;
    IF parameters->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_parameters');
    END IF;
    IF materials->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_material_requirements');
    END IF;
    SELECT coalesce(jsonb_agg(to_jsonb(s)||jsonb_build_object('occurrence_id',p.procedural_element_id)
        ORDER BY s.parameter_id,s.category),'[]'::jsonb),
        count(*)
      INTO scale_rules,formation_rule_count
      FROM recipe_lot_parameter_scale s JOIN recipe_parameter p
        ON (p.recipe_version_id,p.id)=(s.recipe_version_id,s.parameter_id)
      WHERE s.recipe_version_id=selected_version;
    scale_result:=preview->'scale';
    IF scale_result->'blockers'='[]'::jsonb AND jsonb_typeof(scale_result->'limits')='array'
       AND (CASE WHEN jsonb_typeof(scale_result->'limits')='array'
                 THEN jsonb_array_length(scale_result->'limits')=formation_rule_count ELSE false END) THEN
        formation_limits:=scale_result->'limits';
    ELSIF p_transition_evidence IS NOT NULL AND formation_rule_count=0 THEN
        -- An explicit successor with no formation limits needs no formation-time scaling.
        -- Never treat an unresolved scale rule as an empty result.
        formation_limits:='[]'::jsonb;
    ELSE
        blockers:=array_append(blockers,'unproven_formation_limits');
    END IF;
    candidate:=jsonb_build_object('request_id',p_request,'measurement_cutoff',p_before,
        'original_release_id',source_evidence->'original_release_id','selected_release_id',selected_release,
        'recipe_version_id',selected_version,'review_round_id',selected_round,
        'transition_evidence_id',p_transition_evidence,'source_evidence',source_evidence,
        'formation',formation,'lot_applications',structure->'lot_steps',
        'requirements',requirements,'parameters',parameters,'materials',materials,
        'parameter_identities',parameter_identities,
        'scale_rules',scale_rules,'formation_limits',formation_limits,
        'procedure_evidence',procedure_check,'scale_evidence',scale_result);
    RETURN jsonb_build_object('status',CASE WHEN cardinality(blockers)=0 THEN 'projected' ELSE 'blocked' END,
        'formation_authorized',false,'candidate',candidate,'blockers',to_jsonb(blockers));
END $$;

COMMENT ON FUNCTION work_request_lot_contract_candidate_locked(uuid,uuid,timestamptz) IS
'Internal candidate projection only, under 0225 scope and locks. Exact released formation and participant identities, source semantics and formation limits. No persistence or authorization. D141 scaling with actual formation rules remains blocked.';
REVOKE ALL ON FUNCTION work_request_lot_contract_candidate_locked(uuid,uuid,timestamptz) FROM PUBLIC;
COMMENT ON FUNCTION work_request_lot_contract_candidate_locked(uuid,uuid,timestamptz) IS
'Internal candidate projection only, under 0225 scope and locks. Exact released formation and participant identities, source semantics, parameter identities and formation limits. No persistence or authorization. D141 scaling with actual formation rules remains blocked.';

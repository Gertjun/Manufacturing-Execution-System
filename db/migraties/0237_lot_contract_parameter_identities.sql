-- WP5.3: freeze exact parameter, field binding and limit identities per released lot application.
-- Source definitions only. Applied values, measurement writes and runtime authorization remain separate.
SET search_path=fabriek,public;

CREATE FUNCTION lot_procedure_parameter_identities(p_release uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE version_id uuid; structure jsonb; semantics jsonb; step jsonb; position_no integer;
    definitions jsonb; definition jsonb; parameter_identity jsonb; limit_ids jsonb;
    applications jsonb:='[]'::jsonb; identities jsonb; parameter_count integer;
BEGIN
    SELECT r.recipe_version_id INTO version_id FROM recipe_release r WHERE r.id=p_release;
    structure:=lot_procedure_structure(p_release,NULL);
    semantics:=lot_procedure_parameters(p_release,NULL);
    IF version_id IS NULL OR structure->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR semantics->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR jsonb_typeof(structure->'lot_steps') IS DISTINCT FROM 'array'
       OR jsonb_typeof(semantics->'parameters'->'applications') IS DISTINCT FROM 'array'
       OR jsonb_array_length(structure->'lot_steps')=0
       OR jsonb_array_length(structure->'lot_steps')
          <>jsonb_array_length(semantics->'parameters'->'applications') THEN
        RETURN NULL;
    END IF;
    FOR step,position_no IN
        SELECT x.item,x.ordinal::integer FROM jsonb_array_elements(structure->'lot_steps')
          WITH ORDINALITY AS x(item,ordinal) ORDER BY x.ordinal
    LOOP
        definitions:=semantics->'parameters'->'applications'->(position_no-1);
        IF definitions->'path' IS DISTINCT FROM step->'path'
           OR jsonb_typeof(definitions->'parameters') IS DISTINCT FROM 'array' THEN
            RETURN NULL;
        END IF;
        identities:='[]'::jsonb;
        FOR definition IN SELECT x.item FROM jsonb_array_elements(definitions->'parameters') x(item)
        LOOP
            -- Do not resolve via current global field names, codes or route.
            SELECT count(*), (jsonb_agg(jsonb_build_object(
                     'recipe_parameter_id',p.id,'recipe_parameter_binding_id',b.id,'field_id',b.veld_id,
                     'definition',definition))->0)
              INTO parameter_count,parameter_identity
              FROM recipe_parameter p JOIN recipe_parameter_binding b
                ON (b.recipe_version_id,b.parameter_id)=(p.recipe_version_id,p.id)
              WHERE p.recipe_version_id=version_id AND p.procedural_element_id::text=step->>'occurrence_id'
                AND p.code=definition->>'code' AND b.veld_id::text=definition->'binding'->>'field_id'
                AND b.veld_processtap_id::text=step->>'step_id';
            IF parameter_count<>1 OR jsonb_typeof(definition->'limits') IS DISTINCT FROM 'array'
               OR EXISTS (SELECT 1 FROM jsonb_array_elements(identities) i
                          WHERE i->>'field_id'=parameter_identity->>'field_id'
                             OR i->>'recipe_parameter_id'=parameter_identity->>'recipe_parameter_id') THEN
                RETURN NULL;
            END IF;
            SELECT coalesce(jsonb_agg(jsonb_build_object('recipe_parameter_limit_id',l.id,'category',l.category)
                          ORDER BY x.ordinal),'[]'::jsonb) INTO limit_ids
              FROM jsonb_array_elements(definition->'limits') WITH ORDINALITY x(item,ordinal)
              JOIN recipe_parameter_limit l ON l.recipe_version_id=version_id
                AND l.parameter_id::text=parameter_identity->>'recipe_parameter_id'
                AND l.category=x.item->>'category';
            IF jsonb_array_length(limit_ids)<>jsonb_array_length(definition->'limits') THEN
                RETURN NULL;
            END IF;
            identities:=identities||jsonb_build_array(parameter_identity||jsonb_build_object('limit_identities',limit_ids));
        END LOOP;
        IF jsonb_array_length(identities)<>(SELECT count(*) FROM recipe_parameter p
              WHERE p.recipe_version_id=version_id AND p.procedural_element_id::text=step->>'occurrence_id') THEN
            RETURN NULL;
        END IF;
        applications:=applications||jsonb_build_array(jsonb_build_object(
            'occurrence_id',step->'occurrence_id','step_binding_id',step->'source_step_id',
            'step_id',step->'step_id','position',position_no,'parameters',identities));
    END LOOP;
    RETURN applications;
END $$;
COMMENT ON FUNCTION lot_procedure_parameter_identities(uuid) IS
'Exact released lot application source parameter, binding and limit identities with frozen definitions. NULL means unproven; empty parameters per known application are explicit. No applied limit or execution authorization.';
REVOKE ALL ON FUNCTION lot_procedure_parameter_identities(uuid) FROM PUBLIC;
DO $$ DECLARE login text;
BEGIN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
            EXECUTE format('REVOKE ALL ON FUNCTION lot_procedure_parameter_identities(uuid) FROM %I',login);
        END IF;
    END LOOP;
END $$;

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
        count(*) FILTER (WHERE p.procedural_element_id=formation_occurrence)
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
'Internal candidate projection only, under 0225 scope and locks. Exact released formation and participant identities, source semantics, parameter identities and formation limits. No persistence or authorization. D141 scaling with actual formation rules remains blocked.';
REVOKE ALL ON FUNCTION work_request_lot_contract_candidate_locked(uuid,uuid,timestamptz) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION work_request_lot_contract_candidate_locked(uuid,uuid,timestamptz) FROM mes_app;
    END IF;
END $$;

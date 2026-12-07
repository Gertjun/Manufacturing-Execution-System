-- 0250 (D150, #159): de D139/D141-overgang voor open werk van vóór de lotketen wordt verwijderd.
-- Een lot wordt alleen nog gevormd volgens de lotprocedure van de normvrijgave van het work request zelf
-- (D148); een opvolgende vrijgave via persoonlijk overgangsbewijs bestaat niet meer. Weg: het overgangsbewijs,
-- activering via een overgang, de vergelijking van batchvrijgaven en Control Recipe-inhoud voor een opvolger,
-- de kolommen transition_evidence_id en de parameter die het bewijs doorgaf. De bronprojectie heet nu
-- work_request_lot_contract_sources. Stopt zonder iets te wijzigen als er toch overgangsbewijs bestaat.
SET search_path = fabriek, public;

DO $guard$
BEGIN
    IF EXISTS (SELECT 1 FROM work_request_lot_transition_evidence)
       OR EXISTS (SELECT 1 FROM work_request_lot_activation WHERE transition_evidence_id IS NOT NULL OR original_release_id<>selected_release_id)
       OR EXISTS (SELECT 1 FROM lot_contract_snapshot WHERE transition_evidence_id IS NOT NULL OR original_release_id<>selected_release_id) THEN
        RAISE EXCEPTION 'Migratie 0250 gestopt: deze database bevat overgangsbewijs voor lotvorming (D139/D141); neem contact op voordat dit wordt verwijderd'
            USING ERRCODE='55000';
    END IF;
END $guard$;

-- Deelnemers en bronrevisies van het work request op het moment van vormen (was work_request_lot_transition_sources).
CREATE FUNCTION work_request_lot_contract_sources(p_request uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('request_id',w.id,'request_change_no',w.change_no,
        'original_release_id',w.norm_recipe_release_id,'product_id',o.product_id,
        'jobs',coalesce((
            SELECT jsonb_agg(jsonb_build_object('job_id',j.id,'job_change_no',j.change_no,
                'job_status',j.status,'batch_id',b.id,'batch_status',b.status,
                'job_release_id',j.recipe_release_id,'revision_id',r.id,
                'revision_release_id',r.recipe_release_id,'recipe_version_id',r.recipe_version_id)
                ORDER BY j.sequence,j.id)
              FROM job_order j LEFT JOIN batch b ON b.id=j.batch_id
              LEFT JOIN control_recipe c ON c.batch_id=b.id AND c.job_order_id=j.id
              LEFT JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id) AND r.control_recipe_id=c.id
              AND EXISTS (SELECT 1 FROM recipe_release rr WHERE rr.id=r.recipe_release_id AND rr.recipe_version_id=r.recipe_version_id)
             WHERE j.work_request_id=w.id AND j.status<>'cancelled'
        ),'[]'::jsonb))
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_request
$$;
REVOKE ALL ON FUNCTION work_request_lot_contract_sources(uuid) FROM PUBLIC;

DROP FUNCTION work_request_lot_procedure_check(uuid,uuid);
-- D150: alleen de normvrijgave van het work request zelf.
CREATE FUNCTION work_request_lot_procedure_check(p_request uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    norm_release uuid;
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
            comparison:=lot_procedure_compare(norm_release,batch_row.recipe_release_id,batch_row.revision_id);
            IF comparison->>'status' IS DISTINCT FROM 'projections_match' THEN
                blockers:=array_append(blockers,'batch_projections_unproven');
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
        'formation_authorized',false,'norm_release_id',norm_release,
        'blockers',to_jsonb(ARRAY(SELECT DISTINCT x FROM unnest(blockers) AS x ORDER BY x)),'batches',batches);
END $$;
COMMENT ON FUNCTION work_request_lot_procedure_check(uuid) IS
'Owner-only diagnostic of the exact request against its own norm release (D150). Read snapshot only; no formation check under locks.';
REVOKE ALL ON FUNCTION work_request_lot_procedure_check(uuid) FROM PUBLIC;

DROP FUNCTION work_request_lot_contract_preview(uuid,uuid,timestamptz);
CREATE FUNCTION work_request_lot_contract_preview(p_request uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE procedure_check jsonb; scale_check jsonb; selected_release uuid;
BEGIN
    procedure_check:=work_request_lot_procedure_check(p_request);
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    scale_check:=work_request_lot_formation_limits(p_request,selected_release,p_before);
    RETURN jsonb_build_object('formation_authorized',false,'procedure',procedure_check,'scale',scale_check);
END $$;
REVOKE ALL ON FUNCTION work_request_lot_contract_preview(uuid,timestamptz) FROM PUBLIC;

DROP FUNCTION work_request_lot_contract_check_locked(uuid,uuid,timestamptz);
CREATE FUNCTION work_request_lot_contract_check_locked(p_request uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; request work_request%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation')<>'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    SELECT * INTO request FROM work_request WHERE id=p_request FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=request.production_order_id;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(request.hierarchy_id),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=p_request)
        ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=p_request ORDER BY id FOR UPDATE;
    RETURN work_request_lot_contract_preview(p_request,p_before);
END $$;
COMMENT ON FUNCTION work_request_lot_contract_check_locked(uuid,timestamptz) IS
'Owner-only scoped recheck using 0213 work request, batch, then job locks. Performs no lot or attempt writes and grants no formation authorization.';
REVOKE ALL ON FUNCTION work_request_lot_contract_check_locked(uuid,timestamptz) FROM PUBLIC;

DROP FUNCTION work_request_lot_contract_candidate_locked(uuid,uuid,timestamptz);
-- De kandidaat bevriest de berekende grenzen van alle lotgrondslagen (D148).
CREATE FUNCTION work_request_lot_contract_candidate_locked(p_request uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE preview jsonb; procedure_check jsonb; selected_release uuid; selected_version uuid;
    selected_round uuid; formation jsonb; formation_occurrence uuid; structure jsonb;
    requirements jsonb; parameters jsonb; materials jsonb; scale_rules jsonb; parameter_identities jsonb;
    formation_rule_count integer; scale_result jsonb; formation_limits jsonb;
    source_evidence jsonb; candidate jsonb; blockers text[]:='{}';
BEGIN
    preview:=work_request_lot_contract_check_locked(p_request,p_before);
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
    source_evidence:=work_request_lot_contract_sources(p_request);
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
    ELSE
        blockers:=array_append(blockers,'unproven_formation_limits');
    END IF;
    candidate:=jsonb_build_object('request_id',p_request,'measurement_cutoff',p_before,
        'original_release_id',source_evidence->'original_release_id','selected_release_id',selected_release,
        'recipe_version_id',selected_version,'review_round_id',selected_round,
        'source_evidence',source_evidence,
        'formation',formation,'lot_applications',structure->'lot_steps',
        'requirements',requirements,'parameters',parameters,'materials',materials,
        'parameter_identities',parameter_identities,
        'scale_rules',scale_rules,'formation_limits',formation_limits,
        'procedure_evidence',procedure_check,'scale_evidence',scale_result);
    RETURN jsonb_build_object('status',CASE WHEN cardinality(blockers)=0 THEN 'projected' ELSE 'blocked' END,
        'formation_authorized',false,'candidate',candidate,'blockers',to_jsonb(blockers));
END $$;
COMMENT ON FUNCTION work_request_lot_contract_candidate_locked(uuid,timestamptz) IS
'Internal candidate projection under 0225 scope and locks: exact released formation and participant identities, source semantics, parameter identities and formation limits of the request norm (D150). No persistence or authorization.';
REVOKE ALL ON FUNCTION work_request_lot_contract_candidate_locked(uuid,timestamptz) FROM PUBLIC;

DROP FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid,timestamptz);
-- Atomaire vorming met bevroren lotgrenzen (D148).
CREATE FUNCTION work_request_form_lot_contract(
    p_lot uuid,p_request uuid,p_lot_number text,p_reason text,p_password text,
    p_pc uuid,p_operator uuid,p_registration uuid,p_cutoff timestamptz)
RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    actor uuid;
    request work_request%ROWTYPE;
    order_product uuid;
    area text;
    projection jsonb;
    contract jsonb;
    snapshot lot_contract_snapshot%ROWTYPE;
    activation work_request_lot_activation%ROWTYPE;
    selected_release uuid;
    selected_version uuid;
    formation_binding uuid;
    formation_step uuid;
    batch_ids uuid[];
    composition jsonb;
    frozen_route jsonb;
    batch_count integer;
    nominal_count integer;
    approval_required boolean;
    approver uuid;
    requested_reason text:=nullif(btrim(p_reason),'');
    auth text;
    change_no integer;
BEGIN
    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation')<>'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    IF p_lot IS NULL OR p_request IS NULL OR p_lot_number IS NULL OR p_registration IS NULL
       OR p_cutoff IS NULL OR NOT isfinite(p_cutoff) OR p_cutoff>statement_timestamp() THEN
        RAISE EXCEPTION 'Exacte lotaanvraag en geldig meetvenster vereist' USING ERRCODE='22023';
    END IF;

    SELECT o.product_id INTO order_product FROM production_order o
    JOIN work_request w ON w.production_order_id=o.id WHERE w.id=p_request FOR UPDATE OF o;
    SELECT * INTO request FROM work_request WHERE id=p_request FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    area:=planning_area_code(request.hierarchy_id);
    IF authorization_permits(actor,'execution.lot.create',area,order_product,NULL) IS NOT TRUE
       OR NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor AND o.actief)
       OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
        RAISE EXCEPTION 'Geen actuele persoonlijke bevoegdheid voor lotvorming' USING ERRCODE='42501';
    END IF;

    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=p_lot OR work_request_id=p_request
        ORDER BY lot_id LIMIT 1;
    IF FOUND THEN
        IF NOT EXISTS (
            SELECT 1 FROM lot_control_recipe l JOIN lot n ON n.id=l.lot_id
            JOIN stapregistratie a ON a.id=snapshot.formation_registration_id
            JOIN lot_contract_attempt t ON t.registration_id=a.id
            JOIN lot_contract_application f ON f.id=t.application_id AND f.lot_id=l.lot_id
            WHERE snapshot.lot_id=p_lot AND snapshot.work_request_id=p_request
              AND l.lot_id=p_lot AND l.work_request_id=p_request AND l.formed_by=actor
              AND n.lotnummer=p_lot_number AND a.id=p_registration AND a.pc_id=p_pc AND a.operator_id=p_operator
              AND snapshot.measurement_cutoff=p_cutoff AND t.attempt_no=1
              AND f.recipe_binding_id=snapshot.formation_binding_id
              AND snapshot.evidence->>'formation_request_reason' IS NOT DISTINCT FROM requested_reason
        ) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere lotvorming' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','lot_id',p_lot);
    END IF;
    IF request.status<>'planned' OR request.lot_id IS NOT NULL THEN
        RAISE EXCEPTION 'Lotcontract vereist een open work request' USING ERRCODE='55000';
    END IF;

    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=p_request)
        ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=p_request ORDER BY id FOR UPDATE;
    -- Serialize release lifecycle changes before projecting the contract again.
    PERFORM 1 FROM master_recipe m WHERE m.id IN (
        SELECT r.master_recipe_id FROM recipe_release r WHERE r.id=request.norm_recipe_release_id
            OR r.id IN (SELECT j.recipe_release_id FROM job_order j WHERE j.work_request_id=p_request)
    ) ORDER BY m.id FOR UPDATE;
    projection:=work_request_lot_contract_candidate_locked(p_request,p_cutoff);
    IF projection->>'status' IS DISTINCT FROM 'projected'
       OR projection->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Lotcontract geblokkeerd: %',projection->'blockers' USING ERRCODE='55000';
    END IF;
    contract:=projection->'candidate';
    selected_release:=(contract->>'selected_release_id')::uuid;
    selected_version:=(contract->>'recipe_version_id')::uuid;
    formation_binding:=(contract->'formation'->>'step_binding_id')::uuid;
    formation_step:=(contract->'formation'->>'step_id')::uuid;

    -- D148: bevroren parameters en lotgrenzen worden bij uitvoering toegepast.
    IF jsonb_typeof(contract->'formation_limits') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Lotgrenzen van de vormingsfase zijn niet bewezen' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal WHERE release_id=selected_release)
       OR EXISTS (SELECT 1 FROM recipe_release_blockers(selected_version) WHERE code='binding_step_repeated_unsupported') THEN
        RAISE EXCEPTION 'Vrijgave van de lotprocedure is niet uitvoerbaar' USING ERRCODE='55000';
    END IF;
    PERFORM 1 FROM processtap s
    WHERE s.id IN (SELECT (x->>'step_id')::uuid FROM jsonb_array_elements(contract->'lot_applications') x)
    ORDER BY s.id FOR SHARE;
    IF NOT EXISTS (SELECT 1 FROM processtap WHERE id=formation_step AND actief AND is_lot_stap AND niveau='lot')
       OR EXISTS (
           SELECT 1 FROM jsonb_array_elements(contract->'lot_applications') x
           WHERE NOT EXISTS (SELECT 1 FROM processtap s WHERE s.id=(x->>'step_id')::uuid
                             AND s.code=x->>'step_code' AND s.actief AND s.niveau='lot')
       ) THEN
        RAISE EXCEPTION 'Vormingstoepassing past niet bij het huidige uitvoeringscontract' USING ERRCODE='55000';
    END IF;
    -- The preliminary gateway projection is diagnostic only. Enforce the
    -- actual projected contract after the master recipe and step locks.
    SELECT * INTO activation FROM work_request_lot_activation WHERE work_request_id=p_request;
    IF FOUND THEN
        IF (activation.original_release_id,activation.selected_release_id)
           IS DISTINCT FROM (request.norm_recipe_release_id,selected_release) THEN
            RAISE EXCEPTION 'Lotactivering wijkt af van het definitieve contract' USING ERRCODE='55000';
        END IF;
        PERFORM lot_contract_formation_execution_check(contract);
    END IF;
    SELECT jsonb_agg(x.item->>'step_code' ORDER BY x.position) INTO frozen_route
    FROM jsonb_array_elements(contract->'lot_applications') WITH ORDINALITY AS x(item,position);
    SELECT array_agg(e.batch_id ORDER BY e.sequence_no,e.job_code),
           jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,
             'control_recipe_code',e.control_code,'revision',e.revision,'master_recipe_version_id',e.recipe_version_id,
             'control_recipe_revision_id',e.revision_id,'recipe_release_id',e.recipe_release_id)
             ORDER BY e.sequence_no,e.job_code)
      INTO batch_ids,composition FROM work_request_lot_batch_evidence(p_request) e WHERE e.ready;
    batch_count:=cardinality(batch_ids);
    IF batch_count IS NULL OR batch_count<>jsonb_array_length(contract->'source_evidence'->'jobs') THEN
        RAISE EXCEPTION 'Onbewezen deelnemers aan lotvorming' USING ERRCODE='55000';
    END IF;

    SELECT r.nominal_batch_count,r.deviation_approval_required INTO nominal_count,approval_required
    FROM recipe_lot_rule r WHERE r.recipe_version_id=selected_version;
    IF nominal_count IS DISTINCT FROM request.nominal_batch_count OR approval_required IS NULL THEN
        RAISE EXCEPTION 'Vrijgegeven lotnorm wijkt af van het work request' USING ERRCODE='55000';
    END IF;
    IF batch_count<>nominal_count THEN
        IF requested_reason IS NULL OR char_length(requested_reason) NOT BETWEEN 3 AND 2000 THEN
            RAISE EXCEPTION 'Afwijkend batchaantal vereist een reden' USING ERRCODE='22023';
        END IF;
        IF approval_required THEN
            IF authorization_permits(actor,'execution.correct',area,order_product,NULL) IS NOT TRUE THEN
                RAISE EXCEPTION 'Geen actuele bevoegdheid voor afwijkend batchaantal' USING ERRCODE='42501';
            END IF;
            auth:=work_release_authenticate(actor,p_password);
            IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
            approver:=actor;
        END IF;
    END IF;

    INSERT INTO lot(id,lotnummer) VALUES (p_lot,p_lot_number);
    UPDATE batch SET status='in_lot',lot_id=p_lot WHERE id=ANY(batch_ids);
    INSERT INTO lot_control_recipe(lot_id,work_request_id,nominal_batch_count,actual_batch_count,deviation_reason,
        approval_required,approved_by,composition,lot_route,formed_by)
    VALUES (p_lot,p_request,nominal_count,batch_count,CASE WHEN batch_count<>nominal_count THEN requested_reason END,
        approval_required,approver,composition,frozen_route,actor);
    PERFORM set_config('fabriek.work_request_lot','on',true);
    UPDATE work_request w SET status='lot_formed',lot_id=p_lot,change_no=w.change_no+1
        WHERE w.id=p_request RETURNING w.change_no INTO change_no;
    PERFORM set_config('fabriek.work_request_lot','',true);
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_request,change_no,'planned','lot_formed',actor,CASE WHEN batch_count<>nominal_count THEN requested_reason END);
    PERFORM set_config('fabriek.maak_lot','aan',true);
    INSERT INTO stapregistratie(id,processtap_id,lot_id,poging,pc_id,operator_id)
    VALUES (p_registration,formation_step,p_lot,1,p_pc,p_operator);
    PERFORM set_config('fabriek.maak_lot','uit',true);
    INSERT INTO lot_contract_snapshot(lot_id,work_request_id,original_release_id,selected_release_id,recipe_version_id,
        review_round_id,formation_binding_id,formation_registration_id,measurement_cutoff,evidence)
    VALUES (p_lot,p_request,request.norm_recipe_release_id,selected_release,selected_version,
        (contract->>'review_round_id')::uuid,formation_binding,p_registration,p_cutoff,
        projection||jsonb_build_object('formation_request_reason',requested_reason));
    PERFORM lot_contract_application_capture(p_lot);
    PERFORM lot_contract_formation_attempt_capture(p_lot);
    RETURN jsonb_build_object('status','formed','lot_id',p_lot,'batch_count',batch_count,'deviation',batch_count<>nominal_count);
END $$;
COMMENT ON FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,timestamptz) IS
'Atomic internal writer for an explicit frozen lot contract of the request norm (D148, D150): applied lot limits are enforced at execution.';
REVOKE ALL ON FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,timestamptz) FROM PUBLIC;

CREATE OR REPLACE FUNCTION execution_work_request_form_lot_contract(
    p_lot uuid,p_request uuid,p_lot_number text,p_reason text,p_password text,
    p_pc uuid,p_operator uuid,p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    actor uuid:=execution_transaction_actor();
    product uuid;
    request work_request%ROWTYPE;
    activation work_request_lot_activation%ROWTYPE;
    snapshot lot_contract_snapshot%ROWTYPE;
    cutoff timestamptz;
    candidate jsonb;
BEGIN
    IF current_setting('transaction_isolation')<>'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT o.product_id INTO product FROM production_order o
    JOIN work_request w ON w.production_order_id=o.id WHERE w.id=p_request FOR UPDATE OF o;
    SELECT * INTO request FROM work_request WHERE id=p_request FOR UPDATE;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(request.hierarchy_id),product,NULL) IS NOT TRUE
       OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief) THEN
        RAISE EXCEPTION 'Geen actuele persoonlijke bevoegdheid voor lotvorming' USING ERRCODE='42501';
    END IF;
    SELECT * INTO activation FROM work_request_lot_activation WHERE work_request_id=p_request;
    IF activation.work_request_id IS NULL OR activation.original_release_id IS DISTINCT FROM request.norm_recipe_release_id THEN
        RAISE EXCEPTION 'Duurzame lotactivering vereist' USING ERRCODE='55000';
    END IF;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE work_request_id=p_request;
    IF FOUND THEN
        IF (snapshot.original_release_id,snapshot.selected_release_id)
           IS DISTINCT FROM (activation.original_release_id,activation.selected_release_id) THEN
            RAISE EXCEPTION 'Lotactivering wijkt af van het gevormde contract' USING ERRCODE='55000';
        END IF;
        cutoff:=snapshot.measurement_cutoff;
    ELSE
        cutoff:=statement_timestamp();
        candidate:=work_request_lot_contract_candidate_locked(p_request,cutoff);
        IF candidate->>'status' IS DISTINCT FROM 'projected'
           OR candidate->'candidate'->>'selected_release_id' IS DISTINCT FROM activation.selected_release_id::text THEN
            RAISE EXCEPTION 'Lotactivering of contractkandidaat is geblokkeerd' USING ERRCODE='55000';
        END IF;
        PERFORM lot_contract_formation_execution_check(candidate->'candidate');
    END IF;
    RETURN work_request_form_lot_contract(p_lot,p_request,p_lot_number,p_reason,p_password,
        p_pc,p_operator,p_registration,cutoff);
END $$;

CREATE OR REPLACE FUNCTION lot_contract_snapshot_insert_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE contract jsonb:=NEW.evidence->'candidate'; sources jsonb; formation jsonb;
    parent lot_control_recipe%ROWTYPE; request work_request%ROWTYPE; binding recipe_step_binding%ROWTYPE;
    source_count integer; unique_batches integer; unique_jobs integer; actual_count integer;
    source_revisions jsonb; formed_revisions jsonb;
BEGIN
    IF NEW.evidence->>'status' IS DISTINCT FROM 'projected'
       OR NEW.evidence->'formation_authorized' IS DISTINCT FROM 'false'::jsonb
       OR NEW.evidence->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR jsonb_typeof(contract) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'Onbewezen lotcontract' USING ERRCODE='23514';
    END IF;
    sources:=contract->'source_evidence';
    formation:=contract->'formation';
    IF jsonb_typeof(sources->'jobs') IS DISTINCT FROM 'array'
       OR jsonb_typeof(formation) IS DISTINCT FROM 'object'
       OR jsonb_typeof(contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_typeof(contract->'formation_limits') IS DISTINCT FROM 'array'
       OR jsonb_typeof(contract->'scale_rules') IS DISTINCT FROM 'array'
       OR contract->'procedure_evidence'->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Onvolledig lotcontract' USING ERRCODE='23514';
    END IF;
    IF ROW(contract->>'request_id',contract->>'original_release_id',contract->>'selected_release_id',
           contract->>'recipe_version_id',contract->>'review_round_id',
           formation->>'step_binding_id',(contract->>'measurement_cutoff')::timestamptz)
       IS DISTINCT FROM ROW(NEW.work_request_id::text,NEW.original_release_id::text,NEW.selected_release_id::text,
           NEW.recipe_version_id::text,NEW.review_round_id::text,
           NEW.formation_binding_id::text,NEW.measurement_cutoff) THEN
        RAISE EXCEPTION 'Lotcontractidentiteit wijkt af' USING ERRCODE='23514';
    END IF;
    SELECT * INTO parent FROM lot_control_recipe WHERE lot_id=NEW.lot_id;
    SELECT * INTO request FROM work_request WHERE id=NEW.work_request_id;
    SELECT * INTO binding FROM recipe_step_binding WHERE id=NEW.formation_binding_id AND recipe_version_id=NEW.recipe_version_id;
    IF parent.work_request_id IS DISTINCT FROM NEW.work_request_id
       OR request.lot_id IS DISTINCT FROM NEW.lot_id OR request.status IS DISTINCT FROM 'lot_formed'
       OR request.norm_recipe_release_id IS DISTINCT FROM NEW.original_release_id
       OR sources->>'request_id' IS DISTINCT FROM NEW.work_request_id::text
       OR sources->>'original_release_id' IS DISTINCT FROM NEW.original_release_id::text
       OR (sources->>'request_change_no')::integer+1 IS DISTINCT FROM request.change_no
       OR NEW.measurement_cutoff>parent.formed_at
       OR NEW.recorded_at<parent.formed_at OR NEW.recorded_at>clock_timestamp() THEN
        RAISE EXCEPTION 'Lotcontract hoort niet bij het gevormde work request' USING ERRCODE='23514';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM recipe_release r WHERE (r.id,r.recipe_version_id,r.round_id)
                   =(NEW.selected_release_id,NEW.recipe_version_id,NEW.review_round_id))
       OR NOT EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE (f.recipe_version_id,f.step_binding_id)
                      =(NEW.recipe_version_id,NEW.formation_binding_id))
       OR binding.execution_level IS DISTINCT FROM 'lot'
       OR formation->>'occurrence_id' IS DISTINCT FROM binding.procedural_element_id::text
       OR formation->>'step_id' IS DISTINCT FROM binding.processtap_id::text
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(contract->'lot_applications') x
                      WHERE x->>'source_step_id'=NEW.formation_binding_id::text
                        AND x->>'occurrence_id'=binding.procedural_element_id::text)
       OR NOT EXISTS (SELECT 1 FROM stapregistratie a WHERE a.id=NEW.formation_registration_id
                      AND a.lot_id=NEW.lot_id AND a.batch_id IS NULL
                      AND a.processtap_id=binding.processtap_id AND a.poging=1) THEN
        RAISE EXCEPTION 'Lotcontract heeft geen exacte vormingsregistratie' USING ERRCODE='23514';
    END IF;
    SELECT count(*),count(DISTINCT x->>'batch_id'),count(DISTINCT x->>'job_id'),
           jsonb_agg(jsonb_build_array(x->>'revision_id',x->>'revision_release_id') ORDER BY x->>'revision_id',x->>'revision_release_id')
      INTO source_count,unique_batches,unique_jobs,source_revisions
      FROM jsonb_array_elements(sources->'jobs') x;
    SELECT count(*) INTO actual_count FROM batch WHERE lot_id=NEW.lot_id;
    SELECT jsonb_agg(jsonb_build_array(x->>'control_recipe_revision_id',x->>'recipe_release_id')
                     ORDER BY x->>'control_recipe_revision_id',x->>'recipe_release_id')
      INTO formed_revisions FROM jsonb_array_elements(parent.composition) x;
    IF source_count IS DISTINCT FROM parent.actual_batch_count
       OR unique_batches<>source_count OR unique_jobs<>source_count OR actual_count<>source_count
       OR source_revisions IS DISTINCT FROM formed_revisions
       OR EXISTS (
           SELECT 1 FROM jsonb_array_elements(sources->'jobs') x
           WHERE NOT EXISTS (
               SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id
               JOIN control_recipe c ON c.batch_id=b.id AND c.job_order_id=j.id
               JOIN control_recipe_revision r ON r.control_recipe_id=c.id AND r.id=(x->>'revision_id')::uuid
               WHERE j.id=(x->>'job_id')::uuid AND j.work_request_id=NEW.work_request_id
                 AND b.id=(x->>'batch_id')::uuid AND b.lot_id=NEW.lot_id
                 AND j.status='completed' AND j.recipe_release_id=r.recipe_release_id
                 AND r.recipe_release_id=(x->>'revision_release_id')::uuid
                 AND r.recipe_version_id=(x->>'recipe_version_id')::uuid
           )
       ) THEN
        RAISE EXCEPTION 'Lotcontract heeft afwijkende deelnemers of bronrevisies' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION lot_contract_registration_count_limits(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    formed lot_control_recipe%ROWTYPE; contract jsonb; limits jsonb;
BEGIN
    evidence:=lot_contract_registration_parameters(p_registration);
    IF evidence IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id::text=evidence->>'application_id';
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    SELECT * INTO formed FROM lot_control_recipe WHERE lot_id=target.lot_id;
    contract:=snapshot.evidence->'candidate';
    IF formed.lot_id IS NULL OR formed.work_request_id IS DISTINCT FROM snapshot.work_request_id
       OR jsonb_typeof(formed.composition) IS DISTINCT FROM 'array'
       OR jsonb_array_length(formed.composition) IS DISTINCT FROM formed.actual_batch_count THEN RETURN NULL; END IF;
    limits:=lot_contract_count_limits(contract,target.position,target.application,
        formed.actual_batch_count,formed.nominal_batch_count);
    IF limits IS NULL THEN RETURN NULL; END IF;
    RETURN (evidence-'parameters')||jsonb_build_object('limits',limits,'formation_authorized',false);
END $$;

CREATE OR REPLACE FUNCTION work_request_lot_activate_new() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Before cutover, existing planning clients can still create work on
    -- historical unconfigured norms. Configured norms always require D142.
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=NEW.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id))
    ) THEN
        INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by)
        VALUES (NEW.id,NEW.norm_recipe_release_id,NEW.norm_recipe_release_id,NEW.created_by);
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION work_request_lot_activate_new() FROM PUBLIC;

DROP FUNCTION work_request_lot_activate_transition(uuid,uuid);
DROP FUNCTION work_request_lot_transition_confirm(uuid,uuid,uuid,jsonb,text,text);
DROP FUNCTION work_request_lot_transition_permitted(uuid,text,uuid);
DROP FUNCTION work_request_lot_transition_status(uuid,uuid);
DROP FUNCTION work_request_lot_transition_sources(uuid);
DROP FUNCTION lot_transition_control_recipe_check(uuid,uuid);
DROP FUNCTION lot_transition_control_recipe_structure_check(uuid,uuid);
DROP FUNCTION lot_transition_control_recipe_content(uuid);
DROP FUNCTION lot_transition_batch_release_check(uuid,uuid);
DROP FUNCTION recipe_transition_batch_projection(uuid);

-- Zonder overgang is de gekozen vrijgave altijd de normvrijgave.
ALTER TABLE work_request_lot_activation DROP COLUMN transition_evidence_id;
ALTER TABLE work_request_lot_activation ADD CONSTRAINT work_request_lot_activation_norm_release CHECK (original_release_id=selected_release_id);
ALTER TABLE lot_contract_snapshot DROP COLUMN transition_evidence_id;
ALTER TABLE lot_contract_snapshot ADD CONSTRAINT lot_contract_snapshot_norm_release CHECK (original_release_id=selected_release_id);
COMMENT ON TABLE work_request_lot_activation IS
'Durable server-side routing for a work request whose norm release has a lot formation (D142, D150).';
DROP TABLE work_request_lot_transition_evidence;

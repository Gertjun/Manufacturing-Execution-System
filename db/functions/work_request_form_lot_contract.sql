-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION work_request_form_lot_contract(
    p_lot uuid,p_request uuid,p_lot_number text,p_reason text,p_password text,
    p_pc uuid,p_operator uuid,p_registration uuid,p_transition_evidence uuid,p_cutoff timestamptz)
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
              AND snapshot.transition_evidence_id IS NOT DISTINCT FROM p_transition_evidence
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
            OR r.id=(SELECT e.selected_release_id FROM work_request_lot_transition_evidence e
                     WHERE e.id=p_transition_evidence AND e.work_request_id=p_request)
    ) ORDER BY m.id FOR UPDATE;
    projection:=work_request_lot_contract_candidate_locked(p_request,p_transition_evidence,p_cutoff);
    IF projection->>'status' IS DISTINCT FROM 'projected'
       OR projection->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Lotcontract geblokkeerd: %',projection->'blockers' USING ERRCODE='55000';
    END IF;
    contract:=projection->'candidate';
    selected_release:=(contract->>'selected_release_id')::uuid;
    selected_version:=(contract->>'recipe_version_id')::uuid;
    formation_binding:=(contract->'formation'->>'step_binding_id')::uuid;
    formation_step:=(contract->'formation'->>'step_id')::uuid;

    -- The current recording path still applies legacy limits. Do not start a
    -- contracted lot with limits until its exact parameter enforcement exists.
    IF contract->'scale_rules' IS DISTINCT FROM '[]'::jsonb
       OR contract->'formation_limits' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Uitvoering van bevroren lotgrenzen is nog niet beschikbaar' USING ERRCODE='55000';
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
        IF (activation.original_release_id,activation.selected_release_id,activation.transition_evidence_id)
           IS DISTINCT FROM (request.norm_recipe_release_id,selected_release,p_transition_evidence) THEN
            RAISE EXCEPTION 'Lotactivering wijkt af van het definitieve contract' USING ERRCODE='55000';
        END IF;
        -- Prevent both updates and phantom inserts into the global configuration
        -- until commit. NOWAIT fails closed instead of waiting while holding
        -- order, request, batch, job, master recipe and step locks.
        LOCK TABLE veld, stap_grondstof IN SHARE MODE NOWAIT;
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
        review_round_id,transition_evidence_id,formation_binding_id,formation_registration_id,measurement_cutoff,evidence)
    VALUES (p_lot,p_request,request.norm_recipe_release_id,selected_release,selected_version,
        (contract->>'review_round_id')::uuid,p_transition_evidence,formation_binding,p_registration,p_cutoff,
        projection||jsonb_build_object('formation_request_reason',requested_reason));
    PERFORM lot_contract_application_capture(p_lot);
    PERFORM lot_contract_formation_attempt_capture(p_lot);
    RETURN jsonb_build_object('status','formed','lot_id',p_lot,'batch_count',batch_count,'deviation',batch_count<>nominal_count);
END $$;

COMMENT ON FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid,timestamptz) IS
'Atomic internal writer for an explicit frozen lot contract. Runtime exposure requires enforcement of the exact released application requirements and limits.';
REVOKE ALL ON FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid,timestamptz) FROM PUBLIC;

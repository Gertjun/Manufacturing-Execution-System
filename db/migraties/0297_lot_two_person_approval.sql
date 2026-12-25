-- D190 (#189, bevinding 88): een afwijkend lot goedkeuren met twee personen. De operator vormt het lot; de ploegleider keurt
-- in hetzelfde venster goed met eigen naam en wachtwoord. Beide personen staan bij het lot. Zelf vormen en goedkeuren blijft mogelijk.
SET search_path=fabriek,public;

-- Naam en wachtwoord van de goedkeurder. Een mislukte poging telt mee als inlogpoging en komt als uitkomst terug, zodat hij bewaard blijft.
CREATE FUNCTION lot_approver_authenticate(p_name text,p_password text,p_area text,p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE login record; account uuid;
BEGIN
    PERFORM execution_transaction_actor();
    SELECT * INTO login FROM inloggen(btrim(p_name),p_password,NULL);
    IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
    SELECT id INTO account FROM gebruiker WHERE id=login.id AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen;
    IF account IS NULL THEN RETURN jsonb_build_object('status','denied'); END IF;
    IF authorization_permits(account,'execution.correct',p_area,p_product,NULL) IS NOT TRUE THEN
        RETURN jsonb_build_object('status','not_permitted');
    END IF;
    RETURN jsonb_build_object('status','ok','id',account);
END $$;

DROP FUNCTION execution_work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid);
DROP FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,timestamptz);

CREATE OR REPLACE FUNCTION work_request_form_lot_contract(
    p_lot uuid,p_request uuid,p_lot_number text,p_reason text,p_password text,
    p_pc uuid,p_operator uuid,p_registration uuid,p_cutoff timestamptz,p_approver uuid DEFAULT NULL)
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
            IF p_approver IS NOT NULL THEN approver:=p_approver;
            ELSE
                IF authorization_permits(actor,'execution.correct',area,order_product,NULL) IS NOT TRUE THEN
                    RAISE EXCEPTION 'Geen actuele bevoegdheid voor afwijkend batchaantal' USING ERRCODE='42501';
                END IF;
                auth:=work_release_authenticate(actor,p_password);
                IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
                approver:=actor;
            END IF;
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

CREATE OR REPLACE FUNCTION execution_work_request_form_lot_contract(
    p_lot uuid,p_request uuid,p_lot_number text,p_reason text,p_password text,
    p_pc uuid,p_operator uuid,p_registration uuid,p_approver uuid DEFAULT NULL)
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
        p_pc,p_operator,p_registration,cutoff,p_approver);
END $$;

CREATE OR REPLACE FUNCTION work_request_form_lot_as(p_lot uuid, p_wr uuid, p_lotnummer text, p_reason text, p_password text, p_pc uuid, p_operator uuid, p_registratie uuid, p_approver uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE actor uuid; w work_request%ROWTYPE; o production_order%ROWTYPE; pv jsonb; ids uuid[]; n integer; reason text:=nullif(btrim(p_reason),'');
    approval boolean; approver uuid; auth text; lotstap processtap%ROWTYPE; wn integer; vers uuid[]; batch_composition jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    -- D189: het nummer hoort al bij dit lot; een getypt nummer mag er niet van afwijken.
    p_lotnummer:=lot_number_for(p_wr,p_lotnummer);
    IF p_lot IS NULL OR p_wr IS NULL OR p_lotnummer IS NULL OR p_registratie IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, work request, lotnummer en registratie vereist' USING ERRCODE='22023';
    END IF;
    -- D148: een work request met lotactivering vormt via het bevroren lotcontract (zelfde aanvraag, D18).
    IF EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=p_wr) THEN
        RETURN execution_work_request_form_lot_contract(p_lot,p_wr,p_lotnummer,p_reason,p_password,p_pc,p_operator,p_registratie,p_approver);
    END IF;
    SELECT * INTO w FROM work_request WHERE id=p_wr FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    -- Same lock order as work release, completion and rework: batch before job.
    IF EXISTS (SELECT 1 FROM lot_contract_snapshot x WHERE x.lot_id=p_lot OR x.work_request_id=w.id)
       OR EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=w.id) THEN
        RAISE EXCEPTION 'Bevroren lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_control_recipe x JOIN lot l ON l.id=x.lot_id
                        JOIN stapregistratie r ON r.lot_id=l.id AND r.id=p_registratie AND r.poging=1
                        JOIN processtap s ON s.id=r.processtap_id AND s.is_lot_stap
                        WHERE x.lot_id=p_lot AND x.work_request_id=p_wr AND l.lotnummer=p_lotnummer) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander lot of een andere lotregistratie' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','lot_id',p_lot);
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=w.id) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=w.id ORDER BY id FOR UPDATE;
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=w.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_material_scale s WHERE s.recipe_version_id=r.recipe_version_id)
        )
    ) THEN
        RAISE EXCEPTION 'Vrijgegeven lotcontract vereist de exacte vormingsaanvraag' USING ERRCODE='55000';
    END IF;
    pv:=work_request_lot_preview(w.id);
    IF jsonb_array_length(pv->'blockers')>0 THEN
        RAISE EXCEPTION 'Lot kan nog niet worden gevormd: %', CASE pv->'blockers'->>0
            WHEN 'not_open' THEN 'het work request is al gevormd of geannuleerd'
            WHEN 'job_orders_open' THEN 'er lopen nog job orders; voltooi of annuleer ze eerst'
            WHEN 'no_completed_batch' THEN 'er is geen voltooide batch'
            ELSE 'een voltooide batch is nog niet klaar voor een lot' END USING ERRCODE='55000';
    END IF;
    SELECT array_agg(e.batch_id ORDER BY e.sequence_no),array_agg(DISTINCT e.recipe_version_id),
           jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,'control_recipe_code',e.control_code,
               'revision',e.revision,'master_recipe_version_id',e.recipe_version_id,'control_recipe_revision_id',e.revision_id,
               'recipe_release_id',e.recipe_release_id) ORDER BY e.sequence_no)
      INTO ids,vers,batch_composition
      FROM work_request_lot_batch_evidence(w.id) e WHERE e.ready;
    -- Gemengde revisies alleen als niet expliciet incompatibel (in elke richting).
    IF EXISTS (SELECT 1 FROM recipe_compatibility_rule c WHERE c.recipe_version_id=ANY(vers) AND c.other_recipe_version_id=ANY(vers)) THEN
        RAISE EXCEPTION 'Receptrevisies in dit lot zijn expliciet incompatibel' USING ERRCODE='23514';
    END IF;
    n:=cardinality(ids);
    approval:=(pv->>'approval_required')::boolean;
    IF n<>w.nominal_batch_count THEN
        IF reason IS NULL OR char_length(reason) NOT BETWEEN 3 AND 2000 THEN
            RAISE EXCEPTION 'Het lot heeft % batches in plaats van %; geef een reden', n, w.nominal_batch_count USING ERRCODE='22023';
        END IF;
        IF approval THEN
            IF p_approver IS NOT NULL THEN approver:=p_approver;
            ELSE
                IF authorization_permits(actor,'execution.correct',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
                    RAISE EXCEPTION 'Het recept eist goedkeuring van een afwijkend aantal; laat de ploegleider het lot vormen' USING ERRCODE='42501';
                END IF;
                auth:=work_release_authenticate(actor,p_password);
                IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
                approver:=actor;
            END IF;
        END IF;
    ELSE
        reason:=NULL;
    END IF;
    SELECT * INTO lotstap FROM processtap WHERE is_lot_stap AND actief;
    INSERT INTO lot(id,lotnummer) VALUES (p_lot,p_lotnummer);
    UPDATE batch SET status='in_lot',lot_id=p_lot WHERE id=ANY(ids);
    INSERT INTO lot_control_recipe(lot_id,work_request_id,nominal_batch_count,actual_batch_count,deviation_reason,approval_required,approved_by,
        composition,lot_route,formed_by)
    VALUES (p_lot,w.id,w.nominal_batch_count,n,reason,approval,approver,
        batch_composition,
        coalesce((SELECT jsonb_agg(s.code ORDER BY r.plek) FROM route(o.product_id) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='lot'),'[]'::jsonb),
        actor);
    PERFORM set_config('fabriek.work_request_lot','on',true);
    UPDATE work_request SET status='lot_formed',lot_id=p_lot,change_no=change_no+1 WHERE id=w.id RETURNING change_no INTO wn;
    PERFORM set_config('fabriek.work_request_lot','',true);
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (w.id,wn,'planned','lot_formed',actor,reason);
    PERFORM set_config('fabriek.maak_lot','aan',true);
    INSERT INTO stapregistratie(id,processtap_id,lot_id,poging,pc_id,operator_id) VALUES (p_registratie,lotstap.id,p_lot,1,p_pc,p_operator);
    PERFORM set_config('fabriek.maak_lot','uit',true);
    RETURN jsonb_build_object('status','formed','lot_id',p_lot,'batch_count',n,'deviation',reason IS NOT NULL);
END $function$;

-- Bestaande ingang: wie het recht heeft, vormt en bevestigt zelf.
CREATE OR REPLACE FUNCTION work_request_form_lot(p_lot uuid,p_wr uuid,p_lotnummer text,p_reason text,p_password text,p_pc uuid,p_operator uuid,p_registratie uuid)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT work_request_form_lot_as(p_lot,p_wr,p_lotnummer,p_reason,p_password,p_pc,p_operator,p_registratie,NULL)
$$;

-- Twee personen: de ingelogde persoon vormt, de genoemde persoon keurt goed.
CREATE FUNCTION work_request_form_lot_approved(p_lot uuid,p_wr uuid,p_lotnummer text,p_reason text,p_approver text,p_password text,
    p_pc uuid,p_operator uuid,p_registratie uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE product uuid; area uuid; approval jsonb;
BEGIN
    SELECT o.product_id,w.hierarchy_id INTO product,area FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_wr;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    IF btrim(coalesce(p_approver,''))='' OR coalesce(p_password,'')='' THEN
        RAISE EXCEPTION 'Naam en wachtwoord van de ploegleider vereist' USING ERRCODE='22023';
    END IF;
    IF authorization_permits(execution_transaction_actor(),'execution.lot.create',planning_area_code(area),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    approval:=lot_approver_authenticate(p_approver,p_password,planning_area_code(area),product);
    IF approval->>'status'<>'ok' THEN RETURN jsonb_build_object('status',approval->>'status'); END IF;
    RETURN work_request_form_lot_as(p_lot,p_wr,p_lotnummer,p_reason,NULL,p_pc,p_operator,p_registratie,(approval->>'id')::uuid);
END $$;

CREATE OR REPLACE FUNCTION lot_genealogy_read(p_number text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp SET timezone='UTC' SET jit=off AS $$
DECLARE
 actor uuid:=execution_transaction_actor(); target uuid; f lot_control_recipe; w work_request; o production_order;
 s lot_contract_snapshot; modern boolean; jobs jsonb; candidate jsonb; source_data jsonb;
 current_ids uuid[]; members uuid[]:='{}'; job_keys uuid[]:='{}'; snapshot_keys uuid[]:='{}';
 seeds jsonb:='[]'; part jsonb; original jsonb; frozen jsonb:='[]'; formation jsonb; contract jsonb; current_rows jsonb;
 state text:='recorded'; reconciliation text:='not_applicable'; result text:='complete'; exclusion text;
 has_parent boolean; selected_version uuid; route_state text; scope_state text;
 unresolved boolean; bad boolean; residue boolean; regime_required boolean; activation_ok boolean; gap boolean; regime_proven boolean;
BEGIN
 -- execution_transaction_actor takes the personal lock. Require that the
 -- same session also existed in the STABLE reader's statement snapshot.
 IF NOT EXISTS (SELECT FROM execution_session es JOIN gebruiker g ON g.id=es.user_id
   WHERE es.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256')
     AND es.user_id=actor AND es.session_version=g.session_version AND g.actief AND NOT g.gedeeld
     AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' AND es.issued_at<=statement_timestamp()
     AND es.expires_at>statement_timestamp()) THEN RETURN NULL; END IF;
 SELECT id INTO target FROM lot WHERE lotnummer=p_number;
 SELECT array_agg(id) INTO current_ids FROM batch WHERE lot_id=target;
 -- An empty (K7) lot is never a genealogy. The lot read rule itself is applied inside the candidate
 -- graph below for every lot node (all members and lot registrations), once per product (B1-F07).
 IF current_ids IS NULL THEN RETURN NULL; END IF;
 SELECT * INTO f FROM lot_control_recipe WHERE lot_id=target;
 has_parent:=FOUND;
 SELECT * INTO s FROM lot_contract_snapshot WHERE lot_id=target;
 modern:=FOUND;
 seeds:=jsonb_build_array(jsonb_build_object('kind','lot','key',target));
 IF has_parent THEN
  SELECT * INTO STRICT w FROM work_request WHERE id=f.work_request_id;
  SELECT * INTO STRICT o FROM production_order WHERE id=w.production_order_id;
  IF w.lot_id IS DISTINCT FROM target OR w.status<>'lot_formed' OR w.nominal_batch_count<>f.nominal_batch_count
   OR NOT isfinite(f.formed_at) OR f.actual_batch_count<>jsonb_array_length(f.composition)
   OR f.actual_batch_count NOT BETWEEN 1 AND 50
   OR (f.approval_required AND f.actual_batch_count<>f.nominal_batch_count AND f.approved_by IS NULL)
   THEN state:='inconsistent'; END IF;
 -- Without a parent no formation is proven; modern residue there is a contradiction (G-H3a-B2 N04).
 -- G-H3a-B3 F06: both writers create the parent together with the claiming work request and its status
 -- transition, so a claiming work request or its activation without a parent is residue as well.
 ELSE state:=CASE WHEN modern OR EXISTS (SELECT FROM lot_contract_application a WHERE a.lot_id=target)
   OR EXISTS (SELECT FROM lot_contract_attempt t JOIN stapregistratie r ON r.id=t.registration_id WHERE r.lot_id=target)
   OR EXISTS (SELECT FROM work_request x WHERE x.lot_id=target)
   OR EXISTS (SELECT FROM work_request_lot_activation act JOIN work_request x ON x.id=act.work_request_id WHERE x.lot_id=target)
   THEN 'inconsistent' ELSE 'unavailable' END;
 END IF;

 IF modern THEN
  candidate:=s.evidence->'candidate'; source_data:=candidate->'source_evidence'; jobs:=source_data->'jobs';
  IF jsonb_typeof(jobs) IS DISTINCT FROM 'array' OR jsonb_typeof(candidate->'lot_applications') IS DISTINCT FROM 'array'
   OR NOT EXISTS (SELECT FROM product WHERE id=(source_data->>'product_id')::uuid)
   OR authorization_read_execution(actor,(source_data->>'product_id')::uuid) IS NOT TRUE THEN RETURN NULL; END IF;
  -- Every claimed identity of the snapshot is a node of the candidate graph (unknown -> 404).
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind',k,'key',v)),'[]') INTO part FROM (VALUES
    ('request',(candidate->>'request_id')::uuid),('request',(source_data->>'request_id')::uuid),
    ('release',(candidate->>'original_release_id')::uuid),('release',(candidate->>'selected_release_id')::uuid),
    ('release',(source_data->>'original_release_id')::uuid),('version',(candidate->>'recipe_version_id')::uuid),
    ('round',(candidate->>'review_round_id')::uuid),('binding',(candidate#>>'{formation,step_binding_id}')::uuid),
    ('occurrence',(candidate#>>'{formation,occurrence_id}')::uuid)) x(k,v);
  seeds:=seeds||part;
  SELECT coalesce(jsonb_agg(jsonb_build_object('kind',k,'key',v)),'[]') INTO part FROM jsonb_array_elements(candidate->'lot_applications') a(item)
    CROSS JOIN LATERAL (VALUES ('binding',(a.item->>'source_step_id')::uuid),('occurrence',(a.item->>'occurrence_id')::uuid)) x(k,v);
  seeds:=seeds||part;
  -- Frozen jobs: one statement. Every claim must resolve exactly (as STRICT did), and becomes a node.
  SELECT coalesce(array_agg((x.item->>'job_id')::uuid ORDER BY pos),'{}') INTO snapshot_keys
    FROM jsonb_array_elements(jobs) WITH ORDINALITY x(item,pos);
  SELECT bool_or(j.id IS NULL OR v.id IS NULL),coalesce(jsonb_agg(e.node) FILTER (WHERE e.node IS NOT NULL),'[]')
   INTO unresolved,part
   FROM jsonb_array_elements(jobs) x(item)
   LEFT JOIN job_order j ON j.id=(x.item->>'job_id')::uuid
   LEFT JOIN control_recipe_revision v ON v.id=(x.item->>'revision_id')::uuid
   LEFT JOIN control_recipe c ON c.id=v.control_recipe_id
   LEFT JOIN LATERAL (SELECT jsonb_build_object('kind',k,'key',n) AS node FROM (VALUES
     ('batch',j.batch_id),('batch',c.batch_id),('batch',(x.item->>'batch_id')::uuid),('job',j.id),('job',c.job_order_id),
     ('cr',c.id),('revision',v.id),('request',j.work_request_id),('release',j.recipe_release_id),
     ('release',v.recipe_release_id),('release',(x.item->>'revision_release_id')::uuid),
     ('release',(x.item->>'job_release_id')::uuid),('version',v.recipe_version_id),
     ('version',(x.item->>'recipe_version_id')::uuid)) y(k,n)) e ON true;
  IF unresolved THEN RETURN NULL; END IF;
  seeds:=seeds||part||jsonb_build_array(jsonb_build_object('kind','reg','key',s.formation_registration_id));
  IF cardinality(snapshot_keys) IS DISTINCT FROM f.actual_batch_count THEN state:='inconsistent'; END IF;
 END IF;

 IF has_parent THEN
  -- Frozen composition in one statement. Unknown keys or unresolved identities: 404 (as before).
  WITH entry AS (
    SELECT e.pos,e.item,b.id AS b_id,b.batchnummer,b.product_id AS b_product,j.id AS j_id,j.code AS j_code,j.status AS j_status,
      j.work_request_id AS j_request,j.batch_id AS j_batch,j.recipe_release_id AS j_release,j.change_no AS j_change,
      c.id AS c_id,c.code AS c_code,c.batch_id AS c_batch,c.job_order_id AS c_job,
      v.id AS v_id,v.revision AS v_revision,v.recipe_release_id AS v_release,v.recipe_version_id AS v_version,
      jr.recipe_version_id AS jr_version,cv.id AS cv_id,cc.batch_id AS cv_batch,cv.recipe_release_id AS cv_release,
      cv.recipe_version_id AS cv_version,cc.id AS cv_cr,
      -- G-H3a-B5 R03: a writer stores one shape per lot; one extended entry proves the extended shape.
      bool_or(e.item ?| ARRAY['recipe_release_id','control_recipe_revision_id']) OVER () AS lot_extended,
      count(*) OVER (PARTITION BY b.id) AS batch_uses,count(*) OVER (PARTITION BY j.id) AS job_uses
    FROM jsonb_array_elements(f.composition) WITH ORDINALITY e(item,pos)
    LEFT JOIN batch b ON b.batchnummer=e.item->>'batchnummer'
    LEFT JOIN job_order j ON j.code=e.item->>'job_order_code'
    LEFT JOIN control_recipe c ON c.code=e.item->>'control_recipe_code'
    LEFT JOIN control_recipe_revision v ON v.control_recipe_id=c.id AND v.revision::text=e.item->>'revision'
    LEFT JOIN recipe_release jr ON jr.id=j.recipe_release_id
    LEFT JOIN control_recipe_revision cv ON cv.id=(e.item->>'control_recipe_revision_id')::uuid
    LEFT JOIN control_recipe cc ON cc.id=cv.control_recipe_id)
  SELECT bool_or(jsonb_typeof(item) IS DISTINCT FROM 'object' OR item - ARRAY['batchnummer','job_order_code','control_recipe_code',
      'revision','master_recipe_version_id','recipe_release_id','control_recipe_revision_id'] <> '{}'::jsonb
      OR b_id IS NULL OR j_id IS NULL OR c_id IS NULL OR (item ? 'control_recipe_revision_id' AND cv_id IS NULL)),
    bool_or(batch_uses>1 OR job_uses>1 OR j_status<>'completed'
      OR (j_request,j_batch,c_batch,c_job,b_product) IS DISTINCT FROM (w.id,b_id,b_id,j_id,o.product_id)
      -- G-H3a-B3 F08: without a revision key no revision is linked; only present keys are compared.
      OR (item ? 'revision' AND v_id IS NULL) OR v_release<>j_release OR (v_id IS NOT NULL AND jr_version IS DISTINCT FROM v_version)
      OR (item ? 'revision' AND item->'revision' IS DISTINCT FROM to_jsonb(v_revision))
      OR (item ? 'master_recipe_version_id' AND item->>'master_recipe_version_id' IS DISTINCT FROM coalesce(v_version,cv_version,jr_version)::text)
      OR (modern AND NOT item ?& ARRAY['revision','master_recipe_version_id'])
      OR (modern AND (item->>'recipe_release_id' IS DISTINCT FROM v_release::text
        OR item->>'control_recipe_revision_id' IS DISTINCT FROM v_id::text
        OR (SELECT count(*) FROM jsonb_array_elements(jobs) x WHERE x @> jsonb_build_object(
          'job_id',j_id,'job_change_no',j_change,'job_status','completed','batch_id',b_id,'batch_status','in_productie',
          'job_release_id',j_release,'revision_id',v_id,'revision_release_id',v_release,'recipe_version_id',v_version))<>1))
      -- The later non-contract writer (work_request_form_lot) also stores release and revision ids, so the
      -- composition shape is no regime discriminator. G-H3a-B4 N03: every present key is compared exactly
      -- and on its own, against what is proven without it: the release against the job release (every
      -- revision carries it, F08), the revision id against the numbered revision when that key is present,
      -- otherwise against its own control recipe and job release. A missing key is never a contradiction.
      OR (NOT modern AND item ? 'recipe_release_id' AND item->>'recipe_release_id' IS DISTINCT FROM j_release::text)
      OR (NOT modern AND item ? 'control_recipe_revision_id' AND (cv_cr IS DISTINCT FROM c_id OR cv_release IS DISTINCT FROM j_release
        OR cv_version IS DISTINCT FROM jr_version OR (v_id IS NOT NULL AND cv_id IS DISTINCT FROM v_id)))),
    -- G-H3a-B2 N05 / G-H3a-B4 N03: a snapshotless entry without one of its revision keys is missing
    -- evidence, not a contradiction: the 0185 shape lacks revision or version, the later shape one of
    -- its release or revision ids.
    bool_or(NOT modern AND (NOT item ?& ARRAY['revision','master_recipe_version_id']
      OR (lot_extended AND NOT item ?& ARRAY['recipe_release_id','control_recipe_revision_id']))),
    coalesce(array_agg(b_id ORDER BY pos),'{}'),coalesce(array_agg(j_id ORDER BY pos),'{}'),
    coalesce(jsonb_agg(jsonb_build_object('batch_id',b_id,'batch_number',batchnummer,'job_order_id',j_id,
      'job_order_code',j_code,'control_recipe_id',c_id,'control_recipe_code',c_code,'revision_id',v_id,
      'revision',v_revision,'recipe_version_id',v_version,'recipe_release_id',v_release) ORDER BY pos),'[]'),
    coalesce((SELECT jsonb_agg(jsonb_build_object('kind',k,'key',n)) FROM entry x CROSS JOIN LATERAL (VALUES
      ('batch',x.b_id),('batch',x.j_batch),('batch',x.c_batch),('batch',x.cv_batch),('job',x.j_id),('job',x.c_job),('cr',x.c_id),
      ('revision',x.v_id),('revision',x.cv_id),('request',x.j_request),('release',x.j_release),('release',x.v_release),
      ('release',x.cv_release),('release',(x.item->>'recipe_release_id')::uuid),('version',x.v_version),('version',x.cv_version),
      ('version',(x.item->>'master_recipe_version_id')::uuid)) y(k,n)
      WHERE n IS NOT NULL),'[]')
   INTO unresolved,bad,gap,members,job_keys,frozen,part FROM entry;
  IF unresolved IS NOT FALSE THEN RETURN NULL; END IF;
  IF bad THEN state:='inconsistent'; ELSIF gap AND state='recorded' THEN state:='unavailable'; END IF;
  seeds:=seeds||part||jsonb_build_array(jsonb_build_object('kind','request','key',w.id));

  -- Work request job set W in one statement: S (selected), C (current), E (excluded).
  -- B1-F02: an exclusion is recorded only with one unique, causally ordered decision chain of existing actors.
  WITH jobset AS (
    SELECT j.*,EXISTS (SELECT FROM control_recipe cr JOIN batch bb ON bb.id=cr.batch_id
        JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id JOIN recipe_release rr ON rr.id=rv.recipe_release_id
        WHERE cr.job_order_id=j.id AND cr.batch_id=j.batch_id AND bb.product_id=o.product_id
          AND rr.id=j.recipe_release_id AND rv.recipe_version_id=rr.recipe_version_id)
        -- G-H3a-B2 N05: exactly one control recipe for this job and batch, all of its revisions on the job release.
        AND (SELECT count(*) FROM control_recipe cr WHERE cr.job_order_id=j.id OR cr.batch_id=j.batch_id)=1
        AND NOT EXISTS (SELECT FROM control_recipe cr JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id
          WHERE cr.job_order_id=j.id AND rv.recipe_release_id IS DISTINCT FROM j.recipe_release_id)
        -- G-H3a-B3 F08: control_recipe_change_apply copies release AND version from its base revision, so
        -- every revision (MOC included) carries the version of the job release.
        AND NOT EXISTS (SELECT FROM control_recipe cr JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id
          JOIN recipe_release rr ON rr.id=j.recipe_release_id
          WHERE cr.job_order_id=j.id AND rv.recipe_version_id IS DISTINCT FROM rr.recipe_version_id) AS chain_ok,
      j.id=ANY(job_keys) AS selected
    FROM job_order j WHERE j.work_request_id=w.id AND j.status<>'cancelled'),
  excluded AS (
    SELECT j.id,
      (SELECT count(*) FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no) AS completion_rows,
      (SELECT h.changed_at FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no
         AND (h.from_status,h.to_status)=('in_execution','completed')) AS completed_at,
      (SELECT count(*) FROM job_order_status_history h WHERE h.job_order_id=j.id AND h.change_no=j.change_no
         AND (h.from_status,h.to_status) IS DISTINCT FROM ('in_execution','completed')) AS completion_bad,
      (SELECT count(*) FROM batch_besluit d WHERE d.batch_id=j.batch_id AND d.besluit='afgekeurd') AS rejections,
      d.besloten_op AS rejected_at,d.besloten_door AS rejected_by,d.reden AS rejected_reason,
      EXISTS (SELECT FROM gebruiker g WHERE g.id=d.besloten_door) AS rejector_exists,
      EXISTS (SELECT FROM batch_besluit later WHERE later.batch_id=j.batch_id AND later.id<>d.id AND later.besloten_op>d.besloten_op) AS after_rejection,
      -- The historical writer records hold and rejection in one transaction (equal now()); any other
      -- decision at the same moment makes the order uncertain.
      EXISTS (SELECT FROM batch_besluit tie WHERE tie.batch_id=j.batch_id AND tie.id<>d.id AND tie.besloten_op=d.besloten_op
        AND tie.besluit<>'in_beoordeling') AS tie,
      -- G-H3a-B3 F07: verwerk_batch_besluit allows hold -> release/rework -> hold -> ... -> hold -> rejection.
      -- Every decision before the rejection must form that alternation in strictly increasing time (closed
      -- earlier cycles are allowed, also before completion); the last one is the terminal hold.
      (SELECT count(*)%2=1 AND bool_and(CASE WHEN q.pos%2=1 THEN q.besluit='in_beoordeling'
           ELSE q.besluit IN ('vrijgegeven','herbewerken') END AND (q.prev_at IS NULL OR q.besloten_op>q.prev_at))
       FROM (SELECT x.besluit,x.besloten_op,row_number() OVER w AS pos,lag(x.besloten_op) OVER w AS prev_at
             FROM batch_besluit x WHERE x.batch_id=j.batch_id AND x.id IS DISTINCT FROM d.id
             WINDOW w AS (ORDER BY x.besloten_op,x.id)) q) AS cycles_ok,
      last.besloten_op AS last_hold,
      -- The terminal hold: an existing actor; at the same moment as the rejection it must be the same actor
      -- (one writer transaction), otherwise the order of events is not proven (v0.5).
      (last.besluit='in_beoordeling' AND EXISTS (SELECT FROM gebruiker g WHERE g.id=last.besloten_door)
        AND (last.besloten_op<d.besloten_op OR last.besloten_door=d.besloten_door)) AS hold_ok,
      EXISTS (SELECT FROM batch bb WHERE bb.id=j.batch_id AND bb.status<>'afgekeurd') AS batch_not_rejected
    FROM jobset j LEFT JOIN batch_besluit d ON d.batch_id=j.batch_id AND d.besluit='afgekeurd'
    LEFT JOIN LATERAL (SELECT x.* FROM batch_besluit x WHERE x.batch_id=j.batch_id AND x.id IS DISTINCT FROM d.id
      ORDER BY x.besloten_op DESC,x.id DESC LIMIT 1) last ON true
    WHERE NOT j.selected),
  formation_history AS (
    SELECT count(*) AS n,bool_or((h.from_status,h.to_status,h.changed_by,h.reason)
        IS DISTINCT FROM ('planned'::text,'lot_formed'::text,f.formed_by,f.deviation_reason)) AS bad,
      min(h.changed_at) AS changed_at
    FROM work_request_status_history h WHERE h.work_request_id=w.id AND h.change_no=w.change_no),
  classified AS (
    SELECT CASE
      WHEN modern THEN 'inconsistent'
      WHEN e.completion_rows>1 OR e.completion_bad>0 OR e.rejections>1 OR fh.n>1 OR fh.bad
        OR (e.rejections=1 AND (e.batch_not_rejected OR e.after_rejection)) THEN 'inconsistent'
      WHEN e.rejections=1 AND e.completion_rows=1 AND fh.n=1 AND e.rejector_exists AND btrim(e.rejected_reason)<>''
        AND e.cycles_ok AND e.hold_ok AND NOT e.tie AND isfinite(e.completed_at) AND isfinite(e.rejected_at)
        AND isfinite(e.last_hold) AND isfinite(f.formed_at) AND isfinite(fh.changed_at)
        AND e.completed_at<e.last_hold AND e.last_hold<=e.rejected_at AND e.rejected_at<f.formed_at AND f.formed_at<=fh.changed_at
        THEN 'recorded'
      ELSE 'unavailable' END AS verdict
    FROM excluded e CROSS JOIN formation_history fh)
  SELECT bool_or(j.batch_id IS NULL),bool_or(j.status<>'completed' OR NOT j.chain_ok),bool_or(NOT j.selected),
    (SELECT CASE WHEN bool_or(verdict='inconsistent') THEN 'inconsistent' WHEN bool_or(verdict='unavailable') THEN 'unavailable'
       WHEN bool_or(verdict='recorded') THEN 'recorded' END FROM classified)
   INTO unresolved,bad,residue,exclusion FROM jobset j;
  IF unresolved THEN RETURN NULL; END IF;
  IF bad THEN state:='inconsistent'; END IF;
  IF residue THEN
   result:='proven_exclusions';
   IF state='recorded' OR exclusion='inconsistent' THEN state:=exclusion; END IF;
  END IF;
  IF modern AND (EXISTS (SELECT unnest(snapshot_keys) EXCEPT SELECT unnest(job_keys))
    OR EXISTS (SELECT unnest(job_keys) EXCEPT SELECT unnest(snapshot_keys))) THEN state:='inconsistent'; END IF;
 END IF;

 -- B1-F03: resolve and authorize the complete typed candidate graph before any projection.
 SELECT seeds||coalesce(jsonb_agg(jsonb_build_object('kind','batch','key',x)),'[]') INTO seeds FROM unnest(current_ids) x;
 scope_state:=genealogy_candidate_scope(actor,seeds,CASE WHEN has_parent THEN o.product_id END);
 IF scope_state='inconsistent' THEN state:='inconsistent';
 ELSIF scope_state IS DISTINCT FROM 'authorized' THEN RETURN NULL; END IF;

 IF has_parent THEN
  IF w.lot_id=target AND w.status='lot_formed' THEN original:=genealogy_release(w.norm_recipe_release_id,o.product_id); END IF;
  selected_version:=coalesce(s.recipe_version_id,(original->>'recipe_version_id')::uuid);
  -- B1-F01: the writer regime is proven independently. A norm with a lot formation, parameter or
  -- material basis requires the durable activation on exactly the norm release; any modern residue
  -- (activation, application, attempt) without a snapshot contradicts the legacy regime.
  regime_required:=EXISTS (SELECT FROM recipe_lot_formation lf WHERE lf.recipe_version_id=selected_version)
    OR EXISTS (SELECT FROM recipe_lot_parameter_scale sc WHERE sc.recipe_version_id=selected_version)
    OR EXISTS (SELECT FROM recipe_lot_material_scale sc WHERE sc.recipe_version_id=selected_version);
  SELECT count(*)=1 AND bool_and(act.original_release_id=w.norm_recipe_release_id AND act.selected_release_id=w.norm_recipe_release_id
      AND (NOT modern OR (act.original_release_id,act.selected_release_id)=(s.original_release_id,s.selected_release_id)))
   INTO activation_ok FROM work_request_lot_activation act WHERE act.work_request_id=w.id;
  -- G-H3a-B2 N04: residue also counts attempts whose application vanished.
  residue:=EXISTS (SELECT FROM work_request_lot_activation act WHERE act.work_request_id=w.id)
    OR EXISTS (SELECT FROM lot_contract_application a WHERE a.lot_id=target)
    OR EXISTS (SELECT FROM lot_contract_attempt t JOIN stapregistratie r ON r.id=t.registration_id WHERE r.lot_id=target);
  -- Positive trace of the formation writer: exactly one status transition planned -> lot_formed by the
  -- forming actor with the recorded reason. Absent: evidence missing (unavailable), never a fallback.
  -- G-H3a-B3 F06: the transition is the shared trace of both writers, not the regime discriminator (that
  -- is the snapshot, the durable activation, the recipe's lot requirements and the absence of residue above). Both write it after the parent in the same
  -- transaction with clock_timestamp(): a finite moment not before formed_at. Never proof of order itself.
  SELECT CASE WHEN count(*)=0 THEN NULL ELSE count(*)=1 AND bool_and((h.from_status,h.to_status,h.changed_by,h.reason)
      IS NOT DISTINCT FROM ('planned'::text,'lot_formed'::text,f.formed_by,f.deviation_reason)
      AND isfinite(h.changed_at) AND isfinite(f.formed_at) AND h.changed_at>=f.formed_at) END
   INTO regime_proven FROM work_request_status_history h WHERE h.work_request_id=w.id AND h.change_no=w.change_no;
  IF original IS NULL OR NOT EXISTS (SELECT FROM recipe_lot_rule rule WHERE rule.recipe_version_id=selected_version
      AND rule.nominal_batch_count=f.nominal_batch_count AND rule.deviation_approval_required=f.approval_required)
    OR (modern AND (NOT regime_required OR activation_ok IS NOT TRUE))
    OR (NOT modern AND (regime_required OR residue))
    THEN state:='inconsistent'; END IF;
  IF regime_proven IS FALSE THEN state:='inconsistent';
  ELSIF regime_proven IS NULL AND state='recorded' THEN state:='unavailable'; END IF;
  IF NOT modern THEN reconciliation:=state; END IF;
 END IF;
 route_state:=state;
 IF state='recorded' THEN
  IF jsonb_typeof(f.lot_route) IS DISTINCT FROM 'array' THEN route_state:='inconsistent';
  ELSIF jsonb_array_length(f.lot_route)=0 THEN route_state:=CASE WHEN modern THEN 'inconsistent' ELSE 'unavailable' END; END IF;
  IF jsonb_typeof(f.lot_route)='array' AND EXISTS (SELECT FROM jsonb_array_elements(f.lot_route) x
      WHERE jsonb_typeof(x)<>'string' OR btrim(x#>>'{}')='') THEN route_state:='inconsistent'; END IF;
  IF modern THEN
   contract:=genealogy_contract(s,w,f,o.product_id,original);
   IF contract IS NULL THEN route_state:='inconsistent'; END IF;
  END IF;
 END IF;
 SELECT jsonb_agg(jsonb_build_object('batch_id',id,'batch_number',batchnummer,
    'production_order_code',(SELECT po.code FROM job_order jo JOIN production_order po ON po.id=jo.production_order_id WHERE jo.batch_id=batch.id)) ORDER BY batchnummer,id)
  INTO current_rows FROM batch WHERE id=ANY(current_ids);
 IF route_state='recorded' THEN
  SELECT jsonb_build_object('lot_id',target,'work_request_id',w.id,'work_request_code',w.code,
    'production_order_id',o.id,'production_order_code',o.code,'nominal_batch_count',f.nominal_batch_count,
    'actual_batch_count',f.actual_batch_count,'deviation_reason',genealogy_field(to_jsonb(f.deviation_reason),'not_applicable'),
    'approval_required',f.approval_required,
    'approved_by',jsonb_build_object('id',f.approved_by,'identifier',ga.gebruikersnaam,'label_kind',
       CASE WHEN ga.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'approval_at',genealogy_field(NULL),
    'formed_by',jsonb_build_object('id',f.formed_by,'identifier',gf.gebruikersnaam,'label_kind',
       CASE WHEN gf.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'formed_at',f.formed_at,'lot_route',f.lot_route)
   INTO formation FROM (SELECT) seed LEFT JOIN gebruiker ga ON ga.id=f.approved_by LEFT JOIN gebruiker gf ON gf.id=f.formed_by;
 END IF;
 RETURN jsonb_build_object('schema_version',1,'lot',jsonb_build_object('id',target,'number',p_number),'read_at',statement_timestamp(),
  'sections',jsonb_build_object('current_members',genealogy_section('recorded',current_rows),
    'formation',genealogy_section(route_state,formation),'frozen_members',genealogy_section(state,frozen),
    'original_norm_release',genealogy_section(CASE WHEN original IS NOT NULL THEN 'recorded' WHEN has_parent THEN 'inconsistent' ELSE 'unavailable' END,original),
    'contract',genealogy_section(CASE WHEN modern THEN route_state ELSE 'unavailable' END,contract),
    'legacy_membership_reconciliation',genealogy_section(reconciliation,jsonb_build_object('result',result)))
    -- G-H3a-B3 F06: a lot without parent shows its plain history only when no residue was found
    -- (state unavailable); residue makes the history inconsistent as well.
    ||genealogy_history(target,current_ids||members,modern,CASE WHEN NOT has_parent THEN
      CASE WHEN state='unavailable' THEN 'recorded' ELSE state END ELSE route_state END));
EXCEPTION WHEN no_data_found OR too_many_rows OR data_exception THEN RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION lot_approver_authenticate(text,text,text,uuid),
    execution_work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid),
    work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,timestamptz,uuid),
    work_request_form_lot_as(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid),
    work_request_form_lot_approved(uuid,uuid,text,text,text,text,uuid,uuid,uuid) FROM PUBLIC;

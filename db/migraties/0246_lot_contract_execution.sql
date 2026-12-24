-- 0246 (WP5, D148): lotstappen uitvoeren volgens het bevroren lotcontract.
-- Eén werkende keten (Geert, 6 december 2026): een lot dat volgens het vrijgegeven recept is gevormd,
-- doorloopt zijn lotstappen met de bevroren parameters en lotgrenzen (vast, per aantal batches of,
-- bij de vormingsstap, per gemeten batchmassa). Iedere registratie van zo'n lot krijgt automatisch
-- haar exacte toepassing en poging. Velden zonder receptparameter volgen dezelfde regel als bij
-- batches (huidige veldgrenzen). Instructies, middelen, personeel en materialen in lotfasen
-- blokkeren de vorming nog (volgende stap). Een recept met lotfasen moet de vormingsfase aanwijzen.
SET search_path = fabriek, public;


-- Toegepaste lotgrenzen van één registratie: de vormingstoepassing gebruikt de bij vorming berekende
-- grenzen (aantal of gemeten batchmassa, D140); latere toepassingen vast of per aantal batches.
-- NULL betekent onbewezen; een lege lijst betekent: geen grenzen.
CREATE OR REPLACE FUNCTION lot_contract_registration_limits(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    contract jsonb; result jsonb; expected integer;
BEGIN
    evidence:=lot_contract_registration_parameters(p_registration);
    IF evidence IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id=(evidence->>'application_id')::uuid;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    contract:=snapshot.evidence->'candidate';
    IF target.recipe_binding_id IS DISTINCT FROM snapshot.formation_binding_id THEN
        RETURN lot_contract_registration_count_limits(p_registration)->'limits';
    END IF;
    SELECT count(*) INTO expected FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
            'recipe_parameter_id',p.item->'recipe_parameter_id',
            'recipe_parameter_limit_id',l.item->'recipe_parameter_limit_id',
            'field_id',p.item->'field_id','rule_id',r.item->'id','category',l.item->'category',
            'basis',f.item->'basis','actual',f.item->'actual','reference',f.item->'reference',
            'target',f.item->'target','lower',f.item->'lower','upper',f.item->'upper',
            'rounding',f.item->'rounding')),'[]'::jsonb)
      INTO result
      FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item)
      JOIN jsonb_array_elements(contract->'scale_rules') r(item)
        ON r.item->'parameter_id'=p.item->'recipe_parameter_id' AND r.item->'category'=l.item->'category'
      JOIN jsonb_array_elements(contract->'formation_limits') f(item) ON f.item->'rule_id'=r.item->'id';
    IF jsonb_array_length(result)<>expected THEN RETURN NULL; END IF;
    RETURN result;
END $$;
COMMENT ON FUNCTION lot_contract_registration_limits(uuid) IS
'D148: applied lot limits of one exact lot registration. Formation application uses the formation-time limits, later applications fixed or batch-count scaling. NULL is unproven.';
REVOKE ALL ON FUNCTION lot_contract_registration_limits(uuid) FROM PUBLIC;

-- Bevroren veld van een lotregistratie, in dezelfde vorm als control_recipe_field.
-- NULL: geen lotregistratie of het veld is geen receptparameter. Onbewezen grenzen weigeren.
CREATE OR REPLACE FUNCTION lot_contract_field(p_reg uuid,p_veld uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; parameter jsonb; limits jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN RETURN NULL; END IF;
    evidence:=lot_contract_registration_parameters(p_reg);
    IF evidence IS NULL THEN
        RAISE EXCEPTION 'Het bevroren lotcontract van deze registratie is niet aantoonbaar' USING ERRCODE='55000';
    END IF;
    SELECT x.item INTO parameter FROM jsonb_array_elements(evidence->'parameters') x(item)
     WHERE x.item->>'field_id'=p_veld::text;
    IF parameter IS NULL THEN RETURN NULL; END IF;
    limits:=lot_contract_registration_limits(p_reg);
    IF limits IS NULL THEN
        RAISE EXCEPTION 'Lotgrenzen voor veld % zijn niet te bepalen', parameter->'definition'->'binding'->>'code' USING ERRCODE='55000';
    END IF;
    RETURN jsonb_build_object('lot_application_id',evidence->'application_id',
        'parameter_id',parameter->'recipe_parameter_id','parameter_code',parameter->'definition'->>'code',
        'unit',parameter->'definition'->>'unit',
        'target_value',(SELECT l.item->'target' FROM jsonb_array_elements(limits) l(item)
                         WHERE l.item->>'field_id'=p_veld::text AND l.item->>'category'='target'),
        'operating_lower',x.ol,'operating_upper',x.ou,'process_lower',x.pl,'process_upper',x.pu,
        'specification_lower',x.sl,'specification_upper',x.su,'statistical_lower',x.tl,'statistical_upper',x.tu)
      FROM (SELECT
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ol,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ou,
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pl,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pu,
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS sl,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS su,
        max(l.item->>'lower') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tl,
        max(l.item->>'upper') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tu
        FROM jsonb_array_elements(limits) l(item) WHERE l.item->>'field_id'=p_veld::text) x;
END $$;
COMMENT ON FUNCTION lot_contract_field(uuid,uuid) IS
'D148: frozen lot parameter and applied limits for a field of an exact lot registration, shaped as control_recipe_field. NULL when not a lot contract registration or not a frozen parameter.';
REVOKE ALL ON FUNCTION lot_contract_field(uuid,uuid) FROM PUBLIC;


-- control_recipe_field: eerst het bevroren lotcontract (D148), anders de Control Recipe van de batch.
CREATE OR REPLACE FUNCTION control_recipe_field(p_reg uuid,p_veld uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    -- D148: een lotregistratie met bevroren lotcontract gebruikt haar eigen lotgrenzen.
    SELECT lot_contract_field(p_reg,p_veld) WHERE EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg)
    UNION ALL
    SELECT jsonb_build_object('revision_id',p.revision_id,'parameter_id',p.id,'parameter_code',p.code,'unit',p.unit,
        'target_value',(SELECT target_value FROM control_recipe_parameter_limit WHERE parameter_id=p.id AND category='target'),
        'operating_lower',o.lower_value,'operating_upper',o.upper_value,'process_lower',pr.lower_value,'process_upper',pr.upper_value,
        'specification_lower',sp.lower_value,'specification_upper',sp.upper_value,'statistical_lower',st.lower_value,'statistical_upper',st.upper_value)
      FROM control_recipe_registration_parameters(p_reg) p
      LEFT JOIN control_recipe_parameter_limit o ON o.parameter_id=p.id AND o.category='operating_tolerance'
      LEFT JOIN control_recipe_parameter_limit pr ON pr.parameter_id=p.id AND pr.category='process_limit'
      LEFT JOIN control_recipe_parameter_limit sp ON sp.parameter_id=p.id AND sp.category='specification_limit'
      LEFT JOIN control_recipe_parameter_limit st ON st.parameter_id=p.id AND st.category='statistical_control_limit'
     WHERE p.veld_id=p_veld AND NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg)
$$;


-- control_recipe_registration: ook voor een lotregistratie met bevroren lotcontract (D148).
-- Project immutable batch application identity using the same evidence as attempt history.
-- The captured registration snapshot can differ from the snapshot requested at start.
CREATE OR REPLACE FUNCTION fabriek.control_recipe_registration(p_reg uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    -- D148: een lotregistratie toont het bevroren lotcontract in dezelfde vorm.
    SELECT jsonb_build_object('code','LCR-'||n.lotnummer,'revision',1,'baseline','start',
        'occurrence',jsonb_build_object('element_code',e.code,'element_name',e.name),
        'occurrence_identity',NULL,'current_revision',1,
        'fields',coalesce((SELECT jsonb_agg(lot_contract_field(p_reg,(x.item->>'field_id')::uuid)
                    ||jsonb_build_object('veld_code',x.item->'definition'->'binding'->>'code')
                    ORDER BY x.item->'definition'->'binding'->>'code')
                 FROM jsonb_array_elements(lot_contract_registration_parameters(p_reg)->'parameters') x(item)),'[]'::jsonb),
        'instructions','[]'::jsonb,'equipment','[]'::jsonb,'held',false)
      FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
      JOIN lot n ON n.id=a.lot_id JOIN recipe_procedural_element e ON e.id=a.recipe_occurrence_id
     WHERE t.registration_id=p_reg
    UNION ALL
    SELECT jsonb_build_object('code',c.code,'revision',r.revision,'baseline',r.baseline,
        'occurrence',(SELECT jsonb_build_object('element_code',cs.element_code,'element_name',cs.element_name)
            FROM control_recipe_execution_step es JOIN control_recipe_step cs ON cs.id=es.control_recipe_step_id
            WHERE es.execution_link_id=l.id AND cs.revision_id=r.id),
        'occurrence_identity',(SELECT jsonb_build_object(
            'revision_id',r.id,'snapshot_id',x.control_recipe_step_id,'occurrence_id',x.occurrence_id)
            FROM control_recipe_execution_step es
            JOIN control_recipe_step_occurrence x
              ON x.control_recipe_step_id=es.control_recipe_step_id AND x.revision_id=r.id
            JOIN control_recipe_registration_attempt a
              ON a.registration_id=l.stapregistratie_id AND a.batch_id=x.batch_id
             AND a.procedural_element_id=x.occurrence_id
            WHERE es.execution_link_id=l.id),
        'current_revision',(SELECT x.revision FROM control_recipe_revision x WHERE x.id=control_recipe_current_revision(c.batch_id)),
        'fields',coalesce((SELECT jsonb_agg(control_recipe_field(p_reg,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                 FROM control_recipe_registration_parameters(p_reg) p),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                 'confirmation_required',i.confirmation_required,
                 'confirmed_at',k.received_at,'confirmed_by_name',coalesce(o.naam,g.gebruikersnaam)) ORDER BY i.phase,i.element_code,i.pos)
                 FROM control_recipe_step_instructions(p_reg) i
                 LEFT JOIN control_recipe_instruction_confirmation k ON k.stapregistratie_id=p_reg AND k.instruction_code=i.code
                 LEFT JOIN gebruiker g ON g.id=k.confirmed_by LEFT JOIN operator o ON o.id=k.operator_id),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                 ORDER BY e.requirement_code,e.equipment_code)
                 FROM control_recipe_registration_equipment(p_reg) e),'[]'::jsonb),
        'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=c.batch_id AND h.released_at IS NULL))
      FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id JOIN control_recipe c ON c.id=r.control_recipe_id
     WHERE l.stapregistratie_id=p_reg
       AND NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg)
$function$;


-- Een lot met bevroren lotcontract mag alleen stappen uit dat contract uitvoeren. Iedere nieuwe
-- registratie krijgt na het invoegen haar exacte toepassing en poging (zie lot_contract_attempt_capture).
-- Metingen, materialen en keuringen horen bij zo'n registratie. Herbewerkingsbesluiten zijn toegestaan.
CREATE OR REPLACE FUNCTION lot_contract_block_legacy_execution() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE registration uuid; target_lot uuid;
BEGIN
    IF TG_ARGV[0]='lot' THEN
        IF TG_TABLE_NAME='herbewerking' THEN RETURN NEW; END IF;
        IF NOT EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=NEW.lot_id)
           AND (TG_OP='INSERT' OR NOT EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=OLD.lot_id)) THEN
            RETURN NEW;
        END IF;
        IF TG_OP='UPDATE' THEN
            IF NEW.lot_id IS DISTINCT FROM OLD.lot_id OR NEW.processtap_id IS DISTINCT FROM OLD.processtap_id
               OR NEW.poging IS DISTINCT FROM OLD.poging
               OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.id) THEN
                RAISE EXCEPTION 'Bevroren lot vereist toepassingsgebonden uitvoering' USING ERRCODE='55000';
            END IF;
            RETURN NEW;
        END IF;
        IF NEW.batch_id IS NOT NULL OR (SELECT count(*) FROM lot_contract_application a
               WHERE a.lot_id=NEW.lot_id AND a.application->>'step_id'=NEW.processtap_id::text)<>1 THEN
            RAISE EXCEPTION 'Stap % hoort niet eenduidig bij het bevroren lotcontract',
                (SELECT code FROM processtap WHERE id=NEW.processtap_id) USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    registration:=NEW.stapregistratie_id;
    SELECT r.lot_id INTO target_lot FROM stapregistratie r WHERE r.id=registration;
    IF EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=target_lot)
       AND NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=registration) THEN
        RAISE EXCEPTION 'Bevroren lot vereist toepassingsgebonden uitvoering' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION lot_contract_block_legacy_execution() FROM PUBLIC;

-- Na het invoegen: exacte toepassing en poging vastleggen voor een registratie van een contractlot.
-- De vormingsregistratie legt de vorming zelf vast (het contract bestaat dan nog niet).
CREATE OR REPLACE FUNCTION lot_contract_attempt_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    IF NEW.lot_id IS NULL OR NEW.batch_id IS NOT NULL
       OR NOT EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=NEW.lot_id)
       OR EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.id) THEN
        RETURN NULL;
    END IF;
    SELECT a.id INTO STRICT target FROM lot_contract_application a
     WHERE a.lot_id=NEW.lot_id AND a.application->>'step_id'=NEW.processtap_id::text;
    INSERT INTO lot_contract_attempt(registration_id,application_id,attempt_no) VALUES (NEW.id,target,NEW.poging);
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION lot_contract_attempt_capture() FROM PUBLIC;
CREATE TRIGGER lot_contract_attempt_capture AFTER INSERT ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION lot_contract_attempt_capture();


-- Bij vorming: parameters en schaalregels zijn nu uitvoerbaar. Instructies, middelen, personeel,
-- afhankelijkheden en materialen in lotfasen nog niet; massaschaling alleen in de vormingsfase.
CREATE OR REPLACE FUNCTION lot_contract_formation_execution_check(p_contract jsonb) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE formation_step uuid:=(p_contract->'formation'->>'step_id')::uuid;
BEGIN
    IF formation_step IS NULL OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_contract->'lot_applications')=0
       OR p_contract->'lot_applications'->0->>'source_step_id' IS DISTINCT FROM p_contract->'formation'->>'step_binding_id'
       OR p_contract->'lot_applications'->0->>'step_id' IS DISTINCT FROM formation_step::text THEN
        RAISE EXCEPTION 'Exacte vormingstoepassing vereist' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'requirements'->'requirements'->'applications') a(item)
               WHERE a.item->'instructions' IS DISTINCT FROM '[]'::jsonb
                  OR a.item->'personnel' IS DISTINCT FROM '[]'::jsonb
                  OR a.item->'equipment_requirements' IS DISTINCT FROM '[]'::jsonb)
       OR p_contract->'requirements'->'requirements'->'dependencies' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Instructies, middelen of personeel in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'materials'->'materials'->'applications') a(item)
               WHERE a.item->'materials' IS DISTINCT FROM '[]'::jsonb) THEN
        RAISE EXCEPTION 'Materialen in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'scale_rules') r(item)
               WHERE r.item->>'basis'='measured_mass'
                 AND r.item->'occurrence_id' IS DISTINCT FROM p_contract->'lot_applications'->0->'occurrence_id') THEN
        RAISE EXCEPTION 'Massaschaling na de vormingsfase wordt nog niet ondersteund' USING ERRCODE='55000';
    END IF;
END $$;
REVOKE ALL ON FUNCTION lot_contract_formation_execution_check(jsonb) FROM PUBLIC;


-- Atomaire vorming met bevroren lotgrenzen (D148).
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
        IF (activation.original_release_id,activation.selected_release_id,activation.transition_evidence_id)
           IS DISTINCT FROM (request.norm_recipe_release_id,selected_release,p_transition_evidence) THEN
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
        review_round_id,transition_evidence_id,formation_binding_id,formation_registration_id,measurement_cutoff,evidence)
    VALUES (p_lot,p_request,request.norm_recipe_release_id,selected_release,selected_version,
        (contract->>'review_round_id')::uuid,p_transition_evidence,formation_binding,p_registration,p_cutoff,
        projection||jsonb_build_object('formation_request_reason',requested_reason));
    PERFORM lot_contract_application_capture(p_lot);
    PERFORM lot_contract_formation_attempt_capture(p_lot);
    RETURN jsonb_build_object('status','formed','lot_id',p_lot,'batch_count',batch_count,'deviation',batch_count<>nominal_count);
END $$;
COMMENT ON FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid,timestamptz) IS
'Atomic internal writer for an explicit frozen lot contract (D148): applied lot limits are enforced at execution.';
REVOKE ALL ON FUNCTION work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid,uuid,timestamptz) FROM PUBLIC;


-- Lot vormen: geactiveerd werk via het bevroren lotcontract (D148).
-- fabriek.work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.work_request_form_lot(p_lot uuid, p_wr uuid, p_lotnummer text, p_reason text, p_password text, p_pc uuid, p_operator uuid, p_registratie uuid)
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
    IF p_lot IS NULL OR p_wr IS NULL OR p_lotnummer IS NULL OR p_registratie IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, work request, lotnummer en registratie vereist' USING ERRCODE='22023';
    END IF;
    -- D148: een work request met lotactivering vormt via het bevroren lotcontract (zelfde aanvraag, D18).
    IF EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=p_wr) THEN
        RETURN execution_work_request_form_lot_contract(p_lot,p_wr,p_lotnummer,p_reason,p_password,p_pc,p_operator,p_registratie);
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
            IF authorization_permits(actor,'execution.correct',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
                RAISE EXCEPTION 'Het recept eist goedkeuring van een afwijkend aantal; laat de ploegleider het lot vormen' USING ERRCODE='42501';
            END IF;
            auth:=work_release_authenticate(actor,p_password);
            IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
            approver:=actor;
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


-- Vrijgaveblokkades: lotfasen vragen een vormingsfase en lotgrondslagen (D148).
CREATE OR REPLACE FUNCTION fabriek.recipe_release_blockers(p_version uuid)
 RETURNS TABLE(code text, record_id uuid, detail text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT 'missing_version'::text,p_version,'Onbekende receptversie'::text
 WHERE NOT EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
 UNION ALL
 SELECT 'missing_moc',p_version,'MOC-dossier ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'missing_root',p_version,'Procedure-root ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_procedural_element WHERE recipe_version_id=p_version AND kind='procedure')
 UNION ALL
 SELECT 'empty_procedure_branch',x.id,'Procedure-element heeft geen onderliggend element'
 FROM recipe_procedural_element x
 WHERE x.recipe_version_id=p_version AND x.kind<>'phase'
 AND NOT EXISTS (SELECT 1 FROM recipe_procedural_element c WHERE c.recipe_version_id=p_version AND c.parent_id=x.id)
 UNION ALL
 SELECT 'missing_formula',p_version,'Referentieformule ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_formula WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unmapped_formula_unit',f.id,'Referentie-eenheid niet expliciet gekoppeld'
 FROM recipe_formula f WHERE f.recipe_version_id=p_version AND f.reference_unit_id IS NULL
 UNION ALL
 SELECT 'unmapped_material_unit',m.id,'Materiaaleenheid niet expliciet gekoppeld'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 WHERE m.recipe_version_id=p_version AND (m.measurement_unit_id IS NULL OR v.measurement_unit_id IS DISTINCT FROM m.measurement_unit_id OR v.unit IS DISTINCT FROM m.unit)
 UNION ALL
 SELECT 'unmapped_parameter_unit',p.id,'Numerieke parametereenheid niet expliciet gekoppeld'
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.data_type IN ('decimal','integer')
 AND p.measurement_unit_id IS NULL
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version)
 UNION ALL
 SELECT 'unverified_linear_parameter',l.id,'Lineaire schaling vereist bewezen ratio-eenheid en gehele-waardebeleid'
 FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
 LEFT JOIN measurement_unit u ON u.id=p.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE l.recipe_version_id=p_version AND l.scaling='linear' AND (k.value_semantics IS DISTINCT FROM 'ratio' OR p.data_type='integer')
 UNION ALL
 SELECT 'unverified_linear_material',m.id,'Lineaire materiaalschaling vereist bewezen ratio-eenheid'
 FROM recipe_material_requirement m LEFT JOIN measurement_unit u ON u.id=m.measurement_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE m.recipe_version_id=p_version AND m.scaling='linear' AND k.value_semantics IS DISTINCT FROM 'ratio'
 UNION ALL
 SELECT 'unverified_reference_scaling',f.id,'Referentiegrootte voor lineaire schaling vereist ratio-eenheid'
 FROM recipe_formula f LEFT JOIN measurement_unit u ON u.id=f.reference_unit_id LEFT JOIN quantity_kind k ON k.id=u.quantity_kind_id
 WHERE f.recipe_version_id=p_version AND k.value_semantics IS DISTINCT FROM 'ratio'
 AND (EXISTS (SELECT 1 FROM recipe_material_requirement m WHERE m.recipe_version_id=p_version AND m.scaling='linear')
 OR EXISTS (SELECT 1 FROM recipe_parameter_limit l WHERE l.recipe_version_id=p_version AND l.scaling='linear'))
 UNION ALL
 SELECT 'complex_scaling_unproven',r.id,'Schaalregel '||r.code||' niet uitvoerbaar: '||x.why
 FROM recipe_scaling_rule r CROSS JOIN LATERAL (SELECT recipe_scaling_rule_problem(p_version,r.id) AS why) x WHERE r.recipe_version_id=p_version AND x.why IS NOT NULL
 UNION ALL
 SELECT 'execution_option_invalid',o.id,'Uitvoeringskeuze '||o.code||': de parameter wordt berekend met een schaalregel'
 FROM recipe_execution_option o WHERE o.recipe_version_id=p_version AND EXISTS (SELECT 1 FROM recipe_parameter_limit l JOIN recipe_scaling_binding b ON b.parameter_limit_id=l.id
   WHERE l.recipe_version_id=p_version AND l.parameter_id=o.parameter_id AND l.category IN ('target','operating_tolerance','process_limit'))
 UNION ALL
 SELECT 'equipment_class_unverified',e.id,'Middelklasse vereist een expliciete cataloguskoppeling'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.equipment_class_id IS NULL
 UNION ALL
 SELECT 'equipment_capacity_unverified',e.id,'Capaciteit vereist een expliciete eigenschapsdefinitie met dezelfde cataloguseenheid'
 FROM recipe_equipment_requirement e WHERE e.recipe_version_id=p_version
 AND e.minimum_capacity IS NOT NULL AND e.capacity_property_definition_id IS NULL
 UNION ALL
 SELECT 'qualification_changed',p.id,'Kwalificatiebetekenis wijkt af van vastgelegde eis'
 FROM recipe_personnel_requirement p LEFT JOIN qualification q ON q.code=p.qualification_code
 WHERE p.recipe_version_id=p_version AND q.description IS DISTINCT FROM p.qualification_description
 UNION ALL
 SELECT 'unbound_required_phase',e.id,'Verplichte receptfase '||e.code||' is niet gekoppeld aan een processtap'
 FROM recipe_procedural_element e WHERE e.recipe_version_id=p_version AND e.kind='phase' AND e.required
 AND NOT EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=e.id)
 UNION ALL
 SELECT 'unbound_required_parameter',p.id,'Verplichte parameter '||p.code||' is niet gekoppeld aan een invoerveld'||CASE WHEN p.data_type NOT IN ('decimal','integer') THEN ' (datatype '||p.data_type||' niet ondersteund)' ELSE '' END
 FROM recipe_parameter p WHERE p.recipe_version_id=p_version AND p.required
 AND NOT EXISTS (SELECT 1 FROM recipe_parameter_binding b WHERE b.recipe_version_id=p_version AND b.parameter_id=p.id)
 UNION ALL
 SELECT 'binding_step_repeated_unsupported',b.id,'Processtap '||b.processtap_code||' komt meerdere keren voor; afzonderlijke staptoepassingen zijn nog niet uitvoerbaar'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.id<>b.id)
 UNION ALL
 SELECT 'binding_step_not_in_route',b.id,'Processtap '||b.processtap_code||' hoort niet (meer) bij de actieve productroute'
 FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id
 WHERE b.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM route(r.product_id) x WHERE x.processtap_id=b.processtap_id)
 UNION ALL
 SELECT 'binding_step_changed',b.id,'Processtap '||b.processtap_code||' is gewijzigd sinds het koppelen; koppel opnieuw'
 FROM recipe_step_binding b JOIN processtap s ON s.id=b.processtap_id
 WHERE b.recipe_version_id=p_version AND ((s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam) OR (b.execution_level IS NOT NULL AND b.execution_level IS DISTINCT FROM s.niveau))
 UNION ALL
 -- #157: wat een batchstart blokkeert, moet al bij de receptvrijgave blokkeren.
 SELECT 'binding_level_unknown',b.id,'Receptfase gekoppeld aan processtap '||b.processtap_code||' zonder vastgelegd uitvoeringsniveau (batch of lot); koppel opnieuw'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level IS NULL
 UNION ALL
 SELECT 'no_batch_phase',p_version,'Geen enkele receptfase is per batch aan een processtap gekoppeld; batches van dit recept kunnen dan niet starten'
 WHERE EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version)
   AND NOT EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level='batch')
 UNION ALL
 SELECT 'binding_field_changed',b.id,'Invoerveld '||b.veld_code||' is gewijzigd of niet actief sinds het koppelen; koppel opnieuw'
 FROM recipe_parameter_binding b JOIN veld f ON f.id=b.veld_id
 WHERE b.recipe_version_id=p_version AND (NOT f.actief OR (f.processtap_id,f.code,f.naam,f.soort,f.eenheid,f.decimalen) IS DISTINCT FROM
   (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))
 UNION ALL
 SELECT 'binding_parameter_inconsistent',b.id,'Parameter '||p.code||' past niet meer bij invoerveld '||b.veld_code||' (datatype, eenheid of processtap)'
 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
 LEFT JOIN recipe_step_binding sb ON sb.recipe_version_id=b.recipe_version_id AND sb.procedural_element_id=p.procedural_element_id
 WHERE b.recipe_version_id=p_version AND (p.data_type NOT IN ('decimal','integer')
   OR nullif(btrim(coalesce(p.unit,'')),'') IS DISTINCT FROM nullif(btrim(coalesce(b.veld_eenheid,'')),'')
   OR (p.procedural_element_id IS NOT NULL AND sb.processtap_id IS DISTINCT FROM b.veld_processtap_id)
   OR (p.procedural_element_id IS NULL AND NOT EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id AND x.processtap_id=b.veld_processtap_id)))
 UNION ALL
 SELECT 'execution_option_invalid',o.id,'Uitvoeringskeuze '||o.code||': '||x.why
 FROM recipe_execution_option o CROSS JOIN LATERAL (SELECT recipe_execution_option_problem(o.recipe_version_id,o.parameter_id,o.target_value,o.tolerance_lower,o.tolerance_upper,o.process_lower,o.process_upper) AS why) x
 WHERE o.recipe_version_id=p_version AND x.why IS NOT NULL
      UNION ALL
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
         -- D148: een recept met lotfasen legt altijd de vormingsfase en de lotgrondslagen vast.
         OR EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=p_version AND execution_level='lot')
$function$;

REVOKE ALL ON FUNCTION recipe_release_blockers(uuid) FROM PUBLIC;

-- Process Engineering legt de vormingsfase en per lotgrens de grondslag vast (D140, D148).
CREATE OR REPLACE FUNCTION recipe_set_lot_formation(p_version uuid,p_expected integer,p_step_binding uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_step_binding IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM recipe_step_binding WHERE id=p_step_binding AND recipe_version_id=p_version AND execution_level='lot') THEN
        RAISE EXCEPTION 'Kies een lotfase van deze receptversie' USING ERRCODE='23503';
    END IF;
    RETURN jsonb_build_object('change_no',recipe_save_lot_formation(p_version,p_expected,p_step_binding));
END $$;
COMMENT ON FUNCTION recipe_set_lot_formation(uuid,integer,uuid) IS
'D148: personal Process Engineering entry to designate (or clear) the lot formation phase of a draft recipe version.';

CREATE OR REPLACE FUNCTION recipe_set_lot_parameter_scale(p_version uuid,p_expected integer,p_parameter uuid,p_category text,
    p_basis text,p_mass_parameter uuid,p_mass_unit uuid,p_reference_mass numeric,p_aggregation text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=p_version
                   AND parameter_id=p_parameter AND category=p_category) THEN
        RAISE EXCEPTION 'Onbekende receptgrens binnen deze versie' USING ERRCODE='23503';
    END IF;
    RETURN jsonb_build_object('change_no',recipe_save_lot_parameter_scale(p_version,p_expected,p_parameter,p_category,
        p_basis,p_mass_parameter,p_mass_unit,p_reference_mass,p_aggregation));
END $$;
COMMENT ON FUNCTION recipe_set_lot_parameter_scale(uuid,integer,uuid,text,text,uuid,uuid,numeric,text) IS
'D148: personal Process Engineering entry for the explicit lot scaling basis of one recipe limit (D140).';
REVOKE ALL ON FUNCTION recipe_set_lot_formation(uuid,integer,uuid),
    recipe_set_lot_parameter_scale(uuid,integer,uuid,text,text,uuid,uuid,numeric,text) FROM PUBLIC;


-- Receptvereisten tonen ook de vormingsfase en de lotgrondslagen (D148).
CREATE OR REPLACE FUNCTION recipe_requirements_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,
   'equipment_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'personnel_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'instructions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'specification_links',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_formation',(SELECT to_jsonb(x) FROM recipe_lot_formation x WHERE x.recipe_version_id=v.id),
   'lot_scales',COALESCE((SELECT jsonb_agg(to_jsonb(x)||jsonb_build_object('reference_mass',x.reference_mass::text) ORDER BY x.parameter_id,x.category)
       FROM recipe_lot_parameter_scale x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'compatibility_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION recipe_requirements_list(uuid) FROM PUBLIC;

-- Batch klaar zonder de lotfasen van het recept; die voert het lot uit (D148).
-- fabriek.control_recipe_phases_complete(uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_phases_complete(p_batch uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL AND s.execution_level IS DISTINCT FROM 'lot')
       AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch)
                     AND s.required AND s.processtap_id IS NOT NULL AND s.execution_level IS DISTINCT FROM 'lot'
                     -- nog niet afgerond, of een open herbewerking van dezelfde stap
                     AND (NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='afgerond')
                          OR EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.processtap_id=s.processtap_id
                                      AND r.status='open')))
$function$;

-- Receptwaarden per meting alleen voor batches met Control Recipe (D148).
-- Vastleggen van de receptwaarden bij iedere meting (ook correcties) van een gekoppeld veld.
CREATE OR REPLACE FUNCTION control_recipe_measurement_record() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v jsonb;
BEGIN
    v:=CASE WHEN NEW.vervangt_waarde_id IS NULL THEN control_recipe_field(NEW.stapregistratie_id,NEW.veld_id)
            ELSE control_recipe_measurement_json(NEW.vervangt_waarde_id) END;
    IF v IS NOT NULL AND v ? 'revision_id' THEN
        INSERT INTO control_recipe_measurement SELECT * FROM jsonb_populate_record(NULL::control_recipe_measurement,
            v||jsonb_build_object('waarde_id',NEW.id,'recorded_at',clock_timestamp()));
    END IF;
    RETURN NULL;
END $$;

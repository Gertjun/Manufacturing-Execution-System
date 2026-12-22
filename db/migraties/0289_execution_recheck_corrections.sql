-- Herstel G-H1-B1 (D177, 22 december 2026). Geen nieuwe bevoegdheden. D145: volledige CREATE OR REPLACE.
-- 01: gewijzigde grenzen na een gecorrigeerde weging zichtbaar maken. 02: een start hoort bij de verwachte poging en herbewerking.
-- 07: vasthouden bij een herbewerking na voltooiing. 11: Batchuitvoering rekent alleen bij batches met een herbewerking.
SET search_path=fabriek,public;

CREATE INDEX herbewerking_batch ON herbewerking(batch_id) WHERE batch_id IS NOT NULL;

-- 07: vastgehouden nadat een herbewerking was besteld, terwijl de job order al voltooid was. Blijft gelden tot vrijgeven.
CREATE FUNCTION batch_held_after_completion(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM batch_execution_hold h JOIN job_order j ON j.id=h.job_order_id AND j.status='completed'
        WHERE h.batch_id=p_batch AND h.released_at IS NULL
          AND EXISTS (SELECT 1 FROM herbewerking w WHERE w.batch_id=p_batch AND w.status<>'ingetrokken' AND w.aangemaakt_op<=h.held_at))
$$;
REVOKE ALL ON FUNCTION batch_held_after_completion(uuid) FROM PUBLIC;
COMMENT ON FUNCTION batch_held_after_completion(uuid) IS 'Batch vastgehouden bij een herbewerking na voltooiing; geldt tot vrijgeven (G-H1-B1-07, D177).';

CREATE OR REPLACE FUNCTION batch_hold_set(p_id uuid,p_batch uuid,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev batch_execution_hold%ROWTYPE; cr control_recipe%ROWTYPE; j job_order%ROWTYPE; b batch%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en batch vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    SELECT * INTO prev FROM batch_execution_hold WHERE id=p_id;
    IF FOUND THEN
        IF prev.batch_id<>p_batch OR prev.held_by<>actor THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander verzoek' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    -- Lockvolgorde gelijk aan de batchstart: job order, dan Control Recipe (exclusief tegen de start van een stap).
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.hold',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch vast te houden' USING ERRCODE='42501';
    END IF;
    SELECT * INTO b FROM batch WHERE id=p_batch;
    -- 07 (D177): na voltooiing alleen zolang er een herbewerking loopt.
    IF b.status NOT IN ('in_productie','in_beoordeling')
       OR NOT (j.status='in_execution' OR (j.status='completed' AND batch_rework(b.id) IS NOT NULL)) THEN
        RAISE EXCEPTION 'Alleen een gestarte, lopende batch of een batch met een open herbewerking kan worden vastgehouden' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=p_batch AND h.released_at IS NULL) THEN
        RAISE EXCEPTION 'Batch % wordt al vastgehouden', b.batchnummer USING ERRCODE='55000';
    END IF;
    INSERT INTO batch_execution_hold(id,batch_id,job_order_id,reason,held_by) VALUES (p_id,p_batch,j.id,btrim(p_reason),actor);
    RETURN jsonb_build_object('status','held','id',p_id);
END $$;

CREATE OR REPLACE FUNCTION control_recipe_state(p_batch uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN b.status='afgekeurd' THEN 'aborted'
        WHEN j.status='cancelled' THEN 'cancelled'
        -- #181 (D176): na een kwaliteitsbesluit kan een herbewerking openstaan; dan is de batch niet voltooid. Vasthouden gaat voor.
        WHEN batch_rework(b.id) IS NOT NULL THEN CASE WHEN EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL)
            THEN 'held' ELSE 'rework' END
        WHEN b.status<>'in_lot' AND batch_held_after_completion(b.id) THEN 'held'
        WHEN j.status='completed' OR b.status='in_lot' OR (j.status='in_execution' AND control_recipe_phases_complete(b.id)) THEN 'complete'
        WHEN j.status='in_execution' AND EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN 'held'
        WHEN j.status='in_execution' THEN 'running'
        WHEN j.status='dispatched' THEN 'ready'
        ELSE 'not_released' END
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id WHERE c.batch_id=p_batch
$$;

-- 11: de volgorde ligt vast (CASE), zodat batch_rework alleen draait voor batches met een herbewerking.
CREATE OR REPLACE FUNCTION control_recipe_execution_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_execution_state_json(c.batch_id)
                         ||jsonb_build_object('may_hold',control_recipe_change_permits(actor,'execution.hold',j.id)) ORDER BY b.batchnummer)
        FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
       WHERE CASE WHEN j.status IN ('dispatched','in_execution') THEN true
              WHEN j.status='completed' AND b.status IN ('in_productie','in_beoordeling')
               AND EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=b.id AND h.status<>'ingetrokken') THEN batch_rework(b.id) IS NOT NULL OR batch_held_after_completion(b.id)
              ELSE false END
         AND (control_recipe_change_permits(actor,'execution.hold',j.id) OR control_recipe_change_permits(actor,'execution.start',j.id))),'[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION batch_klaar_voor_lot(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND NOT EXISTS (
        SELECT 1 FROM batch_route(p_batch) r JOIN processtap s ON s.id=r.processtap_id AND s.niveau='batch'
         WHERE r.required AND NOT batch_stap_gedaan(p_batch,s.id))
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=p_batch AND h.status='open')
       -- 07 (D177): vastgehouden bij een herbewerking na voltooiing gaat niet in een lot vóór het vrijgeven.
       AND NOT batch_held_after_completion(p_batch)
$$;

-- 01: dezelfde receptgegevens, naar keuze op genoemde eerdere wegingen van dit lot (waarde-ID's) in plaats van de actuele.
-- weighing_basis noemt de gebruikte wegingen; de pc stuurt ze mee bij de start.
CREATE FUNCTION lot_contract_context_on(p_application uuid,p_basis uuid[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE app lot_contract_application%ROWTYPE; snap lot_contract_snapshot%ROWTYPE; formed lot_control_recipe%ROWTYPE; contract jsonb;
    parameters jsonb; limits jsonb; scales jsonb; expected integer; requirements jsonb; area uuid; element recipe_procedural_element%ROWTYPE;
    materials jsonb; repeat_ record; number_ text; basis_ jsonb;
BEGIN
    SELECT * INTO app FROM lot_contract_application WHERE id=p_application;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO snap FROM lot_contract_snapshot WHERE lot_id=app.lot_id;
    SELECT * INTO formed FROM lot_control_recipe WHERE lot_id=app.lot_id;
    SELECT * INTO element FROM recipe_procedural_element WHERE id=app.recipe_occurrence_id;
    SELECT lotnummer INTO number_ FROM lot WHERE id=app.lot_id;
    contract:=snap.evidence->'candidate';
    IF snap.lot_id IS NULL OR formed.lot_id IS NULL
       OR app.recipe_occurrence_id::text IS DISTINCT FROM app.application->>'occurrence_id'
       OR app.recipe_binding_id::text IS DISTINCT FROM app.application->>'source_step_id'
       OR contract->>'selected_release_id' IS DISTINCT FROM snap.selected_release_id::text
       OR contract->>'recipe_version_id' IS DISTINCT FROM snap.recipe_version_id::text THEN RETURN NULL; END IF;
    parameters:=lot_contract_frozen_application_parameters(contract,app.position,app.application);
    IF parameters IS NULL THEN RETURN NULL; END IF;

    -- Waarden op een eerdere weging van hetzelfde lot, met de actuele weging uit de laatst afgeronde poging.
    SELECT coalesce(jsonb_object_agg(r.rule_id::text,jsonb_build_object('target',control_recipe_scale(r.target_value,'linear',w.gemeten,r.reference_mass),
            'lower',control_recipe_scale(r.lower_value,'linear',w.gemeten,r.reference_mass),'upper',control_recipe_scale(r.upper_value,'linear',w.gemeten,r.reference_mass),
            'quantity',control_recipe_scale(r.quantity,'linear',w.gemeten,r.reference_mass))),'{}'::jsonb),
           coalesce(jsonb_agg(DISTINCT w.id),'[]'::jsonb) INTO scales,basis_
      FROM (SELECT s.id AS rule_id,s.mass_parameter_id,s.reference_mass,l.target_value,l.lower_value,l.upper_value,NULL::numeric AS quantity
              FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
              JOIN recipe_parameter_limit l ON (l.recipe_version_id,l.parameter_id,l.category)=(s.recipe_version_id,s.parameter_id,s.category)
             WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
               AND p.procedural_element_id=app.recipe_occurrence_id
            UNION ALL
            SELECT s.material_requirement_id,s.mass_parameter_id,s.reference_mass,NULL,NULL,NULL,m.quantity
              FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
             WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
               AND m.procedural_element_id=app.recipe_occurrence_id) r
      JOIN LATERAL (SELECT v.id,v.gemeten FROM recipe_parameter p
              JOIN recipe_parameter_binding b ON b.recipe_version_id=snap.recipe_version_id AND b.parameter_id=p.id
              JOIN lot_contract_application sa ON sa.lot_id=app.lot_id AND sa.recipe_occurrence_id=p.procedural_element_id
              JOIN lot_contract_attempt a ON a.application_id=sa.id
              JOIN stapregistratie reg ON reg.id=a.registration_id AND reg.status='afgerond'
              JOIN waarde v ON v.stapregistratie_id=reg.id AND v.veld_id=b.veld_id
               AND CASE WHEN p_basis IS NULL THEN NOT EXISTS (SELECT 1 FROM waarde c WHERE c.vervangt_waarde_id=v.id) ELSE v.id=ANY(p_basis) END
             WHERE p.id=r.mass_parameter_id AND sa.position<app.position ORDER BY a.attempt_no DESC LIMIT 1) w ON w.gemeten>0 AND w.gemeten<'Infinity'::numeric;

    SELECT count(*) INTO expected FROM jsonb_array_elements(parameters) p(item) CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item);
    SELECT coalesce(jsonb_agg(jsonb_build_object('field_id',p.item->'field_id','category',l.item->'category',
            'target',CASE WHEN (f.item->>'deferred')::boolean THEN scales->(r.item->>'id')->'target' ELSE f.item->'target' END,
            'lower',CASE WHEN (f.item->>'deferred')::boolean THEN scales->(r.item->>'id')->'lower' ELSE f.item->'lower' END,
            'upper',CASE WHEN (f.item->>'deferred')::boolean THEN scales->(r.item->>'id')->'upper' ELSE f.item->'upper' END)),'[]'::jsonb) INTO limits
      FROM jsonb_array_elements(parameters) p(item) CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item)
      JOIN jsonb_array_elements(contract->'scale_rules') r(item) ON r.item->'parameter_id'=p.item->'recipe_parameter_id' AND r.item->'category'=l.item->'category'
      JOIN jsonb_array_elements(contract->'formation_limits') f(item) ON f.item->'rule_id'=r.item->'id'
     WHERE NOT coalesce((f.item->>'deferred')::boolean,false) OR scales ? (r.item->>'id');
    IF jsonb_array_length(limits)<>expected THEN
        IF app.recipe_binding_id IS NOT DISTINCT FROM snap.formation_binding_id OR formed.work_request_id IS DISTINCT FROM snap.work_request_id THEN RETURN NULL; END IF;
        limits:=lot_contract_count_limits(contract,app.position,app.application,formed.actual_batch_count,formed.nominal_batch_count);
        IF limits IS NULL THEN RETURN NULL; END IF;
    END IF;

    requirements:=contract->'requirements'->'requirements'->'applications'->(app.position-1);
    -- Een materiaal op een weging die er nog niet is, heeft geen hoeveelheid; dan weigert de server de start ook.
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(contract->'material_quantities','[]'::jsonb)) q
                 JOIN recipe_material_requirement m ON m.id=(q->>'material_requirement_id')::uuid
                WHERE coalesce((q->>'deferred')::boolean,false) AND m.procedural_element_id=app.recipe_occurrence_id
                  AND NOT scales ? (q->>'material_requirement_id')) THEN RETURN NULL; END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('code',m->>'code','element_code',m->>'element_code','material_code',d.code,'material_name',v.name,
               'material_revision',v.revision,'direction',m->>'direction','scaling',coalesce(qq.q->>'basis',m->>'scaling'),
               'quantity',CASE WHEN coalesce((qq.q->>'deferred')::boolean,false) THEN (scales->(qq.q->>'material_requirement_id')->>'quantity')::numeric
                               WHEN qq.q IS NOT NULL THEN (qq.q->>'quantity')::numeric WHEN m->>'scaling'='fixed' THEN (m->>'source_quantity')::numeric END,
               'unit',m->>'unit','raw_material_id',d.raw_material_id,'raw_material_code',g.code,'raw_material_name',g.naam,'raw_material_unit',g.eenheid)
               ORDER BY m->>'direction',m->>'code'),'[]'::jsonb) INTO materials
      FROM jsonb_array_elements(coalesce(contract->'materials'->'materials'->'applications'->(app.position-1)->'materials','[]'::jsonb)) m
      LEFT JOIN LATERAL (SELECT x AS q FROM jsonb_array_elements(coalesce(contract->'material_quantities','[]'::jsonb)) x WHERE x->>'code'=m->>'code' LIMIT 1) qq ON true
      JOIN material_definition_version v ON v.id=(m->>'material_version_id')::uuid
      JOIN material_definition d ON d.id=v.material_definition_id LEFT JOIN grondstof g ON g.id=d.raw_material_id
     WHERE m->>'element_code'=element.code;
    SELECT w.hierarchy_id INTO area FROM work_request w WHERE w.id=formed.work_request_id;
    SELECT p.repeat_no,p.repeat_count INTO repeat_ FROM lot_contract_progress(app.lot_id) p WHERE p.application_id=app.id;

    RETURN jsonb_build_object('code','LCR-'||number_,'revision',1,'weighing_basis',basis_,
        'occurrence',jsonb_build_object('element_code',element.code,'element_name',element.name,'repeat_no',repeat_.repeat_no,'repeat_count',repeat_.repeat_count),
        'fields',coalesce((SELECT jsonb_agg(jsonb_build_object('veld_code',p.item->'definition'->'binding'->>'code','parameter_code',p.item->'definition'->>'code',
                'unit',p.item->'definition'->>'unit','target_value',x.t,'operating_lower',x.ol,'operating_upper',x.ou,'process_lower',x.pl,'process_upper',x.pu,
                'specification_lower',x.sl,'specification_upper',x.su,'statistical_lower',x.tl,'statistical_upper',x.tu) ORDER BY p.item->'definition'->'binding'->>'code')
              FROM jsonb_array_elements(parameters) p(item) CROSS JOIN LATERAL (SELECT
                max(l.item->>'target') FILTER (WHERE l.item->>'category'='target')::numeric AS t,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ol,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ou,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pl,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pu,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS sl,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS su,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tl,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tu
                FROM jsonb_array_elements(limits) l(item) WHERE l.item->'field_id'=p.item->'field_id') x),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i->>'code','element_code',i->>'element_code','phase',i->>'element_code'=element.code,
                'text',i->>'text','confirmation_required',coalesce((i->>'confirmation_required')::boolean,false))
                ORDER BY i->>'element_code'=element.code,i->>'element_code',(i->>'position')::integer)
              FROM jsonb_array_elements(coalesce(requirements->'instructions','[]'::jsonb)) i),'[]'::jsonb),
        -- Kandidaten zijn een hulpmiddel voor het scherm; kiezen kan alleen met verbinding en een melding toetst de server (D165, D172).
        'equipment_options',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',q->>'code','element_code',q->>'element_code','description',q->>'description',
                'required_count',(q->>'required_count')::integer,'chosen','[]'::jsonb,
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name,
                        'problem',lot_equipment_problem_before_start(e.id,area,q)) ORDER BY e.code)
                    FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=(q->>'equipment_class_id')::uuid),'[]'::jsonb))
                ORDER BY q->>'code') FROM jsonb_array_elements(coalesce(requirements->'equipment_requirements','[]'::jsonb)) q),'[]'::jsonb),
        'materials_governed',jsonb_path_exists(snap.evidence,'$.candidate.materials.materials.applications[*].materials[*]'),'materials',materials);
END $$;
REVOKE ALL ON FUNCTION lot_contract_context_on(uuid,uuid[]) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_context_on(uuid,uuid[]) IS 'Receptgegevens van een lotstap op de actuele of op genoemde eerdere wegingen (G-H1-B1-01, D177).';

CREATE OR REPLACE FUNCTION lot_contract_application_context(p_application uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT lot_contract_context_on(p_application,NULL)
$$;

-- 01: de start is aangenomen, maar de medewerker zag andere grenzen of hoeveelheden dan de server vastlegde. Blijft staan tot
-- iemand met invoerrecht bevestigt dat de waarden zijn gecontroleerd. Alleen toevoegen en één keer bevestigen.
CREATE TABLE lot_start_context_notice(
    registration_id uuid PRIMARY KEY REFERENCES stapregistratie(id),
    shown_basis uuid[] NOT NULL CHECK(cardinality(shown_basis)>0),
    changes jsonb NOT NULL CHECK(jsonb_typeof(changes)='array' AND jsonb_array_length(changes)>0),
    created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    acknowledged_by uuid REFERENCES gebruiker(id),
    acknowledged_at timestamptz,
    CHECK((acknowledged_by IS NULL)=(acknowledged_at IS NULL)));
REVOKE ALL ON lot_start_context_notice FROM PUBLIC;
COMMENT ON TABLE lot_start_context_notice IS 'Getoonde en vastgelegde receptgegevens verschilden bij de start van een lotstap; te bevestigen door de medewerker (G-H1-B1-01, D177).';
CREATE INDEX lot_start_context_notice_open ON lot_start_context_notice(created_at) WHERE acknowledged_at IS NULL;
CREATE FUNCTION lot_start_context_notice_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' OR OLD.acknowledged_at IS NOT NULL OR (NEW.registration_id,NEW.shown_basis,NEW.changes,NEW.created_at)
       IS DISTINCT FROM (OLD.registration_id,OLD.shown_basis,OLD.changes,OLD.created_at) THEN
        RAISE EXCEPTION 'Deze melding is onveranderlijk; alleen eenmaal bevestigen' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION lot_start_context_notice_guard() FROM PUBLIC;
CREATE TRIGGER lot_start_context_notice_guard BEFORE UPDATE OR DELETE ON lot_start_context_notice FOR EACH ROW EXECUTE FUNCTION lot_start_context_notice_guard();

CREATE FUNCTION lot_start_context_compare(p_registration uuid,p_basis uuid[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE app uuid; used uuid[]; now_ jsonb; shown jsonb; changes_ jsonb;
BEGIN
    IF coalesce(cardinality(p_basis),0)=0 THEN RETURN; END IF;
    -- Vergelijk met de wegingen die bij deze start zijn vastgelegd, niet met wat er intussen is gecorrigeerd.
    SELECT array_agg(DISTINCT source_value_id) INTO used FROM lot_contract_applied_scale WHERE registration_id=p_registration;
    IF used IS NULL OR (used<@p_basis AND p_basis<@used) THEN RETURN; END IF;
    SELECT application_id INTO app FROM lot_contract_attempt WHERE registration_id=p_registration;
    now_:=lot_contract_context_on(app,used);
    shown:=lot_contract_context_on(app,p_basis);
    IF shown IS NULL OR now_ IS NULL THEN RAISE EXCEPTION 'De weging waarop de getoonde grenzen berusten is onbekend; open de stap opnieuw' USING ERRCODE='55000'; END IF;
    SELECT jsonb_agg(c ORDER BY c->>'kind',c->>'code') INTO changes_ FROM (
        SELECT jsonb_build_object('kind','field','code',n.x->>'veld_code','unit',n.x->>'unit','shown',o.x-'veld_code'-'parameter_code'-'unit','applied',n.x-'veld_code'-'parameter_code'-'unit') AS c
          FROM jsonb_array_elements(now_->'fields') n(x) JOIN jsonb_array_elements(shown->'fields') o(x) ON o.x->>'veld_code'=n.x->>'veld_code' WHERE o.x IS DISTINCT FROM n.x
        UNION ALL
        SELECT jsonb_build_object('kind','material','code',coalesce(n.x->>'raw_material_code',n.x->>'code'),'unit',n.x->>'unit',
                 'shown',jsonb_build_object('quantity',o.x->'quantity'),'applied',jsonb_build_object('quantity',n.x->'quantity'))
          FROM jsonb_array_elements(now_->'materials') n(x) JOIN jsonb_array_elements(shown->'materials') o(x) ON o.x->>'code'=n.x->>'code' WHERE o.x->'quantity' IS DISTINCT FROM n.x->'quantity') q;
    IF changes_ IS NULL THEN RETURN; END IF;
    INSERT INTO lot_start_context_notice(registration_id,shown_basis,changes) VALUES (p_registration,p_basis,changes_);
END $$;
REVOKE ALL ON FUNCTION lot_start_context_compare(uuid,uuid[]) FROM PUBLIC;

CREATE FUNCTION lot_start_context_open(p_registration uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT changes FROM lot_start_context_notice WHERE registration_id=p_registration AND acknowledged_at IS NULL
$$;
REVOKE ALL ON FUNCTION lot_start_context_open(uuid) FROM PUBLIC;

CREATE FUNCTION lot_start_context_notices(p_step text) RETURNS TABLE(id uuid,lotnummer text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.id,l.lotnummer FROM lot_start_context_notice n JOIN stapregistratie r ON r.id=n.registration_id JOIN processtap s ON s.id=r.processtap_id JOIN lot l ON l.id=r.lot_id
     WHERE n.acknowledged_at IS NULL AND s.code=p_step ORDER BY n.created_at
$$;
REVOKE ALL ON FUNCTION lot_start_context_notices(text) FROM PUBLIC;

-- De route toetst het invoerrecht op de registratie. Een tweede bevestiging verandert niets.
CREATE FUNCTION lot_start_context_acknowledge(p_registration uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); product uuid;
BEGIN
    SELECT product_id INTO product FROM stapregistratie WHERE id=p_registration;
    IF actor IS NULL OR authorization_permits(actor,'execution.record',NULL,product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze melding te bevestigen' USING ERRCODE='42501';
    END IF;
    UPDATE lot_start_context_notice SET acknowledged_by=actor,acknowledged_at=clock_timestamp() WHERE registration_id=p_registration AND acknowledged_at IS NULL;
END $$;
REVOKE ALL ON FUNCTION lot_start_context_acknowledge(uuid) FROM PUBLIC;

-- 02: wat de medewerker zag toen hij startte: de hoeveelste keer deze stap wordt gedaan, en welke herbewerkingsopdracht (of geen).
-- Geteld over de hele stap; de kolom poging telt soms per receptfase en is daarvoor niet bruikbaar.
CREATE FUNCTION execution_start_expectation(p_batch uuid,p_lot uuid,p_step text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('attempt',1+(SELECT count(*) FROM stapregistratie r WHERE r.processtap_id=s.id AND (r.batch_id=p_batch OR r.lot_id=p_lot)),
        'rework_id',(SELECT h.id FROM herbewerking h WHERE h.status='open' AND h.processtap_id=s.id AND (h.batch_id=p_batch OR h.lot_id=p_lot)))
      FROM processtap s WHERE s.code=p_step
$$;
REVOKE ALL ON FUNCTION execution_start_expectation(uuid,uuid,text) FROM PUBLIC;
-- Alleen direct na het vastleggen van een nieuwe start, in dezelfde transactie; bij opnieuw versturen bestaat de registratie al.
CREATE FUNCTION execution_start_expectation_check(p_registration uuid,p_attempt integer,p_rework uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM stapregistratie r LEFT JOIN herbewerking h ON h.stapregistratie_id=r.id
                    WHERE r.id=p_registration AND h.id IS NOT DISTINCT FROM p_rework
                      AND p_attempt=(SELECT count(*) FROM stapregistratie o WHERE o.processtap_id=r.processtap_id AND (o.batch_id=r.batch_id OR o.lot_id=r.lot_id))) THEN
        RAISE EXCEPTION 'Deze stap is intussen opnieuw besteld of al gedaan; je start hoorde bij een eerdere stand. Open de stap opnieuw' USING ERRCODE='55000';
    END IF;
END $$;
REVOKE ALL ON FUNCTION execution_start_expectation_check(uuid,integer,uuid) FROM PUBLIC;

-- 02 en 11: het pakket noemt per stap het aantal keren gedaan en de herbewerkingsopdracht.
CREATE OR REPLACE FUNCTION production_execution_package() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid; lots_ jsonb; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Stappen waarin de batch nu klaarstaat (werkvoorraad), zodat de pc na herladen zonder verbinding weet wat kan starten.
    SELECT jsonb_object_agg(x.nummer,x.codes) INTO ready FROM (
        SELECT w.nummer,jsonb_agg(ps.code ORDER BY ps.volgorde) AS codes
          FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) w
         WHERE ps.actief AND ps.niveau='batch' AND w.soort='batch' GROUP BY w.nummer) x;
    -- #182 (D176): lots die nu op een lotstap wachten, met de receptgegevens van precies die toepassing. Alleen binnen het startrecht
    -- voor alle batches van het lot. Is de toepassing bij een herbewerking niet eenduidig, dan ontbreekt het lot (alleen met verbinding).
    SELECT coalesce(jsonb_agg(jsonb_build_object('lot_id',l.id,'lotnummer',l.lotnummer,'product',(SELECT code FROM product WHERE id=lot_product(l.id)),
            'step_code',w.step_code,'application_id',a.id,'expectation',execution_start_expectation(NULL,l.id,w.step_code),'context',lot_contract_application_context(a.id),
            'rework',(SELECT h.reden FROM herbewerking h WHERE h.lot_id=l.id AND h.status='open')) ORDER BY l.lotnummer),'[]'::jsonb) INTO lots_
      FROM (SELECT ps.id AS step_id,ps.code AS step_code,x.nummer FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) x
             WHERE ps.actief AND ps.niveau='lot' AND NOT ps.is_lot_stap AND x.soort='lot') w
      JOIN lot l ON l.lotnummer=w.nummer
      CROSS JOIN LATERAL (SELECT CASE WHEN EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id=l.id AND h.status='open')
              THEN (SELECT CASE WHEN count(*)=1 THEN (array_agg(c.id))[1] END FROM lot_contract_application c WHERE c.lot_id=l.id AND c.application->>'step_id'=w.step_id::text)
              ELSE (SELECT n.application_id FROM lot_contract_progress(l.id) n WHERE n.state<>'done' ORDER BY n.position LIMIT 1) END AS id) a
     WHERE a.id IS NOT NULL
       AND EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=l.id)
       AND NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=l.id AND NOT (authorization_permits(actor,'execution.start',NULL,b.product_id,NULL)
                                                                       OR authorization_permits(actor,'execution.record',NULL,b.product_id,NULL)));
    SELECT s.expires_at INTO session_end FROM execution_session s
     WHERE s.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256');
    until_:=least(issued+interval '12 hours',coalesce(session_end,issued+interval '12 hours'));
    RETURN jsonb_build_object('version',2,'issued_at',issued,'offline_valid_until',until_,'lots',(SELECT coalesce(jsonb_agg(x||jsonb_build_object('valid_until',until_)),'[]'::jsonb) FROM jsonb_array_elements(lots_) x),
      'batches',coalesce((SELECT jsonb_agg(x ORDER BY x->>'batchnummer') FROM (
        SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,
            'product',(SELECT code FROM product WHERE id=b.product_id),'job_order_code',j.code,'job_status',j.status,
            'state',control_recipe_state(b.id),'ready_steps',coalesce(ready->b.batchnummer,'[]'::jsonb),
            'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL),
            -- Het einde van de werkvrijgave geldt voor de batchstart; een herbewerking na voltooiing begint geen nieuwe batch.
            'valid_until',CASE WHEN j.status='completed' THEN until_ ELSE least(until_,coalesce((job_order_active_dispatch(j.id)).valid_until,until_)) END,
            'control_recipe',jsonb_build_object('code',c.code,'revision',r.revision,'revision_id',r.id),
            'attempts',(SELECT coalesce(jsonb_object_agg(q.code,q.n),'{}'::jsonb) FROM (SELECT s.code,count(*) AS n FROM stapregistratie rr JOIN processtap s ON s.id=rr.processtap_id WHERE rr.batch_id=b.id GROUP BY s.code) q),
            'rework',(SELECT jsonb_build_object('id',h.id,'processtap_code',ps.code,'reason',h.reden) FROM herbewerking h JOIN processtap ps ON ps.id=h.processtap_id
                WHERE h.batch_id=b.id AND h.status='open' ORDER BY h.aangemaakt_op DESC LIMIT 1),
            'materials_governed',EXISTS (SELECT 1 FROM control_recipe_material m WHERE m.revision_id=r.id),
            'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('processtap_code',st.processtap_code,'element_code',st.element_code,'element_name',st.element_name,'control_recipe_stap_id',CASE WHEN st.execution_level='batch' THEN st.step_id ELSE NULL END,
                  'fields',coalesce((SELECT jsonb_agg(control_recipe_revision_field(r.id,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                          FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL AND p.veld_processtap_id=st.processtap_id),'[]'::jsonb),
                  'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                          'confirmation_required',i.confirmation_required) ORDER BY i.phase,i.element_code,i.pos)
                          FROM control_recipe_revision_instructions(r.id,st.processtap_id) i),'[]'::jsonb),
                  'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                          ORDER BY e.requirement_code,e.equipment_code) FROM control_recipe_step_equipment(r.id,st.processtap_id) e),'[]'::jsonb),
                  'materials',control_recipe_revision_materials(r.id,st.element_code))
                  ORDER BY st.processtap_code)
                FROM (SELECT s.processtap_id,s.processtap_code,s.id AS step_id,s.execution_level,s.element_code,s.element_name FROM control_recipe_step s WHERE s.revision_id=r.id AND s.processtap_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM control_recipe_step other WHERE other.revision_id=s.revision_id AND other.processtap_id=s.processtap_id AND other.id<>s.id)) st),'[]'::jsonb)) AS x
          FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
          JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
         WHERE CASE WHEN j.status IN ('dispatched','in_execution') THEN true
              WHEN j.status='completed' AND b.status IN ('in_productie','in_beoordeling')
               AND EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=b.id AND h.status<>'ingetrokken') THEN batch_rework(b.id) IS NOT NULL OR batch_held_after_completion(b.id)
              ELSE false END AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $$;

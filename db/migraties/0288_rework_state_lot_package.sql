-- #181 en #182 (D176, akkoord Geert 22 december 2026): een open herbewerking is geen voltooide batch, en lots in het werkpakket.
-- Geen nieuwe bevoegdheden; de server toetst elke handeling zoals voorheen. D145: volledige CREATE OR REPLACE.
SET search_path=fabriek,public;

-- #181: de lopende herbewerking van een batch, tot alle verplichte stappen opnieuw zijn gedaan en gekeurd. Zelfde maatstaf als de
-- lotvorming (batch_stap_gedaan). status: open = nog te starten, running = bezig, quality = wacht op Kwaliteit.
CREATE FUNCTION batch_rework(p_batch uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT jsonb_build_object('processtap_code',s.code,'processtap_name',s.naam,'reason',h.reden,'ordered_at',h.aangemaakt_op,
        'status',CASE WHEN h.status='open' THEN 'open'
            WHEN NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.status='open')
             AND EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id WHERE r.batch_id=p_batch AND k.status='open') THEN 'quality'
            ELSE 'running' END)
      FROM (SELECT * FROM herbewerking WHERE batch_id=p_batch AND status IN ('open','gestart') ORDER BY (status='open') DESC,aangemaakt_op DESC,id LIMIT 1) h
      JOIN processtap s ON s.id=h.processtap_id JOIN batch b ON b.id=p_batch
     WHERE b.status IN ('in_productie','in_beoordeling')
       AND (h.status='open' OR EXISTS (SELECT 1 FROM batch_route(p_batch) x JOIN processtap ps ON ps.id=x.processtap_id AND ps.niveau='batch'
                                        WHERE x.required AND NOT batch_stap_gedaan(p_batch,ps.id)))
$$;
REVOKE ALL ON FUNCTION batch_rework(uuid) FROM PUBLIC;
COMMENT ON FUNCTION batch_rework(uuid) IS 'Lopende herbewerking van een batch met stap, reden en stand; NULL als alles opnieuw is gedaan en gekeurd (#181, D176).';

-- #181: afgeleide status met herbewerking.
CREATE OR REPLACE FUNCTION control_recipe_state(p_batch uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN b.status='afgekeurd' THEN 'aborted'
        WHEN j.status='cancelled' THEN 'cancelled'
        -- #181 (D176): na een kwaliteitsbesluit kan een herbewerking openstaan; dan is de batch niet voltooid. Vasthouden gaat voor.
        WHEN batch_rework(b.id) IS NOT NULL THEN CASE WHEN EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL)
            THEN 'held' ELSE 'rework' END
        WHEN j.status='completed' OR b.status='in_lot' OR (j.status='in_execution' AND control_recipe_phases_complete(b.id)) THEN 'complete'
        WHEN j.status='in_execution' AND EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN 'held'
        WHEN j.status='in_execution' THEN 'running'
        WHEN j.status='dispatched' THEN 'ready'
        ELSE 'not_released' END
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id WHERE c.batch_id=p_batch
$$;

CREATE OR REPLACE FUNCTION fabriek.control_recipe_execution_state_json(p_batch uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,'job_order_id',j.id,'job_order_code',j.code,
        'job_status',j.status,'control_recipe_code',c.code,'revision',r.revision,'revision_id',r.id,'state',control_recipe_state(b.id),'rework',batch_rework(b.id),
        'hold',(SELECT jsonb_build_object('id',h.id,'reason',h.reason,'held_at',h.held_at,'held_by_name',g.gebruikersnaam)
                  FROM batch_execution_hold h JOIN gebruiker g ON g.id=h.held_by WHERE h.batch_id=b.id AND h.released_at IS NULL),
        'holds',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'reason',h.reason,'held_at',h.held_at,'held_by_name',g.gebruikersnaam,
                  'release_reason',h.release_reason,'released_at',h.released_at,'released_by_name',gr.gebruikersnaam) ORDER BY h.held_at)
                  FROM batch_execution_hold h JOIN gebruiker g ON g.id=h.held_by LEFT JOIN gebruiker gr ON gr.id=h.released_by
                 WHERE h.batch_id=b.id),'[]'::jsonb),
        'phases',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                  'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam,
                  'execution_level',s.execution_level,
                  'snapshot_id',s.id,'occurrence_id',s.procedural_element_id,
                  'route_position',p.route_position,'progress_state',coalesce(p.state,h.state),
                  'last_registration_id',coalesce(p.last_registration_id,h.registration_id),
                  'last_attempt',coalesce(p.last_attempt,h.poging),
                  'status',CASE WHEN s.processtap_id IS NULL THEN 'not_bound'
                    WHEN coalesce(p.state,h.state) IN ('running','done') THEN coalesce(p.state,h.state)
                    ELSE 'open' END,
                  'blocked_equipment',(SELECT jsonb_agg(DISTINCT e.equipment_code) FROM control_recipe_equipment_for_scope(r.id,control_recipe_occurrence_scope(s.id)) e
                                        WHERE s.processtap_id IS NOT NULL AND e.status='blocked'))
                  ORDER BY p.route_position NULLS LAST,recipe_element_order_key(s.procedural_element_id),s.element_code) FROM control_recipe_step s
                  LEFT JOIN control_recipe_occurrence_progress(b.id,r.id) p ON p.snapshot_id=s.id
                  LEFT JOIN LATERAL (
                      SELECT a.registration_id,a.poging,
                             CASE WHEN a.status='open' THEN 'running'
                                  WHEN a.status<>'afgerond' THEN 'not_completed'
                                  WHEN k.status IS NOT NULL AND k.status<>'vrijgegeven' THEN 'quality_blocked'
                                  ELSE 'done' END AS state
                        FROM control_recipe_registration_attempt a
                        LEFT JOIN keuring k ON k.stapregistratie_id=a.registration_id
                       WHERE s.execution_level IS NULL AND NOT control_recipe_repeats_step(r.id)
                         AND a.batch_id=b.id AND a.procedural_element_id=s.procedural_element_id
                       ORDER BY a.poging DESC,a.registration_id LIMIT 1
                  ) h ON true
                  WHERE s.revision_id=r.id),'[]'::jsonb))
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id
      JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
     WHERE c.batch_id=p_batch
$function$;

-- #181: ook een batch waarvan de job order al voltooid was, blijft zichtbaar zolang de herbewerking loopt.
CREATE OR REPLACE FUNCTION control_recipe_execution_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_execution_state_json(c.batch_id)
                         ||jsonb_build_object('may_hold',control_recipe_change_permits(actor,'execution.hold',j.id)) ORDER BY b.batchnummer)
        FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
       WHERE (j.status IN ('dispatched','in_execution') OR (j.status='completed' AND batch_rework(b.id) IS NOT NULL))
         AND (control_recipe_change_permits(actor,'execution.hold',j.id) OR control_recipe_change_permits(actor,'execution.start',j.id))),'[]'::jsonb);
END $$;

-- Zelfde redenen en volgorde als lot_contract_equipment_problem, voor een lotstap die nog geen registratie heeft.
CREATE FUNCTION lot_equipment_problem_before_start(p_equipment uuid,p_area uuid,p_requirement jsonb) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s jsonb;
BEGIN
    IF p_area IS NULL OR NOT planning_equipment_in_area(p_equipment,p_area) THEN RETURN 'area'; END IF;
    IF p_requirement->>'minimum_capacity' IS NOT NULL THEN
        IF p_requirement->>'capacity_property_definition_id' IS NULL THEN RETURN 'capacity_unknown'; END IF;
        s:=equipment_suitability(p_equipment,(p_requirement->>'equipment_class_id')::uuid,(p_requirement->>'capacity_property_definition_id')::uuid,
            (p_requirement->>'capacity_unit_id')::uuid,'minimum',(p_requirement->>'minimum_capacity')::numeric,true);
        IF s->>'status'='unsuitable' THEN RETURN 'capacity'; END IF;
        IF s->>'status'<>'suitable' THEN RETURN 'capacity_unknown'; END IF;
    END IF;
    IF (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p_equipment ORDER BY h.revision DESC LIMIT 1)='blocked' THEN RETURN 'blocked'; END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use u JOIN stapregistratie r ON r.id=u.registration_id WHERE u.equipment_id=p_equipment AND r.status='open')
       OR EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order j ON j.id=p.job_order_id
               WHERE p.equipment_id=p_equipment AND p.removed_at IS NULL AND j.status='in_execution') THEN RETURN 'in_use'; END IF;
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION lot_equipment_problem_before_start(uuid,uuid,jsonb) FROM PUBLIC;

-- #182: de receptgegevens van een lotstap vóór de start, uit hetzelfde bevroren lotcontract en in dezelfde vorm als
-- control_recipe_registration en control_recipe_registration_materials. Grenzen en hoeveelheden op een eerdere lotweging worden
-- berekend zoals lot_contract_applied_scale_capture dat bij de start doet. NULL: niet aantoonbaar; dan wacht de pc op de server.
CREATE FUNCTION lot_contract_application_context(p_application uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE app lot_contract_application%ROWTYPE; snap lot_contract_snapshot%ROWTYPE; formed lot_control_recipe%ROWTYPE; contract jsonb;
    parameters jsonb; limits jsonb; scales jsonb; expected integer; requirements jsonb; area uuid; element recipe_procedural_element%ROWTYPE;
    materials jsonb; repeat_ record; number_ text;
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
            'quantity',control_recipe_scale(r.quantity,'linear',w.gemeten,r.reference_mass))),'{}'::jsonb) INTO scales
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
      JOIN LATERAL (SELECT v.gemeten FROM recipe_parameter p
              JOIN recipe_parameter_binding b ON b.recipe_version_id=snap.recipe_version_id AND b.parameter_id=p.id
              JOIN lot_contract_application sa ON sa.lot_id=app.lot_id AND sa.recipe_occurrence_id=p.procedural_element_id
              JOIN lot_contract_attempt a ON a.application_id=sa.id
              JOIN stapregistratie reg ON reg.id=a.registration_id AND reg.status='afgerond'
              JOIN waarde_actueel v ON v.stapregistratie_id=reg.id AND v.veld_id=b.veld_id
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

    RETURN jsonb_build_object('code','LCR-'||number_,'revision',1,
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
REVOKE ALL ON FUNCTION lot_contract_application_context(uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_application_context(uuid) IS 'Receptgegevens van een lotstap vóór de start, uit het bevroren lotcontract, voor het offline werkpakket (#182, D176). NULL is niet aantoonbaar.';

-- #182: een start uit het werkpakket noemt de receptfase waarvoor de gegevens golden. Is het lot intussen verder (dezelfde stap
-- kan vaker in het recept staan), dan hoort de invoer bij een andere fase en weigert de server de start.
CREATE FUNCTION lot_contract_start_check(p_registration uuid,p_application uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_registration AND application_id=p_application) THEN
        RAISE EXCEPTION 'Dit lot is intussen bij een andere receptfase; open de stap opnieuw en controleer je waarden' USING ERRCODE='55000';
    END IF;
END $$;
REVOKE ALL ON FUNCTION lot_contract_start_check(uuid,uuid) FROM PUBLIC;

-- #181: een batch met herbewerking na voltooiing hoort weer in het werkpakket; zonder pakket kon de herbewerking op het invoerscherm
-- niet starten. #182: lots.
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
            'step_code',w.step_code,'application_id',a.id,'context',lot_contract_application_context(a.id),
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
            'rework',(SELECT jsonb_build_object('processtap_code',ps.code,'reason',h.reden) FROM herbewerking h JOIN processtap ps ON ps.id=h.processtap_id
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
         WHERE (j.status IN ('dispatched','in_execution') OR (j.status='completed' AND batch_rework(b.id) IS NOT NULL)) AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $$;

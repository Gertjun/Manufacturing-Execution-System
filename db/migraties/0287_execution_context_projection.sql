-- #160 H1 (D175): context bij uitvoering en geweigerde invoer.
-- 54: een zaak toont waar zij over gaat (stap, batch of lot, receptfase) in plaats van een technisch pad. Alleen lezen en
-- afgeleid op het moment van lezen: de vastgelegde zaak (0177) blijft onveranderlijk, ook voor bestaande zaken.
-- 70: het werkpakket noemt een open herbewerking met stap en reden, zodat de pc die ook na herladen zonder verbinding toont.
-- Geen nieuwe rechten, geen gewijzigde voorwaarden. D145: volledige CREATE OR REPLACE, verder gelijk aan 0275, 0281 en 0249.
SET search_path=fabriek,public;

CREATE FUNCTION execution_input_case_context(p_case uuid,p_reader uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE c execution_input_case%ROWTYPE; start_ execution_input_case%ROWTYPE; r stapregistratie%ROWTYPE;
    registration uuid; number_ text; kind_ text; step_ text; phase jsonb;
    uuid_pattern constant text:='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}';
BEGIN
    SELECT * INTO c FROM execution_input_case WHERE id=p_case;
    IF NOT FOUND THEN RETURN NULL; END IF;
    number_:=c.batchnummer; step_:=c.stapcode;
    -- Vervolginvoer noemt alleen de registratie in het pad.
    registration:=substring(c.source_path FROM '^/registraties/('||uuid_pattern||')/')::uuid;
    IF registration IS NOT NULL THEN
        SELECT * INTO r FROM stapregistratie WHERE id=registration;
        IF FOUND THEN
            -- Het pad komt van de pc: buiten het leesbereik van de lezer blijft het bij wat de zaak zelf vastlegde.
            IF authorization_read_execution(p_reader,r.product_id) IS NOT TRUE THEN registration:=NULL; END IF;
        END IF;
        IF r.id IS NOT NULL AND registration IS NOT NULL THEN
            SELECT coalesce(b.batchnummer,l.lotnummer) INTO number_
              FROM (SELECT 1) one LEFT JOIN batch b ON b.id=r.batch_id LEFT JOIN lot l ON l.id=r.lot_id;
            SELECT code INTO step_ FROM processtap WHERE id=r.processtap_id;
            phase:=control_recipe_registration(r.id)->'occurrence';
        ELSIF r.id IS NULL THEN
            -- De start is zelf geweigerd: de eigen startzaak van dezelfde persoon noemt batch en stap.
            SELECT * INTO start_ FROM execution_input_case s
             WHERE s.source_path='/registraties' AND lower(s.request_key)=registration::text AND s.user_id=c.user_id;
            IF FOUND THEN number_:=start_.batchnummer; step_:=start_.stapcode; END IF;
        END IF;
    ELSIF c.source_path='/lots' AND jsonb_typeof(c.payload->'lotnummer')='string' THEN
        number_:=left(c.payload->>'lotnummer',40);
        SELECT code INTO step_ FROM processtap WHERE is_lot_stap ORDER BY volgorde LIMIT 1;
    END IF;
    kind_:=CASE WHEN number_ LIKE 'B-%' THEN 'batch' WHEN number_ LIKE 'L-%' THEN 'lot' END;
    RETURN jsonb_build_object('kind',kind_,'number',number_,'step_code',step_,
        'step_name',(SELECT naam FROM processtap WHERE code=step_),
        'recipe_phase',CASE WHEN jsonb_typeof(phase)='object' THEN phase END);
END $$;
REVOKE ALL ON FUNCTION execution_input_case_context(uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION execution_input_case_context(uuid,uuid) IS 'Stap, batch of lot en receptfase bij een zaak met geweigerde invoer (#160 H1, D175); alleen voor de leesfuncties van zaken.';

-- 54: eigen zaken met leesbare context.
-- V5: eigen geweigerde acties (zaken) met reden en afhandeling; geen inhoud van anderen.
CREATE OR REPLACE FUNCTION execution_input_case_mine() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'batchnummer',c.batchnummer,'stapcode',c.stapcode,
        'registered_at',c.registered_at,'received_at',c.received_at,'reason',c.reason,'status',c.status,'resolved_at',c.resolved_at,
        'resolution_note',c.resolution_note,'request_key',c.request_key,'context',execution_input_case_context(c.id,actor)) ORDER BY c.received_at DESC,c.id)
      FROM execution_input_case c WHERE c.user_id=actor AND (c.status='open' OR c.received_at > clock_timestamp()-interval '14 days')),'[]'::jsonb);
END $$;

-- 54: idem voor de beoordelaar.
-- De beoordelaar ziet ook wie achtergebleven invoer doorstuurde (nieuw veld; de overige velden zijn gelijk aan 0177).
CREATE OR REPLACE FUNCTION execution_input_case_list(p_open_only boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'execution.correct',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor beoordeling van offline invoer' USING ERRCODE='42501';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'payload',c.payload,'pc',p.naam,'user',g.gebruikersnaam,
        'operator',o.naam,'batchnummer',c.batchnummer,'stapcode',c.stapcode,'registered_at',c.registered_at,'received_at',c.received_at,
        'http_status',c.http_status,'reason_code',c.reason_code,'reason',c.reason,'status',c.status,
        'resolved_by',r.gebruikersnaam,'resolved_at',c.resolved_at,'resolution_note',c.resolution_note,'submitted_by',s.gebruikersnaam,
        'origin_verified',c.origin_verified,'context',execution_input_case_context(c.id,actor)) ORDER BY c.received_at,c.id)
      FROM execution_input_case c LEFT JOIN pc p ON p.id=c.pc_id LEFT JOIN gebruiker g ON g.id=c.user_id LEFT JOIN operator o ON o.id=c.operator_id
      LEFT JOIN gebruiker r ON r.id=c.resolved_by LEFT JOIN gebruiker s ON s.id=c.submitted_by WHERE NOT p_open_only OR c.status='open'),'[]'::jsonb);
END $$;

-- 70: open herbewerking (stap en reden) in het werkpakket.
-- D149: het werkpakket draagt per stap de receptmaterialen mee.
CREATE OR REPLACE FUNCTION production_execution_package() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Stappen waarin de batch nu klaarstaat (werkvoorraad), zodat de pc na herladen zonder verbinding weet wat kan starten.
    SELECT jsonb_object_agg(x.nummer,x.codes) INTO ready FROM (
        SELECT w.nummer,jsonb_agg(ps.code ORDER BY ps.volgorde) AS codes
          FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) w
         WHERE ps.actief AND ps.niveau='batch' AND w.soort='batch' GROUP BY w.nummer) x;
    SELECT s.expires_at INTO session_end FROM execution_session s
     WHERE s.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256');
    until_:=least(issued+interval '12 hours',coalesce(session_end,issued+interval '12 hours'));
    RETURN jsonb_build_object('version',2,'issued_at',issued,'offline_valid_until',until_,
      'batches',coalesce((SELECT jsonb_agg(x ORDER BY x->>'batchnummer') FROM (
        SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,
            'product',(SELECT code FROM product WHERE id=b.product_id),'job_order_code',j.code,'job_status',j.status,
            'state',control_recipe_state(b.id),'ready_steps',coalesce(ready->b.batchnummer,'[]'::jsonb),
            'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL),
            'valid_until',least(until_,coalesce((job_order_active_dispatch(j.id)).valid_until,until_)),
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
         WHERE j.status IN ('dispatched','in_execution') AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $$;

-- 127: geschiedenis per receptfase. `poging` telt per processtap; komt dezelfde stap vaker in het recept voor, dan is dat iets
-- anders dan een nieuwe poging na herbewerking. attempt_no telt daarom binnen dezelfde receptfase. Zonder recept: geen regel.
-- De aanroepende route toetst het leesrecht op de batch of het lot.
CREATE FUNCTION registration_recipe_phases(p_registrations uuid[]) RETURNS TABLE(registration_id uuid,recipe_phase jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT x.id,x.occurrence||jsonb_build_object('attempt_no',coalesce(
             (SELECT t.attempt_no FROM lot_contract_attempt t WHERE t.registration_id=x.id),
             (SELECT count(*)::integer FROM control_recipe_registration_attempt a JOIN control_recipe_registration_attempt b
                 ON b.batch_id=a.batch_id AND b.procedural_element_id=a.procedural_element_id
               WHERE a.registration_id=x.id AND a.procedural_element_id IS NOT NULL AND b.poging<=a.poging
              HAVING count(*)>0)))
      FROM (SELECT r.id,control_recipe_registration(r.id)->'occurrence' AS occurrence
              FROM (SELECT DISTINCT unnest(p_registrations) AS id) r) x
     WHERE jsonb_typeof(x.occurrence)='object'
$$;
REVOKE ALL ON FUNCTION registration_recipe_phases(uuid[]) FROM PUBLIC;
COMMENT ON FUNCTION registration_recipe_phases(uuid[]) IS 'Receptfase, voorkomen en poging binnen die fase per registratie (#160 H1, D175).';

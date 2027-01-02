-- D201 (#188, #193, #157): werk van een latere dag start alleen na naar voren halen; lots zonder batches in het werkpakket en van papier;
-- vastgehouden lots zichtbaar; capaciteit per stap volgt het niveau en de lotnorm uit het recept; een lotfase waarvoor niemand de
-- kwalificatie heeft, houdt de werkuitgifte tegen. Bestaande registraties veranderen niet.
SET search_path=fabriek,public;

-- Gold het naar voren halen door de ploegleider op het moment van de handeling? Ook als de pc de start later verstuurt.
CREATE FUNCTION job_order_advanced_at(p_job uuid,p_moment timestamptz) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM job_order_advance a WHERE a.dispatch_id=(job_order_active_dispatch(p_job)).id
                    AND a.advanced_at<=p_moment AND a.valid_until>p_moment)
$$;
REVOKE ALL ON FUNCTION job_order_advanced_at(uuid,timestamptz) FROM PUBLIC;

-- Mag deze persoon dit lot uitvoeren? Voor elk product van het lot, ook bij een lot zonder batches.
CREATE FUNCTION production_lot_in_scope(p_actor uuid,p_lot uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM lot_scope_products(p_lot)) AND NOT EXISTS (SELECT 1 FROM lot_scope_products(p_lot) s
        WHERE NOT (authorization_permits(p_actor,'execution.start',NULL,s.product_id,NULL) OR authorization_permits(p_actor,'execution.record',NULL,s.product_id,NULL)))
$$;
REVOKE ALL ON FUNCTION production_lot_in_scope(uuid,uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION fabriek.start_geplande_batch()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_batch batch%ROWTYPE; v_revision uuid; v_step control_recipe_step%ROWTYPE; v_eerste uuid; v_eerste_snapshot uuid; v_too_early boolean;
BEGIN
    IF NEW.batch_id IS NULL THEN PERFORM direct_lot_start(NEW.lot_id); RETURN NEW; END IF;
    -- Een wachtend rijslot vernieuwt een vaste transactiesnapshot niet.
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Batchregistratie vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    SELECT * INTO v_batch FROM batch WHERE id=NEW.batch_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
    -- De baseline wijzigt onder batchslot. Net als bij MOC komt het job-orderslot vóór het CR-slot.
    PERFORM 1 FROM job_order WHERE batch_id=NEW.batch_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE batch_id=NEW.batch_id FOR SHARE;
    v_revision:=control_recipe_current_revision(NEW.batch_id);

    IF NEW.control_recipe_step_id IS NOT NULL OR NEW.procedural_element_id IS NOT NULL THEN
        SELECT s.* INTO v_step FROM control_recipe_step s
          JOIN control_recipe_revision r ON r.id=s.revision_id
          JOIN control_recipe c ON c.id=r.control_recipe_id AND c.batch_id=NEW.batch_id
          JOIN recipe_procedural_element p ON p.id=s.procedural_element_id AND p.recipe_version_id=r.recipe_version_id
         WHERE s.id=NEW.control_recipe_step_id AND p.kind='phase';
        IF NOT FOUND OR NEW.lot_id IS NOT NULL
           OR v_step.procedural_element_id IS DISTINCT FROM NEW.procedural_element_id
           OR v_step.processtap_id IS DISTINCT FROM NEW.processtap_id
           OR v_step.execution_level IS DISTINCT FROM 'batch' THEN
            RAISE EXCEPTION 'Ongeldige batchtoepassingsidentiteit' USING ERRCODE='23514';
        END IF;
        IF v_step.revision_id IS DISTINCT FROM v_revision THEN
            RAISE EXCEPTION 'Control Recipe-revisie is ondertussen gewijzigd' USING ERRCODE='40001';
        END IF;
    ELSE
        IF control_recipe_repeats_step(v_revision) THEN
            RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
        END IF;
        -- Een oude client mag dezelfde eenduidige toepassing vervolgen. Wisseling van
        -- logische identiteit of terugval naar een route zonder exact bewijs is een conflict.
        IF EXISTS (
            SELECT 1 FROM stapregistratie a
             WHERE a.batch_id=NEW.batch_id AND a.processtap_id=NEW.processtap_id
               AND a.procedural_element_id IS NOT NULL
               AND NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=v_revision
                   AND s.processtap_id=NEW.processtap_id AND s.execution_level='batch'
                   AND s.procedural_element_id=a.procedural_element_id)
        ) THEN
            RAISE EXCEPTION 'Processtapcode past niet bij eerder vastgelegde batchtoepassing' USING ERRCODE='23514';
        END IF;
    END IF;

    IF v_batch.status='gepland' THEN
        -- #188 (D201): werk van een latere dag alleen als de ploegleider het naar voren haalde.
        v_too_early:=coalesce(v_batch.geplande_dag>(clock_timestamp() AT TIME ZONE fabriekstijdzone())::date,false) AND NOT batch_advanced(NEW.batch_id)
           AND NOT EXISTS (SELECT 1 FROM job_order j WHERE j.batch_id=NEW.batch_id AND job_order_advanced_at(j.id,execution_offline_moment()));
        IF NEW.control_recipe_step_id IS NOT NULL AND control_recipe_repeats_step(v_revision) THEN
            SELECT x.control_recipe_step_id,x.processtap_id INTO v_eerste_snapshot,v_eerste
              FROM control_recipe_occurrence_route(v_revision) x
              JOIN control_recipe_step s ON s.id=x.control_recipe_step_id AND s.execution_level='batch'
             ORDER BY x.plek LIMIT 1;
        ELSE
            v_eerste:=batch_route_eerste(NEW.batch_id);
        END IF;
        IF NEW.processtap_id IS DISTINCT FROM v_eerste OR
           (v_eerste_snapshot IS NOT NULL AND v_eerste_snapshot IS DISTINCT FROM NEW.control_recipe_step_id) THEN
            RAISE EXCEPTION 'Deze batch is gepland en nog niet gestart; begin met %',
                (SELECT code FROM processtap WHERE id=v_eerste);
        END IF;
        UPDATE batch SET status='in_productie' WHERE id=NEW.batch_id;
        -- Pas na de statuswijziging: ontbreekt de werkuitgifte, dan is dat de reden die iemand moet lezen.
        IF v_too_early THEN
            RAISE EXCEPTION 'Batch % staat pas op % gepland en kan nog niet starten; de ploegleider kan dit werk naar voren halen',
                v_batch.batchnummer,to_char(v_batch.geplande_dag,'DD-MM-YYYY') USING ERRCODE='55000';
        END IF;
        IF NEW.control_recipe_step_id IS NOT NULL THEN
            SELECT s.id INTO NEW.control_recipe_step_id
              FROM control_recipe_step s
             WHERE s.revision_id=control_recipe_current_revision(NEW.batch_id)
               AND s.procedural_element_id=NEW.procedural_element_id
               AND s.processtap_id=NEW.processtap_id AND s.execution_level='batch';
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Batchtoepassing ontbreekt in de startbaseline' USING ERRCODE='23514';
            END IF;
        END IF;
    ELSIF v_batch.status='vervallen' THEN
        RAISE EXCEPTION 'Deze batch is vervallen en kan niet starten';
    END IF;
    UPDATE batch SET gestart_op=coalesce(gestart_op,NEW.gestart_op) WHERE id=NEW.batch_id AND gestart_op IS NULL;
    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.direct_lot_start(p_lot uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE l lot%ROWTYPE; j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO l FROM lot WHERE id=p_lot;
    IF l.direct_product_id IS NULL THEN RETURN; END IF;
    IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'Lotregistratie vereist READ COMMITTED' USING ERRCODE='25001'; END IF;
    SELECT * INTO l FROM lot WHERE id=p_lot FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE lot_id=p_lot FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Lot % heeft geen opdracht',l.lotnummer USING ERRCODE='55000'; END IF;
    IF EXISTS (SELECT 1 FROM lot_execution_hold h WHERE h.lot_id=p_lot AND h.released_at IS NULL) THEN
        RAISE EXCEPTION 'Lot % wordt vastgehouden door de ploegleider; een nieuwe stap kan pas na vrijgeven',l.lotnummer USING ERRCODE='55000';
    END IF;
    IF j.status IN ('in_execution','completed') THEN RETURN; END IF;
    d:=job_order_active_dispatch(j.id);
    IF j.status<>'dispatched' OR d.id IS NULL THEN RAISE EXCEPTION 'Lot % is niet (meer) uitgegeven en kan niet starten',l.lotnummer USING ERRCODE='55000'; END IF;
    IF d.valid_until IS NOT NULL AND d.valid_until<=clock_timestamp() THEN RAISE EXCEPTION 'Werkuitgifte van lot % is verlopen',l.lotnummer USING ERRCODE='55000'; END IF;
    IF (j.planned_start AT TIME ZONE fabriekstijdzone())::date>(clock_timestamp() AT TIME ZONE fabriekstijdzone())::date AND NOT lot_advanced(p_lot)
       AND NOT job_order_advanced_at(j.id,execution_offline_moment()) THEN
        RAISE EXCEPTION 'Lot % staat pas later gepland en kan nog niet starten; de ploegleider kan dit werk naar voren halen',l.lotnummer USING ERRCODE='55000';
    END IF;
    -- Zelfde receptslot als het intrekken van een recept.
    PERFORM 1 FROM master_recipe WHERE id=(SELECT master_recipe_id FROM recipe_release WHERE id=d.recipe_release_id) FOR SHARE;
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=d.recipe_release_id) THEN
        RAISE EXCEPTION 'Recept van lot % is ingetrokken; start geweigerd',l.lotnummer USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p WHERE p.job_order_id=j.id AND p.removed_at IS NULL
                AND (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p.equipment_id ORDER BY h.revision DESC LIMIT 1)='blocked') THEN
        RAISE EXCEPTION 'Een gepland middel van lot % is geblokkeerd; start geweigerd',l.lotnummer USING ERRCODE='55000';
    END IF;
    actor:=execution_transaction_actor();
    UPDATE job_order SET status='in_execution',change_no=change_no+1 WHERE id=j.id RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by) VALUES (j.id,n,'dispatched','in_execution',actor);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.production_execution_package()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE actor uuid; lots_ jsonb; held_ jsonb; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Stappen waarin de batch nu klaarstaat (werkvoorraad), zodat de pc na herladen zonder verbinding weet wat kan starten.
    SELECT jsonb_object_agg(x.nummer,x.codes) INTO ready FROM (
        SELECT w.nummer,jsonb_agg(ps.code ORDER BY ps.volgorde) AS codes
          FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) w
         WHERE ps.actief AND NOT ps.is_lot_stap AND w.soort='batch'
           -- D186: naar voren gehaald werk start alleen met verbinding.
           AND NOT EXISTS (SELECT 1 FROM batch ab WHERE ab.batchnummer=w.nummer AND ab.status='gepland' AND ab.geplande_dag>current_date)
         GROUP BY w.nummer) x;
    -- #182 (D176): lots die nu op een lotstap wachten, met de receptgegevens van precies die toepassing. Alleen binnen het startrecht
    -- voor alle batches van het lot. Is de toepassing bij een herbewerking niet eenduidig, dan ontbreekt het lot (alleen met verbinding).
    SELECT coalesce(jsonb_agg(jsonb_build_object('lot_id',l.id,'lotnummer',l.lotnummer,'product',(SELECT code FROM product WHERE id=lot_product(l.id)),
            'step_code',w.step_code,'application_id',a.id,'work_context',(SELECT jsonb_build_object('product',c.product_code,'product_name',c.product_name,'recipe',c.recipe_code,'recipe_name',c.recipe_name,
              'recipe_revision',c.recipe_revision,'order',c.order_code,'lot',c.lot_number) FROM batch_work_context(ARRAY[l.lotnummer]) c),'expectation',execution_start_expectation(NULL,l.id,w.step_code),'context',lot_contract_application_context(a.id),
            'rework',(SELECT h.reden FROM herbewerking h WHERE h.lot_id=l.id AND h.status='open')) ORDER BY l.lotnummer),'[]'::jsonb) INTO lots_
      FROM (SELECT ps.id AS step_id,ps.code AS step_code,x.nummer FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) x
             WHERE ps.actief AND NOT ps.is_lot_stap AND x.soort='lot') w
      JOIN lot l ON l.lotnummer=w.nummer
      CROSS JOIN LATERAL (SELECT CASE WHEN EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id=l.id AND h.status='open')
              THEN (SELECT CASE WHEN count(*)=1 THEN (array_agg(c.id))[1] END FROM lot_contract_application c WHERE c.lot_id=l.id AND c.application->>'step_id'=w.step_id::text)
              ELSE (SELECT n.application_id FROM lot_contract_progress(l.id) n WHERE n.state<>'done' ORDER BY n.position LIMIT 1) END AS id) a
     WHERE a.id IS NOT NULL
       AND production_lot_in_scope(actor,l.id)
       -- D186: naar voren gehaald werk start alleen met verbinding, ook bij een lot zonder batches.
       AND NOT EXISTS (SELECT 1 FROM job_order j WHERE j.lot_id=l.id AND j.status='dispatched'
                        AND (j.planned_start AT TIME ZONE fabriekstijdzone())::date>(now() AT TIME ZONE fabriekstijdzone())::date);
    -- D201: een vastgehouden lot staat apart, zodat een ouder invoerscherm het niet als startbaar leest (D18).
    SELECT coalesce(jsonb_agg(jsonb_build_object('lot_id',l.id,'lotnummer',l.lotnummer,'product',(SELECT code FROM product WHERE id=lot_product(l.id)),
            'step_code',(SELECT code FROM processtap WHERE id=coalesce(rw.processtap_id,n.step_id)),'rework',rw.reden,'work_context',(SELECT jsonb_build_object('product',c.product_code,'product_name',c.product_name,'recipe',c.recipe_code,'recipe_name',c.recipe_name,
              'recipe_revision',c.recipe_revision,'order',c.order_code,'lot',c.lot_number) FROM batch_work_context(ARRAY[l.lotnummer]) c)) ORDER BY l.lotnummer),'[]'::jsonb) INTO held_
      FROM lot_execution_hold h JOIN lot l ON l.id=h.lot_id
      LEFT JOIN LATERAL (SELECT x.processtap_id,x.reden FROM herbewerking x WHERE x.lot_id=l.id AND x.status='open' LIMIT 1) rw ON true
      LEFT JOIN LATERAL (SELECT p.step_id,p.state FROM lot_contract_progress(l.id) p WHERE p.state<>'done' ORDER BY p.position LIMIT 1) n ON true
     WHERE h.released_at IS NULL AND l.status='in_productie' AND (rw.processtap_id IS NOT NULL OR n.state='todo')
       AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id=l.id AND r.status='open') AND production_lot_in_scope(actor,l.id);
    SELECT s.expires_at INTO session_end FROM execution_session s
     WHERE s.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256');
    until_:=least(issued+interval '12 hours',coalesce(session_end,issued+interval '12 hours'));
    RETURN jsonb_build_object('version',2,'issued_at',issued,'offline_valid_until',until_,'lots',(SELECT coalesce(jsonb_agg(x||jsonb_build_object('valid_until',least(until_,coalesce((SELECT (job_order_active_dispatch(j.id)).valid_until FROM job_order j
              WHERE j.lot_id=(x->>'lot_id')::uuid AND j.status='dispatched'),until_)))),'[]'::jsonb) FROM jsonb_array_elements(lots_) x),'held_lots',held_,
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
               AND EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=b.id) THEN batch_rework(b.id) IS NOT NULL OR batch_held_after_completion(b.id)
              ELSE false END AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION fabriek.execution_paper_entry(p_stapcode text, p_nummer text, p_batches text[], p_pc uuid, p_operator uuid, p_begin timestamp with time zone, p_eind timestamp with time zone, p_reden text, p_waarden jsonb, p_grondstoffen jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_stap processtap%ROWTYPE; v_batch batch%ROWTYPE; v_lot uuid;
 v_products uuid[]; v_product uuid; v_id uuid; v_old_actor text;
BEGIN
 v_actor:=execution_transaction_actor();
 IF length(btrim(coalesce(p_reden,''))) NOT BETWEEN 1 AND 500 THEN
   RAISE EXCEPTION 'Motivatie voor papieren nalevering vereist';
 END IF;
 SELECT * INTO v_stap FROM processtap WHERE code=p_stapcode AND actief;
 IF NOT FOUND OR v_stap.soort='keuring' THEN RAISE EXCEPTION 'Papieren nalevering alleen voor productiestappen'; END IF;
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator) OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Oorspronkelijke operator en actief werkstation vereist';
 END IF;
 IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p_waarden,'[]'::jsonb)) w
   JOIN veld f ON f.processtap_id=v_stap.id AND f.code=w->>'veldcode' WHERE f.gemeten_door='kwaliteit') THEN
   RAISE EXCEPTION 'Kwaliteitsmetingen niet via papieren productienalevering';
 END IF;
 -- D191: van papier kwam alleen de oude lotvorming binnen; een lot vorm je nu altijd in de lotstap.
 IF v_stap.is_lot_stap THEN PERFORM legacy_lot_formation_retired(); END IF;
 -- D200: het nummer zegt of het een batch of een lot is; het recept bepaalt of de stap daarbij hoort.
 IF EXISTS (SELECT 1 FROM batch b WHERE b.batchnummer=p_nummer AND batch_in_route(b.id,v_stap.id)
            AND NOT EXISTS (SELECT 1 FROM batch_execution_route(b.id) r WHERE r.processtap_id=v_stap.id)) THEN
   RAISE EXCEPTION 'Stap % loopt volgens het recept van deze batch per lot',v_stap.code USING ERRCODE='55000';
 END IF;
 IF (EXISTS (SELECT 1 FROM batch WHERE batchnummer=p_nummer) OR v_stap.niveau='batch' AND NOT EXISTS (SELECT 1 FROM lot WHERE lotnummer=p_nummer)) THEN
   SELECT * INTO v_batch FROM batch WHERE batchnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
   v_products:=ARRAY[v_batch.product_id];
 ELSE
   SELECT id INTO v_lot FROM lot WHERE lotnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lot'; END IF;
   PERFORM 1 FROM batch WHERE lot_id=v_lot ORDER BY id FOR SHARE;
   SELECT array_agg(s.product_id) INTO v_products FROM lot_scope_products(v_lot) s;
   IF coalesce(cardinality(v_products),0)=0 THEN RAISE EXCEPTION 'Lot zonder bekend product'; END IF;
 END IF;
 FOREACH v_product IN ARRAY v_products LOOP
   IF NOT authorization_permits(v_actor,'execution.correct',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.start',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.record',NULL,v_product,NULL)
      OR NOT authorization_permits(v_actor,'execution.complete',NULL,v_product,NULL)
      OR (v_stap.is_lot_stap AND NOT authorization_permits(v_actor,'execution.lot.create',NULL,v_product,NULL)) THEN
     RAISE EXCEPTION 'Geen actuele bevoegdheid voor papieren nalevering' USING ERRCODE='42501';
   END IF;
 END LOOP;
 -- Alleen de digitale transcribent is persoonlijk geauthenticeerd.
 -- De oorspronkelijke operator is een verklaring afkomstig van papier.
 v_old_actor:=current_setting('fabriek.gebruiker',true);
 PERFORM set_config('fabriek.gebruiker',(SELECT gebruikersnaam FROM gebruiker WHERE id=v_actor),true);
 v_id:=lever_stap_na(p_stapcode,p_nummer,p_batches,p_pc,p_operator,p_begin,p_eind,btrim(p_reden),v_actor,p_waarden,p_grondstoffen);
 IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=v_id AND herbewerking_start) THEN
   RAISE EXCEPTION 'Herbewerking niet via gewone papieren nalevering';
 END IF;
 PERFORM set_config('fabriek.gebruiker',coalesce(v_old_actor,''),true);
 RETURN v_id;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.lever_stap_na(p_stapcode text, p_nummer text, p_batches text[], p_pc uuid, p_operator uuid, p_begin timestamp with time zone, p_eind timestamp with time zone, p_reden text, p_gebruiker uuid, p_waarden jsonb, p_grondstoffen jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_reden  text := nullif(btrim(p_reden), '');
    v_stap   processtap%ROWTYPE;
    v_batch  uuid;
    paper_revision uuid;
    paper_snapshot uuid;
    paper_occurrence uuid;
    paper_attempt integer;
    paper_level text;
    v_lot    uuid;
    v_ids    uuid[];
    v_vorige timestamptz;
    v_reg    uuid;
    v_oud    text := current_setting('fabriek.moment', true);
    v_w      jsonb;
    v_veld   uuid;
    v_gs     uuid;
    v_products uuid[];
    v_product uuid;
BEGIN
    IF v_reden IS NULL THEN
        RAISE EXCEPTION 'Geef een reden voor het nainvoeren';
    END IF;
    IF p_begin IS NULL OR p_eind IS NULL OR p_eind <= p_begin THEN
        RAISE EXCEPTION 'Het einde moet na het begin liggen';
    END IF;
    IF p_eind > clock_timestamp() THEN
        RAISE EXCEPTION 'Het einde ligt in de toekomst';
    END IF;
    IF p_begin < clock_timestamp() - interval '7 days' THEN
        RAISE EXCEPTION 'Nainvoeren kan tot 7 dagen terug';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;
    IF v_stap.soort = 'keuring' THEN
        RAISE EXCEPTION 'Stap % is een keuring; die doet Kwaliteit in het invoerscherm', p_stapcode;
    END IF;

    IF v_stap.is_lot_stap THEN
        SELECT array_agg(b.id), max((SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id))
          INTO v_ids, v_vorige
          FROM batch b WHERE b.batchnummer = ANY(p_batches);
        IF coalesce(cardinality(v_ids), 0) <> coalesce(cardinality(p_batches), 0) THEN
            RAISE EXCEPTION 'Onbekend batchnummer: %',
                (SELECT string_agg(x, ', ') FROM unnest(p_batches) x WHERE NOT EXISTS (SELECT 1 FROM batch WHERE batchnummer = x));
        END IF;
    ELSIF (EXISTS (SELECT 1 FROM batch WHERE batchnummer=p_nummer) OR v_stap.niveau='batch' AND NOT EXISTS (SELECT 1 FROM lot WHERE lotnummer=p_nummer)) THEN
        SELECT id INTO v_batch FROM batch WHERE batchnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend batchnummer %', p_nummer; END IF;
        SELECT max(afgerond_op) INTO v_vorige FROM stapregistratie WHERE batch_id = v_batch;
    ELSE
        SELECT id INTO v_lot FROM lot WHERE lotnummer = p_nummer;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lotnummer %', p_nummer; END IF;
        SELECT max(r.afgerond_op) INTO v_vorige FROM stapregistratie r
         WHERE r.lot_id = v_lot OR r.batch_id IN (SELECT b.id FROM batch b WHERE b.lot_id = v_lot);
    END IF;
    IF v_vorige IS NOT NULL AND p_begin < v_vorige THEN
        RAISE EXCEPTION 'Het begin ligt vóór het einde van de vorige stap (%)', to_char(v_vorige, 'DD-MM-YYYY HH24:MI');
    END IF;

    -- D201: vóór de werkuitgifte (lot zonder batches) of de vorming bestond het lot nog niet; zeg dat in gewone taal.
    IF v_lot IS NOT NULL AND EXISTS (SELECT 1 FROM lot_contract_snapshot c WHERE c.lot_id = v_lot AND p_begin < c.measurement_cutoff) THEN
        RAISE EXCEPTION 'Het begin ligt vóór het moment waarop dit lot is % (%)',
            CASE WHEN EXISTS (SELECT 1 FROM lot WHERE id = v_lot AND direct_product_id IS NOT NULL) THEN 'uitgegeven' ELSE 'gevormd' END,
            (SELECT to_char(c.measurement_cutoff, 'DD-MM-YYYY HH24:MI') FROM lot_contract_snapshot c WHERE c.lot_id = v_lot);
    END IF;

    -- Ook het eigenaarspad controleert de inhoudelijke MES-bevoegdheden.
    -- De oorspronkelijke operator is een historische verklaring, niet de actor.
    IF v_stap.is_lot_stap THEN
        SELECT array_agg(product_id) INTO v_products FROM batch WHERE id=ANY(v_ids);
    ELSIF v_batch IS NOT NULL THEN
        SELECT ARRAY[product_id] INTO v_products FROM batch WHERE id=v_batch;
    ELSE
        SELECT array_agg(s.product_id) INTO v_products FROM lot_scope_products(v_lot) s;
    END IF;
    IF coalesce(cardinality(v_products),0)=0 THEN
        RAISE EXCEPTION 'Geen product voor papieren nalevering';
    END IF;
    FOREACH v_product IN ARRAY v_products LOOP
        IF NOT authorization_permits(p_gebruiker,'execution.correct',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.start',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.record',NULL,v_product,NULL)
           OR NOT authorization_permits(p_gebruiker,'execution.complete',NULL,v_product,NULL)
           OR (v_stap.is_lot_stap AND NOT authorization_permits(p_gebruiker,'execution.lot.create',NULL,v_product,NULL)) THEN
            RAISE EXCEPTION 'Geen actuele MES-bevoegdheid voor papieren nalevering' USING ERRCODE='42501';
        END IF;
    END LOOP;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p_waarden,'[]'::jsonb)) w
        JOIN veld f ON f.processtap_id=v_stap.id AND f.code=w->>'veldcode'
        WHERE f.gemeten_door='kwaliteit') THEN
        RAISE EXCEPTION 'Kwaliteitsmetingen niet via papieren productienalevering';
    END IF;

    -- Starten met de tijd van het papier (zie apparaat_moment).
    PERFORM set_config('fabriek.moment', p_begin::text, true);
    IF v_stap.is_lot_stap THEN
        v_lot := maak_lot(p_nummer, v_ids, p_pc, p_operator, NULL, NULL, 'Nageleverd van papier: ' || v_reden);
        UPDATE lot SET aangemaakt_op = p_begin WHERE id = v_lot;
        SELECT id INTO v_reg FROM stapregistratie WHERE lot_id = v_lot AND processtap_id = v_stap.id;
    ELSE
        IF v_batch IS NOT NULL AND batch_has_control_recipe(v_batch) THEN
            PERFORM 1 FROM batch WHERE id=v_batch FOR UPDATE;
            PERFORM 1 FROM job_order WHERE batch_id=v_batch FOR UPDATE;
            PERFORM 1 FROM control_recipe WHERE batch_id=v_batch FOR UPDATE;
            paper_revision := control_recipe_current_revision(v_batch);
            IF control_recipe_repeats_step(paper_revision) THEN
                RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
            END IF;
            SELECT s.id,s.procedural_element_id,s.execution_level INTO paper_snapshot,paper_occurrence,paper_level
              FROM control_recipe_step s WHERE s.revision_id=paper_revision
               AND s.processtap_id=v_stap.id;
            IF paper_snapshot IS NULL OR paper_occurrence IS NULL OR paper_level='lot' THEN
                RAISE EXCEPTION 'Geen eenduidige batchtoepassing voor papieren nalevering' USING ERRCODE='23514';
            END IF;
            IF paper_level IS NULL THEN
                -- Historical bindings recorded no level. Keep their compatibility path.
                v_reg := start_stap(p_stapcode, v_batch, v_lot, p_pc, p_operator);
            ELSE
                paper_attempt := control_recipe_occurrence_start_selection(v_batch,paper_revision,paper_snapshot);
                v_reg := start_stap_registreer(v_stap.id,v_batch,NULL,p_pc,p_operator,NULL,paper_attempt,paper_snapshot,paper_occurrence);
            END IF;
        ELSE
            v_reg := start_stap(p_stapcode, v_batch, v_lot, p_pc, p_operator);
        END IF;
    END IF;
    UPDATE stapregistratie SET nageleverd_door = p_gebruiker, nageleverd_reden = v_reden, nageleverd_op = clock_timestamp()
     WHERE id = v_reg;

    -- Waarden, grondstoffen en afronden met het einde van het papier.
    PERFORM set_config('fabriek.moment', p_eind::text, true);
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_waarden, '[]'::jsonb)) LOOP
        SELECT id INTO v_veld FROM veld WHERE processtap_id = v_stap.id AND code = v_w ->> 'veldcode' AND actief;
        IF NOT FOUND THEN RAISE EXCEPTION 'Veld % hoort niet bij stap %', v_w ->> 'veldcode', p_stapcode; END IF;
        INSERT INTO waarde (stapregistratie_id, veld_id, setting, gemeten, ingevoerd_door)
        VALUES (v_reg, v_veld, (v_w ->> 'setting')::numeric, (v_w ->> 'gemeten')::numeric, p_operator);
    END LOOP;
    FOR v_w IN SELECT * FROM jsonb_array_elements(coalesce(p_grondstoffen, '[]'::jsonb)) LOOP
        SELECT id INTO v_gs FROM grondstof WHERE code = v_w ->> 'code';
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende grondstof %', v_w ->> 'code'; END IF;
        INSERT INTO grondstof_gebruik (stapregistratie_id, grondstof_id, partij, hoeveelheid, ingevoerd_door)
        VALUES (v_reg, v_gs, v_w ->> 'partij', (v_w ->> 'hoeveelheid')::numeric, p_operator);
    END LOOP;
    PERFORM rond_stap_af(v_reg, p_operator, p_pc);

    INSERT INTO config_log (tabel, record_id, actie, nieuw)
    VALUES ('nalevering', v_reg, 'INSERT', jsonb_build_object(
        'stap', p_stapcode, 'nummer', p_nummer, 'batches', p_batches, 'begin', p_begin, 'eind', p_eind, 'reden', v_reden,
        'operator', (SELECT naam FROM operator WHERE id = p_operator), 'pc', (SELECT naam FROM pc WHERE id = p_pc)));
    PERFORM set_config('fabriek.moment', coalesce(v_oud, ''), true);
    RETURN v_reg;
END $function$;

-- #193 (D201): het niveau van een stap en de lotnorm volgens het nu geldende recept van het product. Alleen voor de capaciteitsschatting (K9).
CREATE FUNCTION product_recipe_version(p_product uuid) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT r.recipe_version_id FROM recipe_release r JOIN master_recipe m ON m.id=r.master_recipe_id
     WHERE m.product_id=p_product AND r.recipe_version_id=recipe_effective_release(m.id,now(),now())
     ORDER BY r.effective_from DESC,r.released_at DESC LIMIT 1
$$;
REVOKE ALL ON FUNCTION product_recipe_version(uuid) FROM PUBLIC;
CREATE FUNCTION product_step_level(p_product uuid,p_step uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT min(b.execution_level) FROM recipe_step_binding b WHERE b.recipe_version_id=product_recipe_version(p_product) AND b.processtap_id=p_step),
                    (SELECT s.niveau FROM processtap s WHERE s.id=p_step))
$$;
REVOKE ALL ON FUNCTION product_step_level(uuid,uuid) FROM PUBLIC;
-- Hoeveel batches er in een lot gaan: de lotnorm uit het recept; 1 voor een recept dat rechtstreeks een lot maakt; zonder recept 4.
CREATE FUNCTION product_lot_batches(p_product uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN v.id IS NOT NULL AND recipe_is_direct_lot(v.id) THEN 1
                ELSE coalesce((SELECT l.nominal_batch_count FROM recipe_lot_rule l WHERE l.recipe_version_id=v.id),4) END
      FROM (SELECT product_recipe_version(p_product) AS id) v
$$;
REVOKE ALL ON FUNCTION product_lot_batches(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION fabriek.gewicht_per_item(p_product uuid, p_stap uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    SELECT p.batchgewicht_kg * CASE WHEN product_step_level(p.id, s.id) = 'lot' THEN product_lot_batches(p.id) ELSE 1 END
      FROM product p, processtap s WHERE p.id = p_product AND s.id = p_stap
$function$;

CREATE OR REPLACE FUNCTION fabriek.stap_belasting(p_stap uuid, p_dag date)
 RETURNS TABLE(product_id uuid, aantal integer, van_week integer, max_per_dag integer, reden text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    WITH items AS (
        SELECT coalesce(b.product_id, lot_product(sp.lot_id),
                        (SELECT vb.product_id FROM lot_voorstel_batch x JOIN batch vb ON vb.id = x.batch_id
                          WHERE x.voorstel_id = sp.voorstel_id ORDER BY vb.batchnummer LIMIT 1)) AS product_id,
               false AS van_week
          FROM stapplanning sp LEFT JOIN batch b ON b.id = sp.batch_id
         WHERE sp.processtap_id = p_stap AND sp.dag = p_dag
        UNION ALL
        SELECT b.product_id, true FROM batch b
         WHERE b.geplande_dag = p_dag AND b.status <> 'vervallen'
           AND batch_route_eerste(b.id) = p_stap
           AND NOT EXISTS (SELECT 1 FROM stapplanning sp WHERE sp.batch_id = b.id AND sp.processtap_id = p_stap))
    SELECT i.product_id, count(*)::int, count(*) FILTER (WHERE i.van_week)::int,
           capaciteit_stap_op(p_stap, i.product_id, p_dag),
           (SELECT a.reden FROM capaciteit_afwijking_voor(p_stap, i.product_id, p_dag) a)
      FROM items i GROUP BY i.product_id
$function$;

CREATE OR REPLACE FUNCTION fabriek.planning_resource_findings(p_job uuid, p_dispatch boolean)
 RETURNS text[]
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; ctx record; f text[]:='{}'; r record; s jsonb; at timestamptz;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN '{}'; END IF;
    ctx:=planning_release_context(j.recipe_release_id);
    at:=greatest(j.planned_start,clock_timestamp());
    IF EXISTS (SELECT 1 FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND NOT recipe_element_lot_only(q.procedural_element_id)
                AND q.required_count>(SELECT count(*) FROM job_order_equipment_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'equipment_missing');
    END IF;
    IF EXISTS (SELECT 1 FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND NOT recipe_element_lot_only(q.procedural_element_id)
                AND q.required_count>(SELECT count(*) FROM job_order_personnel_plan p WHERE p.job_order_id=j.id
                    AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL)) THEN
        f:=array_append(f,'personnel_missing');
    END IF;
    FOR r IN SELECT p.equipment_id,q.equipment_class_id,q.minimum_capacity,q.capacity_unit_id,q.capacity_property_definition_id
               FROM job_order_equipment_plan p JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id
              WHERE p.job_order_id=j.id AND p.removed_at IS NULL LOOP
        IF (SELECT status FROM equipment_status_history WHERE equipment_id=r.equipment_id ORDER BY revision DESC LIMIT 1)='blocked'
           AND NOT 'equipment_blocked'=ANY(f) THEN
            f:=array_append(f,'equipment_blocked');
        END IF;
        IF NOT EXISTS (SELECT 1 FROM equipment_status_history WHERE equipment_id=r.equipment_id) AND NOT 'equipment_status_unknown'=ANY(f) THEN
            f:=array_append(f,'equipment_status_unknown');
        END IF;
        IF r.minimum_capacity IS NOT NULL THEN
            IF r.capacity_property_definition_id IS NULL THEN
                s:=jsonb_build_object('status','unknown');
            ELSE
                s:=equipment_suitability(r.equipment_id,r.equipment_class_id,r.capacity_property_definition_id,
                    r.capacity_unit_id,'minimum',r.minimum_capacity,true);
            END IF;
            IF s->>'status'='unsuitable' AND NOT 'capacity_insufficient'=ANY(f) THEN f:=array_append(f,'capacity_insufficient');
            ELSIF s->>'status'='unknown' AND NOT 'capacity_unknown'=ANY(f) THEN f:=array_append(f,'capacity_unknown');
            END IF;
        END IF;
        -- Overlap: bij planning met al het open werk; bij vrijgave alleen met vrijgegeven of lopend werk.
        IF EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status IN ('dispatched','in_execution')) AND NOT 'equipment_conflict'=ANY(f) THEN
            f:=array_append(f,'equipment_conflict');
        ELSIF NOT p_dispatch AND EXISTS (SELECT 1 FROM job_order_equipment_plan p2 JOIN job_order j2 ON j2.id=p2.job_order_id
                    WHERE p2.equipment_id=r.equipment_id AND p2.removed_at IS NULL AND j2.id<>j.id
                      AND tstzrange(j2.planned_start,j2.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
                      AND j2.status='planned') AND NOT 'equipment_overlap'=ANY(f) THEN
            f:=array_append(f,'equipment_overlap');
        END IF;
    END LOOP;
    -- #157 (D201): een lotfase krijgt haar mensen pas op de vloer. Heeft niemand de kwalificatie, dan loopt het lot daar zeker vast.
    IF p_dispatch AND EXISTS (SELECT 1 FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
                AND recipe_element_lot_only(q.procedural_element_id)
                AND NOT EXISTS (SELECT 1 FROM personnel_qualification x JOIN gebruiker g ON g.id=x.user_id AND g.actief
                                 WHERE x.qualification_code=q.qualification_code AND planning_qualified(x.user_id,q.qualification_code,at))) THEN
        f:=array_append(f,'lot_qualification_unavailable');
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_personnel_plan p JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL AND p.user_id IS NOT NULL
                  AND NOT planning_qualified(p.user_id,q.qualification_code,at)) THEN
        f:=array_append(f,'qualification_missing');
    END IF;
    RETURN f;
END $function$;

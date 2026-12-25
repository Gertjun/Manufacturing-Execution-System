-- H2, bevindingen 13, 27/K2 en 40 (D186, 24 december 2026). D145: volledige CREATE OR REPLACE.
-- 1. De ploegleider haalt uitgegeven werk van een latere dag naar voren, binnen de lopende dienst (D160/K2).
-- 2. Meldingen op recht en product (D160/K6); de engineer hoort het als een recept is afgewezen.
SET search_path=fabriek,public;

-- ---------------------------------------------------------------------
-- 1. Naar voren halen: een apart, onveranderlijk besluit. Plan, uitgifte en Control Recipe veranderen niet (D122).
-- ---------------------------------------------------------------------
CREATE TABLE job_order_advance (
    id uuid PRIMARY KEY,
    job_order_id uuid NOT NULL REFERENCES job_order(id),
    dispatch_id uuid NOT NULL REFERENCES job_dispatch(id),
    planned_start timestamptz NOT NULL,
    shift_name text NOT NULL,
    advanced_by uuid NOT NULL REFERENCES gebruiker(id),
    advanced_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    valid_until timestamptz NOT NULL,
    reason text NOT NULL CHECK (reason ~ '[^[:space:]]' AND length(reason)<=2000),
    CHECK (isfinite(valid_until) AND valid_until>advanced_at)
);
CREATE INDEX job_order_advance_dispatch_idx ON job_order_advance(dispatch_id,valid_until);
COMMENT ON TABLE job_order_advance IS 'D186/K2: personal decision to make dispatched work of a later day startable within the current shift; the plan itself stays unchanged.';
CREATE FUNCTION job_order_advance_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN RAISE EXCEPTION 'Een besluit om werk naar voren te halen is onveranderlijk' USING ERRCODE='55000'; END $$;
CREATE TRIGGER job_order_advance_immutable BEFORE UPDATE OR DELETE ON job_order_advance FOR EACH ROW EXECUTE FUNCTION job_order_advance_immutable();
CREATE TRIGGER job_order_advance_audit AFTER INSERT ON job_order_advance FOR EACH ROW EXECUTE FUNCTION log_config();

-- Alleen ja/nee; geldt voor de actieve uitgifte tot het eind van de dienst waarin het besluit is genomen.
CREATE FUNCTION batch_advanced(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM job_order j JOIN job_order_advance a ON a.dispatch_id=(job_order_active_dispatch(j.id)).id
                    WHERE j.batch_id=p_batch AND j.status='dispatched' AND a.valid_until>now())
$$;

-- Actuele hercontrole op dit moment, niet op het geplande begin.
CREATE FUNCTION work_advance_findings(p_job uuid) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE; ctx record; b batch%ROWTYPE; f text[]:='{}'; now_ timestamptz:=clock_timestamp(); span tstzrange;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    d:=job_order_active_dispatch(p_job);
    IF j.status<>'dispatched' OR d.id IS NULL THEN RETURN ARRAY['not_dispatched']; END IF;
    SELECT * INTO b FROM batch WHERE id=j.batch_id;
    IF b.status<>'gepland' THEN RETURN ARRAY['already_started']; END IF;
    IF b.geplande_dag<=current_date THEN RETURN ARRAY['not_later']; END IF;
    IF d.valid_until IS NOT NULL AND d.valid_until<=now_ THEN f:=array_append(f,'dispatch_expired'); END IF;
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=d.recipe_release_id) THEN f:=array_append(f,'release_withdrawn'); END IF;
    ctx:=planning_release_context(d.recipe_release_id);
    IF recipe_effective_release(ctx.master_recipe_id,now_,now_) IS DISTINCT FROM ctx.recipe_version_id THEN f:=array_append(f,'recipe_not_effective'); END IF;
    IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN f:=array_append(f,'batch_held'); END IF;
    span:=tstzrange(now_,now_+(j.planned_end-j.planned_start),'[)');
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p JOIN job_order_equipment_plan p2 ON p2.equipment_id=p.equipment_id AND p2.removed_at IS NULL
                 JOIN job_order j2 ON j2.id=p2.job_order_id AND j2.id<>j.id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL
                  AND (j2.status='in_execution' OR (j2.status='dispatched' AND (tstzrange(j2.planned_start,j2.planned_end,'[)') && span OR batch_advanced(j2.batch_id))))) THEN
        f:=array_append(f,'equipment_conflict');
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_personnel_plan p JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
                WHERE p.job_order_id=j.id AND p.removed_at IS NULL AND p.user_id IS NOT NULL AND NOT planning_qualified(p.user_id,q.qualification_code,now_)) THEN
        f:=array_append(f,'qualification_missing');
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe WHERE job_order_id=j.id) THEN f:=f||control_recipe_start_findings(j.id); END IF;
    RETURN f;
END $$;

CREATE FUNCTION work_advance_confirmed(p_request uuid,p_job uuid,p_expected integer,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; prev job_order_advance%ROWTYPE; shift record; f text[]; nr text; result job_order_advance%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_request IS NULL THEN RAISE EXCEPTION 'Verzoek-ID vereist' USING ERRCODE='22023'; END IF;
    -- Zelfde slotvolgorde als de werkuitgifte: order, work request, batch, job order.
    SELECT w2.* INTO w FROM work_request w2 JOIN job_order j2 ON j2.work_request_id=w2.id WHERE j2.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=w.id FOR UPDATE;
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.release',planning_area_code(w.hierarchy_id),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Werk naar voren halen doet de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM job_order_advance WHERE id=p_request;
    IF FOUND THEN
        IF prev.advanced_by<>actor OR prev.job_order_id<>p_job THEN RAISE EXCEPTION 'Verzoek-ID hoort bij een ander besluit' USING ERRCODE='23505'; END IF;
        RETURN jsonb_build_object('status','replayed','valid_until',prev.valid_until,'shift_name',prev.shift_name);
    END IF;
    IF j.change_no IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'De batch is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Naar voren halen vereist een reden' USING ERRCODE='23514'; END IF;
    SELECT naam,eind_op INTO shift FROM ploeg_van(clock_timestamp());
    IF NOT FOUND THEN RAISE EXCEPTION 'Er loopt nu geen dienst; werk naar voren halen kan alleen binnen een dienst' USING ERRCODE='55000'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    f:=work_advance_findings(p_job);
    IF cardinality(f)>0 THEN RETURN jsonb_build_object('status','blocked','blockers',to_jsonb(f)); END IF;
    INSERT INTO job_order_advance(id,job_order_id,dispatch_id,planned_start,shift_name,advanced_by,valid_until,reason)
    VALUES (p_request,p_job,(job_order_active_dispatch(p_job)).id,j.planned_start,shift.naam,actor,shift.eind_op,btrim(p_reason)) RETURNING * INTO result;
    SELECT batchnummer INTO nr FROM batch WHERE id=j.batch_id;
    INSERT INTO melding(soort,ernst,tekst,batchnummer,product_id,voor_rollen,bron_id)
    VALUES ('vervroegd','info',format('%s naar voren gehaald door %s (gepland %s): %s',nr,(SELECT gebruikersnaam FROM gebruiker WHERE id=actor),
            to_char(j.planned_start AT TIME ZONE fabriekstijdzone(),'DD-MM HH24:MI'),btrim(p_reason)),nr,product,ARRAY['planner','productiemanager'],result.id);
    RETURN jsonb_build_object('status','advanced','valid_until',result.valid_until,'shift_name',result.shift_name,'batchnummer',nr);
END $$;

-- ---------------------------------------------------------------------
-- 2. Meldingen op recht en product
-- ---------------------------------------------------------------------
ALTER TABLE melding ADD COLUMN product_id uuid REFERENCES product(id);
COMMENT ON COLUMN melding.product_id IS 'D186/K6: product context; NULL means the notification needs an unrestricted permission.';
ALTER TABLE melding DROP CONSTRAINT melding_soort_check;
ALTER TABLE melding ADD CONSTRAINT melding_soort_check CHECK (soort IN ('buiten_grens','beoordeling','vrijgegeven','afgekeurd','lot_afgeweken','storing','herbewerking','keuring','conflict','vervroegd','recept_afgewezen'));

-- De bestaande schrijvers noemen een batch of lot; het product volgt daaruit.
CREATE FUNCTION notification_product() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.product_id IS NULL AND NEW.batchnummer IS NOT NULL THEN SELECT product_id INTO NEW.product_id FROM batch WHERE batchnummer=NEW.batchnummer; END IF;
    IF NEW.product_id IS NULL AND NEW.lotnummer IS NOT NULL THEN SELECT lot_product(id) INTO NEW.product_id FROM lot WHERE lotnummer=NEW.lotnummer; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER notification_product BEFORE INSERT ON melding FOR EACH ROW EXECUTE FUNCTION notification_product();
-- Eenmalig: alleen het nieuwe veld van bestaande meldingen vullen; tekst en ontvangers blijven gelijk.
ALTER TABLE melding DISABLE TRIGGER melding_vast;
UPDATE melding m SET product_id=b.product_id FROM batch b WHERE b.batchnummer=m.batchnummer AND m.product_id IS NULL;
UPDATE melding m SET product_id=lot_product(l.id) FROM lot l WHERE l.lotnummer=m.lotnummer AND m.product_id IS NULL;
ALTER TABLE melding ENABLE TRIGGER melding_vast;

-- Ontvangerscategorie -> de taak die erbij hoort, binnen het product. Alleen lezen (analyse) is geen taak.
CREATE FUNCTION notification_permits(p_user uuid,p_roles text[],p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT ('ploegleider'=ANY(p_roles) AND authorization_permits(p_user,'execution.correct',NULL,p_product,NULL))
 OR ('kwaliteit'=ANY(p_roles) AND authorization_permits(p_user,'inspection.decide',NULL,p_product,NULL))
 OR ('planner'=ANY(p_roles) AND authorization_permits(p_user,'planning.manage',NULL,p_product,NULL))
 OR ('productiemanager'=ANY(p_roles) AND authorization_permits(p_user,'operations.rework.order',NULL,p_product,NULL))
 OR ('process_engineer'=ANY(p_roles) AND authorization_permits(p_user,'recipe.draft.manage',NULL,p_product,NULL))
$$;
CREATE OR REPLACE FUNCTION notification_recipient(p_user uuid,p_roles text[])
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT notification_permits(p_user,p_roles,NULL)
$$;
-- Heeft deze persoon voor minstens één product een taak waarvoor meldingen bestaan?
CREATE FUNCTION notification_reader(p_user uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM (SELECT NULL::uuid AS id UNION ALL SELECT id FROM product) p
                 WHERE notification_permits(p_user,ARRAY['ploegleider','kwaliteit','planner','productiemanager','process_engineer'],p.id))
$$;
CREATE OR REPLACE FUNCTION notification_read_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 IF current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN RETURN NEW; END IF;
 actor:=execution_transaction_actor();
 IF NEW.gebruiker_id IS DISTINCT FROM actor OR NOT EXISTS (
    SELECT 1 FROM melding m WHERE m.id=NEW.melding_id
      AND m.aangemaakt_op>now()-interval '30 days' AND notification_permits(actor,m.voor_rollen,m.product_id)
 ) THEN RAISE EXCEPTION 'Geen persoonlijke MES-meldingsbevoegdheid' USING ERRCODE='42501'; END IF;
 NEW.gelezen_op:=clock_timestamp();
 RETURN NEW;
END $$;

-- Een afgewezen recept gaat terug naar concept: de engineer van dat product moet verder.
CREATE FUNCTION notify_recipe_rejection() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.decision<>'reject' THEN RETURN NULL; END IF;
    INSERT INTO melding(soort,ernst,tekst,product_id,voor_rollen,bron_id)
    SELECT 'recept_afgewezen','let_op',format('Recept %s revisie %s afgewezen door %s: %s',r.code,v.revision,(SELECT gebruikersnaam FROM gebruiker WHERE id=NEW.reviewer_id),NEW.reason),
           r.product_id,ARRAY['process_engineer'],v.id
      FROM recipe_review_round x JOIN master_recipe_version v ON v.id=x.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id WHERE x.id=NEW.round_id;
    RETURN NULL;
END $$;
CREATE TRIGGER notify_recipe_rejection AFTER INSERT ON recipe_review_decision FOR EACH ROW EXECUTE FUNCTION notify_recipe_rejection();

CREATE OR REPLACE FUNCTION planning_job_json(p_job uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('id',j.id,'code',j.code,'recipe_release_id',j.recipe_release_id,
        'recipe_code',m.code,'recipe_revision',v.revision,'planned_quantity',j.planned_quantity::text,
        'measurement_unit_id',j.measurement_unit_id,'unit',u.symbol,'planned_start',j.planned_start,'planned_end',j.planned_end,
        'sequence',j.sequence,'status',j.status,'change_no',j.change_no,'batch_id',j.batch_id,'batchnummer',b.batchnummer,
        'dispatch',(SELECT jsonb_build_object('dispatch_no',d.dispatch_no,'released_at',d.released_at,'released_by',d.released_by,
                     'released_by_name',g.gebruikersnaam,'rush',d.rush,'reason',d.reason,'valid_until',d.valid_until)
                    FROM job_dispatch d JOIN gebruiker g ON g.id=d.released_by
                   WHERE d.id=(job_order_active_dispatch(j.id)).id),
        -- D186: later gepland, uitgegeven en nog niet gestart: naar voren te halen; en het laatste besluit daarover.
        'can_advance',j.status='dispatched' AND b.status='gepland' AND b.geplande_dag>current_date,
        'advance',(SELECT jsonb_build_object('advanced_at',a.advanced_at,'advanced_by_name',ga.gebruikersnaam,'reason',a.reason,'valid_until',a.valid_until,'shift_name',a.shift_name)
                    FROM job_order_advance a JOIN gebruiker ga ON ga.id=a.advanced_by WHERE a.dispatch_id=(job_order_active_dispatch(j.id)).id
                   ORDER BY a.advanced_at DESC LIMIT 1))
      FROM job_order j JOIN recipe_release r ON r.id=j.recipe_release_id
      JOIN master_recipe m ON m.id=r.master_recipe_id JOIN master_recipe_version v ON v.id=r.recipe_version_id
      JOIN measurement_unit u ON u.id=j.measurement_unit_id LEFT JOIN batch b ON b.id=j.batch_id
     WHERE j.id=p_job
$$;

CREATE OR REPLACE FUNCTION fabriek.werkvoorraad(p_stapcode text)
 RETURNS TABLE(soort text, nummer text, sinds timestamp with time zone)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap    processtap%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RETURN; END IF;

    -- De vorige stap hangt af van de route van het product (D55).
    IF v_stap.is_lot_stap THEN
        -- Batches die alle batchstappen van hun route afrondden en in productie zijn.
        RETURN QUERY
        SELECT 'batch', b.batchnummer,
               (SELECT max(r.afgerond_op) FROM stapregistratie r WHERE r.batch_id = b.id)
          FROM batch b
         WHERE b.status = 'in_productie' AND batch_klaar_voor_lot(b.id) AND NOT batch_has_control_recipe(b.id)
         ORDER BY 3;
    ELSIF v_stap.niveau = 'batch' THEN
        -- Volgende stap volgens de route (met herbewerkingen meegerekend, sinds 0021), plus de batches
        -- met een herbewerking naar deze stap die nog niet gestart is.
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'batch'::text AS soort, b.batchnummer AS nummer,
                   coalesce((SELECT max(r.afgerond_op) FROM stapregistratie r
                              WHERE r.batch_id = b.id AND r.processtap_id = v.vorige),
                            CASE WHEN b.status = 'gepland' THEN greatest(b.aangemaakt_op, b.geplande_dag::timestamptz) ELSE b.aangemaakt_op END) AS sinds
              FROM batch b
              CROSS JOIN LATERAL (SELECT batch_route_vorige(b.id, v_stap.id) AS vorige) v
             WHERE b.status IN ('in_productie', 'gepland')
               AND (b.status = 'in_productie' OR (v.vorige IS NULL AND (b.geplande_dag <= current_date OR batch_advanced(b.id))))
               -- 0169 (D120/D122): een batch onder werkvrijgave staat pas klaar als hij geldig is vrijgegeven.
               AND (b.status <> 'gepland' OR work_release_startable(b.id))
               AND batch_in_route(b.id, v_stap.id)
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id = b.id AND h.status = 'open')
               AND NOT EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id = k.stapregistratie_id
                                WHERE r.batch_id = b.id AND k.status = 'open')   -- wacht op Kwaliteit (sinds 0022)
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.processtap_id = v_stap.id AND r.status = 'open')
               AND NOT batch_stap_gedaan(b.id, v_stap.id)
               AND (v.vorige IS NULL OR batch_stap_gedaan(b.id, v.vorige))
            UNION ALL
            SELECT 'batch', b.batchnummer, h.aangemaakt_op
              FROM herbewerking h JOIN batch b ON b.id = h.batch_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND b.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id = b.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    ELSE
        -- Lotstap na de lot-stap: vorige stap (laatste poging) afgerond en
        -- deze stap sindsdien nog niet gestart.
        -- Plus lots met een herbewerking naar deze stap die nog niet gestart is (sinds 0021).
        RETURN QUERY
        SELECT x.soort, x.nummer, x.sinds FROM (
            SELECT 'lot'::text AS soort, l.lotnummer AS nummer, vr.afgerond_op AS sinds
              FROM lot l
              CROSS JOIN LATERAL (SELECT lot_execution_previous(l.id, v_stap.id) AS vorige) v
              JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v.vorige
                             ORDER BY r.poging DESC LIMIT 1) vr ON vr.status = 'afgerond'
                     AND NOT EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = vr.id AND k.status <> 'vrijgegeven')
              LEFT JOIN LATERAL (SELECT r.* FROM stapregistratie r WHERE r.lot_id = l.id AND r.processtap_id = v_stap.id
                                  ORDER BY r.poging DESC LIMIT 1) dr ON true
             WHERE l.status = 'in_productie'
               AND NOT EXISTS (SELECT 1 FROM lot_contract_progress(l.id))
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND (dr.id IS NULL OR dr.gestart_op < vr.afgerond_op)
            UNION ALL
            -- D151: lot met lotcontract: de eerstvolgende openstaande toepassing.
            SELECT 'lot', l.lotnummer, coalesce((SELECT max(p.completed_at) FROM lot_contract_progress(l.id) p WHERE p.position<n.position), l.aangemaakt_op)
              FROM lot l
              CROSS JOIN LATERAL (SELECT p.* FROM lot_contract_progress(l.id) p WHERE p.state<>'done' ORDER BY p.position LIMIT 1) n
             WHERE l.status = 'in_productie' AND n.state = 'todo' AND n.step_id = v_stap.id
               AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id = l.id AND h.status = 'open')
               AND NOT EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                                WHERE k.status = 'open' AND x.lot_id = l.id)
            UNION ALL
            SELECT 'lot', l.lotnummer, h.aangemaakt_op
              FROM herbewerking h JOIN lot l ON l.id = h.lot_id
             WHERE h.status = 'open' AND h.processtap_id = v_stap.id AND l.status IN ('in_productie', 'gereed')
               AND NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.lot_id = l.id AND r.status = 'open')
        ) x
         ORDER BY 3;
    END IF;
END $function$;

CREATE OR REPLACE FUNCTION production_execution_package() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid; lots_ jsonb; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Stappen waarin de batch nu klaarstaat (werkvoorraad), zodat de pc na herladen zonder verbinding weet wat kan starten.
    SELECT jsonb_object_agg(x.nummer,x.codes) INTO ready FROM (
        SELECT w.nummer,jsonb_agg(ps.code ORDER BY ps.volgorde) AS codes
          FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) w
         WHERE ps.actief AND ps.niveau='batch' AND w.soort='batch'
           -- D186: naar voren gehaald werk start alleen met verbinding.
           AND NOT EXISTS (SELECT 1 FROM batch ab WHERE ab.batchnummer=w.nummer AND ab.status='gepland' AND ab.geplande_dag>current_date)
         GROUP BY w.nummer) x;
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
               AND EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=b.id) THEN batch_rework(b.id) IS NOT NULL OR batch_held_after_completion(b.id)
              ELSE false END AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $$;

REVOKE ALL ON TABLE job_order_advance FROM PUBLIC;
REVOKE ALL ON FUNCTION job_order_advance_immutable(),batch_advanced(uuid),work_advance_findings(uuid),work_advance_confirmed(uuid,uuid,integer,text,text),
    notification_product(),notification_permits(uuid,text[],uuid),notification_reader(uuid),notify_recipe_rejection() FROM PUBLIC;

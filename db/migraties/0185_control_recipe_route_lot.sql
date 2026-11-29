-- Migratie 0185: route volgens de Control Recipe en lotvorming uit een work request (#104/#105, D130).
-- Uitwerking: docs/mes/CONTROL-RECIPE-EXECUTION.md §21.
--   L1: een batch met Control Recipe volgt de gekoppelde stappen van zijn geldende revisie in
--       procedurevolgorde (vast bij de vrijgave); een latere wijziging van de productroute raakt hem
--       niet. Facultatieve receptfasen mogen, maar houden de volgende stap niet tegen. Batches zonder
--       Control Recipe volgen de productroute zoals voorheen.
--   L2: lot = work request. Alleen in de lotstap, met verbinding: alle voltooide batches van het work
--       request, geen lopende job order meer; afwijking van de norm met reden en, als het recept
--       goedkeuring eist, door de ploegleider (execution.correct) met wachtwoord. Lot-Control Recipe
--       (samenstelling, norm, werkelijk aantal, revisies, lotroute) onveranderlijk.
--   L3: lotstappen volgen de productroute; de lot-Control Recipe legt vast welke golden.
-- Bestaande functies worden op precies benoemde plekken aangepast (controle op de oude tekst).
SET search_path = fabriek, public;

-- L1: route van een batch. Control Recipe: gekoppelde stappen van de geldende revisie, volgorde van de
-- procedureboom (positie per niveau). Zonder Control Recipe, of een Control Recipe zonder gekoppelde stap
-- (recept vrijgegeven vóór de koppelplicht van 0174): de productroute (alles verplicht).
-- SECURITY DEFINER: de werkvoorraad draait als de app; alleen deze leesfunctie ziet de Control Recipe-stappen.
CREATE FUNCTION batch_route(p_batch uuid) RETURNS TABLE(processtap_id uuid, plek integer, required boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    WITH RECURSIVE rev AS (
        SELECT v.id, v.recipe_version_id FROM control_recipe_revision v WHERE v.id=control_recipe_current_revision(p_batch)),
    tree AS (
        SELECT e.id,ARRAY[e.position] AS pad FROM recipe_procedural_element e JOIN rev ON e.recipe_version_id=rev.recipe_version_id
         WHERE e.parent_id IS NULL
        UNION ALL
        SELECT c.id,t.pad||c.position FROM tree t JOIN recipe_procedural_element c ON c.parent_id=t.id),
    cr AS (
        SELECT s.processtap_id,min(t.pad) AS pad,bool_or(s.required) AS required
          FROM control_recipe_step s JOIN rev ON s.revision_id=rev.id JOIN tree t ON t.id=s.procedural_element_id
         WHERE s.processtap_id IS NOT NULL GROUP BY s.processtap_id)
    SELECT cr.processtap_id,(row_number() OVER (ORDER BY cr.pad))::integer,cr.required FROM cr
    UNION ALL
    SELECT r.processtap_id,r.plek,true FROM batch b CROSS JOIN LATERAL route(b.product_id) r
     WHERE b.id=p_batch AND NOT EXISTS (SELECT 1 FROM cr)
$$;

-- Uitvoering volgens de Control Recipe: er is een Control Recipe met minstens één gekoppelde stap.
CREATE FUNCTION batch_has_control_recipe(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.revision_id=control_recipe_current_revision(p_batch) AND s.processtap_id IS NOT NULL)
$$;

CREATE FUNCTION batch_in_route(p_batch uuid,p_stap uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM batch_route(p_batch) r WHERE r.processtap_id=p_stap)
$$;

-- Vorige verplichte batchstap in de route van de batch (NULL bij de eerste).
CREATE FUNCTION batch_route_vorige(p_batch uuid,p_stap uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    WITH r AS (SELECT x.processtap_id,x.plek,x.required FROM batch_route(p_batch) x JOIN processtap s ON s.id=x.processtap_id AND s.niveau='batch')
    SELECT v.processtap_id FROM r v JOIN r deze ON deze.processtap_id=p_stap
     WHERE v.plek<deze.plek AND v.required ORDER BY v.plek DESC LIMIT 1
$$;

CREATE FUNCTION batch_route_eerste(p_batch uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT x.processtap_id FROM batch_route(p_batch) x JOIN processtap s ON s.id=x.processtap_id AND s.niveau='batch'
     ORDER BY x.plek LIMIT 1
$$;

-- Klaar voor een lot: alle verplichte batchstappen van de eigen route gedaan, geen open herbewerking.
CREATE OR REPLACE FUNCTION batch_klaar_voor_lot(p_batch uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT NOT EXISTS (
        SELECT 1 FROM batch_route(p_batch) r JOIN processtap s ON s.id = r.processtap_id AND s.niveau = 'batch'
         WHERE r.required AND NOT batch_stap_gedaan(p_batch, s.id))
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id = p_batch AND h.status = 'open')
$$;

-- Gerichte aanpassing van bestaande functies: alleen de batchroute verandert; de oude tekst moet precies voorkomen.
DO $$
DECLARE r record; def text; nieuw text;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        ('controleer_stapregistratie()','IF NOT in_route(v_product, v_stap.id) THEN',
            'IF NOT (CASE WHEN NEW.batch_id IS NOT NULL THEN batch_in_route(NEW.batch_id, v_stap.id) ELSE in_route(v_product, v_stap.id) END) THEN'),
        ('controleer_stapregistratie()','v_vorige_id := route_vorige(v_product, v_stap.id);',
            'v_vorige_id := CASE WHEN NEW.batch_id IS NOT NULL THEN batch_route_vorige(NEW.batch_id, v_stap.id) ELSE route_vorige(v_product, v_stap.id) END;'),
        ('werkvoorraad(text)','CROSS JOIN LATERAL (SELECT route_vorige(b.product_id, v_stap.id) AS vorige) v',
            'CROSS JOIN LATERAL (SELECT batch_route_vorige(b.id, v_stap.id) AS vorige) v'),
        ('werkvoorraad(text)','AND in_route(b.product_id, v_stap.id)','AND batch_in_route(b.id, v_stap.id)'),
        -- Batches met Control Recipe vormen een lot via hun work request (L2), niet in de PoC-lijst van de lotstap.
        ('werkvoorraad(text)','WHERE b.status = ''in_productie'' AND batch_klaar_voor_lot(b.id)',
            'WHERE b.status = ''in_productie'' AND batch_klaar_voor_lot(b.id) AND NOT batch_has_control_recipe(b.id)'),
        ('batch_stap_gedaan(uuid,uuid)','CROSS JOIN LATERAL route(b.product_id) r WHERE b.id = p_batch',
            'CROSS JOIN LATERAL batch_route(b.id) r WHERE b.id = p_batch'),
        ('start_geplande_batch()','v_eerste := route_eerste((SELECT product_id FROM batch WHERE id = NEW.batch_id), ''batch'');',
            'v_eerste := batch_route_eerste(NEW.batch_id);'),
        ('maak_herbewerking(text,text,text,uuid,uuid)','IF v_stap.niveau <> ''batch'' OR NOT in_route(v_batch.product_id, v_stap.id) THEN',
            'IF v_stap.niveau <> ''batch'' OR NOT batch_in_route(v_batch.id, v_stap.id) THEN'),
        ('maak_lot(text,uuid[],uuid,uuid,uuid,uuid,text)','    IF cardinality(p_batches) <> 4 OR (SELECT count(DISTINCT b) FROM unnest(p_batches) b) <> 4 THEN',
            '    IF EXISTS (SELECT 1 FROM unnest(p_batches) x WHERE batch_has_control_recipe(x)) THEN
        RAISE EXCEPTION ''Batches met Control Recipe vormen een lot via hun work request (D130)'' USING ERRCODE=''55000'';
    END IF;
    IF cardinality(p_batches) <> 4 OR (SELECT count(DISTINCT b) FROM unnest(p_batches) b) <> 4 THEN'),
        ('maak_lot(text,uuid[],uuid,uuid,uuid,uuid,text)','CROSS JOIN LATERAL route(b.product_id) rt','CROSS JOIN LATERAL batch_route(b.id) rt')
    ) x(fn,oud,nw) LOOP
        def:=pg_get_functiondef(('fabriek.'||r.fn)::regprocedure);
        nieuw:=replace(def,r.oud,r.nw);
        IF nieuw=def THEN RAISE EXCEPTION '0185: tekst niet gevonden in %: %', r.fn, r.oud; END IF;
        EXECUTE nieuw;
    END LOOP;
END $$;

-- L2: lot-Control Recipe per work request.
CREATE TABLE lot_control_recipe (
    lot_id uuid PRIMARY KEY REFERENCES lot(id),
    work_request_id uuid NOT NULL UNIQUE REFERENCES work_request(id),
    nominal_batch_count integer NOT NULL CHECK (nominal_batch_count BETWEEN 1 AND 50),
    actual_batch_count integer NOT NULL CHECK (actual_batch_count BETWEEN 1 AND 50),
    deviation_reason text CHECK (deviation_reason IS NULL OR char_length(btrim(deviation_reason)) BETWEEN 3 AND 2000),
    approval_required boolean NOT NULL,
    approved_by uuid REFERENCES gebruiker(id),
    composition jsonb NOT NULL CHECK (jsonb_typeof(composition)='array' AND jsonb_array_length(composition)>0),
    lot_route jsonb NOT NULL CHECK (jsonb_typeof(lot_route)='array'),
    formed_by uuid NOT NULL REFERENCES gebruiker(id),
    formed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK ((actual_batch_count = nominal_batch_count) = (deviation_reason IS NULL)),
    CHECK (approved_by IS NULL OR (approval_required AND deviation_reason IS NOT NULL))
);
COMMENT ON TABLE lot_control_recipe IS 'Lot-Control Recipe: samenstelling uit het work request, norm, werkelijk aantal, afwijking en goedkeuring, lotroute (D130).';
CREATE TRIGGER lot_control_recipe_immutable BEFORE UPDATE OR DELETE ON lot_control_recipe
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

-- Lotvorming alleen via de functie hieronder.
DO $$
DECLARE def text; nieuw text;
BEGIN
    def:=pg_get_functiondef('fabriek.work_request_guard()'::regprocedure);
    nieuw:=replace(def,'IF NEW.status = ''lot_formed'' THEN
        RAISE EXCEPTION ''Lotvorming volgt met de uitvoering (fase 6)'' USING ERRCODE=''0A000'';','IF NEW.status = ''lot_formed'' AND coalesce(current_setting(''fabriek.work_request_lot'',true),'''') <> ''on'' THEN
        RAISE EXCEPTION ''Een lot uit een work request ontstaat alleen in de lotstap'' USING ERRCODE=''55000'';');
    IF nieuw=def THEN RAISE EXCEPTION '0185: tekst niet gevonden in work_request_guard'; END IF;
    EXECUTE nieuw;
END $$;

-- Overzicht voor de lotstap: work requests met batches met Control Recipe, met wat er nog ontbreekt.
CREATE FUNCTION work_request_lot_preview(p_wr uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('work_request_id',w.id,'code',w.code,'product',(SELECT p.code FROM product p WHERE p.id=o.product_id),
        'nominal_batch_count',w.nominal_batch_count,'status',w.status,
        'approval_required',coalesce((SELECT lr.deviation_approval_required FROM recipe_release rr JOIN recipe_lot_rule lr ON lr.recipe_version_id=rr.recipe_version_id
                                       WHERE rr.id=w.norm_recipe_release_id),false),
        'batches',coalesce((SELECT jsonb_agg(jsonb_build_object('batchnummer',b.batchnummer,'job_order_code',j.code,'job_status',j.status,
                    'batch_status',b.status,'ready',j.status='completed' AND b.status='in_productie' AND batch_klaar_voor_lot(b.id)) ORDER BY j.sequence)
              FROM job_order j LEFT JOIN batch b ON b.id=j.batch_id WHERE j.work_request_id=w.id AND j.status<>'cancelled'),'[]'::jsonb),
        'blockers',to_jsonb(array_remove(ARRAY[
            CASE WHEN w.status<>'planned' THEN 'not_open' END,
            CASE WHEN EXISTS (SELECT 1 FROM job_order j WHERE j.work_request_id=w.id AND j.status IN ('planned','dispatched','in_execution')) THEN 'job_orders_open' END,
            CASE WHEN NOT EXISTS (SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id WHERE j.work_request_id=w.id AND j.status='completed'
                                   AND b.status='in_productie' AND batch_klaar_voor_lot(b.id)) THEN 'no_completed_batch' END,
            CASE WHEN EXISTS (SELECT 1 FROM job_order j JOIN batch b ON b.id=j.batch_id WHERE j.work_request_id=w.id AND j.status='completed'
                               AND NOT (b.status='in_productie' AND batch_klaar_voor_lot(b.id)) AND b.status<>'afgekeurd') THEN 'batch_not_ready' END
        ],NULL)))
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id WHERE w.id=p_wr
$$;

CREATE FUNCTION work_request_lot_candidates() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(work_request_lot_preview(w.id) ORDER BY w.code)
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id
     WHERE w.status='planned'
       AND EXISTS (SELECT 1 FROM job_order j JOIN control_recipe c ON c.job_order_id=j.id WHERE j.work_request_id=w.id AND j.status='completed')
       AND authorization_permits(actor,'execution.lot.create',planning_area_code(w.hierarchy_id),o.product_id,NULL)),'[]'::jsonb);
END $$;

CREATE FUNCTION work_request_form_lot(p_lot uuid,p_wr uuid,p_lotnummer text,p_reason text,p_password text,
    p_pc uuid,p_operator uuid,p_registratie uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid; w work_request%ROWTYPE; o production_order%ROWTYPE; pv jsonb; ids uuid[]; n integer; reason text:=nullif(btrim(p_reason),'');
    approval boolean; approver uuid; auth text; lotstap processtap%ROWTYPE; wn integer; vers uuid[];
BEGIN
    actor:=execution_transaction_actor();
    IF p_lot IS NULL OR p_wr IS NULL OR p_lotnummer IS NULL OR p_registratie IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, work request, lotnummer en registratie vereist' USING ERRCODE='22023';
    END IF;
    -- Herhaling (zelfde lot-ID): de vastgelegde uitkomst, zonder nieuwe gegevens.
    IF EXISTS (SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=p_lot) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_control_recipe x JOIN lot l ON l.id=x.lot_id WHERE x.lot_id=p_lot AND x.work_request_id=p_wr AND l.lotnummer=p_lotnummer) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander lot' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','lot_id',p_lot);
    END IF;
    SELECT * INTO w FROM work_request WHERE id=p_wr FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM job_order WHERE work_request_id=w.id ORDER BY id FOR UPDATE;
    pv:=work_request_lot_preview(w.id);
    IF jsonb_array_length(pv->'blockers')>0 THEN
        RAISE EXCEPTION 'Lot kan nog niet worden gevormd: %', CASE pv->'blockers'->>0
            WHEN 'not_open' THEN 'het work request is al gevormd of geannuleerd'
            WHEN 'job_orders_open' THEN 'er lopen nog job orders; voltooi of annuleer ze eerst'
            WHEN 'no_completed_batch' THEN 'er is geen voltooide batch'
            ELSE 'een voltooide batch is nog niet klaar voor een lot' END USING ERRCODE='55000';
    END IF;
    SELECT array_agg(b.id ORDER BY j.sequence),array_agg(DISTINCT r.recipe_version_id) INTO ids,vers
      FROM job_order j JOIN batch b ON b.id=j.batch_id JOIN control_recipe c ON c.batch_id=b.id
      JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id)
     WHERE j.work_request_id=w.id AND j.status='completed' AND b.status='in_productie';
    PERFORM 1 FROM batch WHERE id=ANY(ids) ORDER BY id FOR UPDATE;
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
        (SELECT jsonb_agg(jsonb_build_object('batchnummer',b.batchnummer,'job_order_code',j.code,'control_recipe_code',c.code,
                'revision',r.revision,'master_recipe_version_id',r.recipe_version_id) ORDER BY j.sequence)
           FROM job_order j JOIN batch b ON b.id=j.batch_id JOIN control_recipe c ON c.batch_id=b.id
           JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id) WHERE b.id=ANY(ids)),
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
END $$;

CREATE FUNCTION lot_control_recipe_read(p_lotnummer text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT jsonb_build_object('work_request_code',w.code,'nominal_batch_count',x.nominal_batch_count,'actual_batch_count',x.actual_batch_count,
        'deviation_reason',x.deviation_reason,'approval_required',x.approval_required,'approved_by',(SELECT gebruikersnaam FROM gebruiker WHERE id=x.approved_by),
        'composition',x.composition,'lot_route',x.lot_route,'formed_by',(SELECT gebruikersnaam FROM gebruiker WHERE id=x.formed_by),'formed_at',x.formed_at)
      FROM lot l JOIN lot_control_recipe x ON x.lot_id=l.id JOIN work_request w ON w.id=x.work_request_id
     WHERE l.lotnummer=p_lotnummer AND authorization_read_lot(execution_transaction_actor(),l.id)
$$;

REVOKE ALL ON lot_control_recipe FROM PUBLIC;
REVOKE ALL ON FUNCTION batch_route(uuid),batch_has_control_recipe(uuid),batch_in_route(uuid,uuid),batch_route_vorige(uuid,uuid),batch_route_eerste(uuid),
    work_request_lot_preview(uuid),work_request_lot_candidates(),work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid),
    lot_control_recipe_read(text) FROM PUBLIC;

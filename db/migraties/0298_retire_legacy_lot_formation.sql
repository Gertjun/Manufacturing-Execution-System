-- D191 (bevinding 79, rondt D130/L4, D150-B en D158 af): de oude lotvorming zonder recept en de lotvoorstellen zijn weg.
-- Bestaande lots, batches, voorstellen en hun historie blijven staan. Een lot ontstaat alleen nog uit een lot in de planning (D188).
-- maak_lot en bewaar_lot_voorstel blijven bestaan voor de eigenaar van het schema: alleen om historische situaties in tests na te bouwen.
SET search_path=fabriek,public;

DELETE FROM stapplanning p USING lot_voorstel v WHERE v.id=p.voorstel_id AND v.status='open';
UPDATE lot_voorstel SET status='vervallen',afgesloten_op=now() WHERE status='open';

CREATE FUNCTION legacy_lot_formation_retired() RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Zo een lot samenstellen kan niet meer: de planner of de ploegleider deelt batches in een lot in, daarna vorm je het lot in de lotstap' USING ERRCODE='55000';
END $$;

CREATE OR REPLACE FUNCTION execution_create_lot(p_number text,p_batches uuid[],p_pc uuid,p_operator uuid,
 p_lot_id uuid,p_registration_id uuid,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM execution_transaction_actor();
 PERFORM legacy_lot_formation_retired();
 RETURN NULL;
END $$;

DROP FUNCTION planning_save_legacy_proposal(uuid,uuid[],text);
DROP FUNCTION planning_cancel_legacy_proposal(int);

CREATE OR REPLACE FUNCTION execution_paper_entry(p_stapcode text,p_nummer text,p_batches text[],p_pc uuid,p_operator uuid,
 p_begin timestamptz,p_eind timestamptz,p_reden text,p_waarden jsonb,p_grondstoffen jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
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
 IF v_stap.niveau='batch' THEN
   SELECT * INTO v_batch FROM batch WHERE batchnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
   v_products:=ARRAY[v_batch.product_id];
 ELSE
   SELECT id INTO v_lot FROM lot WHERE lotnummer=p_nummer FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend lot'; END IF;
   PERFORM 1 FROM batch WHERE lot_id=v_lot ORDER BY id FOR SHARE;
   SELECT array_agg(product_id) INTO v_products FROM batch WHERE lot_id=v_lot;
   IF coalesce(cardinality(v_products),0)=0 THEN RAISE EXCEPTION 'Lot zonder batchleden'; END IF;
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
END $$;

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
        -- D191: in de lotstap wacht geen losse batch meer; lots uit de planning komen uit work_request_lot_candidates.
        RETURN;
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

REVOKE ALL ON FUNCTION legacy_lot_formation_retired() FROM PUBLIC;

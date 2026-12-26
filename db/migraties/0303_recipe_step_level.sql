-- K7-A/D161 (D200): het vrijgegeven recept bepaalt per receptfase of een stap per batch of per lot loopt, ook in een recept met batches.
-- De instelling bij de stap in Beheer is alleen nog het voorstel bij het koppelen. Batches zonder Control Recipe en lots zonder lotcontract
-- volgen die instelling zoals voorheen. Bestaande recepten, batches en lots veranderen niet: hun vastgelegde niveau is gelijk aan die instelling.
SET search_path=fabriek,public;

-- De stappen die een batch zelf doorloopt. Met Control Recipe: het vastgelegde niveau van de receptfase; anders de instelling van de stap.
-- Zelfde plek en volgorde als batch_route. SECURITY DEFINER om dezelfde reden: alleen deze leesfunctie ziet de Control Recipe-stappen.
CREATE FUNCTION batch_execution_route(p_batch uuid) RETURNS TABLE(processtap_id uuid, plek integer, required boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT r.processtap_id,r.plek,r.required FROM batch_route(p_batch) r JOIN processtap d ON d.id=r.processtap_id
     WHERE coalesce((SELECT min(s.execution_level) FROM control_recipe_step s
                      WHERE s.revision_id=control_recipe_current_revision(p_batch) AND s.processtap_id=r.processtap_id),d.niveau)='batch'
$$;
REVOKE ALL ON FUNCTION batch_execution_route(uuid) FROM PUBLIC;
COMMENT ON FUNCTION batch_execution_route(uuid) IS 'D200: steps executed per batch; the recipe phase decides the level, the step default applies only without a Control Recipe.';

-- Volgorde van de receptfasen volgens de procedureboom.
CREATE FUNCTION recipe_phase_order(p_version uuid) RETURNS TABLE(phase_id uuid,phase_no integer)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE tree AS (
        SELECT id,kind,ARRAY[position] AS positions FROM recipe_procedural_element WHERE recipe_version_id=p_version AND parent_id IS NULL
        UNION ALL
        SELECT e.id,e.kind,t.positions||e.position FROM recipe_procedural_element e JOIN tree t ON t.id=e.parent_id WHERE e.recipe_version_id=p_version)
    SELECT id,(row_number() OVER (ORDER BY positions))::integer FROM tree WHERE kind='phase'
$$;
REVOKE ALL ON FUNCTION recipe_phase_order(uuid) FROM PUBLIC;

-- Eerste en laatste stap van batches waarvan het recept van de instelling in Beheer afwijkt; voor de doorlooptijden en aantallen per week.
CREATE FUNCTION batch_own_route_bounds() RETURNS TABLE(batch_id uuid,first_step uuid,last_step uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT c.batch_id,(array_agg(r.processtap_id ORDER BY r.plek))[1],(array_agg(r.processtap_id ORDER BY r.plek DESC))[1]
      FROM (SELECT DISTINCT x.batch_id FROM control_recipe x JOIN control_recipe_revision v ON v.control_recipe_id=x.id
              JOIN control_recipe_step s ON s.revision_id=v.id JOIN processtap d ON d.id=s.processtap_id WHERE s.execution_level<>d.niveau) c
     CROSS JOIN LATERAL batch_execution_route(c.batch_id) r GROUP BY c.batch_id
$$;
REVOKE ALL ON FUNCTION batch_own_route_bounds() FROM PUBLIC;

CREATE OR REPLACE FUNCTION fabriek.batch_route_vorige(p_batch uuid, p_stap uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    WITH r AS (SELECT x.processtap_id,x.plek,x.required FROM batch_execution_route(p_batch) x)
    SELECT v.processtap_id FROM r v JOIN r deze ON deze.processtap_id=p_stap
     WHERE v.plek<deze.plek AND v.required ORDER BY v.plek DESC LIMIT 1
$function$;

CREATE OR REPLACE FUNCTION fabriek.batch_route_eerste(p_batch uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    SELECT x.processtap_id FROM batch_execution_route(p_batch) x
     ORDER BY x.plek LIMIT 1
$function$;

CREATE OR REPLACE FUNCTION fabriek.batch_klaar_voor_lot(p_batch uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    SELECT NOT control_recipe_repeats_step(control_recipe_current_revision(p_batch))
       AND NOT EXISTS (
        SELECT 1 FROM batch_execution_route(p_batch) r
         WHERE r.required AND NOT batch_stap_gedaan(p_batch,r.processtap_id))
       AND NOT EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=p_batch AND h.status='open')
       -- 07 (D177): vastgehouden bij een herbewerking na voltooiing gaat niet in een lot vóór het vrijgeven.
       AND NOT batch_held_after_completion(p_batch)
$function$;

CREATE OR REPLACE FUNCTION fabriek.batch_rework(p_batch uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
    SELECT jsonb_build_object('processtap_code',s.code,'processtap_name',s.naam,'reason',h.reden,'ordered_at',h.aangemaakt_op,
        'status',CASE WHEN h.status='open' THEN 'open'
            WHEN NOT EXISTS (SELECT 1 FROM stapregistratie r WHERE r.batch_id=p_batch AND r.status='open')
             AND EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id WHERE r.batch_id=p_batch AND k.status='open') THEN 'quality'
            ELSE 'running' END)
      FROM (SELECT * FROM herbewerking WHERE batch_id=p_batch AND status IN ('open','gestart') ORDER BY (status='open') DESC,aangemaakt_op DESC,id LIMIT 1) h
      JOIN processtap s ON s.id=h.processtap_id JOIN batch b ON b.id=p_batch
     WHERE b.status IN ('in_productie','in_beoordeling')
       AND (h.status='open' OR EXISTS (SELECT 1 FROM batch_execution_route(p_batch) x
                                        WHERE x.required AND NOT batch_stap_gedaan(p_batch,x.processtap_id)))
$function$;

CREATE OR REPLACE FUNCTION fabriek.planning_vorige_stap(p_stap_id uuid, p_batch_id uuid, p_lot_id uuid, p_dag date)
 RETURNS TABLE(stand text, vorige text, dag date, nr integer)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap    processtap%ROWTYPE;
    v_vorige  processtap%ROWTYPE;
    v_status  text;
    v_vandaag date := (now() AT TIME ZONE fabriekstijdzone())::date;
    v_product uuid;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = p_stap_id;
    v_product := coalesce((SELECT product_id FROM batch WHERE id = p_batch_id), lot_product(p_lot_id));
    IF NOT in_route(v_product, p_stap_id) THEN
        RETURN QUERY SELECT 'niet_in_route'::text, (SELECT code FROM product WHERE id = v_product), NULL::date, NULL::int; RETURN;
    END IF;
    SELECT * INTO v_vorige FROM processtap WHERE id = CASE WHEN p_lot_id IS NOT NULL THEN lot_execution_previous(p_lot_id, p_stap_id)
        WHEN p_batch_id IS NOT NULL THEN batch_route_vorige(p_batch_id, p_stap_id) ELSE route_vorige(v_product, p_stap_id) END;
    IF NOT FOUND THEN
        RETURN QUERY SELECT 'eerste'::text, NULL::text, NULL::date, NULL::int; RETURN;
    END IF;
    -- Een lot bestaat pas na de lotstap: die is dan altijd gedaan.
    IF v_vorige.is_lot_stap THEN
        RETURN QUERY SELECT 'klaar'::text, v_vorige.code, NULL::date, NULL::int; RETURN;
    END IF;
    SELECT r.status INTO v_status FROM stapregistratie r
     WHERE r.processtap_id = v_vorige.id
       AND (r.batch_id = p_batch_id OR r.lot_id = p_lot_id)
       AND r.status <> 'afgebroken'
     ORDER BY r.poging DESC LIMIT 1;
    IF v_status = 'afgerond' THEN
        RETURN QUERY SELECT 'klaar'::text, v_vorige.code, NULL::date, NULL::int; RETURN;
    ELSIF v_status = 'open' THEN
        RETURN QUERY SELECT 'bezig'::text, v_vorige.code, NULL::date, NULL::int; RETURN;
    END IF;
    RETURN QUERY
    WITH plan AS (
        SELECT sp.dag, sp.volgorde FROM stapplanning sp
         WHERE sp.processtap_id = v_vorige.id
           AND (sp.batch_id = p_batch_id OR sp.lot_id = p_lot_id)
        UNION ALL
        SELECT b.geplande_dag, b.volgorde FROM batch b
         WHERE b.id = p_batch_id AND b.geplande_dag IS NOT NULL
           AND v_vorige.id = route_eerste(v_product, 'batch')
    )
    SELECT CASE
             WHEN EXISTS (SELECT 1 FROM plan WHERE plan.dag = p_dag) THEN 'vandaag'
             WHEN EXISTS (SELECT 1 FROM plan WHERE plan.dag < p_dag AND plan.dag >= v_vandaag) THEN 'eerder'
             WHEN EXISTS (SELECT 1 FROM plan WHERE plan.dag < p_dag) THEN 'achter'
             WHEN EXISTS (SELECT 1 FROM plan) THEN 'later'
             ELSE 'niet_gepland'
           END,
           v_vorige.code,
           coalesce((SELECT max(plan.dag) FROM plan WHERE plan.dag <= p_dag), (SELECT min(plan.dag) FROM plan)),
           (SELECT min(plan.volgorde) FROM plan WHERE plan.dag = p_dag);
END $function$;

CREATE OR REPLACE FUNCTION fabriek.control_recipe_occurrence_start(p_batch uuid, p_revision uuid, p_step uuid, p_pc uuid, p_operator uuid, p_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_step processtap%ROWTYPE; v_occurrence uuid; v_attempt integer;
    v_reg uuid; v_actual record;
BEGIN
    v_actor:=execution_transaction_actor();
    IF p_id IS NULL THEN RAISE EXCEPTION 'Registratie-ID vereist' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
       OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
        RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    SELECT s.* INTO v_step FROM processtap s JOIN control_recipe_step x ON x.processtap_id=s.id
     WHERE x.id=p_step AND x.execution_level='batch' AND s.actief AND NOT s.is_lot_stap;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen geldige batchprocesstap' USING ERRCODE='23514';
    END IF;
    -- Zelfde slotvolgorde als de bestaande persoonlijke route: batch vóór CR.
    PERFORM execution_step_permission(v_actor,p_batch,NULL,
        CASE WHEN v_step.soort='keuring' THEN 'inspection.start' ELSE 'execution.start' END,false);
    PERFORM 1 FROM job_order WHERE batch_id=p_batch FOR UPDATE;
    v_attempt:=control_recipe_occurrence_start_selection(p_batch,p_revision,p_step);
    SELECT procedural_element_id INTO STRICT v_occurrence FROM control_recipe_step WHERE id=p_step;
    v_reg:=start_stap_registreer(v_step.id,p_batch,NULL,p_pc,p_operator,p_id,v_attempt,p_step,v_occurrence);
    SELECT a.poging,a.batch_id,a.processtap_id,a.operator_id,a.pc_id,
           s.procedural_element_id,s.execution_level,l.revision_id,r.control_recipe_id
      INTO v_actual
      FROM stapregistratie a
      JOIN control_recipe_execution_link l ON l.stapregistratie_id=a.id
      JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
      JOIN control_recipe_step s ON s.id=e.control_recipe_step_id AND s.revision_id=l.revision_id
      JOIN control_recipe_revision r ON r.id=l.revision_id
     WHERE a.id=v_reg AND a.control_recipe_step_id=s.id AND a.procedural_element_id=v_occurrence;
    IF NOT FOUND OR v_reg IS DISTINCT FROM p_id
       OR v_actual.batch_id IS DISTINCT FROM p_batch
       OR v_actual.processtap_id IS DISTINCT FROM v_step.id
       OR v_actual.operator_id IS DISTINCT FROM p_operator
       OR v_actual.pc_id IS DISTINCT FROM p_pc
       OR v_actual.procedural_element_id IS DISTINCT FROM v_occurrence
       OR v_actual.execution_level IS DISTINCT FROM 'batch'
       OR v_actual.poging IS DISTINCT FROM v_attempt
       OR v_actual.revision_id IS DISTINCT FROM control_recipe_current_revision(p_batch)
       OR v_actual.control_recipe_id IS DISTINCT FROM
          (SELECT control_recipe_id FROM control_recipe_revision WHERE id=p_revision) THEN
        RAISE EXCEPTION 'Startregistratie wijkt af van geselecteerde staptoepassing of poging' USING ERRCODE='23514';
    END IF;
    RETURN v_reg;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.control_recipe_start_findings(p_job uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE rev uuid; f text[]:='{}'; moment timestamptz:=execution_offline_moment();
BEGIN
    SELECT r.id INTO rev FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF rev IS NULL THEN RETURN ARRAY['control_recipe_missing']; END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
               WHERE x.revision_id=rev AND s.is_lot_stap AND x.execution_level IS DISTINCT FROM 'lot') THEN
        f:=array_append(f,'binding_step_changed');
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_parameter cp
                 JOIN control_recipe_revision r ON r.id=cp.revision_id
                 JOIN recipe_parameter_binding b ON b.recipe_version_id=r.recipe_version_id AND b.parameter_id=cp.recipe_parameter_id
                 LEFT JOIN veld v ON v.id=b.veld_id
                WHERE cp.revision_id=rev AND (v.id IS NULL OR NOT v.actief OR (v.processtap_id,v.code,v.naam,v.soort,v.eenheid,v.decimalen) IS DISTINCT FROM
                      (b.veld_processtap_id,b.veld_code,b.veld_naam,b.veld_soort,b.veld_eenheid,b.veld_decimalen))) THEN
        f:=array_append(f,'binding_field_changed');
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p WHERE p.job_order_id=p_job AND p.removed_at IS NULL
                AND (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p.equipment_id AND h.created_at<=moment
                      ORDER BY h.revision DESC LIMIT 1)='blocked') THEN
        f:=array_append(f,'equipment_blocked');
    END IF;
    RETURN f;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.controleer_stapregistratie()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap        processtap%ROWTYPE;
    v_vorige      processtap%ROWTYPE;
    v_status      text;
    v_vorige_reg  stapregistratie%ROWTYPE;
    v_deze_laatst stapregistratie%ROWTYPE;
    v_max_poging  int;
    v_product     uuid;
    v_vorige_id   uuid;
    v_opdracht    herbewerking%ROWTYPE;
    v_next_attempt integer;
    v_revision uuid;
    v_repeated boolean := false;
    v_previous_snapshot uuid;
    v_own_open boolean;
    v_app record;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = NEW.processtap_id;
    IF NOT v_stap.actief THEN
        RAISE EXCEPTION 'Stap % is inactief', v_stap.code;
    END IF;

    -- Niveau moet kloppen.
    -- D161/D199: bij een rechtstreeks lot bepaalt het recept dat elke stap per lot loopt.
    -- D200: in een recept met batches bepaalt de receptfase het niveau.
    IF v_stap.niveau = 'batch' AND NEW.batch_id IS NULL AND NOT EXISTS (SELECT 1 FROM lot_execution_route(NEW.lot_id) r WHERE r.processtap_id = v_stap.id) THEN
        RAISE EXCEPTION 'Stap % wordt per batch geregistreerd', v_stap.code;
    END IF;
    IF NEW.lot_id IS NULL AND NEW.batch_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM batch_execution_route(NEW.batch_id) r WHERE r.processtap_id = v_stap.id)
       AND (v_stap.niveau = 'lot' OR batch_in_route(NEW.batch_id, v_stap.id)) THEN
        RAISE EXCEPTION 'Stap % wordt per lot geregistreerd', v_stap.code;
    END IF;

    -- Route: de stap moet bij het product van de batch of het lot horen (D55).
    v_product := CASE WHEN NEW.batch_id IS NOT NULL THEN (SELECT product_id FROM batch WHERE id = NEW.batch_id)
                      ELSE lot_product(NEW.lot_id) END;
    IF NOT (CASE WHEN NEW.batch_id IS NOT NULL THEN batch_in_route(NEW.batch_id, v_stap.id) ELSE EXISTS (SELECT 1 FROM lot_execution_route(NEW.lot_id) r WHERE r.processtap_id=v_stap.id) END) THEN
        RAISE EXCEPTION 'Stap % hoort niet bij de route van product %', v_stap.code, (SELECT code FROM product WHERE id = v_product);
    END IF;
    NEW.product_id := v_product;   -- vastgelegd voor grenzen en analyses per product (sinds 0019)
    -- D101: actuele MES-grant en volledige productscope, geen legacy-rol.
    IF v_stap.soort = 'keuring' AND NOT EXISTS (
        SELECT 1 FROM operator o WHERE o.id=NEW.operator_id AND o.actief
          AND authorization_permits(o.gebruiker_id,'inspection.start',NULL,v_product,NULL)
          AND (NEW.lot_id IS NULL OR NOT EXISTS (
              SELECT 1 FROM lot_scope_products(NEW.lot_id) b WHERE true
                AND NOT authorization_permits(o.gebruiker_id,'inspection.start',NULL,b.product_id,NULL)))
    ) THEN
        RAISE EXCEPTION 'Stap % is een keuring; actuele MES-keuringsbevoegdheid vereist', v_stap.code USING ERRCODE='42501';
    END IF;

    -- Batchstatus.
    IF NEW.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = NEW.batch_id;
        IF v_status <> 'in_productie' THEN
            RAISE EXCEPTION 'Batch heeft status % en kan niet verder', v_status;
        END IF;
    END IF;

    -- De lot-stap wordt alleen via maak_lot() aangemaakt (poging 1).
    IF v_stap.is_lot_stap AND NEW.poging = 1 AND current_setting('fabriek.maak_lot', true) IS DISTINCT FROM 'aan' THEN
        RAISE EXCEPTION 'Gebruik maak_lot() om een lot samen te stellen';
    END IF;

    -- D151: een lot met lotcontract volgt zijn toepassingen in receptvolgorde; de vormingsregistratie zelf
    -- (vóór het contract bestaat) volgt de bestaande weg.
    IF NEW.lot_id IS NOT NULL AND NEW.batch_id IS NULL
       AND EXISTS (SELECT 1 FROM lot_contract_progress(NEW.lot_id)) THEN
        SELECT * INTO v_opdracht FROM herbewerking WHERE status='open' AND lot_id=NEW.lot_id;
        IF FOUND OR NEW.herbewerking_start THEN
            IF v_opdracht.id IS NOT NULL AND v_opdracht.processtap_id<>NEW.processtap_id THEN
                RAISE EXCEPTION 'Er staat een herbewerking open: eerst terug naar stap %',
                    (SELECT code FROM processtap WHERE id=v_opdracht.processtap_id);
            END IF;
            IF EXISTS (SELECT 1 FROM stapregistratie WHERE lot_id=NEW.lot_id AND status='open') THEN
                RAISE EXCEPTION 'Lot heeft nog een open stap; rond die eerst af';
            END IF;
            -- Herbewerking van de laatst doorlopen toepassing van deze stap.
            SELECT * INTO v_app FROM lot_contract_progress(NEW.lot_id) p
             WHERE p.step_id=NEW.processtap_id AND p.last_registration_id IS NOT NULL ORDER BY p.position DESC LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Stap % is voor dit lot nog niet doorlopen; geen herbewerking mogelijk', v_stap.code;
            END IF;
            IF NOT NEW.herbewerking_start THEN
                NEW.herbewerking_start:=true;
                NEW.reden:=v_opdracht.reden;
            END IF;
        ELSE
            IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id=k.stapregistratie_id
                        WHERE k.status='open' AND x.lot_id=NEW.lot_id) THEN
                RAISE EXCEPTION 'Wacht op Kwaliteit: eerst de keuring van stap %',
                    (SELECT s.code FROM keuring k JOIN stapregistratie x ON x.id=k.stapregistratie_id JOIN processtap s ON s.id=x.processtap_id
                      WHERE k.status='open' AND x.lot_id=NEW.lot_id LIMIT 1);
            END IF;
            SELECT * INTO v_app FROM lot_contract_progress(NEW.lot_id) p WHERE p.state<>'done' ORDER BY p.position LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
            ELSIF v_app.state='open' THEN
                RAISE EXCEPTION 'Stap % staat nog open. Open hem bij Bezig om hem af te maken.',
                    (SELECT code FROM processtap WHERE id=v_app.step_id);
            ELSIF v_app.state='quality' THEN
                RAISE EXCEPTION 'Stap % wacht op Kwaliteit', (SELECT code FROM processtap WHERE id=v_app.step_id);
            ELSIF v_app.step_id<>NEW.processtap_id THEN
                IF EXISTS (SELECT 1 FROM lot_contract_progress(NEW.lot_id) p WHERE p.step_id=NEW.processtap_id AND p.position<v_app.position) THEN
                    RAISE EXCEPTION 'Stap % is al doorlopen; nu eerst stap %', v_stap.code, (SELECT code FROM processtap WHERE id=v_app.step_id);
                END IF;
                RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', (SELECT code FROM processtap WHERE id=v_app.step_id);
            END IF;
        END IF;
        NEW.procedural_element_id:=v_app.occurrence_id;
        NEW.poging:=coalesce(v_app.attempt_no,0)+1;
        RETURN NEW;
    END IF;

    -- Expliciete pogingen volgen de toepassing en het exacte historische bewijs.
    IF NEW.control_recipe_step_id IS NOT NULL THEN
        SELECT s.revision_id INTO STRICT v_revision FROM control_recipe_step s WHERE s.id=NEW.control_recipe_step_id;
        v_repeated:=control_recipe_repeats_step(v_revision);
        SELECT a.next_attempt INTO v_next_attempt FROM control_recipe_occurrence_attempts(NEW.control_recipe_step_id) a;
        IF v_next_attempt IS NULL THEN
            RAISE EXCEPTION 'Poginghistorie van deze toepassing is niet eenduidig' USING ERRCODE='55000';
        END IF;
        v_max_poging:=nullif(v_next_attempt-1,0);
    ELSIF NEW.batch_id IS NOT NULL THEN
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND batch_id = NEW.batch_id;
    ELSE
        SELECT max(poging) INTO v_max_poging FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id AND lot_id = NEW.lot_id;
    END IF;
    IF NEW.poging <> coalesce(v_max_poging, 0) + 1 THEN
        RAISE EXCEPTION 'Poging moet % zijn', coalesce(v_max_poging, 0) + 1;
    END IF;

    -- Een herbewerking die nog niet gestart is (sinds 0021): de batch of het lot kan alleen die stap
    -- starten, en die start is dan de herbewerking (ook vanaf een ouder invoerscherm).
    SELECT * INTO v_opdracht FROM herbewerking
     WHERE status = 'open' AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id);
    IF FOUND THEN
        IF (v_repeated OR EXISTS (SELECT 1 FROM rework_order_application x WHERE x.order_id=v_opdracht.id))
           AND NOT EXISTS (
               SELECT 1 FROM rework_order_application x
               JOIN control_recipe_occurrence_progress(NEW.batch_id,v_revision) p ON p.snapshot_id=x.requested_snapshot_id
               WHERE x.order_id=v_opdracht.id AND p.snapshot_id=NEW.control_recipe_step_id
                 AND p.last_registration_id=x.source_registration_id AND p.state='done'
           ) THEN
            RAISE EXCEPTION 'Herbewerkingsopdracht past niet bij de huidige batchtoepassing en poging' USING ERRCODE='55000';
        END IF;
        IF v_opdracht.processtap_id <> NEW.processtap_id THEN
            RAISE EXCEPTION 'Er staat een herbewerking open: eerst terug naar stap %',
                (SELECT code FROM processtap WHERE id = v_opdracht.processtap_id);
        END IF;
        IF NOT NEW.herbewerking_start THEN
            NEW.herbewerking_start := true;
            NEW.reden := v_opdracht.reden;
        END IF;
    END IF;

    IF v_repeated AND (
        (NEW.herbewerking_start AND NOT EXISTS (
            SELECT 1 FROM herbewerking h JOIN rework_order_application x ON x.order_id=h.id
             WHERE h.batch_id=NEW.batch_id AND h.status='open' AND x.requested_snapshot_id=NEW.control_recipe_step_id
        )) OR
        (NOT NEW.herbewerking_start AND NEW.poging>1 AND NOT EXISTS (
            SELECT 1 FROM control_recipe_occurrence_progress(NEW.batch_id,v_revision) p
             WHERE p.snapshot_id=NEW.control_recipe_step_id AND p.state='rework_invalidated'
        ))
    ) THEN
        RAISE EXCEPTION 'Herbewerking van herhaalde staptoepassingen vereist een geldige toepassingsopdracht of ongeldige voortgang' USING ERRCODE='55000';
    END IF;

    -- Wacht de batch of het lot op Kwaliteit, dan kan er niets starten (sinds 0022, #64).
    IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id)) THEN
        RAISE EXCEPTION 'Wacht op Kwaliteit: eerst de keuring van stap %',
            (SELECT s.code FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id JOIN processtap s ON s.id = x.processtap_id
              WHERE k.status = 'open' AND (x.batch_id = NEW.batch_id OR x.lot_id = NEW.lot_id) LIMIT 1);
    END IF;

    -- Herbewerking: een stap die al eens doorlopen is, zonder open stap (batch sinds 0021, D4).
    IF NEW.herbewerking_start THEN
        IF v_max_poging IS NULL THEN
            RAISE EXCEPTION 'Stap % is voor % nog niet doorlopen; geen herbewerking mogelijk', v_stap.code,
                CASE WHEN NEW.lot_id IS NULL THEN 'deze batch' ELSE 'dit lot' END;
        END IF;
        IF EXISTS (SELECT 1 FROM stapregistratie WHERE (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
            RAISE EXCEPTION '% heeft nog een open stap; rond die eerst af', CASE WHEN NEW.lot_id IS NULL THEN 'Batch' ELSE 'Lot' END;
        END IF;
        RETURN NEW;
    END IF;

    -- Interne herhaalde route: processtapcode identificeert de positie en open poging niet.
    IF v_repeated THEN
        SELECT EXISTS (SELECT 1 FROM control_recipe_registration_attempt a WHERE a.batch_id=NEW.batch_id
                        AND a.procedural_element_id=NEW.procedural_element_id AND a.status='open') INTO v_own_open;
        IF v_own_open THEN
            RAISE EXCEPTION 'Deze staptoepassing staat nog open' USING ERRCODE='55000';
        END IF;
        SELECT p.control_recipe_step_id INTO v_previous_snapshot
          FROM control_recipe_occurrence_route(v_revision) p
          JOIN control_recipe_occurrence_route(v_revision) x ON x.control_recipe_step_id=NEW.control_recipe_step_id
          JOIN control_recipe_step s ON s.id=p.control_recipe_step_id
          JOIN processtap d ON d.id=p.processtap_id
         WHERE p.required AND p.plek<x.plek AND coalesce(s.execution_level,d.niveau)='batch'
         ORDER BY p.plek DESC LIMIT 1;
        IF v_previous_snapshot IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM control_recipe_step s WHERE s.id=v_previous_snapshot AND s.execution_level='batch'
        ) THEN
            RAISE EXCEPTION 'Uitvoeringsniveau van vorige verplichte toepassing is niet eenduidig' USING ERRCODE='55000';
        END IF;
        IF v_previous_snapshot IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM control_recipe_occurrence_progress(NEW.batch_id,v_revision) p
             WHERE p.snapshot_id=v_previous_snapshot AND p.state='done'
        ) THEN
            RAISE EXCEPTION 'Vorige verplichte batchtoepassing moet eerst afgerond en vrijgegeven zijn' USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;

    -- Niets openzetten als dezelfde stap nog open staat.
    IF EXISTS (SELECT 1 FROM stapregistratie
                WHERE processtap_id = NEW.processtap_id
                  AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id) AND status = 'open') THEN
        -- Met wie startte, waar en wanneer (sinds 0023, #55): meestal startte een andere pc hem, of een pc die
        -- offline was en zijn wachtrij later stuurde. Wie hem afmaakt, opent hem bij Bezig.
        RAISE EXCEPTION 'Stap % staat nog open: gestart door %. Open hem bij Bezig om hem af te maken.', v_stap.code,
            (SELECT format('%s op %s om %s', o.naam, p.naam, to_char(r.gestart_op, 'DD-MM-YYYY HH24:MI'))
               FROM stapregistratie r JOIN operator o ON o.id = r.operator_id JOIN pc p ON p.id = r.pc_id
              WHERE r.processtap_id = NEW.processtap_id AND (r.batch_id = NEW.batch_id OR r.lot_id = NEW.lot_id)
                AND r.status = 'open'
              LIMIT 1);
    END IF;

    -- Volgorde: de vorige stap van hetzelfde niveau in de route moet afgerond
    -- zijn, en nieuwer zijn dan de laatste registratie van deze stap
    -- (zo moet een lot na herbewerking alle volgende stappen opnieuw doen).
    v_vorige_id := CASE WHEN NEW.batch_id IS NOT NULL THEN batch_route_vorige(NEW.batch_id, v_stap.id) ELSE lot_execution_previous(NEW.lot_id, v_stap.id) END;

    -- Batch (sinds 0021): de vorige stap gedaan en deze nog niet, met herbewerkingen meegerekend.
    IF NEW.batch_id IS NOT NULL THEN
        IF v_vorige_id IS NOT NULL AND NOT batch_stap_gedaan(NEW.batch_id, v_vorige_id) THEN
            IF EXISTS (SELECT 1 FROM keuring k JOIN stapregistratie x ON x.id = k.stapregistratie_id
                        WHERE x.batch_id = NEW.batch_id AND x.processtap_id = v_vorige_id AND k.status = 'open') THEN
                RAISE EXCEPTION 'Stap % wacht op Kwaliteit', (SELECT code FROM processtap WHERE id = v_vorige_id);
            END IF;
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', (SELECT code FROM processtap WHERE id = v_vorige_id);
        END IF;
        IF batch_stap_gedaan(NEW.batch_id, v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
        RETURN NEW;
    END IF;

    IF v_vorige_id IS NOT NULL THEN
        SELECT * INTO v_vorige FROM processtap WHERE id = v_vorige_id;
        SELECT * INTO v_vorige_reg FROM stapregistratie
         WHERE processtap_id = v_vorige.id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF NOT FOUND OR v_vorige_reg.status <> 'afgerond' THEN
            RAISE EXCEPTION 'Stap % moet eerst afgerond zijn', v_vorige.code;
        END IF;
        -- Meet Kwaliteit in de vorige stap, dan eerst de vrijgave (sinds 0022).
        IF EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id = v_vorige_reg.id AND k.status <> 'vrijgegeven') THEN
            RAISE EXCEPTION 'Stap % wacht op Kwaliteit', v_vorige.code;
        END IF;

        SELECT * INTO v_deze_laatst FROM stapregistratie
         WHERE processtap_id = NEW.processtap_id
           AND (batch_id = NEW.batch_id OR lot_id = NEW.lot_id)
         ORDER BY poging DESC LIMIT 1;
        IF FOUND AND v_vorige_reg.afgerond_op <= v_deze_laatst.gestart_op THEN
            RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
        END IF;
    ELSIF v_max_poging IS NOT NULL THEN
        -- Eerste stap van dit niveau: herhalen kan alleen via herbewerking.
        RAISE EXCEPTION 'Stap % is al doorlopen; herhalen kan alleen via herbewerking', v_stap.code;
    END IF;

    RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.start_herbewerking(p_lot uuid, p_stapcode text, p_reden text, p_pc uuid, p_operator uuid, p_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap  processtap%ROWTYPE;
    v_reg   uuid;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_execution_route(p_lot) r WHERE r.processtap_id = v_stap.id) THEN
        RAISE EXCEPTION 'Herbewerking kan alleen naar een actieve lot-stap';
    END IF;
    INSERT INTO stapregistratie (id, processtap_id, lot_id, poging, herbewerking_start, reden, pc_id, operator_id)
    VALUES (coalesce(p_id, gen_random_uuid()), v_stap.id, p_lot,
            (SELECT coalesce(max(poging),0) + 1 FROM stapregistratie WHERE processtap_id = v_stap.id AND lot_id = p_lot),
            true, p_reden, p_pc, p_operator)
    RETURNING id INTO v_reg;
    RETURN v_reg;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.maak_herbewerking(p_nummer text, p_stapcode text, p_reden text, p_door uuid, p_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE
    v_batch  batch%ROWTYPE;
    v_lot    lot%ROWTYPE;
    v_stap   processtap%ROWTYPE;
    v_id     uuid;
BEGIN
    IF length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden van de herbewerking';
    END IF;
    SELECT * INTO v_stap FROM processtap WHERE code = p_stapcode AND actief;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stap %', p_stapcode; END IF;

    SELECT * INTO v_batch FROM batch WHERE batchnummer = p_nummer FOR UPDATE;
    IF FOUND THEN
        IF NOT rework_order_permission(p_door,v_batch.id,NULL) THEN
            RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
        END IF;
        IF control_recipe_repeats_step(control_recipe_current_revision(v_batch.id)) THEN
            RAISE EXCEPTION 'Herbewerking van herhaalde staptoepassingen is nog niet ondersteund' USING ERRCODE='55000';
        END IF;
        IF v_batch.status = 'in_lot' THEN
            RAISE EXCEPTION 'Batch % zit al in een lot; maak de herbewerking voor het lot', p_nummer;
        END IF;
        IF v_batch.status NOT IN ('in_productie', 'in_beoordeling') THEN
            RAISE EXCEPTION 'Batch % heeft status %; geen herbewerking mogelijk', p_nummer, v_batch.status;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM batch_execution_route(v_batch.id) r WHERE r.processtap_id = v_stap.id) THEN
            RAISE EXCEPTION 'Stap % is geen batchstap in de route van deze batch', p_stapcode;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE batch_id = v_batch.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
            RAISE EXCEPTION 'Stap % is voor deze batch nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
        END IF;
        IF EXISTS (SELECT 1 FROM herbewerking WHERE batch_id = v_batch.id AND status = 'open') THEN
            RAISE EXCEPTION 'Voor batch % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
        END IF;
        IF v_batch.status = 'in_beoordeling' THEN
            RAISE EXCEPTION 'Kwaliteitsblokkade blijft onafhankelijk van herbewerking';
        END IF;
        INSERT INTO herbewerking (id, batch_id, processtap_id, reden, aangemaakt_door)
        VALUES (coalesce(p_id, gen_random_uuid()), v_batch.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
        RETURN v_id;
    END IF;

    SELECT * INTO v_lot FROM lot WHERE lotnummer = p_nummer FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch of lot %', p_nummer; END IF;
    IF NOT rework_order_permission(p_door,NULL,v_lot.id) THEN
        RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF v_lot.status NOT IN ('in_productie', 'gereed') THEN
        RAISE EXCEPTION 'Lot % heeft status %; geen herbewerking mogelijk', p_nummer, v_lot.status;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM lot_execution_route(v_lot.id) r WHERE r.processtap_id=v_stap.id) THEN
        RAISE EXCEPTION 'Stap % is geen lotstap in de route van dit lot', p_stapcode;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM stapregistratie WHERE lot_id = v_lot.id AND processtap_id = v_stap.id AND status = 'afgerond') THEN
        RAISE EXCEPTION 'Stap % is voor dit lot nog niet doorlopen; geen herbewerking mogelijk', p_stapcode;
    END IF;
    IF EXISTS (SELECT 1 FROM herbewerking WHERE lot_id = v_lot.id AND status = 'open') THEN
        RAISE EXCEPTION 'Voor lot % staat al een herbewerking klaar die nog niet gestart is', p_nummer;
    END IF;
    INSERT INTO herbewerking (id, lot_id, processtap_id, reden, aangemaakt_door)
    VALUES (coalesce(p_id, gen_random_uuid()), v_lot.id, v_stap.id, trim(p_reden), p_door) RETURNING id INTO v_id;
    RETURN v_id;
END $function$;

CREATE OR REPLACE FUNCTION fabriek.controleer_stapplanning()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_stap processtap%ROWTYPE;
BEGIN
    SELECT * INTO v_stap FROM processtap WHERE id = NEW.processtap_id;
    IF v_stap.is_lot_stap AND NEW.voorstel_id IS NULL THEN
        RAISE EXCEPTION 'Voor % plan je een lotvoorstel', v_stap.code;
    ELSIF NOT v_stap.is_lot_stap AND v_stap.niveau = 'batch' AND NEW.batch_id IS NULL
       AND NOT EXISTS (SELECT 1 FROM lot_execution_route(NEW.lot_id) r WHERE r.processtap_id = v_stap.id) THEN
        RAISE EXCEPTION 'Voor % plan je een batch', v_stap.code;
    ELSIF NOT v_stap.is_lot_stap AND v_stap.niveau = 'lot' AND NEW.lot_id IS NULL
       AND NOT EXISTS (SELECT 1 FROM batch_execution_route(NEW.batch_id) r WHERE r.processtap_id = v_stap.id) THEN
        RAISE EXCEPTION 'Voor % plan je een lot', v_stap.code;
    END IF;
    RETURN NEW;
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
 IF EXISTS (SELECT 1 FROM lot WHERE lotnummer=p_nummer AND direct_product_id IS NOT NULL) THEN
   RAISE EXCEPTION 'Nainvoeren van papier kan nog niet voor een lot zonder batches' USING ERRCODE='55000';
 END IF;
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

    -- Ook het eigenaarspad controleert de inhoudelijke MES-bevoegdheden.
    -- De oorspronkelijke operator is een historische verklaring, niet de actor.
    IF v_stap.is_lot_stap THEN
        SELECT array_agg(product_id) INTO v_products FROM batch WHERE id=ANY(v_ids);
    ELSIF v_batch IS NOT NULL THEN
        SELECT ARRAY[product_id] INTO v_products FROM batch WHERE id=v_batch;
    ELSE
        SELECT array_agg(product_id) INTO v_products FROM batch WHERE lot_id=v_lot;
    END IF;
    IF coalesce(cardinality(v_products),0)=0 THEN
        RAISE EXCEPTION 'Geen batches voor papieren nalevering';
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

CREATE OR REPLACE FUNCTION fabriek.work_request_form_lot_contract(p_lot uuid, p_request uuid, p_lot_number text, p_reason text, p_password text, p_pc uuid, p_operator uuid, p_registration uuid, p_cutoff timestamp with time zone, p_approver uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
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
                             AND s.code=x->>'step_code' AND s.actief)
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
END $function$;

CREATE OR REPLACE FUNCTION fabriek.work_request_form_lot_as(p_lot uuid, p_wr uuid, p_lotnummer text, p_reason text, p_password text, p_pc uuid, p_operator uuid, p_registratie uuid, p_approver uuid)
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
        coalesce((SELECT jsonb_agg(s.code ORDER BY r.plek) FROM route(o.product_id) r JOIN processtap s ON s.id=r.processtap_id WHERE s.niveau='lot'
            -- D200: een stap die het recept per batch uitvoert, komt niet nog eens voor het lot.
            AND NOT EXISTS (SELECT 1 FROM unnest(ids) b(id) CROSS JOIN LATERAL batch_execution_route(b.id) x WHERE x.processtap_id=s.id)),'[]'::jsonb),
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

CREATE OR REPLACE FUNCTION fabriek.production_execution_package()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE actor uuid; lots_ jsonb; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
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
            'step_code',w.step_code,'application_id',a.id,'expectation',execution_start_expectation(NULL,l.id,w.step_code),'context',lot_contract_application_context(a.id),
            'rework',(SELECT h.reden FROM herbewerking h WHERE h.lot_id=l.id AND h.status='open')) ORDER BY l.lotnummer),'[]'::jsonb) INTO lots_
      FROM (SELECT ps.id AS step_id,ps.code AS step_code,x.nummer FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) x
             WHERE ps.actief AND NOT ps.is_lot_stap AND x.soort='lot') w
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
END $function$;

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
 -- D185: een meetveld zonder eenheid (bijvoorbeeld pH) heeft niets om te koppelen.
 AND NOT (p.unit IS NULL AND EXISTS (SELECT 1 FROM recipe_parameter_binding pb WHERE pb.parameter_id=p.id AND pb.veld_eenheid IS NULL))
 UNION ALL
 SELECT 'missing_lot_rule',p_version,'Expliciete lotnorm ontbreekt'
 WHERE NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version) AND NOT recipe_is_direct_lot(p_version)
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
 -- D151: een lotstap mag meer dan eens voorkomen als al haar koppelingen per lot zijn.
 AND EXISTS (SELECT 1 FROM recipe_step_binding x WHERE x.recipe_version_id=b.recipe_version_id
             AND x.processtap_id=b.processtap_id AND x.execution_level IS DISTINCT FROM 'lot')
 UNION ALL
 SELECT 'binding_step_not_in_route',b.id,'Processtap '||b.processtap_code||' hoort niet (meer) bij de actieve productroute'
 FROM recipe_step_binding b JOIN master_recipe_version v ON v.id=b.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id
 WHERE b.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM route(r.product_id) x WHERE x.processtap_id=b.processtap_id)
 UNION ALL
 SELECT 'binding_step_changed',b.id,'Processtap '||b.processtap_code||' is gewijzigd sinds het koppelen; koppel opnieuw'
 FROM recipe_step_binding b JOIN processtap s ON s.id=b.processtap_id
 WHERE b.recipe_version_id=p_version AND ((s.code,s.naam) IS DISTINCT FROM (b.processtap_code,b.processtap_naam) OR (b.execution_level='batch' AND (s.is_lot_stap OR recipe_is_direct_lot(p_version))))
 UNION ALL
 -- D200: na de stap die het lot vormt, zijn er geen losse batches meer; ervóór is er nog geen lot.
 SELECT 'batch_phase_after_lot',b.id,'Receptfase '||e.code||' loopt per batch, maar staat na een fase per lot; zet hem ervoor of laat hem per lot lopen'
 FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id
 JOIN recipe_phase_order(p_version) o ON o.phase_id=e.id
 WHERE b.recipe_version_id=p_version AND b.execution_level='batch' AND EXISTS (
   SELECT 1 FROM recipe_step_binding l JOIN recipe_phase_order(p_version) lo ON lo.phase_id=l.procedural_element_id
    WHERE l.recipe_version_id=p_version AND l.execution_level='lot' AND lo.phase_no<o.phase_no)
 UNION ALL
 -- #157: wat een batchstart blokkeert, moet al bij de receptvrijgave blokkeren.
 SELECT 'binding_level_unknown',b.id,'Receptfase gekoppeld aan processtap '||b.processtap_code||' zonder vastgelegd uitvoeringsniveau (batch of lot); koppel opnieuw'
 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.execution_level IS NULL
 UNION ALL
 SELECT 'no_batch_phase',p_version,'Geen enkele receptfase is per batch aan een processtap gekoppeld; batches van dit recept kunnen dan niet starten'
 WHERE EXISTS (SELECT 1 FROM master_recipe_version WHERE id=p_version) AND NOT recipe_is_direct_lot(p_version)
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
 -- D149: operators registreren een materiaal via de gekoppelde grondstof.
 SELECT 'material_not_registrable',m.id,'Materiaal '||m.code||' heeft geen gekoppelde grondstof; operators kunnen het niet vastleggen'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN material_definition d ON d.id=v.material_definition_id
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND d.raw_material_id IS NULL
   AND EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=m.procedural_element_id)
 UNION ALL
 -- D184: buiten een receptfase ziet geen enkele operator het materiaal.
 SELECT 'material_without_phase',m.id,'Materiaal '||m.code||' hoort bij geen receptfase; operators zien het niet. Kies de receptfase waarin het wordt toegevoegd'
 FROM recipe_material_requirement m LEFT JOIN recipe_procedural_element e ON e.id=m.procedural_element_id AND e.recipe_version_id=p_version
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND e.kind IS DISTINCT FROM 'phase'
 UNION ALL
 -- D184: de operator legt per receptfase één hoeveelheid per grondstof vast.
 SELECT 'material_repeated_in_phase',m.id,'Materiaal '||m.code||' staat meer dan eens in receptfase '||e.code||'; de operator kan maar één hoeveelheid per grondstof vastleggen. Voeg de regels samen'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN recipe_procedural_element e ON e.id=m.procedural_element_id AND e.kind='phase'
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND EXISTS (
   SELECT 1 FROM recipe_material_requirement o JOIN material_definition_version ov ON ov.id=o.material_version_id
    WHERE o.recipe_version_id=p_version AND o.direction='input' AND o.procedural_element_id=m.procedural_element_id
      AND ov.material_definition_id=v.material_definition_id AND o.code<m.code)
 UNION ALL
 -- D184: receptmaat en invoer moeten dezelfde eenheid hebben; er wordt niets stil omgerekend.
 SELECT 'material_unit_mismatch',m.id,'Materiaal '||m.code||' staat in '||m.unit||', maar grondstof '||g.code||' wordt vastgelegd in '||coalesce(nullif(btrim(g.eenheid),''),'geen eenheid')||'; maak de eenheden gelijk'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN material_definition d ON d.id=v.material_definition_id JOIN grondstof g ON g.id=d.raw_material_id
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND btrim(m.unit) IS DISTINCT FROM nullif(btrim(coalesce(g.eenheid,'')),'')
 UNION ALL
 -- D185: elk meetveld van een gekoppelde stap heeft een bewust vastgelegde grens, of een vastgelegde reden waarom er geen is.
 SELECT 'field_limit_missing',b.id,'Meetveld '||f.code||' ('||f.naam||') in receptfase '||e.code||' heeft geen vastgelegde grens; kies een grens of leg vast waarom er geen is'
 FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id JOIN veld f ON f.processtap_id=b.processtap_id AND f.actief
 WHERE b.recipe_version_id=p_version AND recipe_field_limit_state(p_version,b.procedural_element_id,f.id)='missing'
      UNION ALL
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
         OR recipe_is_direct_lot(p_version)
         -- D148: een recept met lotfasen legt altijd de vormingsfase en de lotgrondslagen vast.
         OR EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=p_version AND execution_level='lot')
$function$;

-- De ploeg van receptbeheer kiest per receptfase batch of lot. Grondslagen die bij het andere niveau horen vervallen; de engineer kiest nieuwe.
CREATE FUNCTION recipe_set_step_level(p_version uuid,p_expected integer,p_binding uuid,p_level text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; b recipe_step_binding%ROWTYPE;
BEGIN
    IF p_level IS NULL OR p_level NOT IN ('batch','lot') THEN RAISE EXCEPTION 'Kies per batch of per lot' USING ERRCODE='22023'; END IF;
    current_no:=recipe_lock_draft(p_version,p_expected);
    SELECT * INTO b FROM recipe_step_binding WHERE id=p_binding AND recipe_version_id=p_version;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    IF recipe_is_direct_lot(p_version) AND p_level<>'lot' THEN
        RAISE EXCEPTION 'Dit recept maakt rechtstreeks een lot; elke stap loopt per lot' USING ERRCODE='23514';
    END IF;
    IF p_level<>'lot' AND EXISTS (SELECT 1 FROM processtap WHERE id=b.processtap_id AND is_lot_stap) THEN
        RAISE EXCEPTION 'Processtap % voegt batches samen en loopt altijd per lot',b.processtap_code USING ERRCODE='23514';
    END IF;
    IF b.execution_level IS DISTINCT FROM p_level THEN
        IF p_level='batch' THEN
            DELETE FROM recipe_lot_formation WHERE recipe_version_id=p_version AND step_binding_id=b.id;
            DELETE FROM recipe_lot_parameter_scale x USING recipe_parameter p
             WHERE x.recipe_version_id=p_version AND p.id=x.parameter_id AND p.procedural_element_id=b.procedural_element_id;
            DELETE FROM recipe_lot_material_scale x USING recipe_material_requirement m
             WHERE x.recipe_version_id=p_version AND m.id=x.material_requirement_id AND m.procedural_element_id=b.procedural_element_id;
        END IF;
        UPDATE recipe_step_binding SET execution_level=p_level WHERE id=b.id;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',b.id,'change_no',current_no+1);
END $$;
REVOKE ALL ON FUNCTION recipe_set_step_level(uuid,integer,uuid,text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION fabriek.recipe_execution_bindings_list(p_version uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE product uuid; result jsonb;
BEGIN
    SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
    PERFORM recipe_draft_actor(product);
    SELECT jsonb_build_object('change_no',v.change_no,'direct_lot',recipe_is_direct_lot(v.id),
        'step_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'procedural_element_id',b.procedural_element_id,
              'element_code',e.code,'processtap_id',b.processtap_id,'processtap_code',b.processtap_code,'processtap_naam',b.processtap_naam,'execution_level',b.execution_level) ORDER BY e.code)
            FROM recipe_step_binding b JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'parameter_bindings',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',b.id,'parameter_id',b.parameter_id,'parameter_code',p.code,
              'veld_id',b.veld_id,'veld_code',b.veld_code,'veld_naam',b.veld_naam,'veld_soort',b.veld_soort,'veld_eenheid',b.veld_eenheid,
              'veld_decimalen',b.veld_decimalen,'veld_processtap_id',b.veld_processtap_id) ORDER BY p.code)
            FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.recipe_version_id=v.id),'[]'::jsonb),
        'route_steps',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',s.id,'code',s.code,'naam',s.naam,'plek',r.plek,'default_level',s.niveau,'forms_lot',s.is_lot_stap) ORDER BY r.plek)
            FROM route(product) r JOIN processtap s ON s.id=r.processtap_id),'[]'::jsonb),
        'fields',COALESCE((SELECT jsonb_agg(jsonb_build_object('id',f.id,'processtap_id',f.processtap_id,'code',f.code,'naam',f.naam,
              'soort',f.soort,'eenheid',f.eenheid,'decimalen',f.decimalen,'measured_by',f.gemeten_door,
              'step_lower',sl.lower_limit::text,'step_upper',sl.upper_limit::text) ORDER BY f.processtap_id,f.volgnummer,f.code)
            FROM veld f JOIN route(product) r ON r.processtap_id=f.processtap_id CROSS JOIN LATERAL step_field_limit(f.id,product) sl WHERE f.actief),'[]'::jsonb),
        -- D185: per receptfase en meetveld of er een vastgelegde grens is.
        'field_limits',COALESCE((SELECT jsonb_agg(jsonb_build_object('procedural_element_id',b.procedural_element_id,'veld_id',f.id,
              'state',recipe_field_limit_state(v.id,b.procedural_element_id,f.id)) ORDER BY b.processtap_code,f.volgnummer)
            FROM recipe_step_binding b JOIN veld f ON f.processtap_id=b.processtap_id AND f.actief WHERE b.recipe_version_id=v.id),'[]'::jsonb))
      INTO result FROM master_recipe_version v WHERE v.id=p_version;
    RETURN result;
END $function$;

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
    END IF;
    -- D200: een stap kan voor het ene recept per batch en voor het andere per lot lopen; de lijst toont beide.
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
               AND EXISTS (SELECT 1 FROM batch_execution_route(b.id) r WHERE r.processtap_id = v_stap.id)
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
            UNION ALL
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
             WHERE l.status = 'in_productie' AND EXISTS (SELECT 1 FROM lot_execution_route(l.id) r WHERE r.processtap_id = v_stap.id) AND n.state = 'todo' AND n.step_id = v_stap.id AND direct_lot_startable(l.id)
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
END $function$;

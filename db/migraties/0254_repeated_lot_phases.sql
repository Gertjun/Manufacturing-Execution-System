-- 0254 (D151, #159): dezelfde lotstap meer dan eens in één recept (bijvoorbeeld PS17 vóór en na een tussenstap).
-- Bij een lot met lotcontract volgt de uitvoering de lottoepassingen in receptvolgorde in plaats van de processtappen.
-- Wie een lotstap start, krijgt automatisch de eerstvolgende openstaande toepassing; een herbewerking gaat naar de
-- laatst doorlopen toepassing van die stap. Een registratie draagt haar toepassing (procedural_element_id) en haar
-- poging telt per toepassing. Na een herbewerking moeten de latere toepassingen opnieuw. Een lot is gereed als de
-- laatste toepassing is afgerond (en vrijgegeven). Oude lots zonder contract werken zoals voorheen.
SET search_path = fabriek, public;

-- Voortgang per lottoepassing, in receptvolgorde.
CREATE FUNCTION lot_contract_progress(p_lot uuid)
RETURNS TABLE(application_id uuid,"position" integer,step_id uuid,occurrence_id uuid,repeat_no integer,repeat_count integer,
    last_registration_id uuid,attempt_no integer,state text,completed_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE app record; r stapregistratie%ROWTYPE; previous_done timestamptz:=NULL; chain boolean:=true; att integer;
BEGIN
    FOR app IN SELECT a.id,a.position,(a.application->>'step_id')::uuid AS step,a.recipe_occurrence_id,
            row_number() OVER (PARTITION BY a.application->>'step_id' ORDER BY a.position)::integer AS rn,
            count(*) OVER (PARTITION BY a.application->>'step_id')::integer AS rc
          FROM lot_contract_application a WHERE a.lot_id=p_lot ORDER BY a.position LOOP
        r:=NULL; att:=NULL;
        SELECT s.*,x.attempt_no INTO r FROM lot_contract_attempt x JOIN stapregistratie s ON s.id=x.registration_id
         WHERE x.application_id=app.id ORDER BY x.attempt_no DESC LIMIT 1;
        SELECT x.attempt_no INTO att FROM lot_contract_attempt x WHERE x.registration_id=r.id;
        application_id:=app.id; "position":=app.position; step_id:=app.step; occurrence_id:=app.recipe_occurrence_id;
        repeat_no:=app.rn; repeat_count:=app.rc; last_registration_id:=r.id; attempt_no:=att; completed_at:=NULL;
        IF r.id IS NULL OR r.status='afgebroken' THEN state:='todo';
        ELSIF r.status='open' THEN state:='open';
        ELSIF EXISTS (SELECT 1 FROM keuring k WHERE k.stapregistratie_id=r.id AND k.status<>'vrijgegeven') THEN state:='quality';
        ELSIF chain AND (previous_done IS NULL OR r.gestart_op>=previous_done) THEN state:='done'; completed_at:=r.afgerond_op;
        ELSE state:='todo';
        END IF;
        -- Een latere toepassing telt pas als gedaan als ze na de vorige is gestart (herbewerking maakt latere ongeldig).
        IF state='done' THEN previous_done:=r.afgerond_op; ELSE chain:=false; END IF;
        RETURN NEXT;
    END LOOP;
END $$;
COMMENT ON FUNCTION lot_contract_progress(uuid) IS
'D151: progress per frozen lot application in recipe order (todo, open, quality, done); a later application is only done when started after the previous one completed.';

-- Is deze registratie de laatste stap van het lot?
CREATE FUNCTION lot_registration_is_last(p_reg uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN EXISTS (SELECT 1 FROM lot_contract_attempt x WHERE x.registration_id=p_reg)
        THEN (SELECT a.position=(SELECT max(o.position) FROM lot_contract_application o WHERE o.lot_id=a.lot_id)
                FROM lot_contract_attempt x JOIN lot_contract_application a ON a.id=x.application_id WHERE x.registration_id=p_reg)
        ELSE (SELECT r.processtap_id=lot_execution_last(r.lot_id) FROM stapregistratie r WHERE r.id=p_reg) END
$$;
REVOKE ALL ON FUNCTION lot_contract_progress(uuid),lot_registration_is_last(uuid) FROM PUBLIC;

-- Een lotregistratie mag haar lottoepassing dragen (zonder Control Recipe-stap).
ALTER TABLE stapregistratie DROP CONSTRAINT stapreg_batchtoepassing;
ALTER TABLE stapregistratie ADD CONSTRAINT stapreg_batchtoepassing CHECK (
    (control_recipe_step_id IS NULL AND procedural_element_id IS NULL)
    OR (control_recipe_step_id IS NOT NULL AND procedural_element_id IS NOT NULL AND batch_id IS NOT NULL AND lot_id IS NULL)
    OR (control_recipe_step_id IS NULL AND procedural_element_id IS NOT NULL AND lot_id IS NOT NULL AND batch_id IS NULL));

-- Lotregistraties met een toepassing tellen hun poging per toepassing.
DROP INDEX stapreg_uniek_lot;
CREATE UNIQUE INDEX stapreg_uniek_lot ON stapregistratie(processtap_id,lot_id,poging)
    WHERE lot_id IS NOT NULL AND procedural_element_id IS NULL;
CREATE UNIQUE INDEX stapregistratie_lot_application_attempt_key ON stapregistratie(lot_id,procedural_element_id,poging)
    WHERE lot_id IS NOT NULL AND procedural_element_id IS NOT NULL;

-- D151: een lot met lotcontract mag dezelfde stap meer dan eens in zijn route hebben.
CREATE OR REPLACE FUNCTION lot_execution_route(lot_id uuid)
RETURNS TABLE(processtap_id uuid, plek integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH frozen AS (
        SELECT s.id, item.position::integer
          FROM lot_control_recipe x
          CROSS JOIN LATERAL jsonb_array_elements_text(x.lot_route) WITH ORDINALITY AS item(code,position)
          LEFT JOIN processtap s ON s.code=item.code
         WHERE x.lot_id=lot_execution_route.lot_id
    )
    -- D151: de bevroren route van een lot met lotcontract (geactiveerd work request) mag dezelfde stap meer dan
    -- eens bevatten (herhaalde lotfase); een onbekende stap of een dubbele stap in een ander lot blijft onuitvoerbaar.
    SELECT f.id,f.position FROM frozen f
     WHERE (SELECT count(*)=count(id) FROM frozen)
       AND ((SELECT count(*)=count(DISTINCT id) FROM frozen)
            OR EXISTS (SELECT 1 FROM lot_control_recipe x JOIN work_request_lot_activation a ON a.work_request_id=x.work_request_id
                        WHERE x.lot_id=lot_execution_route.lot_id))
    UNION ALL
    SELECT r.processtap_id,r.plek
      FROM lot l CROSS JOIN LATERAL route(lot_product(l.id)) r
      JOIN processtap s ON s.id=r.processtap_id AND s.niveau='lot'
     WHERE l.id=lot_execution_route.lot_id AND NOT EXISTS (
         SELECT 1 FROM lot_control_recipe x WHERE x.lot_id=l.id
     )
$$;

-- D151: een stap mag meer dan eens in het lotcontract staan; de toepassing volgt uit de voortgang.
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
        IF NEW.batch_id IS NOT NULL OR NOT EXISTS (SELECT 1 FROM lot_contract_application a
               WHERE a.lot_id=NEW.lot_id AND a.application->>'step_id'=NEW.processtap_id::text) THEN
            RAISE EXCEPTION 'Stap % hoort niet bij het bevroren lotcontract',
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

-- D151: lot met lotcontract volgt zijn toepassingen (ook een herhaalde stap).
-- fabriek.controleer_stapregistratie()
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
    IF v_stap.niveau = 'batch' AND NEW.batch_id IS NULL THEN
        RAISE EXCEPTION 'Stap % wordt per batch geregistreerd', v_stap.code;
    END IF;
    IF v_stap.niveau = 'lot' AND NEW.lot_id IS NULL THEN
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
              SELECT 1 FROM batch b WHERE b.lot_id=NEW.lot_id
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
         WHERE p.required AND p.plek<x.plek AND (s.execution_level='batch' OR d.niveau='batch')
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

ALTER FUNCTION controleer_stapregistratie() SET search_path=pg_catalog,fabriek,public,pg_temp;

-- D151: de poging hoort bij de toepassing die de controle heeft gekozen.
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
    IF NEW.procedural_element_id IS NOT NULL THEN
        SELECT a.id INTO STRICT target FROM lot_contract_application a
         WHERE a.lot_id=NEW.lot_id AND a.recipe_occurrence_id=NEW.procedural_element_id
           AND a.application->>'step_id'=NEW.processtap_id::text;
    ELSE
        SELECT a.id INTO STRICT target FROM lot_contract_application a
         WHERE a.lot_id=NEW.lot_id AND a.application->>'step_id'=NEW.processtap_id::text;
    END IF;
    INSERT INTO lot_contract_attempt(registration_id,application_id,attempt_no) VALUES (NEW.id,target,NEW.poging);
    RETURN NULL;
END $$;

-- fabriek.werk_lotstatus_bij()
CREATE OR REPLACE FUNCTION fabriek.werk_lotstatus_bij()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE
    v_laatste uuid;
BEGIN
    IF NEW.lot_id IS NULL THEN RETURN NEW; END IF;
    IF TG_OP = 'INSERT' AND NEW.herbewerking_start THEN
        UPDATE lot SET status = 'in_productie' WHERE id = NEW.lot_id AND status = 'gereed';
    ELSIF TG_OP = 'UPDATE' AND NEW.status = 'afgerond' AND OLD.status = 'open' THEN
        -- D151: de laatste toepassing (bij een lot met contract), anders de laatste stap van de route.
        -- Meet Kwaliteit in die stap, dan pas gereed na de vrijgave (beslis_keuring, sinds 0022).
        IF lot_registration_is_last(NEW.id) AND NOT stap_meet_kwaliteit(NEW.processtap_id) THEN
            UPDATE lot SET status = 'gereed' WHERE id = NEW.lot_id;
        END IF;
    END IF;
    RETURN NEW;
END $function$;

ALTER FUNCTION werk_lotstatus_bij() SET search_path=pg_catalog,fabriek,pg_temp;

-- D151: gereed na de laatste toepassing.
-- fabriek.beslis_keuring(uuid,text,text,uuid,text)
CREATE OR REPLACE FUNCTION fabriek.beslis_keuring(p_keuring uuid, p_besluit text, p_reden text, p_door uuid, p_stapcode text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'public', 'pg_temp'
AS $function$
DECLARE
    v_k        keuring%ROWTYPE;
    v_reg      stapregistratie%ROWTYPE;
    v_stap     processtap%ROWTYPE;
    v_nummer   text;
    v_status   text;
    v_mist     text;
    v_h        uuid;
BEGIN
    IF p_besluit NOT IN ('vrijgegeven', 'herbewerken', 'afgekeurd') THEN
        RAISE EXCEPTION 'Onbekend besluit %', p_besluit;
    END IF;
    SELECT * INTO v_k FROM keuring WHERE id = p_keuring FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Keuring bestaat niet'; END IF;
    SELECT * INTO v_reg FROM stapregistratie WHERE id = v_k.stapregistratie_id;
    IF NOT authorization_permits(p_door,'inspection.decide',NULL,v_reg.product_id,NULL)
       OR (v_reg.lot_id IS NOT NULL AND EXISTS (
          SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
            AND NOT authorization_permits(p_door,'inspection.decide',NULL,b.product_id,NULL))) THEN
        RAISE EXCEPTION 'Geen actuele MES-keuringsbeslisbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF v_k.status = p_besluit THEN RETURN; END IF;
    IF v_k.status <> 'open' THEN RAISE EXCEPTION 'Over deze stap is al beslist'; END IF;
    SELECT * INTO v_stap FROM processtap WHERE id = v_reg.processtap_id;
    v_nummer := coalesce((SELECT batchnummer FROM batch WHERE id = v_reg.batch_id), (SELECT lotnummer FROM lot WHERE id = v_reg.lot_id));
    IF p_besluit <> 'vrijgegeven' AND length(trim(coalesce(p_reden, ''))) = 0 THEN
        RAISE EXCEPTION 'Geef de reden';
    END IF;

    IF p_besluit = 'vrijgegeven' THEN
        SELECT string_agg(v.code, ', ' ORDER BY v.volgnummer) INTO v_mist
          FROM veld v WHERE v.processtap_id = v_reg.processtap_id AND v.actief AND v.verplicht AND v.gemeten_door = 'kwaliteit'
           AND NOT EXISTS (SELECT 1 FROM waarde w WHERE w.stapregistratie_id = v_reg.id AND w.veld_id = v.id);
        IF v_mist IS NOT NULL THEN
            RAISE EXCEPTION 'Nog niet gemeten: %', v_mist;
        END IF;
        UPDATE keuring SET status = 'vrijgegeven', besloten_door = p_door, besloten_op = now(), reden = nullif(trim(coalesce(p_reden, '')), '')
         WHERE id = v_k.id;
        -- De laatste lotstap: nu is het lot gereed.
        IF v_reg.lot_id IS NOT NULL AND lot_registration_is_last(v_reg.id) THEN
            UPDATE lot SET status = 'gereed' WHERE id = v_reg.lot_id AND status = 'in_productie';
        END IF;
    ELSIF p_besluit = 'herbewerken' THEN
        v_h := maak_herbewerking(v_nummer, coalesce(p_stapcode, v_stap.code), p_reden, p_door);
        UPDATE keuring SET status = 'herbewerken', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden), herbewerking_id = v_h
         WHERE id = v_k.id;
    ELSIF v_reg.batch_id IS NOT NULL THEN
        SELECT status INTO v_status FROM batch WHERE id = v_reg.batch_id;
        IF v_status = 'in_productie' THEN
            INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door)
            VALUES (v_reg.batch_id, 'in_beoordeling', 'Keuring ' || v_stap.code || ': ' || trim(p_reden), p_door);
        END IF;
        -- Het keurresultaat NOK zet ook deze keuring op afgekeurd (verwerk_batch_besluit).
        INSERT INTO batch_besluit (batch_id, besluit, reden, besloten_door) VALUES (v_reg.batch_id, 'afgekeurd', trim(p_reden), p_door);
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden)
         WHERE id = v_k.id AND status = 'open';
    ELSE
        UPDATE lot SET status = 'geblokkeerd' WHERE id = v_reg.lot_id;
        UPDATE keuring SET status = 'afgekeurd', besloten_door = p_door, besloten_op = now(), reden = trim(p_reden) WHERE id = v_k.id;
        INSERT INTO melding (soort, ernst, tekst, lotnummer, voor_rollen, bron_id)
        VALUES ('afgekeurd', 'kritiek',
                format('Lot %s afgekeurd bij %s door %s: %s', v_nummer, v_stap.code, (SELECT gebruikersnaam FROM gebruiker WHERE id = p_door), trim(p_reden)),
                v_nummer, ARRAY['ploegleider','planner','productiemanager','kwaliteit'], v_k.id);
    END IF;
END $function$;

-- D151: werkvoorraad volgt bij een lot met contract de toepassingen.
-- fabriek.werkvoorraad(text)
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
               AND (b.status = 'in_productie' OR (v.vorige IS NULL AND b.geplande_dag <= current_date))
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

-- CREATE OR REPLACE wist de functie-instellingen: veilig zoekpad van 0075 opnieuw vastzetten.

ALTER FUNCTION werkvoorraad(text) SET search_path=pg_catalog,fabriek,public,pg_temp;

-- D151: een lotstap mag meer dan eens in de lotprocedure voorkomen.
CREATE OR REPLACE FUNCTION lot_procedure_structure(p_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE version_id uuid; result jsonb;
BEGIN
    SELECT rr.recipe_version_id INTO version_id
      FROM recipe_release rr JOIN master_recipe_version v ON v.id=rr.recipe_version_id
      WHERE rr.id=p_release AND v.master_recipe_id=rr.master_recipe_id;
    IF version_id IS NULL OR (p_revision IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM control_recipe_revision r
        WHERE r.id=p_revision AND r.recipe_release_id=p_release AND r.recipe_version_id=version_id
    )) THEN
        RETURN jsonb_build_object('scope','structure_only','release_id',p_release,'revision_id',p_revision,
               'lot_steps','[]'::jsonb,'structure','[]'::jsonb,'blockers',jsonb_build_array('invalid_source'));
    END IF;
    WITH RECURSIVE tree AS (
        SELECT e.id,e.kind,e.code,e.name,e.required,ARRAY[e.position] AS positions,
               jsonb_build_array(jsonb_build_object('kind',e.kind,'code',e.code,'position',e.position,'required',e.required)) AS path
          FROM recipe_procedural_element e WHERE e.recipe_version_id=version_id AND e.parent_id IS NULL
        UNION ALL
        SELECT e.id,e.kind,e.code,e.name,e.required,t.positions||e.position,
               t.path||jsonb_build_array(jsonb_build_object('kind',e.kind,'code',e.code,'position',e.position,'required',e.required))
          FROM recipe_procedural_element e JOIN tree t ON t.id=e.parent_id
         WHERE e.recipe_version_id=version_id
    ), phases AS (
        SELECT t.id AS occurrence_id,t.code,t.required,t.positions,t.path,
               CASE WHEN p_revision IS NULL THEN b.id ELSE s.id END AS source_step_id,
               CASE WHEN p_revision IS NULL THEN b.processtap_id ELSE s.processtap_id END AS step_id,
               CASE WHEN p_revision IS NULL THEN b.processtap_code ELSE s.processtap_code END AS step_code,
               CASE WHEN p_revision IS NULL THEN b.execution_level ELSE s.execution_level END AS execution_level,
               p_revision IS NOT NULL AND (
                   s.id IS NULL OR
                   (s.element_code,s.element_name,s.required,s.processtap_id,s.processtap_code,s.execution_level)
                   IS DISTINCT FROM (t.code,t.name,t.required,b.processtap_id,b.processtap_code,b.execution_level)
               ) AS snapshot_mismatch
          FROM tree t LEFT JOIN recipe_step_binding b ON b.recipe_version_id=version_id AND b.procedural_element_id=t.id
          LEFT JOIN control_recipe_step s ON s.revision_id=p_revision AND s.procedural_element_id=t.id
         WHERE t.kind='phase'
    ), lot_steps AS (
        SELECT p.*,jsonb_build_object('path',p.path,'step_id',p.step_id,'step_code',p.step_code,'required',p.required) AS semantic
          FROM phases p WHERE p.execution_level='lot'
    ), findings AS (
        SELECT 'incomplete_procedure_tree' AS code WHERE
            (SELECT count(*) FROM tree)<>(SELECT count(*) FROM recipe_procedural_element e WHERE e.recipe_version_id=version_id)
        UNION ALL SELECT 'unbound_phase' WHERE EXISTS (SELECT 1 FROM phases WHERE step_id IS NULL OR source_step_id IS NULL)
        UNION ALL SELECT 'unknown_execution_level' WHERE EXISTS (SELECT 1 FROM phases WHERE step_id IS NOT NULL AND execution_level IS NULL)
        UNION ALL SELECT 'snapshot_structure_mismatch' WHERE EXISTS (SELECT 1 FROM phases WHERE snapshot_mismatch)
            OR (p_revision IS NOT NULL AND EXISTS (
                SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                AND NOT EXISTS (SELECT 1 FROM tree t WHERE t.id=s.procedural_element_id)
            ))
        UNION ALL SELECT 'repeated_step_unsupported' WHERE EXISTS (
            SELECT 1 FROM phases WHERE step_id IS NOT NULL AND execution_level IS DISTINCT FROM 'lot' GROUP BY step_id HAVING count(*)>1
        )
        UNION ALL SELECT 'no_explicit_lot_phase' WHERE NOT EXISTS (SELECT 1 FROM lot_steps)
    )
    SELECT jsonb_build_object('scope','structure_only','release_id',p_release,'revision_id',p_revision,
        'lot_steps',coalesce((SELECT jsonb_agg(semantic||jsonb_build_object('occurrence_id',occurrence_id,'source_step_id',source_step_id)
                            ORDER BY positions) FROM lot_steps),'[]'::jsonb),
        'structure',coalesce((SELECT jsonb_agg(semantic ORDER BY positions) FROM lot_steps),'[]'::jsonb),
        'blockers',coalesce((SELECT jsonb_agg(code ORDER BY code) FROM findings),'[]'::jsonb))
      INTO result;
    RETURN result;
END $$;

-- D151: een herhaalde lotstap is geen herhaalde batchtoepassing; die volgt het lot.
CREATE OR REPLACE FUNCTION control_recipe_repeats_step(p_revision uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_step WHERE revision_id=p_revision AND processtap_id IS NOT NULL
                   AND execution_level IS DISTINCT FROM 'lot'
                   GROUP BY processtap_id HAVING count(*)>1)
$$;

-- Vrijgaveblokkades: een uitvoerbaar materiaal vraagt een gekoppelde grondstof (D149).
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
 -- D149: operators registreren een materiaal via de gekoppelde grondstof.
 SELECT 'material_not_registrable',m.id,'Materiaal '||m.code||' heeft geen gekoppelde grondstof; operators kunnen het niet vastleggen'
 FROM recipe_material_requirement m JOIN material_definition_version v ON v.id=m.material_version_id
 JOIN material_definition d ON d.id=v.material_definition_id
 WHERE m.recipe_version_id=p_version AND m.direction='input' AND d.raw_material_id IS NULL
   AND EXISTS (SELECT 1 FROM recipe_step_binding b WHERE b.recipe_version_id=p_version AND b.procedural_element_id=m.procedural_element_id)
      UNION ALL
      SELECT * FROM recipe_lot_contract_blockers(p_version)
      WHERE EXISTS (SELECT 1 FROM recipe_lot_formation WHERE recipe_version_id=p_version)
         OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version)
         -- D148: een recept met lotfasen legt altijd de vormingsfase en de lotgrondslagen vast.
         OR EXISTS (SELECT 1 FROM recipe_step_binding WHERE recipe_version_id=p_version AND execution_level='lot')
$function$;

-- D151: bij een herhaalde lotstap ook het hoeveelste voorkomen.
-- Lotstap toont haar bevroren instructies (D148) en de middelenkeuze (D151).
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
        'occurrence',jsonb_build_object('element_code',e.code,'element_name',e.name,
            'repeat_no',(SELECT p.repeat_no FROM lot_contract_progress(a.lot_id) p WHERE p.application_id=a.id),
            'repeat_count',(SELECT p.repeat_count FROM lot_contract_progress(a.lot_id) p WHERE p.application_id=a.id)),
        'occurrence_identity',NULL,'current_revision',1,
        'fields',coalesce((SELECT jsonb_agg(lot_contract_field(p_reg,(x.item->>'field_id')::uuid)
                    ||jsonb_build_object('veld_code',x.item->'definition'->'binding'->>'code')
                    ORDER BY x.item->'definition'->'binding'->>'code')
                 FROM jsonb_array_elements(lot_contract_registration_parameters(p_reg)->'parameters') x(item)),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                 'confirmation_required',i.confirmation_required,
                 'confirmed_at',k.received_at,'confirmed_by_name',coalesce(o.naam,g.gebruikersnaam)) ORDER BY i.phase,i.element_code,i.pos)
                 FROM lot_contract_step_instructions(p_reg) i
                 LEFT JOIN lot_contract_instruction_confirmation k ON k.registration_id=p_reg AND k.instruction_code=i.code
                 LEFT JOIN gebruiker g ON g.id=k.confirmed_by LEFT JOIN operator o ON o.id=k.operator_id),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',u.requirement_code,'equipment_code',e.code,
                 'status',coalesce((SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=e.id ORDER BY h.revision DESC LIMIT 1),'available'))
                 ORDER BY u.requirement_code,e.code)
                 FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id WHERE u.registration_id=p_reg),'[]'::jsonb),
        'equipment_options',lot_contract_equipment_options(p_reg),'held',false)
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

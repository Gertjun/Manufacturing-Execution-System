-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

REVOKE EXECUTE ON FUNCTION controleer_stapregistratie(),verwerk_waarde() FROM PUBLIC;
ALTER FUNCTION controleer_stapregistratie() SET search_path=pg_catalog,fabriek,public,pg_temp;

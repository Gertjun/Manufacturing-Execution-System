-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

-- Deze triggers worden uitsluitend geactiveerd door registratie of besluit.
-- De bijbehorende registratieguard moet vóór de statusovergang uitvoeren.
ALTER FUNCTION start_geplande_batch() SECURITY DEFINER;
ALTER FUNCTION start_geplande_batch() SET search_path=pg_catalog,fabriek,pg_temp;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- fabriek.execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.execution_occurrence_start(p_code text, p_batch uuid, p_revision uuid, p_step uuid, p_pc uuid, p_operator uuid, p_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; reg uuid; evidence execution_occurrence_request%ROWTYPE; kind text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief)
       OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
        RAISE EXCEPTION 'Persoonlijke operator, registratie-ID en actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    IF p_revision IS NULL AND p_step IS NULL THEN
        -- Compatibele replay is uitsluitend een controle van een bestaande registratie.
        SELECT s.soort INTO kind FROM processtap s WHERE s.code=p_code;
    ELSE
        SELECT s.soort INTO kind FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
         WHERE x.id=p_step AND x.revision_id=p_revision AND s.code=p_code;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Processtapcode past niet bij geselecteerde recepttoepassing' USING ERRCODE='23514'; END IF;
    -- Serialize duplicate requests on the batch before reading request evidence.
    PERFORM 1 FROM batch WHERE id=p_batch FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND
        authorization_permits(actor,CASE WHEN kind='keuring' THEN 'inspection.start' ELSE 'execution.start' END,NULL,b.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF p_revision IS NULL AND p_step IS NULL THEN
        -- Het 0199-bewijs is ook leidend voor expliciete starts van vóór 0203.
        IF NOT EXISTS (
            SELECT 1 FROM stapregistratie a JOIN processtap s ON s.id=a.processtap_id
            WHERE a.id=p_id AND a.batch_id=p_batch AND a.lot_id IS NULL AND s.code=p_code
              AND a.control_recipe_step_id IS NULL
              AND NOT EXISTS (SELECT 1 FROM execution_occurrence_request e WHERE e.registration_id=a.id)
        ) THEN
            RAISE EXCEPTION 'Dit id hoort bij een ander startverzoek' USING ERRCODE='23514';
        END IF;
        RETURN p_id;
    END IF;
    IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=p_id) THEN
        SELECT * INTO evidence FROM execution_occurrence_request WHERE registration_id=p_id;
        IF NOT FOUND OR evidence.requested_revision_id IS DISTINCT FROM p_revision
          OR evidence.requested_step_id IS DISTINCT FROM p_step OR evidence.actor_id IS DISTINCT FROM actor
          OR evidence.workstation_id IS DISTINCT FROM p_pc
          OR NOT EXISTS (SELECT 1 FROM stapregistratie a JOIN processtap s ON s.id=a.processtap_id
              WHERE a.id=p_id AND a.batch_id=p_batch AND a.lot_id IS NULL AND s.code=p_code AND a.operator_id=p_operator) THEN
            RAISE EXCEPTION 'Dit id hoort bij een ander startverzoek' USING ERRCODE='23514';
        END IF;
        RETURN p_id;
    END IF;
    PERFORM 1 FROM job_order WHERE batch_id=p_batch FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE batch_id=p_batch FOR UPDATE;
    IF control_recipe_repeats_step(control_recipe_current_revision(p_batch)) THEN
        RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
    END IF;
    reg:=control_recipe_occurrence_start(p_batch,p_revision,p_step,p_pc,p_operator,p_id);
    INSERT INTO execution_occurrence_request VALUES(reg,p_revision,p_step,actor,p_pc);
    RETURN reg;
END $function$;

REVOKE ALL ON FUNCTION execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC;

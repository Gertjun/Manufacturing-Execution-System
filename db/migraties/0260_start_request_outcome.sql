-- H1: isolated server proof protocol. No workstation is enrolled by installation or upgrade.
SET search_path = fabriek, public;

CREATE TABLE start_request_test_workstation (
    pc_id uuid PRIMARY KEY REFERENCES pc(id)
);

CREATE TABLE start_request_outcome (
    id uuid PRIMARY KEY,
    actor_id uuid NOT NULL REFERENCES gebruiker(id),
    operator_id uuid NOT NULL REFERENCES operator(id),
    pc_id uuid NOT NULL REFERENCES pc(id),
    request_payload jsonb NOT NULL,
    registration_id uuid UNIQUE REFERENCES stapregistratie(id),
    case_id uuid UNIQUE REFERENCES execution_input_case(id),
    reason_code text CHECK (reason_code IN ('held','attempt_changed')),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK ((registration_id = id AND case_id IS NULL AND reason_code IS NULL AND registration_id IS NOT NULL)
        OR (registration_id IS NULL AND case_id IS NOT NULL AND reason_code IS NOT NULL))
);
CREATE TRIGGER start_request_outcome_immutable BEFORE UPDATE OR DELETE ON start_request_outcome
    FOR EACH ROW EXECUTE FUNCTION work_release_immutable();

CREATE FUNCTION legacy_start_request_lock(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_id IS NULL THEN RETURN; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('mes:start-request:' || p_id::text,0));
    IF EXISTS (SELECT 1 FROM start_request_outcome WHERE id=p_id) THEN
        RAISE EXCEPTION 'Gebruik het oorspronkelijke startprotocol' USING ERRCODE='55000';
    END IF;
END $$;

-- Covers additional lot-, rework- and backfill writers that insert a registration.
-- A try-lock avoids a reverse wait where a lower-level writer already owns a target lock.
CREATE FUNCTION start_request_insert_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT pg_try_advisory_xact_lock(hashtextextended('mes:start-request:' || NEW.id::text,0)) THEN
        RAISE EXCEPTION 'Registratie-ID is in verwerking' USING ERRCODE='55P03';
    END IF;
    IF EXISTS (SELECT 1 FROM start_request_outcome WHERE id=NEW.id) THEN
        RAISE EXCEPTION 'Registratie-ID heeft al een startuitkomst' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER start_request_insert_guard BEFORE INSERT ON stapregistratie
    FOR EACH ROW EXECUTE FUNCTION start_request_insert_guard();

CREATE FUNCTION start_request_lookup(p_id uuid, p_pc uuid, p_operator uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid := execution_transaction_actor(); result jsonb;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM start_request_test_workstation WHERE pc_id=p_pc)
       OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief) THEN
        RETURN NULL;
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT jsonb_build_object(
        'status', CASE WHEN r.registration_id IS NOT NULL THEN 'committed' ELSE 'terminal_refusal' END,
        'request',r.request_payload,'registration_id',r.registration_id,'reason_code',r.reason_code,
        'case_id',c.id,'case_status',c.status)
      INTO result
      FROM start_request_outcome r LEFT JOIN execution_input_case c ON c.id=r.case_id
     WHERE r.id=p_id AND r.actor_id=actor AND r.operator_id=p_operator AND r.pc_id=p_pc;
    RETURN result;
END $$;

CREATE FUNCTION start_request_submit(p_id uuid, p_pc uuid, p_operator uuid, p_kind text, p_target uuid,
    p_code text, p_revision uuid, p_application uuid, p_attempt integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid := execution_transaction_actor(); payload jsonb;
    previous start_request_outcome%ROWTYPE; reg uuid; reason text; case_ref uuid;
    step_row processtap%ROWTYPE; target_number text;
BEGIN
    PERFORM execution_transaction_workstation(p_pc);
    IF NOT EXISTS (SELECT 1 FROM start_request_test_workstation WHERE pc_id=p_pc FOR SHARE)
       OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief FOR SHARE) THEN
        RAISE EXCEPTION 'Startprotocol niet beschikbaar' USING ERRCODE='42501';
    END IF;
    IF p_id IS NULL OR p_target IS NULL OR p_kind IS NULL OR p_kind NOT IN ('batch','lot')
       OR p_code IS NULL OR p_attempt IS NULL OR p_attempt<1
       OR (p_revision IS NULL)<>(p_application IS NULL) THEN
        RAISE EXCEPTION 'Ongeldige startidentiteit' USING ERRCODE='22023';
    END IF;
    payload:=jsonb_build_object('id',p_id,'kind',p_kind,'target_id',p_target,
       'step_code',p_code,'revision_id',p_revision,'application_id',p_application,'attempt',p_attempt);
    PERFORM pg_advisory_xact_lock(hashtextextended('mes:start-request:' || p_id::text,0));
    SELECT * INTO previous FROM start_request_outcome WHERE id=p_id;
    IF FOUND THEN
        IF (previous.actor_id,previous.operator_id,previous.pc_id,previous.request_payload)
             IS DISTINCT FROM (actor,p_operator,p_pc,payload) THEN
            RETURN jsonb_build_object('status','conflict');
        END IF;
        RETURN start_request_lookup(p_id,p_pc,p_operator) || jsonb_build_object('replayed',true);
    END IF;
    IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=p_id)
       OR EXISTS (SELECT 1 FROM execution_input_case WHERE source_path='/registraties' AND request_key=p_id::text) THEN
        RETURN jsonb_build_object('status','conflict');
    END IF;

    SELECT * INTO step_row FROM processtap WHERE code=p_code AND actief AND NOT is_lot_stap;
    IF NOT FOUND THEN RAISE EXCEPTION 'Startcontext onbekend' USING ERRCODE='22023'; END IF;
    IF p_kind='batch' THEN
        SELECT batchnummer INTO target_number FROM batch WHERE id=p_target FOR UPDATE;
    ELSE
        SELECT lotnummer INTO target_number FROM lot WHERE id=p_target FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Startcontext onbekend' USING ERRCODE='22023'; END IF;
    PERFORM execution_step_permission(actor,
        CASE WHEN p_kind='batch' THEN p_target END, CASE WHEN p_kind='lot' THEN p_target END,
        CASE WHEN step_row.soort='keuring' THEN 'inspection.start' ELSE 'execution.start' END,false);
    IF p_kind='batch' AND p_application IS NULL
       AND EXISTS (SELECT 1 FROM control_recipe WHERE batch_id=p_target) THEN
        RAISE EXCEPTION 'Exacte batchtoepassing vereist' USING ERRCODE='22023';
    ELSIF p_kind='lot' AND p_application IS NULL
       AND EXISTS (SELECT 1 FROM lot_contract_snapshot WHERE lot_id=p_target) THEN
        RAISE EXCEPTION 'Exacte lottoepassing vereist' USING ERRCODE='22023';
    ELSIF p_kind='lot' AND p_application IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM lot_contract_application a JOIN lot_contract_snapshot s USING(lot_id)
        WHERE a.id=p_application AND a.lot_id=p_target AND s.recipe_version_id=p_revision
          AND a.application->>'step_id'=step_row.id::text) THEN
        RAISE EXCEPTION 'Lottoepassing past niet bij het contract' USING ERRCODE='22023';
    END IF;
    BEGIN
        IF p_kind='batch' AND EXISTS (
            SELECT 1 FROM batch_execution_hold WHERE batch_id=p_target AND released_at IS NULL
        ) THEN
            RAISE EXCEPTION USING ERRCODE='PZ101', MESSAGE='Batch vastgehouden';
        END IF;
        IF p_kind='batch' AND p_application IS NOT NULL THEN
            reg:=execution_occurrence_start(p_code,p_target,p_revision,p_application,p_pc,p_operator,p_id);
        ELSE
            reg:=execution_step_start(p_code,CASE WHEN p_kind='batch' THEN p_target END,
                 CASE WHEN p_kind='lot' THEN p_target END,p_pc,p_operator,p_id);
        END IF;
        IF reg IS DISTINCT FROM p_id OR NOT EXISTS (
            SELECT 1 FROM stapregistratie a
             WHERE a.id=p_id AND a.poging=p_attempt AND a.pc_id=p_pc AND a.operator_id=p_operator
               AND (p_kind<>'lot' OR p_application IS NULL OR EXISTS (
                 SELECT 1 FROM lot_contract_attempt t
                  WHERE t.registration_id=a.id AND t.application_id=p_application AND t.attempt_no=p_attempt))
        ) THEN
            RAISE EXCEPTION USING ERRCODE='PZ102', MESSAGE='Uitvoeringspoging gewijzigd';
        END IF;
    EXCEPTION
        WHEN SQLSTATE 'PZ101' THEN reason:='held';
        WHEN SQLSTATE 'PZ102' THEN reason:='attempt_changed';
    END;

    IF reason IS NOT NULL THEN
        INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,http_status,reason_code,reason)
          VALUES(p_id::text,'/registraties',payload,p_pc,actor,p_operator,target_number,p_code,409,'rejected_input',
            CASE reason WHEN 'held' THEN 'Batch vastgehouden' ELSE 'Uitvoeringspoging gewijzigd' END)
          RETURNING id INTO case_ref;
        reg:=NULL;
    END IF;
    INSERT INTO start_request_outcome(id,actor_id,operator_id,pc_id,request_payload,registration_id,case_id,reason_code)
        VALUES(p_id,actor,p_operator,p_pc,payload,reg,case_ref,reason);
    RETURN start_request_lookup(p_id,p_pc,p_operator) || jsonb_build_object('replayed',false);
END $$;

REVOKE ALL ON start_request_test_workstation,start_request_outcome FROM PUBLIC;
REVOKE ALL ON FUNCTION legacy_start_request_lock(uuid),start_request_insert_guard(),start_request_lookup(uuid,uuid,uuid),
    start_request_submit(uuid,uuid,uuid,text,uuid,text,uuid,uuid,integer) FROM PUBLIC;

CREATE OR REPLACE FUNCTION execution_step_start(p_code text,p_batch uuid,p_lot uuid,p_pc uuid,p_operator uuid,p_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_stap processtap%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
    PERFORM legacy_start_request_lock(p_id);
 IF NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=v_actor AND actief)
 OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
   RAISE EXCEPTION 'Persoonlijke operator en actief werkstation vereist' USING ERRCODE='42501';
 END IF;
 SELECT * INTO v_stap FROM processtap WHERE code=p_code AND actief;
 IF NOT FOUND OR v_stap.is_lot_stap THEN RAISE EXCEPTION 'Onbekende stap of afzonderlijke lotsamenstelling vereist'; END IF;
 PERFORM execution_step_permission(v_actor,p_batch,p_lot,
    CASE WHEN v_stap.soort='keuring' THEN 'inspection.start' ELSE 'execution.start' END,false);
 RETURN start_stap(p_code,p_batch,p_lot,p_pc,p_operator,p_id);
END $$;

ALTER FUNCTION execution_step_start(text,uuid,uuid,uuid,uuid,uuid) SET search_path=pg_catalog,fabriek,pg_temp;

CREATE OR REPLACE FUNCTION fabriek.execution_occurrence_start(p_code text, p_batch uuid, p_revision uuid, p_step uuid, p_pc uuid, p_operator uuid, p_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; reg uuid; evidence execution_occurrence_request%ROWTYPE; kind text;
BEGIN
    actor:=execution_transaction_actor();
    PERFORM legacy_start_request_lock(p_id);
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

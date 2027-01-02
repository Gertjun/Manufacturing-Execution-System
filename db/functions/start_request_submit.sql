-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION start_request_submit(p_id uuid, p_pc uuid, p_operator uuid, p_kind text, p_target uuid,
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
    IF p_kind='batch' THEN
        -- Hold set/release serialize on the same job and Control Recipe rows.
        PERFORM 1 FROM job_order WHERE batch_id=p_target FOR UPDATE;
        PERFORM 1 FROM control_recipe WHERE batch_id=p_target FOR UPDATE;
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

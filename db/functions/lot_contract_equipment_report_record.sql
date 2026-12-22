-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eén vaste uitkomst per melding: gekozen, of ter beoordeling. Een herhaling met hetzelfde ID geeft dezelfde uitkomst.
CREATE FUNCTION lot_contract_equipment_report_record(p_id uuid,p_reg uuid,p_requirement text,p_equipment_code text,
    p_device_at timestamptz,p_operator uuid,p_pc uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; r stapregistratie%ROWTYPE; prev lot_contract_equipment_report%ROWTYPE; q record; eq uuid;
    existing lot_contract_equipment_use%ROWTYPE; problem text; case_ uuid; use_ uuid;
    at_ timestamptz:=CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL
       OR char_length(p_requirement) NOT BETWEEN 1 AND 100 OR char_length(p_equipment_code) NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Een gebruikt middel melden kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id) OR EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM lot_contract_equipment_report WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_code,prev.reported_by) IS DISTINCT FROM (p_reg,p_requirement,p_equipment_code,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere melding' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status',prev.outcome,'id',prev.id,'case_id',prev.case_id);
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE id=p_id) THEN
        RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RAISE EXCEPTION 'Middelenvereiste % hoort niet bij deze stap', p_requirement USING ERRCODE='23503'; END IF;
    SELECT id INTO eq FROM equipment WHERE code=p_equipment_code;
    IF eq IS NULL THEN problem:='unknown_equipment';
    ELSE
        SELECT * INTO existing FROM lot_contract_equipment_use WHERE registration_id=p_reg AND equipment_id=eq;
        IF FOUND THEN
            IF existing.requirement_code=p_requirement THEN use_:=existing.id; ELSE problem:='other_requirement'; END IF;
        ELSIF (SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=p_reg AND requirement_code=p_requirement)>=q.required_count THEN
            problem:='enough';
        ELSE
            -- Andere keuzes voor hetzelfde middel wachten op elkaar (zoals bij kiezen).
            PERFORM 1 FROM equipment WHERE id=eq FOR UPDATE;
            problem:=lot_contract_equipment_problem_at(p_reg,p_requirement,eq,at_);
        END IF;
    END IF;
    IF problem IS NULL AND use_ IS NULL THEN
        INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
        VALUES (p_id,p_reg,p_requirement,eq,actor,p_operator,p_pc,at_);
        use_:=p_id;
    END IF;
    IF problem IS NOT NULL THEN
        INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,registered_at,
            http_status,reason_code,reason)
        VALUES (p_id::text,'/registraties/'||p_reg||'/middelen/gemeld',
            jsonb_build_object('id',p_id,'eis',p_requirement,'middel',p_equipment_code,'problem',problem),p_pc,actor,p_operator,
            (SELECT lotnummer FROM lot WHERE id=r.lot_id),(SELECT code FROM processtap WHERE id=r.processtap_id),at_,409,
            'equipment_reported',lot_contract_equipment_problem_text(problem,p_equipment_code))
        RETURNING id INTO case_;
    END IF;
    INSERT INTO lot_contract_equipment_report(id,registration_id,requirement_code,equipment_code,equipment_id,reported_by,operator_id,pc_id,
        device_at,outcome,problem,case_id,use_id)
    VALUES (p_id,p_reg,p_requirement,p_equipment_code,eq,actor,p_operator,p_pc,at_,CASE WHEN problem IS NULL THEN 'chosen' ELSE 'review' END,
        problem,case_,CASE WHEN problem IS NULL THEN use_ END);
    RETURN jsonb_build_object('status',CASE WHEN problem IS NULL THEN 'chosen' ELSE 'review' END,'id',p_id,'case_id',case_);
END $$;

REVOKE ALL ON FUNCTION lot_contract_equipment_report_record(uuid,uuid,text,text,timestamptz,uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_report_record(uuid,uuid,text,text,timestamptz,uuid,uuid) IS
'D172: records equipment reported as used in a lot step; chosen when it fits at the reported moment, otherwise an open case for a supervisor.';

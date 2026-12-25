-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Middel kiezen voor een open lotstap (persoonlijk, idempotent per verzoek-ID).
CREATE OR REPLACE FUNCTION lot_contract_equipment_select(p_id uuid,p_reg uuid,p_requirement text,p_equipment_code text,
    p_device_at timestamptz,p_operator uuid,p_pc uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; r stapregistratie%ROWTYPE; q record; eq uuid; problem text; prev lot_contract_equipment_use%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    SELECT id INTO eq FROM equipment WHERE code=p_equipment_code;
    SELECT * INTO prev FROM lot_contract_equipment_use WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_id,prev.selected_by)
           IS DISTINCT FROM (p_reg,p_requirement,eq,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',p_id);
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Middelen kiezen kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    SELECT * INTO q FROM lot_contract_step_equipment(p_reg) x WHERE x.requirement_code=p_requirement;
    IF NOT FOUND THEN RAISE EXCEPTION 'Middelenvereiste % hoort niet bij deze stap', p_requirement USING ERRCODE='23503'; END IF;
    IF eq IS NULL THEN RAISE EXCEPTION 'Onbekend middel %', p_equipment_code USING ERRCODE='23503'; END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE registration_id=p_reg AND equipment_id=eq) THEN
        RETURN jsonb_build_object('status','already_chosen');
    END IF;
    IF (SELECT count(*) FROM lot_contract_equipment_use WHERE registration_id=p_reg AND requirement_code=p_requirement)>=q.required_count THEN
        RAISE EXCEPTION 'Voor % zijn al genoeg middelen gekozen', p_requirement USING ERRCODE='23514';
    END IF;
    -- Andere keuzes voor hetzelfde middel wachten op elkaar.
    PERFORM 1 FROM equipment WHERE id=eq FOR UPDATE;
    problem:=lot_contract_equipment_problem(p_reg,p_requirement,eq);
    IF problem IS NOT NULL THEN
        RAISE EXCEPTION '%', CASE problem
            WHEN 'class' THEN 'Middel '||p_equipment_code||' is niet van de gevraagde soort'
            WHEN 'area' THEN 'Middel '||p_equipment_code||' staat niet in het gebied van dit lot'
            WHEN 'capacity' THEN 'Middel '||p_equipment_code||' heeft te weinig capaciteit'
            WHEN 'capacity_unknown' THEN 'De capaciteit van middel '||p_equipment_code||' is niet vastgelegd'
            WHEN 'blocked' THEN 'Middel '||p_equipment_code||' is geblokkeerd'
            WHEN 'status_unknown' THEN 'De technische status van middel '||p_equipment_code||' is onbekend. Vraag Maintenance om die vast te leggen'
            WHEN 'in_use' THEN 'Middel '||p_equipment_code||' is bezet'
            ELSE 'Middel '||p_equipment_code||' kan niet worden gekozen' END USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_contract_equipment_use(id,registration_id,requirement_code,equipment_id,selected_by,operator_id,pc_id,device_at)
    VALUES (p_id,p_reg,p_requirement,eq,actor,p_operator,p_pc,
        CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
    RETURN jsonb_build_object('status','chosen','id',p_id);
END $$;

COMMENT ON FUNCTION lot_contract_equipment_select(uuid,uuid,text,text,timestamptz,uuid,uuid) IS
'D151: personal choice of one equipment for a frozen lot requirement of an open lot registration.';

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eén vaste uitslag per verzoek: gekozen, of geweigerd met reden. De registratierij is het serialisatiepunt: een tweede
-- poging met hetzelfde ID wacht op de eerste en krijgt dezelfde uitslag. Een weigering wegens aanmelding of bevoegdheid
-- is geen uitslag over de keuze en wordt niet bewaard.
CREATE FUNCTION lot_contract_equipment_decide(p_id uuid,p_reg uuid,p_requirement text,p_equipment_code text,
    p_exceptions uuid[],p_device_at timestamptz,p_operator uuid,p_pc uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; prev lot_contract_equipment_refusal%ROWTYPE; out_ jsonb; note text; code_ text:='refused';
    missing jsonb:='[]'::jsonb; broken text; other text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_requirement IS NULL OR p_equipment_code IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, vereiste en middel vereist' USING ERRCODE='22023';
    END IF;
    IF coalesce(cardinality(p_exceptions),0)>1000 OR array_position(p_exceptions,NULL) IS NOT NULL THEN
        RAISE EXCEPTION 'Ongeldige lijst met uitzonderingen' USING ERRCODE='22023';
    END IF;
    PERFORM 1 FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Middelen kiezen kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM stapregistratie r JOIN batch b ON b.lot_id=r.lot_id WHERE r.id=p_reg
               AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM lot_contract_equipment_refusal WHERE id=p_id;
    IF FOUND THEN
        IF (prev.registration_id,prev.requirement_code,prev.equipment_code,prev.requested_by)
           IS DISTINCT FROM (p_reg,p_requirement,p_equipment_code,actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere middelkeuze' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','refused','id',p_id,'reason_code',prev.reason_code,'reason',prev.reason,
            'missing_exceptions',held_input_exception_missing(p_reg,p_exceptions));
    END IF;
    -- Een eerder vastgelegde keuze van dit verzoek blijft gekozen, ook als een uitzondering intussen ontbreekt.
    IF NOT EXISTS (SELECT 1 FROM lot_contract_equipment_use WHERE id=p_id) THEN
        missing:=held_input_exception_missing(p_reg,p_exceptions);
        IF jsonb_array_length(missing)>0 THEN
            code_:='exception_missing';
            note:='De uitzondering van de ploegleider is niet (meer) vastgelegd. Een ploegleider moet hem opnieuw maken.';
        END IF;
    END IF;
    IF note IS NULL THEN
        BEGIN
            out_:=lot_contract_equipment_select(p_id,p_reg,p_requirement,p_equipment_code,p_device_at,p_operator,p_pc);
        EXCEPTION WHEN SQLSTATE '55000' OR SQLSTATE '23514' OR SQLSTATE '23503' THEN
            GET STACKED DIAGNOSTICS broken=CONSTRAINT_NAME, note=MESSAGE_TEXT;
            -- Een technische schending is geen uitslag over de keuze.
            IF coalesce(broken,'')<>'' THEN RAISE; END IF;
        END;
    END IF;
    IF note IS NULL AND out_->>'status'='already_chosen' THEN
        SELECT u.requirement_code INTO other FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id
         WHERE u.registration_id=p_reg AND e.code=p_equipment_code;
        IF other IS DISTINCT FROM p_requirement THEN
            note:='Middel '||p_equipment_code||' is in deze stap al gekozen voor '||other;
        END IF;
    END IF;
    IF note IS NULL THEN RETURN out_; END IF;
    INSERT INTO lot_contract_equipment_refusal(id,registration_id,requirement_code,equipment_code,requested_by,operator_id,pc_id,reason_code,reason)
    VALUES (p_id,p_reg,p_requirement,p_equipment_code,actor,p_operator,p_pc,code_,note);
    RETURN jsonb_build_object('status','refused','id',p_id,'reason_code',code_,'reason',note,'missing_exceptions',missing);
END $$;

REVOKE ALL ON FUNCTION lot_contract_equipment_decide(uuid,uuid,text,text,uuid[],timestamptz,uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_equipment_decide(uuid,uuid,text,text,uuid[],timestamptz,uuid,uuid) IS
'D165: one final outcome per equipment request: chosen or refused; a refused request can never be applied later.';

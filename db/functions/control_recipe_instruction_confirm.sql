-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Instructie bevestigen: ook voor een lotstap volgens het bevroren lotcontract (D148).
CREATE OR REPLACE FUNCTION control_recipe_instruction_confirm(p_id uuid,p_reg uuid,p_code text,p_shown_text text,p_device_at timestamptz,
    p_operator uuid,p_pc uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; prev control_recipe_instruction_confirmation%ROWTYPE; r stapregistratie%ROWTYPE; j uuid; rev uuid; i record;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_code IS NULL OR p_shown_text IS NULL THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie, instructie en getoonde tekst vereist' USING ERRCODE='22023';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation WHERE id=p_id) THEN
        IF NOT EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation x WHERE x.id=p_id AND x.registration_id=p_reg
                       AND x.instruction_code=p_code AND x.confirmed_by=actor) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere bevestiging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',p_id);
    END IF;
    SELECT * INTO prev FROM control_recipe_instruction_confirmation WHERE id=p_id;
    IF FOUND THEN
        IF prev.stapregistratie_id<>p_reg OR prev.instruction_code<>p_code OR prev.confirmed_by<>actor THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere bevestiging' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Registratie bestaat niet' USING ERRCODE='23503'; END IF;
    -- D148: een lotstap volgens het bevroren lotcontract.
    IF EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        IF EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
                   AND authorization_permits(actor,'execution.record',NULL,b.product_id,NULL) IS NOT TRUE) THEN
            RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot uit te voeren' USING ERRCODE='42501';
        END IF;
        SELECT * INTO i FROM lot_contract_step_instructions(p_reg) x WHERE x.code=p_code;
        IF NOT FOUND THEN RAISE EXCEPTION 'Instructie % hoort niet bij deze stap', p_code USING ERRCODE='23503'; END IF;
        IF NOT i.confirmation_required THEN
            RAISE EXCEPTION 'Instructie % hoeft niet te worden bevestigd', p_code USING ERRCODE='23514';
        END IF;
        IF i.text IS DISTINCT FROM p_shown_text THEN
            RAISE EXCEPTION 'De tekst van instructie % is anders dan getoond; laad de stap opnieuw', p_code USING ERRCODE='40001';
        END IF;
        IF EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation x WHERE x.registration_id=p_reg AND x.instruction_code=p_code) THEN
            RETURN jsonb_build_object('status','already_confirmed','id',(SELECT x.id FROM lot_contract_instruction_confirmation x
                WHERE x.registration_id=p_reg AND x.instruction_code=p_code));
        END IF;
        IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
        IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
            RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
        END IF;
        INSERT INTO lot_contract_instruction_confirmation(id,registration_id,instruction_code,element_code,shown_text,
            confirmed_by,operator_id,pc_id,device_at)
        VALUES (p_id,p_reg,p_code,i.element_code,p_shown_text,actor,p_operator,p_pc,
            CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
        RETURN jsonb_build_object('status','confirmed','id',p_id);
    END IF;
    SELECT l.revision_id INTO rev FROM control_recipe_execution_link l WHERE l.stapregistratie_id=p_reg;
    IF rev IS NULL THEN RAISE EXCEPTION 'Deze stap heeft geen instructies uit een Control Recipe' USING ERRCODE='55000'; END IF;
    SELECT c.job_order_id INTO j FROM control_recipe c WHERE c.batch_id=r.batch_id;
    IF NOT control_recipe_change_permits(actor,'execution.record',j) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch uit te voeren' USING ERRCODE='42501';
    END IF;
    SELECT * INTO i FROM control_recipe_step_instructions(p_reg) x WHERE x.code=p_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Instructie % hoort niet bij deze stap', p_code USING ERRCODE='23503'; END IF;
    IF NOT i.confirmation_required THEN
        RAISE EXCEPTION 'Instructie % hoeft niet te worden bevestigd', p_code USING ERRCODE='23514';
    END IF;
    IF i.text IS DISTINCT FROM p_shown_text THEN
        RAISE EXCEPTION 'De tekst van instructie % is anders dan getoond; laad de stap opnieuw', p_code USING ERRCODE='40001';
    END IF;
    IF EXISTS (SELECT 1 FROM control_recipe_instruction_confirmation x WHERE x.stapregistratie_id=p_reg AND x.instruction_code=p_code) THEN
        RETURN jsonb_build_object('status','already_confirmed','id',(SELECT x.id FROM control_recipe_instruction_confirmation x
            WHERE x.stapregistratie_id=p_reg AND x.instruction_code=p_code));
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    INSERT INTO control_recipe_instruction_confirmation(id,stapregistratie_id,revision_id,instruction_code,element_code,shown_text,
        confirmed_by,operator_id,pc_id,device_at)
    VALUES (p_id,p_reg,rev,p_code,i.element_code,p_shown_text,actor,p_operator,p_pc,
        CASE WHEN p_device_at IS NULL OR NOT isfinite(p_device_at) THEN NULL ELSE p_device_at END);
    RETURN jsonb_build_object('status','confirmed','id',p_id);
END $$;

-- #163 / D166: de ploegleider maakt een uitzondering als op een pc niet-verzonden invoer van een ander de middelkeuze
-- in een lotstap tegenhoudt. De uitzondering wordt een open zaak in de bestaande beoordeling, zodat de achtergebleven
-- invoer zichtbaar blijft. Alleen het aantal regels gaat mee, geen inhoud of naam van de ander.
-- Uitbreiding: bestaande zaken en functies wijzigen niet.
SET search_path=fabriek,public;

ALTER TABLE execution_input_case DROP CONSTRAINT execution_input_case_reason_code_check;
ALTER TABLE execution_input_case ADD CONSTRAINT execution_input_case_reason_code_check
    CHECK (reason_code IN ('legacy_unplanned_batch_closed','rejected_input','held_input_exception'));

CREATE FUNCTION held_input_exception_record(p_id uuid,p_reg uuid,p_held_count integer,p_reason text,p_password text,
    p_operator uuid,p_pc uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; r stapregistratie%ROWTYPE; prev execution_input_case%ROWTYPE; auth text;
    path text:='/registraties/'||p_reg||'/middelen/uitzondering'; content jsonb; note text:=btrim(coalesce(p_reason,''));
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_reg IS NULL OR p_held_count IS NULL OR p_held_count NOT BETWEEN 1 AND 10000 THEN
        RAISE EXCEPTION 'Verzoek-ID, registratie en aantal niet-verzonden regels vereist' USING ERRCODE='22023';
    END IF;
    IF length(note) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Een uitzondering vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO r FROM stapregistratie WHERE id=p_reg FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg) THEN
        RAISE EXCEPTION 'Deze uitzondering kan alleen in een lotstap volgens het lotcontract' USING ERRCODE='55000';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id) OR EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=r.lot_id
               AND authorization_permits(actor,'execution.correct',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om hier een uitzondering te maken' USING ERRCODE='42501';
    END IF;
    IF p_operator IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator o WHERE o.id=p_operator AND o.gebruiker_id=actor) THEN
        RAISE EXCEPTION 'Invoerder komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    content:=jsonb_build_object('scope','equipment_selection','held_input_count',p_held_count);
    SELECT * INTO prev FROM execution_input_case WHERE source_path=path AND request_key=p_id::text;
    IF FOUND THEN
        IF (prev.user_id,prev.payload,prev.reason,prev.reason_code) IS DISTINCT FROM (actor,content,note,'held_input_exception'::text) THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een andere uitzondering' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','recorded','id',prev.id);
    END IF;
    IF r.status<>'open' THEN RAISE EXCEPTION 'De stap is niet meer open' USING ERRCODE='55000'; END IF;
    INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,http_status,reason_code,reason)
    VALUES (p_id::text,path,content,p_pc,actor,p_operator,(SELECT lotnummer FROM lot WHERE id=r.lot_id),
        (SELECT code FROM processtap WHERE id=r.processtap_id),409,'held_input_exception',note)
    RETURNING * INTO prev;
    RETURN jsonb_build_object('status','recorded','id',prev.id);
END $$;
REVOKE ALL ON FUNCTION held_input_exception_record(uuid,uuid,integer,text,text,uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION held_input_exception_record(uuid,uuid,integer,text,text,uuid,uuid) IS
'D166: personal supervisor exception with reason and password when unsent input on a workstation holds back equipment selection.';

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.held_input_exception_record(p_id uuid, p_reg uuid, p_held_count integer, p_reason text, p_password text, p_operator uuid, p_pc uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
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
    IF NOT EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true) OR EXISTS (SELECT 1 FROM lot_scope_products(r.lot_id) b WHERE true
               AND authorization_permits(actor,'execution.correct',NULL,b.product_id,NULL) IS NOT TRUE) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om hier een uitzondering te maken' USING ERRCODE='42501';
    END IF;
    -- G-163-B2 N07: pc en invoerder zijn verplicht en actueel; ook buiten de API om.
    IF p_pc IS NULL OR p_operator IS NULL OR mag_invoeren_namens(actor,p_operator,p_pc) IS NOT TRUE THEN
        RAISE EXCEPTION 'Invoerder of pc komt niet overeen met bewezen identiteit' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    content:=jsonb_build_object('scope','equipment_selection','held_input_count',p_held_count);
    SELECT * INTO prev FROM execution_input_case WHERE source_path=path AND request_key=p_id::text;
    IF FOUND THEN
        IF (prev.user_id,prev.pc_id,prev.operator_id,prev.payload,prev.reason,prev.reason_code)
           IS DISTINCT FROM (actor,p_pc,p_operator,content,note,'held_input_exception'::text) THEN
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
END $function$;

REVOKE ALL ON FUNCTION held_input_exception_record(uuid,uuid,integer,text,text,uuid,uuid) FROM PUBLIC;
COMMENT ON FUNCTION held_input_exception_record(uuid,uuid,integer,text,text,uuid,uuid) IS
'D166: personal supervisor exception with reason and password when unsent input on a workstation holds back equipment selection.';

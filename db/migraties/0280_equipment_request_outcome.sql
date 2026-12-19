-- #163 / D165, D166 (G-163-B2 N01, N02, N06, N07, N08).
-- 1. Een geweigerde middelkeuze krijgt een vaste uitslag per verzoek-ID. Komt hetzelfde verzoek later alsnog binnen, dan
--    blijft het geweigerd. Zo weet de pc zeker dat een eerdere poging niets meer kan vastleggen.
-- 2. Een uitzondering van de ploegleider telt alleen als de zaak op de server bestaat (bijvoorbeeld na het terugzetten
--    van een back-up niet meer).
-- 3. De uitzondering hoort bij precies de vastgelegde pc en invoerder, en wordt alleen als nagekeken afgesloten.
-- Uitbreiding: bestaande rijen, tabellen en lot_contract_equipment_select wijzigen niet.
SET search_path=fabriek,public;

CREATE TABLE lot_contract_equipment_refusal (
    id uuid PRIMARY KEY,
    registration_id uuid NOT NULL REFERENCES lot_contract_attempt(registration_id),
    requirement_code text NOT NULL,
    equipment_code text NOT NULL,
    requested_by uuid NOT NULL REFERENCES gebruiker(id),
    operator_id uuid REFERENCES operator(id),
    pc_id uuid REFERENCES pc(id),
    reason_code text NOT NULL CHECK (reason_code IN ('refused','exception_missing')),
    reason text NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX lot_contract_equipment_refusal_registration_idx ON lot_contract_equipment_refusal(registration_id);
COMMENT ON TABLE lot_contract_equipment_refusal IS
'D165: final refusal of one exact equipment request; a late duplicate of the same request stays refused.';
CREATE TRIGGER lot_contract_equipment_refusal_immutable BEFORE UPDATE OR DELETE ON lot_contract_equipment_refusal
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
REVOKE ALL ON lot_contract_equipment_refusal FROM PUBLIC;

-- Welke van deze uitzonderingen (D166) zijn voor deze registratie niet (meer) vastgelegd? Een afgesloten zaak telt wel.
CREATE FUNCTION held_input_exception_missing(p_reg uuid,p_exceptions uuid[]) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(x ORDER BY x),'[]'::jsonb) FROM (SELECT DISTINCT unnest(p_exceptions) AS x) e
     WHERE NOT EXISTS (SELECT 1 FROM execution_input_case c WHERE c.id=e.x AND c.reason_code='held_input_exception'
        AND c.source_path='/registraties/'||p_reg||'/middelen/uitzondering')
$$;
REVOKE ALL ON FUNCTION held_input_exception_missing(uuid,uuid[]) FROM PUBLIC;
COMMENT ON FUNCTION held_input_exception_missing(uuid,uuid[]) IS
'D166: supervisor exceptions a workstation relies on that are not recorded for this registration.';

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

CREATE OR REPLACE FUNCTION held_input_exception_record(p_id uuid,p_reg uuid,p_held_count integer,p_reason text,p_password text,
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
END $$;

-- Afhandelen: andere persoon dan de invoerder, reden en wachtwoord; nooit automatische verwerking.
CREATE OR REPLACE FUNCTION execution_input_case_resolve_confirmed(p_case uuid,p_decision text,p_note text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; c execution_input_case%ROWTYPE; auth text;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'execution.correct',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor beoordeling van offline invoer' USING ERRCODE='42501';
    END IF;
    IF p_decision NOT IN ('rejected','handled') THEN RAISE EXCEPTION 'Kies afgewezen of afgehandeld' USING ERRCODE='22023'; END IF;
    IF length(btrim(coalesce(p_note,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Afhandeling vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    SELECT * INTO c FROM execution_input_case WHERE id=p_case FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende offline invoerzaak' USING ERRCODE='23503'; END IF;
    -- G-163-B2 N08 (D166): een uitzondering is geen geweigerde invoer; die wordt alleen nagekeken.
    IF c.reason_code='held_input_exception' AND p_decision<>'handled' THEN
        RAISE EXCEPTION 'Een uitzondering van een ploegleider kan alleen als nagekeken worden afgesloten' USING ERRCODE='22023';
    END IF;
    IF c.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    IF c.user_id IS NOT DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Eigen geweigerde invoer wordt door een ander beoordeeld' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    UPDATE execution_input_case SET status=p_decision,resolved_by=actor,resolved_at=clock_timestamp(),resolution_note=btrim(p_note) WHERE id=p_case;
    RETURN jsonb_build_object('status',p_decision);
END $$;

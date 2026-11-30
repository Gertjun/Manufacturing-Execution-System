-- Migratie 0177: gecontroleerd conflictproces voor geweigerde offline invoer (#120.5, D124/C4).
-- Een handeling uit de offline wachtrij van een pc die de server niet regulier kan verwerken, wordt
-- centraal bewaard met de oorspronkelijke inhoud, de geauthenticeerde gebruiker en operator, pc,
-- batchreferentie, registratietijd van het apparaat, ontvangsttijd en de reden. Hetzelfde verzoek levert
-- bij herhaalde synchronisatie geen tweede zaak op. Niets wordt automatisch verwerkt of verwijderd:
-- een bevoegde, andere persoon beoordeelt en sluit de zaak met reden en wachtwoord.
SET search_path = fabriek, public;

CREATE TABLE execution_input_case (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    request_key text NOT NULL CHECK (char_length(request_key) BETWEEN 1 AND 200),
    source_path text NOT NULL CHECK (char_length(source_path) BETWEEN 1 AND 200),
    payload jsonb NOT NULL CHECK (octet_length(payload::text) <= 1048576),
    pc_id uuid REFERENCES pc(id),
    user_id uuid REFERENCES gebruiker(id),
    operator_id uuid REFERENCES operator(id),
    batchnummer text CHECK (char_length(batchnummer) <= 40),
    stapcode text CHECK (char_length(stapcode) <= 20),
    registered_at timestamptz,
    received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    http_status integer NOT NULL CHECK (http_status BETWEEN 400 AND 599),
    reason_code text NOT NULL CHECK (reason_code IN ('legacy_unplanned_batch_closed','rejected_input')),
    reason text CHECK (char_length(reason) <= 500),
    status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','rejected','handled')),
    resolved_by uuid REFERENCES gebruiker(id),
    resolved_at timestamptz,
    resolution_note text,
    UNIQUE (source_path, request_key),
    CHECK ((status = 'open') = (resolved_by IS NULL AND resolved_at IS NULL AND resolution_note IS NULL))
);
COMMENT ON TABLE execution_input_case IS 'Geweigerde offline invoer met volledige inhoud ter gecontroleerde beoordeling (D124/C4); geen automatische verwerking.';
CREATE INDEX execution_input_case_open ON execution_input_case (received_at) WHERE status = 'open';

-- Inhoud, herkomst en tijden onveranderlijk; alleen één keer open → afgehandeld; nooit verwijderen.
CREATE FUNCTION execution_input_case_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Offline invoerzaken worden niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (NEW.id,NEW.request_key,NEW.source_path,NEW.payload,NEW.pc_id,NEW.user_id,NEW.operator_id,NEW.batchnummer,NEW.stapcode,
        NEW.registered_at,NEW.received_at,NEW.http_status,NEW.reason_code,NEW.reason)
       IS DISTINCT FROM (OLD.id,OLD.request_key,OLD.source_path,OLD.payload,OLD.pc_id,OLD.user_id,OLD.operator_id,OLD.batchnummer,OLD.stapcode,
        OLD.registered_at,OLD.received_at,OLD.http_status,OLD.reason_code,OLD.reason) THEN
        RAISE EXCEPTION 'Inhoud en herkomst van een offline invoerzaak zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER execution_input_case_guard BEFORE UPDATE OR DELETE ON execution_input_case
    FOR EACH ROW EXECUTE FUNCTION execution_input_case_guard();
CREATE TRIGGER execution_input_case_audit AFTER INSERT OR UPDATE ON execution_input_case
    FOR EACH ROW EXECUTE FUNCTION recipe_procedure_audit();

-- Vastleggen door de API na een geweigerd wachtrijverzoek (buiten de teruggedraaide transactie).
-- Onbekende pc, gebruiker of operator blijft leeg; vastleggen mag niet aan herkomstdetails mislukken.
CREATE FUNCTION execution_input_case_record(p_pc uuid,p_user uuid,p_operator uuid,p_path text,p_status integer,p_reason text,
    p_payload jsonb,p_registered_at text,p_request_key text,p_batchnummer text,p_stapcode text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE id_ uuid; moment timestamptz; path text:=left(coalesce(nullif(p_path,''),'?'),200);
BEGIN
    BEGIN moment:=p_registered_at::timestamptz; EXCEPTION WHEN OTHERS THEN moment:=NULL; END;
    INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,registered_at,http_status,reason_code,reason)
    VALUES (left(p_request_key,200),path,coalesce(p_payload,'{}'::jsonb),(SELECT id FROM pc WHERE id=p_pc),(SELECT id FROM gebruiker WHERE id=p_user),
            (SELECT id FROM operator WHERE id=p_operator),left(nullif(btrim(p_batchnummer),''),40),left(nullif(btrim(p_stapcode),''),20),moment,
            least(greatest(p_status,400),599),
            CASE WHEN path='/batches' AND p_status=409 AND p_reason ILIKE '%gesloten%' THEN 'legacy_unplanned_batch_closed' ELSE 'rejected_input' END,
            left(p_reason,500))
    ON CONFLICT (source_path,request_key) DO NOTHING RETURNING id INTO id_;
    IF id_ IS NULL THEN SELECT id INTO id_ FROM execution_input_case WHERE source_path=path AND request_key=left(p_request_key,200); END IF;
    RETURN id_;
END $$;

-- Beoordelen: alleen met correctiebevoegdheid (ploegleider), persoonlijk.
CREATE FUNCTION execution_input_case_list(p_open_only boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'execution.correct',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor beoordeling van offline invoer' USING ERRCODE='42501';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'source_path',c.source_path,'payload',c.payload,'pc',p.naam,'user',g.gebruikersnaam,
        'operator',o.naam,'batchnummer',c.batchnummer,'stapcode',c.stapcode,'registered_at',c.registered_at,'received_at',c.received_at,
        'http_status',c.http_status,'reason_code',c.reason_code,'reason',c.reason,'status',c.status,
        'resolved_by',r.gebruikersnaam,'resolved_at',c.resolved_at,'resolution_note',c.resolution_note) ORDER BY c.received_at,c.id)
      FROM execution_input_case c LEFT JOIN pc p ON p.id=c.pc_id LEFT JOIN gebruiker g ON g.id=c.user_id LEFT JOIN operator o ON o.id=c.operator_id
      LEFT JOIN gebruiker r ON r.id=c.resolved_by WHERE NOT p_open_only OR c.status='open'),'[]'::jsonb);
END $$;

-- Afhandelen: andere persoon dan de invoerder, reden en wachtwoord; nooit automatische verwerking.
CREATE FUNCTION execution_input_case_resolve_confirmed(p_case uuid,p_decision text,p_note text,p_password text) RETURNS jsonb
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
    IF c.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    IF c.user_id IS NOT DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Eigen geweigerde invoer wordt door een ander beoordeeld' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    UPDATE execution_input_case SET status=p_decision,resolved_by=actor,resolved_at=clock_timestamp(),resolution_note=btrim(p_note) WHERE id=p_case;
    RETURN jsonb_build_object('status',p_decision);
END $$;

REVOKE ALL ON FUNCTION execution_input_case_guard(),execution_input_case_record(uuid,uuid,uuid,text,integer,text,jsonb,text,text,text,text),
    execution_input_case_list(boolean),execution_input_case_resolve_confirmed(uuid,text,text,text) FROM PUBLIC;

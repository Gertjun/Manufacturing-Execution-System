-- #169 pakket 1 / D167: achtergebleven invoer van een collega op een pc.
-- 1. De oorspronkelijke persoon bevestigt na inloggen met zijn wachtwoord dat de bewaarde invoer van hem is; de pc
--    verstuurt die daarna op zijn eigen naam (de server toetst elk verzoek daarna gewoon opnieuw).
-- 2. Is hij er niet, dan stuurt een ploegleider die invoer met reden en wachtwoord naar Invoer ter beoordeling: per regel
--    een open zaak met de oorspronkelijke inhoud, persoon en pc, en wie haar stuurde. Die waarden tellen niet vanzelf mee
--    en komen nooit op naam van een ander. Wie de zaak stuurde, sluit haar niet zelf af.
-- Uitbreiding: een nieuwe reden, een nieuwe kolom (leeg voor bestaande zaken) en twee nieuwe functies. De afsluitfunctie
-- krijgt één extra voorwaarde; de rest van haar tekst is gelijk aan 0280.
SET search_path=fabriek,public;

ALTER TABLE execution_input_case DROP CONSTRAINT execution_input_case_reason_code_check;
ALTER TABLE execution_input_case ADD CONSTRAINT execution_input_case_reason_code_check
    CHECK (reason_code IN ('legacy_unplanned_batch_closed','rejected_input','held_input_exception','leftover_input'));
ALTER TABLE execution_input_case ADD COLUMN submitted_by uuid REFERENCES gebruiker(id);
COMMENT ON COLUMN execution_input_case.submitted_by IS
'D167: the supervisor who sent leftover input of a colleague for review; NULL for all other cases.';
-- G-169-B1 V03: de persoon komt van de pc. De server legt vast of hij dat kan bevestigen; anders is het een bewering.
ALTER TABLE execution_input_case ADD COLUMN origin_verified boolean;
COMMENT ON COLUMN execution_input_case.origin_verified IS
'D167: for leftover input, whether the named person had a login or session on this workstation around the time the workstation gives for the input, with no login of anyone else in between; NULL for all other cases.';

-- Inhoud en herkomst blijven onveranderlijk, nu ook wie doorstuurde en of de herkomst bevestigd is (G-169-B1 V06).
CREATE OR REPLACE FUNCTION execution_input_case_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Offline invoerzaken worden niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (NEW.id,NEW.request_key,NEW.source_path,NEW.payload,NEW.pc_id,NEW.user_id,NEW.operator_id,NEW.batchnummer,NEW.stapcode,
        NEW.registered_at,NEW.received_at,NEW.http_status,NEW.reason_code,NEW.reason,NEW.submitted_by,NEW.origin_verified)
       IS DISTINCT FROM (OLD.id,OLD.request_key,OLD.source_path,OLD.payload,OLD.pc_id,OLD.user_id,OLD.operator_id,OLD.batchnummer,OLD.stapcode,
        OLD.registered_at,OLD.received_at,OLD.http_status,OLD.reason_code,OLD.reason,OLD.submitted_by,OLD.origin_verified) THEN
        RAISE EXCEPTION 'Inhoud en herkomst van een offline invoerzaak zijn onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.status<>'open' THEN RAISE EXCEPTION 'Deze zaak is al afgehandeld' USING ERRCODE='55000'; END IF;
    RETURN NEW;
END $$;

CREATE FUNCTION leftover_input_confirm(p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text;
BEGIN
    actor:=execution_transaction_actor();
    auth:=work_release_authenticate(actor,p_password);
    RETURN jsonb_build_object('status',auth);
END $$;
REVOKE ALL ON FUNCTION leftover_input_confirm(text) FROM PUBLIC;
COMMENT ON FUNCTION leftover_input_confirm(text) IS
'D167: the original person confirms with his password that leftover input on this workstation is his own.';

CREATE FUNCTION leftover_input_case_record(p_reason text,p_password text,p_pc uuid,p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; note text:=btrim(coalesce(p_reason,'')); item jsonb; prev execution_input_case%ROWTYPE;
    v_path text; v_key text; v_payload jsonb; v_user uuid; v_operator uuid; v_at timestamptz; v_reg uuid; v_product uuid;
    v_verified boolean; v_own uuid; result jsonb:='[]'::jsonb;
BEGIN
    actor:=execution_transaction_actor();
    IF length(note) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Achtergebleven invoer doorsturen vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    IF p_pc IS NULL OR jsonb_typeof(p_rows)<>'array' OR jsonb_array_length(p_rows) NOT BETWEEN 1 AND 100 THEN
        RAISE EXCEPTION 'Pc en 1 tot 100 regels vereist' USING ERRCODE='22023';
    END IF;
    -- Eerst alles toetsen, daarna pas het wachtwoord: een ongeldig verzoek telt geen poging.
    FOR item IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
        v_path:=item->>'path'; v_key:=item->>'request_key'; v_payload:=item->'payload';
        -- Precies de paden die een pc in de wachtrij zet (G-169-B1 V02).
        IF v_path IS NULL OR v_path !~ '^(/(registraties|batches|lots|stilstand|overdracht)|/registraties/[0-9a-f-]{36}/(waarden|grondstoffen|instructies|afronden|middelen/gemeld)|/stilstand/[0-9a-f-]{36}/einde)$'
           OR char_length(v_path)>200 OR v_key IS NULL OR char_length(v_key) NOT BETWEEN 1 AND 200
           OR jsonb_typeof(v_payload) IS DISTINCT FROM 'object' OR octet_length(v_payload::text)>1048576 THEN
            RAISE EXCEPTION 'Ongeldige regel achtergebleven invoer' USING ERRCODE='22023';
        END IF;
        -- D166: inhoud met een wachtwoord of token wordt nooit als zaak bewaard.
        IF v_payload::text ~* '"[^"]*(wachtwoord|password|passphrase|authorization|token|sessionproof|secret)[^"]*"\s*:' THEN
            RAISE EXCEPTION 'Deze invoer bevat een wachtwoord of token en wordt niet bewaard' USING ERRCODE='22023';
        END IF;
        BEGIN
            v_user:=nullif(item->>'user_id','')::uuid; v_operator:=nullif(item->>'operator_id','')::uuid;
            v_at:=nullif(item->>'registered_at','')::timestamptz;
        EXCEPTION WHEN others THEN RAISE EXCEPTION 'Ongeldige regel achtergebleven invoer' USING ERRCODE='22023'; END;
        IF v_user IS NOT DISTINCT FROM actor THEN
            RAISE EXCEPTION 'Eigen invoer bevestig je zelf met je wachtwoord' USING ERRCODE='42501';
        END IF;
        IF v_user IS NOT NULL AND NOT EXISTS (SELECT 1 FROM gebruiker WHERE id=v_user) THEN
            RAISE EXCEPTION 'Onbekende oorspronkelijke persoon' USING ERRCODE='23503';
        END IF;
        -- G-169-B2 N02: een naam zonder eigen account (D53) of een naam zonder meegestuurde persoon gaat als onbevestigde
        -- zaak door. Alleen een naam die bij het account van een ander hoort, of een onbekende naam, wordt geweigerd.
        IF v_operator IS NOT NULL THEN
            SELECT o.gebruiker_id INTO v_own FROM operator o WHERE o.id=v_operator;
            IF NOT FOUND OR (v_own IS NOT NULL AND v_user IS NOT NULL AND v_own<>v_user) THEN
                RAISE EXCEPTION 'Oorspronkelijke persoon en naam horen niet bij elkaar' USING ERRCODE='23503';
            END IF;
            IF v_own IS NOT DISTINCT FROM actor THEN
                RAISE EXCEPTION 'Eigen invoer bevestig je zelf met je wachtwoord' USING ERRCODE='42501';
            END IF;
        END IF;
        -- Bevoegdheid voor het product van de registratie uit het pad; anders (start, batch, lot, stilstand, overdracht) een
        -- bevoegdheid voor alle producten. De inhoud van de pc bepaalt de bevoegdheid nooit (G-169-B1 V02).
        v_reg:=substring(v_path from '^/registraties/([0-9a-f-]{36})/')::uuid;
        v_product:=(SELECT product_id FROM stapregistratie WHERE id=v_reg);
        IF authorization_permits(actor,'execution.correct',NULL,v_product,NULL) IS NOT TRUE THEN
            RAISE EXCEPTION 'Geen actuele bevoegdheid om achtergebleven invoer door te sturen' USING ERRCODE='42501';
        END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc) THEN RAISE EXCEPTION 'Onbekende pc' USING ERRCODE='23503'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
        v_path:=item->>'path'; v_key:=item->>'request_key'; v_payload:=item->'payload';
        v_user:=nullif(item->>'user_id','')::uuid; v_operator:=nullif(item->>'operator_id','')::uuid;
        v_at:=nullif(item->>'registered_at','')::timestamptz;
        -- G-169-B1 V03, G-169-B2 N01 en G-169-B3 N04/N05: werkte deze persoon volgens de server op deze pc rond het tijdstip
        -- van de invoer? Telt: zijn laatste geslaagde inlog of sessie op deze pc die toen liep (een inlog tot 12 uur ervoor,
        -- de langste sessie, of een sessie tot haar einde; 15 minuten speling voor de klok van de pc), mits er tussen die
        -- inlog en het tijdstip niemand anders op deze pc inlogde. Een tijdstip in de toekomst of zonder tijdstip, een gedeeld
        -- account (D6/D53), een naam zonder eigen account of een naam die niet bij de persoon hoort, bevestigt niets. Zo niet,
        -- dan blijft het een bewering van de pc.
        v_own:=(SELECT o.gebruiker_id FROM operator o WHERE o.id=v_operator);
        v_verified:=CASE WHEN v_user IS NULL OR v_at IS NULL OR v_at>clock_timestamp()+interval '15 minutes'
                OR (v_operator IS NOT NULL AND v_own IS DISTINCT FROM v_user)
                OR EXISTS (SELECT 1 FROM gebruiker g WHERE g.id=v_user AND g.gedeeld) THEN false ELSE
            coalesce((WITH ev AS (
                    SELECT g.id AS user_id,ip.op AS started,ip.op+interval '12 hours' AS ended
                      FROM inlogpoging ip JOIN pc p ON p.naam=ip.pc JOIN gebruiker g ON lower(g.gebruikersnaam)=lower(ip.gebruikersnaam)
                     WHERE p.id=p_pc AND ip.uitkomst='gelukt'
                    UNION ALL
                    SELECT es.user_id,es.issued_at,es.expires_at FROM execution_session es WHERE es.pc_id=p_pc)
                SELECT NOT EXISTS (SELECT 1 FROM ev other WHERE other.user_id<>v_user
                        AND other.started>mine.started AND other.started<=v_at)
                  FROM ev mine WHERE mine.user_id=v_user
                   AND mine.started<=v_at+interval '15 minutes' AND mine.ended>=v_at-interval '15 minutes'
                 ORDER BY mine.started DESC LIMIT 1),false) END;
        SELECT * INTO prev FROM execution_input_case WHERE source_path=v_path AND request_key=v_key FOR UPDATE;
        IF FOUND THEN
            -- Hetzelfde verzoek nog eens: dezelfde zaak. Iets anders onder dezelfde sleutel: weigeren.
            IF (prev.reason_code,prev.payload,prev.user_id,prev.operator_id,prev.pc_id) IS DISTINCT FROM
               ('leftover_input'::text,v_payload,v_user,v_operator,p_pc) THEN
                RAISE EXCEPTION 'Voor deze invoer bestaat al een andere zaak' USING ERRCODE='23505';
            END IF;
        ELSE
            INSERT INTO execution_input_case(request_key,source_path,payload,pc_id,user_id,operator_id,batchnummer,stapcode,
                registered_at,http_status,reason_code,reason,submitted_by,origin_verified)
            VALUES (v_key,v_path,v_payload,p_pc,v_user,v_operator,
                left(coalesce(v_payload->>'batchnummer',v_payload->>'lotnummer'),40),left(v_payload->>'stapcode',20),
                v_at,409,'leftover_input',note,actor,v_verified)
            RETURNING * INTO prev;
        END IF;
        result:=result||jsonb_build_object('path',v_path,'request_key',v_key,'case_id',prev.id,'case_status',prev.status);
    END LOOP;
    RETURN jsonb_build_object('status','recorded','cases',result);
END $$;
REVOKE ALL ON FUNCTION leftover_input_case_record(text,text,uuid,jsonb) FROM PUBLIC;
COMMENT ON FUNCTION leftover_input_case_record(text,text,uuid,jsonb) IS
'D167: a supervisor sends leftover input of an absent colleague, with reason and password, to review; never processed automatically.';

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
    -- D167: wie achtergebleven invoer doorstuurde, sluit die zaak niet zelf af.
    IF c.submitted_by IS NOT DISTINCT FROM actor THEN
        RAISE EXCEPTION 'Doorgestuurde invoer wordt door een ander beoordeeld' USING ERRCODE='42501';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    UPDATE execution_input_case SET status=p_decision,resolved_by=actor,resolved_at=clock_timestamp(),resolution_note=btrim(p_note) WHERE id=p_case;
    RETURN jsonb_build_object('status',p_decision);
END $$;

-- De beoordelaar ziet ook wie achtergebleven invoer doorstuurde (nieuw veld; de overige velden zijn gelijk aan 0177).
CREATE OR REPLACE FUNCTION execution_input_case_list(p_open_only boolean) RETURNS jsonb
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
        'resolved_by',r.gebruikersnaam,'resolved_at',c.resolved_at,'resolution_note',c.resolution_note,'submitted_by',s.gebruikersnaam,
        'origin_verified',c.origin_verified) ORDER BY c.received_at,c.id)
      FROM execution_input_case c LEFT JOIN pc p ON p.id=c.pc_id LEFT JOIN gebruiker g ON g.id=c.user_id LEFT JOIN operator o ON o.id=c.operator_id
      LEFT JOIN gebruiker r ON r.id=c.resolved_by LEFT JOIN gebruiker s ON s.id=c.submitted_by WHERE NOT p_open_only OR c.status='open'),'[]'::jsonb);
END $$;

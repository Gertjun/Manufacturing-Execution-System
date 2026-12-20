-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

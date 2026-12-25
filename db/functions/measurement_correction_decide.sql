-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Beoordelen door iemand anders, met eigen wachtwoord. Een onjuist wachtwoord telt mee en komt als uitkomst terug.
CREATE FUNCTION measurement_correction_decide(p_request uuid,p_decision text,p_reason text,p_password text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); q measurement_correction_request%ROWTYPE; d measurement_correction_decision%ROWTYPE;
    login record; account text; still_open boolean; replacement uuid;
BEGIN
    IF p_decision IS NULL OR p_decision NOT IN ('accepted','rejected') THEN RAISE EXCEPTION 'Kies goedkeuren of afwijzen' USING ERRCODE='22023'; END IF;
    IF length(coalesce(p_reason,''))>500 OR (p_decision='rejected' AND length(btrim(coalesce(p_reason,'')))<3) THEN
        RAISE EXCEPTION 'Geef een reden van 3 tot 500 tekens' USING ERRCODE='22023';
    END IF;
    SELECT * INTO q FROM measurement_correction_request WHERE id=p_request;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende melding' USING ERRCODE='23503'; END IF;
    IF NOT measurement_permits(actor,'inspection.decide',q.registration_id) THEN
        RAISE EXCEPTION 'Alleen iemand met beslisrecht van Kwaliteit beoordeelt een tikfout' USING ERRCODE='42501';
    END IF;
    IF q.requested_by=actor THEN RAISE EXCEPTION 'Je kunt je eigen melding niet beoordelen; dat doet iemand anders van Kwaliteit' USING ERRCODE='42501'; END IF;
    SELECT gebruikersnaam INTO account FROM gebruiker WHERE id=actor;
    SELECT * INTO login FROM inloggen(account,p_password,NULL);
    IF login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF login.id IS DISTINCT FROM actor THEN RETURN 'denied'; END IF;
    still_open:=measurement_quality_open(q.registration_id);
    SELECT * INTO d FROM measurement_correction_decision WHERE request_id=p_request;
    IF FOUND THEN
        IF d.decision=p_decision AND d.decided_by=actor THEN RETURN 'decided'; END IF;
        RAISE EXCEPTION 'Deze melding is al afgehandeld' USING ERRCODE='55000';
    END IF;
    IF p_decision='accepted' THEN
        IF NOT still_open THEN RAISE EXCEPTION 'Over deze stap is al beslist; de waarde verandert niet meer' USING ERRCODE='55000'; END IF;
        IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=q.value_id) THEN
            RAISE EXCEPTION 'De waarde is intussen gewijzigd; wijs deze melding af' USING ERRCODE='55000';
        END IF;
        PERFORM set_config('fabriek.conflict','aan',true);
        INSERT INTO waarde(stapregistratie_id,veld_id,setting,gemeten,vervangt_waarde_id,correctie_reden,gecorrigeerd_door)
        VALUES(q.registration_id,q.field_id,q.setting,q.measured,q.value_id,
               'Tikfout gemeld door '||(SELECT gebruikersnaam FROM gebruiker WHERE id=q.requested_by)||': '||q.reason,actor) RETURNING id INTO replacement;
        PERFORM set_config('fabriek.conflict','uit',true);
    END IF;
    INSERT INTO measurement_correction_decision(request_id,decision,reason,decided_by,replacement_value_id)
    VALUES(p_request,p_decision,nullif(btrim(coalesce(p_reason,'')),''),actor,replacement);
    RETURN 'decided';
END $$;

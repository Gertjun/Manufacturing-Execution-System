-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION measurement_correction_report(p_id uuid,p_value uuid,p_setting numeric,p_measured numeric,p_reason text,p_pc uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); measurement waarde%ROWTYPE; existing measurement_correction_request%ROWTYPE;
    field veld%ROWTYPE; r stapregistratie%ROWTYPE; subject_batch text; subject_lot text;
BEGIN
    IF p_id IS NULL OR p_measured IS NULL OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Geef de juiste waarde en een reden van 3 tot 500 tekens' USING ERRCODE='22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN RAISE EXCEPTION 'Actief werkstation vereist' USING ERRCODE='42501'; END IF;
    SELECT * INTO measurement FROM waarde WHERE id=p_value;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende meting' USING ERRCODE='23503'; END IF;
    SELECT * INTO field FROM veld WHERE id=measurement.veld_id;
    IF field.gemeten_door<>'kwaliteit' THEN
        RAISE EXCEPTION 'Deze waarde is niet door Kwaliteit gemeten; een ploegleider kan haar corrigeren' USING ERRCODE='22023';
    END IF;
    IF NOT (measurement_permits(actor,'inspection.record',measurement.stapregistratie_id)
         OR measurement_permits(actor,'inspection.decide',measurement.stapregistratie_id)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om een tikfout in deze meting te melden' USING ERRCODE='42501';
    END IF;
    IF NOT measurement_quality_open(measurement.stapregistratie_id) THEN
        SELECT * INTO existing FROM measurement_correction_request WHERE id=p_id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Over deze stap is al beslist; de waarde verandert niet meer. Geef een toelichting of laat herbewerken' USING ERRCODE='55000'; END IF;
    ELSE SELECT * INTO existing FROM measurement_correction_request WHERE id=p_id;
    END IF;
    IF existing.id IS NOT NULL THEN
        IF (existing.value_id,existing.setting,existing.measured,existing.reason,existing.requested_by) IS NOT DISTINCT FROM (p_value,p_setting,p_measured,btrim(p_reason),actor) THEN RETURN; END IF;
        RAISE EXCEPTION 'Dit nummer hoort bij een andere melding' USING ERRCODE='23505';
    END IF;
    IF (field.soort='procesparameter')<>(p_setting IS NOT NULL) THEN RAISE EXCEPTION 'De instelling hoort alleen bij een procesparameter' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=p_value) THEN
        RAISE EXCEPTION 'Deze waarde is intussen gewijzigd; open de registratie opnieuw' USING ERRCODE='55000';
    END IF;
    IF measurement.gemeten=p_measured AND measurement.setting IS NOT DISTINCT FROM p_setting THEN
        RAISE EXCEPTION 'De juiste waarde is gelijk aan wat er staat' USING ERRCODE='22023';
    END IF;
    IF EXISTS (SELECT 1 FROM invoerconflict c WHERE c.stapregistratie_id=measurement.stapregistratie_id AND c.veld_id=measurement.veld_id AND c.status='open') THEN
        RAISE EXCEPTION 'Dit veld is twee keer ingevuld; kies eerst welke waarde blijft' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM measurement_correction_request q WHERE q.registration_id=measurement.stapregistratie_id AND q.field_id=measurement.veld_id
                AND NOT EXISTS (SELECT 1 FROM measurement_correction_decision d WHERE d.request_id=q.id)) THEN
        RAISE EXCEPTION 'Voor dit veld staat al een melding open' USING ERRCODE='55000';
    END IF;
    INSERT INTO measurement_correction_request(id,value_id,registration_id,field_id,setting,measured,reason,requested_by,pc_id)
    VALUES(p_id,p_value,measurement.stapregistratie_id,measurement.veld_id,p_setting,p_measured,btrim(p_reason),actor,p_pc);
    SELECT * INTO r FROM stapregistratie WHERE id=measurement.stapregistratie_id;
    SELECT batchnummer INTO subject_batch FROM batch WHERE id=r.batch_id;
    SELECT lotnummer INTO subject_lot FROM lot WHERE id=r.lot_id;
    INSERT INTO melding(soort,ernst,tekst,batchnummer,lotnummer,product_id,voor_rollen,bron_id)
    VALUES('conflict','let_op',format('%s %s, veld %s: tikfout gemeld door %s (staat: %s, gemeld: %s). Iemand anders van Kwaliteit beoordeelt dit in het invoerscherm.',
             (SELECT code FROM processtap WHERE id=r.processtap_id),coalesce(subject_batch,subject_lot),field.code,
             (SELECT gebruikersnaam FROM gebruiker WHERE id=actor),measurement.gemeten,p_measured),
           subject_batch,subject_lot,r.product_id,ARRAY['kwaliteit'],p_id);
END $$;

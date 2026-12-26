-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION measurement_note_add(p_id uuid,p_value uuid,p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); measurement waarde%ROWTYPE; existing measurement_note%ROWTYPE; quality boolean;
BEGIN
    IF p_id IS NULL OR length(btrim(coalesce(p_note,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Geef een toelichting van 3 tot 500 tekens' USING ERRCODE='22023';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('measurement_note:'||p_id,0));
    SELECT * INTO existing FROM measurement_note WHERE id=p_id;
    IF FOUND THEN
        IF (existing.value_id,existing.written_by,existing.note) IS NOT DISTINCT FROM (p_value,actor,btrim(p_note)) THEN RETURN; END IF;
        RAISE EXCEPTION 'Dit nummer hoort bij een andere toelichting' USING ERRCODE='23505';
    END IF;
    SELECT * INTO measurement FROM waarde WHERE id=p_value;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende meting' USING ERRCODE='23503'; END IF;
    SELECT gemeten_door='kwaliteit' INTO quality FROM veld WHERE id=measurement.veld_id;
    IF NOT (measurement_permits(actor,CASE WHEN quality THEN 'inspection.record' ELSE 'execution.record' END,measurement.stapregistratie_id)
         OR measurement_permits(actor,CASE WHEN quality THEN 'inspection.decide' ELSE 'execution.correct' END,measurement.stapregistratie_id)) THEN
        RAISE EXCEPTION 'Geen bevoegdheid om deze afwijking toe te lichten' USING ERRCODE='42501';
    END IF;
    IF measurement.markering='ok' THEN RAISE EXCEPTION 'Deze meting valt binnen de grenzen; een toelichting is niet nodig' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM waarde_actueel WHERE id=p_value) THEN
        RAISE EXCEPTION 'Deze waarde is intussen gewijzigd; open de registratie opnieuw' USING ERRCODE='55000';
    END IF;
    INSERT INTO measurement_note(id,value_id,note,written_by) VALUES(p_id,p_value,btrim(p_note),actor);
END $$;

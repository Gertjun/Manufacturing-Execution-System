-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION measurement_correction_withdraw(p_request uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); q measurement_correction_request%ROWTYPE; d measurement_correction_decision%ROWTYPE;
BEGIN
    SELECT * INTO q FROM measurement_correction_request WHERE id=p_request;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende melding' USING ERRCODE='23503'; END IF;
    IF q.requested_by<>actor THEN RAISE EXCEPTION 'Alleen wie de tikfout meldde, trekt de melding in' USING ERRCODE='42501'; END IF;
    PERFORM measurement_quality_open(q.registration_id);
    SELECT * INTO d FROM measurement_correction_decision WHERE request_id=p_request;
    IF FOUND THEN
        IF d.decision='withdrawn' THEN RETURN; END IF;
        RAISE EXCEPTION 'Deze melding is al afgehandeld' USING ERRCODE='55000';
    END IF;
    INSERT INTO measurement_correction_decision(request_id,decision,decided_by) VALUES(p_request,'withdrawn',actor);
END $$;

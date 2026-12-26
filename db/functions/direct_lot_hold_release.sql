-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION direct_lot_hold_release(p_id uuid,p_hold uuid,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; h lot_execution_hold%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_hold IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en vasthouden vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    PERFORM 1 FROM lot WHERE id=(SELECT lot_id FROM lot_execution_hold WHERE id=p_hold) FOR UPDATE;
    SELECT * INTO h FROM lot_execution_hold WHERE id=p_hold FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend vasthouden' USING ERRCODE='23503'; END IF;
    IF NOT control_recipe_change_permits(actor,'execution.hold',h.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot vrij te geven' USING ERRCODE='42501';
    END IF;
    IF h.release_request_id=p_id AND h.released_by=actor THEN RETURN jsonb_build_object('status','replayed','id',h.id); END IF;
    IF h.released_at IS NOT NULL THEN RAISE EXCEPTION 'Dit lot is al vrijgegeven' USING ERRCODE='55000'; END IF;
    UPDATE lot_execution_hold SET release_request_id=p_id,release_reason=btrim(p_reason),released_by=actor,released_at=clock_timestamp() WHERE id=p_hold;
    RETURN jsonb_build_object('status','released','id',h.id);
END $$;

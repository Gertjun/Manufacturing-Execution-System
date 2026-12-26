-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION direct_lot_hold_set(p_id uuid,p_number text,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev lot_execution_hold%ROWTYPE; l lot%ROWTYPE; j job_order%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_number IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en lot vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    SELECT * INTO l FROM lot WHERE lotnummer=p_number FOR UPDATE;
    SELECT * INTO prev FROM lot_execution_hold WHERE id=p_id;
    IF FOUND THEN
        IF prev.lot_id IS DISTINCT FROM l.id OR prev.held_by<>actor THEN RAISE EXCEPTION 'Verzoek-ID hoort bij een ander verzoek' USING ERRCODE='23505'; END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    IF l.direct_product_id IS NULL THEN RAISE EXCEPTION 'Alleen een lot zonder batches wordt zo vastgehouden' USING ERRCODE='55000'; END IF;
    SELECT * INTO j FROM job_order WHERE lot_id=l.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.hold',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot vast te houden' USING ERRCODE='42501';
    END IF;
    IF l.status<>'in_productie' OR j.status NOT IN ('in_execution','completed') THEN
        RAISE EXCEPTION 'Alleen een gestart lot dat nog loopt kan worden vastgehouden' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_execution_hold WHERE lot_id=l.id AND released_at IS NULL) THEN
        RAISE EXCEPTION 'Lot % wordt al vastgehouden',l.lotnummer USING ERRCODE='55000';
    END IF;
    INSERT INTO lot_execution_hold(id,lot_id,job_order_id,reason,held_by) VALUES (p_id,l.id,j.id,btrim(p_reason),actor);
    RETURN jsonb_build_object('status','held','id',p_id);
END $$;

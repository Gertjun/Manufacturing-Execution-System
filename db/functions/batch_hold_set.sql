-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION batch_hold_set(p_id uuid,p_batch uuid,p_reason text,p_password text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; auth text; prev batch_execution_hold%ROWTYPE; cr control_recipe%ROWTYPE; j job_order%ROWTYPE; b batch%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR p_batch IS NULL THEN RAISE EXCEPTION 'Verzoek-ID en batch vereist' USING ERRCODE='22023'; END IF;
    IF char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Geef een reden (3 tot 2000 tekens)' USING ERRCODE='22023';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    SELECT * INTO prev FROM batch_execution_hold WHERE id=p_id;
    IF FOUND THEN
        IF prev.batch_id<>p_batch OR prev.held_by<>actor THEN
            RAISE EXCEPTION 'Verzoek-ID hoort bij een ander verzoek' USING ERRCODE='23505';
        END IF;
        RETURN jsonb_build_object('status','replayed','id',prev.id);
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF NOT FOUND THEN RAISE EXCEPTION 'Deze batch heeft geen Control Recipe' USING ERRCODE='55000'; END IF;
    -- Lockvolgorde gelijk aan de batchstart: job order, dan Control Recipe (exclusief tegen de start van een stap).
    SELECT * INTO j FROM job_order WHERE id=cr.job_order_id FOR UPDATE;
    PERFORM 1 FROM control_recipe WHERE id=cr.id FOR UPDATE;
    IF NOT control_recipe_change_permits(actor,'execution.hold',j.id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om deze batch vast te houden' USING ERRCODE='42501';
    END IF;
    SELECT * INTO b FROM batch WHERE id=p_batch;
    -- 07 (D177): na voltooiing alleen zolang er een herbewerking loopt.
    IF b.status NOT IN ('in_productie','in_beoordeling')
       OR NOT (j.status='in_execution' OR (j.status='completed' AND batch_rework(b.id) IS NOT NULL)) THEN
        RAISE EXCEPTION 'Alleen een gestarte, lopende batch of een batch met een open herbewerking kan worden vastgehouden' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=p_batch AND h.released_at IS NULL) THEN
        RAISE EXCEPTION 'Batch % wordt al vastgehouden', b.batchnummer USING ERRCODE='55000';
    END IF;
    INSERT INTO batch_execution_hold(id,batch_id,job_order_id,reason,held_by) VALUES (p_id,p_batch,j.id,btrim(p_reason),actor);
    RETURN jsonb_build_object('status','held','id',p_id);
END $$;

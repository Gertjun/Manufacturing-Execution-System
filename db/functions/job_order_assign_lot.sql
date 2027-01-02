-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Indelen, wisselen of uit een lot halen. p_expected_request is het lot dat het scherm toonde.
CREATE FUNCTION job_order_assign_lot(p_job uuid,p_expected_request uuid,p_request uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; no integer; seq integer; code text;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    IF p_request IS NOT NULL AND NOT EXISTS (SELECT 1 FROM work_request WHERE id=p_request) THEN
        RAISE EXCEPTION 'Onbekend lot' USING ERRCODE='23503';
    END IF;
    -- Zelfde slotvolgorde als plannen, uitgeven en lotvorming: orders, lots, batch, job order.
    PERFORM 1 FROM production_order WHERE id=j.production_order_id
        OR id IN (SELECT production_order_id FROM work_request WHERE id IN (j.work_request_id,p_request)) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id IN (j.work_request_id,p_request) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF NOT job_order_lot_permits(actor,p_job,p_request) OR NOT job_order_lot_permits(actor,p_job,j.work_request_id) THEN
        RAISE EXCEPTION 'Batches indelen doet de planner of de ploegleider' USING ERRCODE='42501';
    END IF;
    IF j.work_request_id IS DISTINCT FROM p_expected_request THEN
        RAISE EXCEPTION 'De batch is intussen anders ingedeeld' USING ERRCODE='40001';
    END IF;
    IF p_request IS NOT DISTINCT FROM j.work_request_id THEN
        RAISE EXCEPTION 'De batch is al zo ingedeeld' USING ERRCODE='22023';
    END IF;
    IF j.work_request_id IS NOT NULL AND btrim(coalesce(p_reason,''))='' THEN
        RAISE EXCEPTION 'Een ingedeelde batch wisselen vereist een reden' USING ERRCODE='23514';
    END IF;
    seq:=j.sequence;
    IF EXISTS (SELECT 1 FROM job_order x WHERE x.work_request_id=p_request AND x.sequence=seq AND x.status<>'cancelled') THEN
        SELECT max(x.sequence)+1 INTO seq FROM job_order x WHERE x.work_request_id=p_request AND x.status<>'cancelled';
    END IF;
    SELECT coalesce(max(assignment_no),0)+1 INTO no FROM job_order_lot_assignment WHERE job_order_id=p_job;
    PERFORM set_config('fabriek.job_lot_assignment','on',true);
    UPDATE job_order SET work_request_id=p_request,sequence=seq WHERE id=p_job;
    PERFORM set_config('fabriek.job_lot_assignment','',true);
    INSERT INTO job_order_lot_assignment(job_order_id,assignment_no,from_work_request_id,to_work_request_id,reason,assigned_by)
    VALUES (p_job,no,j.work_request_id,p_request,nullif(btrim(p_reason),''),actor);
    SELECT w.code INTO code FROM work_request w WHERE w.id=p_request;
    RETURN jsonb_build_object('work_request_id',p_request,'work_request_code',code);
END $$;

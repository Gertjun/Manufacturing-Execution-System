-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.work_release_cancel_confirmed(p_job uuid, p_expected integer, p_reason text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF num_nonnulls(j.batch_id,j.lot_id)=0 OR j.status NOT IN ('planned','dispatched') THEN
        RAISE EXCEPTION 'Alleen vrijgegeven of eerder vrijgegeven werk wordt zo geannuleerd' USING ERRCODE='55000';
    END IF;
    IF length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
        RAISE EXCEPTION 'Annulering vereist een reden van 3 tot 500 tekens' USING ERRCODE='23514';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    n:=j.change_no;
    IF j.status='dispatched' THEN
        d:=job_order_active_dispatch(p_job);
        INSERT INTO job_dispatch_revocation(dispatch_id,revoked_by,reason) VALUES (d.id,actor,btrim(p_reason));
        UPDATE job_order SET status='planned',change_no=n+1 WHERE id=p_job RETURNING change_no INTO n;
        INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (p_job,n,'dispatched','planned',actor,btrim(p_reason));
    END IF;
    UPDATE job_order SET status='cancelled',change_no=n+1 WHERE id=p_job RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_job,n,'planned','cancelled',actor,btrim(p_reason));
    UPDATE batch SET status='vervallen',vervallen_reden=btrim(p_reason) WHERE id=j.batch_id;
    IF j.lot_id IS NOT NULL THEN
        PERFORM direct_lot_request_cancel(j.work_request_id,actor,p_reason);
        UPDATE lot SET status='vervallen' WHERE id=j.lot_id;
    END IF;
    RETURN jsonb_build_object('status','cancelled','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id),'lotnummer',(SELECT lotnummer FROM lot WHERE id=j.lot_id));
END $function$;

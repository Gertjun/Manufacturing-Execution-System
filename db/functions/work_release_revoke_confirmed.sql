-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.work_release_revoke_confirmed(p_job uuid, p_expected integer, p_reason text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; actor uuid; auth text; d job_dispatch%ROWTYPE; n integer;
BEGIN
    j:=work_release_revoke_lock(p_job,p_expected);
    actor:=execution_transaction_actor();
    IF j.status<>'dispatched' THEN RAISE EXCEPTION 'Alleen vrijgegeven werk wordt ingetrokken' USING ERRCODE='55000'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Intrekking vereist een reden' USING ERRCODE='23514'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    d:=job_order_active_dispatch(p_job);
    INSERT INTO job_dispatch_revocation(dispatch_id,revoked_by,reason) VALUES (d.id,actor,btrim(p_reason));
    UPDATE job_order SET status='planned',change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_job,n,'dispatched','planned',actor,btrim(p_reason));
    RETURN jsonb_build_object('status','revoked','change_no',n,'batchnummer',(SELECT batchnummer FROM batch WHERE id=j.batch_id),'lotnummer',(SELECT lotnummer FROM lot WHERE id=j.lot_id));
END $function$;

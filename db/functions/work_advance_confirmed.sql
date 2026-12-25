-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.work_advance_confirmed(p_request uuid, p_job uuid, p_expected integer, p_reason text, p_password text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; auth text; j job_order%ROWTYPE; product uuid; prev job_order_advance%ROWTYPE; shift record; f text[]; nr text; result job_order_advance%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF p_request IS NULL THEN RAISE EXCEPTION 'Verzoek-ID vereist' USING ERRCODE='22023'; END IF;
    -- Zelfde slotvolgorde als de werkuitgifte: order, work request, batch, job order.
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=j.work_request_id FOR UPDATE;
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    PERFORM 1 FROM lot WHERE id=(SELECT lot_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.release',planning_area_code(j.hierarchy_id),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Werk naar voren halen doet de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT * INTO prev FROM job_order_advance WHERE id=p_request;
    IF FOUND THEN
        IF prev.advanced_by<>actor OR prev.job_order_id<>p_job THEN RAISE EXCEPTION 'Verzoek-ID hoort bij een ander besluit' USING ERRCODE='23505'; END IF;
        RETURN jsonb_build_object('status','replayed','valid_until',prev.valid_until,'shift_name',prev.shift_name);
    END IF;
    IF j.change_no IS DISTINCT FROM p_expected THEN RAISE EXCEPTION 'De batch is ondertussen gewijzigd' USING ERRCODE='40001'; END IF;
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Naar voren halen vereist een reden' USING ERRCODE='23514'; END IF;
    SELECT naam,eind_op INTO shift FROM ploeg_van(clock_timestamp());
    IF NOT FOUND THEN RAISE EXCEPTION 'Er loopt nu geen dienst; werk naar voren halen kan alleen binnen een dienst' USING ERRCODE='55000'; END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    f:=work_advance_findings(p_job);
    IF cardinality(f)>0 THEN RETURN jsonb_build_object('status','blocked','blockers',to_jsonb(f)); END IF;
    INSERT INTO job_order_advance(id,job_order_id,dispatch_id,planned_start,shift_name,advanced_by,valid_until,reason)
    VALUES (p_request,p_job,(job_order_active_dispatch(p_job)).id,j.planned_start,shift.naam,actor,shift.eind_op,btrim(p_reason)) RETURNING * INTO result;
    SELECT batchnummer INTO nr FROM batch WHERE id=j.batch_id;
    IF j.lot_id IS NOT NULL THEN SELECT lotnummer INTO nr FROM lot WHERE id=j.lot_id; END IF;
    INSERT INTO melding(soort,ernst,tekst,batchnummer,lotnummer,product_id,voor_rollen,bron_id)
    VALUES ('vervroegd','info',format('%s naar voren gehaald door %s (gepland %s): %s',nr,(SELECT gebruikersnaam FROM gebruiker WHERE id=actor),
            to_char(j.planned_start AT TIME ZONE fabriekstijdzone(),'DD-MM HH24:MI'),btrim(p_reason)),CASE WHEN j.lot_id IS NULL THEN nr END,CASE WHEN j.lot_id IS NOT NULL THEN nr END,product,ARRAY['planner','productiemanager'],result.id);
    RETURN jsonb_build_object('status','advanced','valid_until',result.valid_until,'shift_name',result.shift_name,'batchnummer',CASE WHEN j.lot_id IS NULL THEN nr END,'lotnummer',CASE WHEN j.lot_id IS NOT NULL THEN nr END);
END $function$;

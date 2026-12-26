-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.planning_job_lot_options(p_job uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE actor uuid; j job_order%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    IF NOT job_order_lot_permits(actor,p_job,j.work_request_id) THEN
        RAISE EXCEPTION 'Batches indelen doet de planner of de ploegleider' USING ERRCODE='42501';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    -- D199: een rechtstreeks lot bestaat niet uit batches.
    IF EXISTS (SELECT 1 FROM work_request WHERE id=j.work_request_id AND production_mode='direct_lot') THEN
        RETURN jsonb_build_object('current_work_request_id',j.work_request_id,'lots','[]'::jsonb);
    END IF;
    RETURN jsonb_build_object('current_work_request_id',j.work_request_id,
        'lots',coalesce((SELECT jsonb_agg(jsonb_build_object('id',w.id,'code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'production_order_code',o.code,'hierarchy_code',h.code,
                'nominal_batch_count',w.nominal_batch_count,
                'batch_count',(SELECT count(*) FROM job_order x WHERE x.work_request_id=w.id AND x.status<>'cancelled')) ORDER BY w.code)
            FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN equipment_hierarchy h ON h.id=w.hierarchy_id
           WHERE w.status='planned' AND w.production_mode='batches' AND o.product_id=product AND w.id IS DISTINCT FROM j.work_request_id
             AND job_order_lot_permits(actor,p_job,w.id)),'[]'::jsonb));
END $function$;

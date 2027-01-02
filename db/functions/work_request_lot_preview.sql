-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION work_request_lot_preview(p_wr uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH evidence AS MATERIALIZED (SELECT * FROM work_request_lot_batch_evidence(p_wr))
    SELECT jsonb_build_object('work_request_id',w.id,'code',w.code,'lot_number',(SELECT n.number FROM lot_number n WHERE n.work_request_id=w.id),'product',p.code,
        'nominal_batch_count',w.nominal_batch_count,'status',w.status,
        'approval_required',coalesce(lr.deviation_approval_required,false),
        'batches',coalesce((SELECT jsonb_agg(jsonb_build_object('batchnummer',e.batch_number,'job_order_code',e.job_code,
                    'job_status',e.job_status,'production_order_code',(SELECT x.code FROM job_order j JOIN production_order x ON x.id=j.production_order_id WHERE j.code=e.job_code),'batch_status',e.batch_status,'ready',e.ready) ORDER BY e.sequence_no) FROM evidence e),'[]'::jsonb),
        'blockers',to_jsonb(array_remove(ARRAY[
            CASE WHEN w.status<>'planned' THEN 'not_open' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status IN ('planned','dispatched','in_execution')) THEN 'job_orders_open' END,
            CASE WHEN NOT EXISTS (SELECT 1 FROM evidence e WHERE e.ready) THEN 'no_completed_batch' END,
            CASE WHEN EXISTS (SELECT 1 FROM evidence e WHERE e.job_status='completed'
                               AND e.batch_status IS DISTINCT FROM 'afgekeurd' AND NOT e.ready) THEN 'batch_not_ready' END,
            -- D188: een lotcontract neemt alle batches van het lot mee; een afgekeurde batch moet er eerst uit.
            CASE WHEN EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=w.id)
                  AND EXISTS (SELECT 1 FROM evidence e WHERE e.job_status='completed' AND e.batch_status='afgekeurd') THEN 'rejected_batch' END
        ],NULL)))
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id JOIN product p ON p.id=o.product_id
      LEFT JOIN recipe_release rr ON rr.id=w.norm_recipe_release_id
      LEFT JOIN recipe_lot_rule lr ON lr.recipe_version_id=rr.recipe_version_id
     WHERE w.id=p_wr
$$;

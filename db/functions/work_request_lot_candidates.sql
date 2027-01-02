-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_lot_candidates() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(work_request_lot_preview(w.id) ORDER BY w.code)
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id
     WHERE w.status='planned'
       AND EXISTS (SELECT 1 FROM job_order j JOIN control_recipe c ON c.job_order_id=j.id WHERE j.work_request_id=w.id AND j.status='completed')
       AND authorization_permits(actor,'execution.lot.create',planning_area_code(w.hierarchy_id),o.product_id,NULL)),'[]'::jsonb);
END $$;

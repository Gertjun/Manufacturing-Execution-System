-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voor de lotstap: voltooide batches die nog in geen lot zijn ingedeeld, zodat ze niet uit beeld raken.
CREATE FUNCTION unassigned_lot_batches() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('batchnummer',b.batchnummer,'product',p.code,'production_order_code',o.code) ORDER BY b.batchnummer)
      FROM job_order j JOIN batch b ON b.id=j.batch_id JOIN production_order o ON o.id=j.production_order_id JOIN product p ON p.id=o.product_id
     WHERE j.work_request_id IS NULL AND j.status='completed' AND b.status='in_productie' AND b.lot_id IS NULL
       AND authorization_permits(actor,'execution.lot.create',planning_area_code(j.hierarchy_id),o.product_id,NULL)),'[]'::jsonb);
END $$;

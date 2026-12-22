-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 11: de volgorde ligt vast (CASE), zodat batch_rework alleen draait voor batches met een herbewerking.
CREATE OR REPLACE FUNCTION control_recipe_execution_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_execution_state_json(c.batch_id)
                         ||jsonb_build_object('may_hold',control_recipe_change_permits(actor,'execution.hold',j.id)) ORDER BY b.batchnummer)
        FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
       WHERE CASE WHEN j.status IN ('dispatched','in_execution') THEN true
              WHEN j.status='completed' AND b.status IN ('in_productie','in_beoordeling')
               AND EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=b.id AND h.status<>'ingetrokken') THEN batch_rework(b.id) IS NOT NULL OR batch_held_after_completion(b.id)
              ELSE false END
         AND (control_recipe_change_permits(actor,'execution.hold',j.id) OR control_recipe_change_permits(actor,'execution.start',j.id))),'[]'::jsonb);
END $$;

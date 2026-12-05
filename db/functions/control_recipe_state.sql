-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- U4: afgeleide ISA-88-status (projectie, niet opgeslagen).
CREATE FUNCTION control_recipe_state(p_batch uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN b.status='afgekeurd' THEN 'aborted'
        WHEN j.status='cancelled' THEN 'cancelled'
        WHEN j.status='completed' OR b.status='in_lot' OR (j.status='in_execution' AND control_recipe_phases_complete(b.id)) THEN 'complete'
        WHEN j.status='in_execution' AND EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN 'held'
        WHEN j.status='in_execution' THEN 'running'
        WHEN j.status='dispatched' THEN 'ready'
        ELSE 'not_released' END
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id WHERE c.batch_id=p_batch
$$;

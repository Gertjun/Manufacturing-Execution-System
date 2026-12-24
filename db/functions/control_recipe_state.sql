-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_state(p_batch uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN b.status='afgekeurd' THEN 'aborted'
        WHEN j.status='cancelled' THEN 'cancelled'
        -- #181 (D176): na een kwaliteitsbesluit kan een herbewerking openstaan; dan is de batch niet voltooid. Vasthouden gaat voor.
        WHEN batch_rework(b.id) IS NOT NULL THEN CASE WHEN EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL)
            THEN 'held' ELSE 'rework' END
        WHEN b.status<>'in_lot' AND batch_held_after_completion(b.id) THEN 'held'
        WHEN j.status='completed' OR b.status='in_lot' OR (j.status='in_execution' AND control_recipe_phases_complete(b.id)) THEN 'complete'
        WHEN j.status='in_execution' AND EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL) THEN 'held'
        WHEN j.status='in_execution' THEN 'running'
        WHEN j.status='dispatched' THEN 'ready'
        ELSE 'not_released' END
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id WHERE c.batch_id=p_batch
$$;

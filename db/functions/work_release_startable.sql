-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0169: invoerscherm toont alleen geldig vrijgegeven werk als startbaar (#119, D120, D122).

-- Alleen ja/nee per batch; geen inzage in vrijgavegegevens. Batches zonder job order blijven
-- zoals ze waren (bestaande dagplanning en tijdelijke operatorroute tot #120).
CREATE FUNCTION work_release_startable(p_batch uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE batch_id=p_batch;
    IF NOT FOUND THEN RETURN true; END IF;
    IF j.status<>'dispatched' THEN RETURN false; END IF;
    d:=job_order_active_dispatch(j.id);
    RETURN d.id IS NOT NULL AND (d.valid_until IS NULL OR d.valid_until>now())
       AND NOT EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=d.recipe_release_id AND w.withdrawn_at<=now());
END $$;

REVOKE ALL ON FUNCTION work_release_startable(uuid) FROM PUBLIC;

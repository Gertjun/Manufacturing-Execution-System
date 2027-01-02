-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- ---------------------------------------------------------------------
-- Uitvoeren: de eerste stap toetst de uitgifte, daarna volgt het lot zijn lotcontract zoals elk ander lot.
-- ---------------------------------------------------------------------
-- Alleen ja/nee: is dit lot uitgegeven, niet verlopen, op de geplande dag en met een geldig recept? Andere lots: ja.
CREATE FUNCTION direct_lot_startable(p_lot uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; d job_dispatch%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE lot_id=p_lot;
    IF NOT FOUND THEN RETURN NOT EXISTS (SELECT 1 FROM lot WHERE id=p_lot AND direct_product_id IS NOT NULL); END IF;
    IF EXISTS (SELECT 1 FROM lot_execution_hold h WHERE h.lot_id=p_lot AND h.released_at IS NULL) THEN RETURN false; END IF;
    IF j.status IN ('in_execution','completed') THEN RETURN true; END IF;
    IF j.status<>'dispatched' THEN RETURN false; END IF;
    d:=job_order_active_dispatch(j.id);
    RETURN d.id IS NOT NULL AND (d.valid_until IS NULL OR d.valid_until>now())
       AND ((j.planned_start AT TIME ZONE fabriekstijdzone())::date<=(now() AT TIME ZONE fabriekstijdzone())::date OR lot_advanced(p_lot))
       AND NOT EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=d.recipe_release_id AND w.withdrawn_at<=now());
END $$;

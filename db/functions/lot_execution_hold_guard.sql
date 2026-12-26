-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_execution_hold_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Vasthouden wordt niet verwijderd' USING ERRCODE='55000'; END IF;
    IF OLD.released_at IS NOT NULL OR (NEW.id,NEW.lot_id,NEW.job_order_id,NEW.reason,NEW.held_by,NEW.held_at)
       IS DISTINCT FROM (OLD.id,OLD.lot_id,OLD.job_order_id,OLD.reason,OLD.held_by,OLD.held_at) THEN
        RAISE EXCEPTION 'Vasthouden is onveranderlijk; alleen eenmaal vrijgeven' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION lot_execution_hold_guard(),direct_lot_hold_set(uuid,text,text,text),direct_lot_hold_release(uuid,uuid,text,text),lot_advanced(uuid) FROM PUBLIC;

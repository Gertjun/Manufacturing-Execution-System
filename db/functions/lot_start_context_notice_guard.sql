-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_start_context_notice_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' OR OLD.acknowledged_at IS NOT NULL OR (NEW.registration_id,NEW.shown_basis,NEW.changes,NEW.created_at)
       IS DISTINCT FROM (OLD.registration_id,OLD.shown_basis,OLD.changes,OLD.created_at) THEN
        RAISE EXCEPTION 'Deze melding is onveranderlijk; alleen eenmaal bevestigen' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION lot_start_context_notice_guard() FROM PUBLIC;

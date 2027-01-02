-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION equipment_asset_assignment_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN
        RAISE EXCEPTION 'Assettoewijzing mag niet worden verwijderd' USING ERRCODE='55000';
    END IF;
    IF (NEW.id,NEW.equipment_id,NEW.physical_asset_id,NEW.valid_from)
        IS DISTINCT FROM (OLD.id,OLD.equipment_id,OLD.physical_asset_id,OLD.valid_from)
       OR OLD.valid_until IS NOT NULL OR NEW.valid_until IS NULL THEN
        RAISE EXCEPTION 'Assettoewijzing mag uitsluitend eenmaal worden afgesloten' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION equipment_asset_assignment_guard() FROM PUBLIC;

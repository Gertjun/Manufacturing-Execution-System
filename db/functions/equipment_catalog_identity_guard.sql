-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION equipment_catalog_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN
        RAISE EXCEPTION 'Middel of klasse mag niet worden verwijderd' USING ERRCODE='55000';
    END IF;
    IF (NEW.id,NEW.code) IS DISTINCT FROM (OLD.id,OLD.code) THEN
        RAISE EXCEPTION 'Middel- of klasse-identiteit is onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION equipment_catalog_identity_guard(), equipment_location_guard(), equipment_class_assignment_guard() FROM PUBLIC;

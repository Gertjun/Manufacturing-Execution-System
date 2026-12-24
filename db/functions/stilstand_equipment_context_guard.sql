-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION stilstand_equipment_context_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.equipment_id IS DISTINCT FROM OLD.equipment_id THEN
        RAISE EXCEPTION 'Middelcontext van stilstand is onveranderlijk' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION stilstand_equipment_context_guard() FROM PUBLIC;

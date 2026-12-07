-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION equipment_location_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.hierarchy_id IS DISTINCT FROM OLD.hierarchy_id THEN
        RAISE EXCEPTION 'Middelenlocatie vereist gecontroleerde verplaatsing' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

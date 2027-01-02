-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION material_version_immutable() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Materiaalversie is onveranderlijk' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION material_version_immutable() FROM PUBLIC;

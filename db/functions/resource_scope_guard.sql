-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_scope_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'Scopemapping is onveranderlijk; gecontroleerde lifecycle vereist' USING ERRCODE='55000';
END $$;

REVOKE ALL ON FUNCTION resource_scope_guard(),resource_scoped_actor(uuid,uuid) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION genealogy_field(payload jsonb, missing text DEFAULT 'unknown') RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('status',CASE WHEN payload IS NULL OR payload='null' THEN missing ELSE 'recorded' END,'value',payload)
$$;

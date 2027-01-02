-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_start_context_open(p_registration uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT changes FROM lot_start_context_notice WHERE registration_id=p_registration AND acknowledged_at IS NULL
$$;

REVOKE ALL ON FUNCTION lot_start_context_open(uuid) FROM PUBLIC;

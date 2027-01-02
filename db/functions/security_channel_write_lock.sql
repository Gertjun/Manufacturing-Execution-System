-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Shared across personal writers. Existing fixed grants remain on their established path.
CREATE FUNCTION security_channel_write_lock() RETURNS void
LANGUAGE sql SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT pg_advisory_xact_lock(hashtextextended('mes:security-channel',0))
$$;

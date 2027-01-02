-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen de eigenaar ruimt verlopen bewijzen op. Geen productiehistorie.
CREATE FUNCTION execution_session_cleanup() RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_count bigint;
BEGIN
    DELETE FROM execution_session WHERE expires_at<=clock_timestamp();
    GET DIAGNOSTICS v_count=ROW_COUNT;
    RETURN v_count;
END $$;

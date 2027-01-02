-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION legacy_start_request_lock(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF p_id IS NULL THEN RETURN; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('mes:start-request:' || p_id::text,0));
    IF EXISTS (SELECT 1 FROM start_request_outcome WHERE id=p_id) THEN
        RAISE EXCEPTION 'Gebruik het oorspronkelijke startprotocol' USING ERRCODE='55000';
    END IF;
END $$;

REVOKE ALL ON FUNCTION legacy_start_request_lock(uuid),start_request_insert_guard(),start_request_lookup(uuid,uuid,uuid),
    start_request_submit(uuid,uuid,uuid,text,uuid,text,uuid,uuid,integer) FROM PUBLIC;

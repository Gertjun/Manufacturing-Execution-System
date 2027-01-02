-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_hold_reason(p_number text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT h.reason FROM batch b JOIN batch_execution_hold h ON h.batch_id=b.id WHERE b.batchnummer=p_number AND h.released_at IS NULL
    UNION ALL
    SELECT h.reason FROM lot l JOIN lot_execution_hold h ON h.lot_id=l.id WHERE l.lotnummer=p_number AND h.released_at IS NULL
    LIMIT 1
$$;

COMMENT ON FUNCTION execution_hold_reason(text) IS 'D204: reden van vasthouden bij een batch of lot dat de lezer al mag zien; de API toetst het leesrecht.';
REVOKE ALL ON FUNCTION execution_hold_reason(text) FROM PUBLIC;

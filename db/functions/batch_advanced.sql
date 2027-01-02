-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen ja/nee; geldt voor de actieve uitgifte tot het eind van de dienst waarin het besluit is genomen.
CREATE FUNCTION batch_advanced(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM job_order j JOIN job_order_advance a ON a.dispatch_id=(job_order_active_dispatch(j.id)).id
                    WHERE j.batch_id=p_batch AND j.status='dispatched' AND a.valid_until>now())
$$;

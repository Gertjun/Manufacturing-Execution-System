-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION batch_in_route(p_batch uuid,p_stap uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM batch_route(p_batch) r WHERE r.processtap_id=p_stap)
$$;

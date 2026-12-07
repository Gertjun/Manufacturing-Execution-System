-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION batch_route_eerste(p_batch uuid) RETURNS uuid
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT x.processtap_id FROM batch_route(p_batch) x JOIN processtap s ON s.id=x.processtap_id AND s.niveau='batch'
     ORDER BY x.plek LIMIT 1
$$;

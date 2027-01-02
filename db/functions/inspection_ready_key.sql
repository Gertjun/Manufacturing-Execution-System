-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION inspection_ready_key(p_number text,p_step text,p_since timestamptz) RETURNS uuid
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT md5(p_number||'|'||p_step||'|'||coalesce(extract(epoch FROM p_since)::text,''))::uuid
$$;

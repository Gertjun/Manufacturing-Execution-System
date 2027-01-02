-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION inspection_wait_text(p_minutes integer) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT CASE WHEN p_minutes%1440=0 THEN p_minutes/1440||CASE WHEN p_minutes=1440 THEN ' dag' ELSE ' dagen' END
             WHEN p_minutes%60=0 THEN p_minutes/60||' uur' ELSE p_minutes||' minuten' END
$$;

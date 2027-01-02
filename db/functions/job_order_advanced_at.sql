-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Gold het naar voren halen door de ploegleider op het moment van de handeling? Ook als de pc de start later verstuurt.
CREATE FUNCTION job_order_advanced_at(p_job uuid,p_moment timestamptz) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM job_order_advance a WHERE a.dispatch_id=(job_order_active_dispatch(p_job)).id
                    AND a.advanced_at<=p_moment AND a.valid_until>p_moment)
$$;

REVOKE ALL ON FUNCTION job_order_advanced_at(uuid,timestamptz) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Actieve vrijgave: de laatste, niet ingetrokken vrijgave van een job order.
CREATE FUNCTION job_order_active_dispatch(p_job uuid) RETURNS job_dispatch
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT d.* FROM job_dispatch d
     WHERE d.job_order_id = p_job AND NOT EXISTS (SELECT 1 FROM job_dispatch_revocation r WHERE r.dispatch_id = d.id)
     ORDER BY d.dispatch_no DESC LIMIT 1
$$;

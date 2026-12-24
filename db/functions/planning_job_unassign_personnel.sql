-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_job_unassign_personnel(p_plan uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE job uuid; n integer;
BEGIN
    SELECT job_order_id INTO job FROM job_order_personnel_plan WHERE id=p_plan;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende personeelsplanning' USING ERRCODE='23503'; END IF;
    n:=planning_job_touch(job,p_expected);
    UPDATE job_order_personnel_plan SET removed_at=clock_timestamp(),removed_by=execution_transaction_actor() WHERE id=p_plan;
    RETURN n;
END $$;

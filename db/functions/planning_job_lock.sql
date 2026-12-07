-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_job_lock(p_id uuid,p_expected integer) RETURNS job_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; req uuid;
BEGIN
    SELECT work_request_id INTO req FROM job_order WHERE id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    PERFORM planning_request_lock(req,NULL);
    SELECT * INTO j FROM job_order WHERE id=p_id FOR UPDATE;
    IF j.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN j;
END $$;

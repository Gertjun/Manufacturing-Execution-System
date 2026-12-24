-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een planwijziging is een wijziging van de job order (teller), zodat vrijgavebewijs
-- (job_change_no) de exacte bezetting aanwijst.
CREATE FUNCTION planning_job_touch(p_job uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; n integer;
BEGIN
    j:=planning_job_lock(p_job,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Vrijgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    RETURN n;
END $$;

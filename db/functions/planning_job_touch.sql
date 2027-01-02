-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.planning_job_touch(p_job uuid, p_expected integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; n integer;
BEGIN
    j:=planning_job_lock(p_job,p_expected);
    IF j.status<>'planned' THEN
        RAISE EXCEPTION 'Uitgegeven werk wijzigt alleen na intrekking' USING ERRCODE='55000';
    END IF;
    UPDATE job_order SET change_no=j.change_no+1 WHERE id=p_job RETURNING change_no INTO n;
    RETURN n;
END $function$;

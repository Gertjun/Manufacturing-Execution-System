-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_schedule_update(p_id uuid,p_expected integer,p_from timestamptz,p_until timestamptz,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; result_no integer;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    UPDATE work_schedule SET period_from=p_from,period_until=p_until,description=coalesce(p_description,''),change_no=s.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

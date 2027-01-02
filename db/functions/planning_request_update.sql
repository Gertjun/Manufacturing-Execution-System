-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_request_update(p_id uuid,p_expected integer,p_deviation_reason text,p_description text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; result_no integer;
BEGIN
    w:=planning_request_lock(p_id,p_expected);
    UPDATE work_request SET deviation_reason=nullif(btrim(p_deviation_reason),''),description=coalesce(p_description,''),change_no=w.change_no+1
     WHERE id=p_id RETURNING change_no INTO result_no;
    RETURN result_no;
END $$;

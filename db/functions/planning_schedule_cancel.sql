-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_schedule_cancel(p_id uuid,p_expected integer,p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE s work_schedule%ROWTYPE; actor uuid; result_no integer;
BEGIN
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Annuleren vereist een reden' USING ERRCODE='23514'; END IF;
    UPDATE work_schedule SET status='cancelled',change_no=s.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (p_id,result_no,s.status,'cancelled',actor,p_reason);
    RETURN result_no;
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Publiceren: een voorganger wordt in dezelfde transactie vervangen (lockvolgorde voorganger, opvolger).
CREATE FUNCTION planning_schedule_publish(p_id uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE pred_id uuid; pred work_schedule%ROWTYPE; s work_schedule%ROWTYPE; actor uuid; result_no integer; pred_no integer;
BEGIN
    SELECT supersedes_id INTO pred_id FROM work_schedule WHERE id=p_id;
    IF pred_id IS NOT NULL THEN
        SELECT * INTO pred FROM work_schedule WHERE id=pred_id FOR UPDATE;
    END IF;
    s:=planning_schedule_lock(p_id,p_expected);
    actor:=execution_transaction_actor();
    IF s.status<>'draft' THEN RAISE EXCEPTION 'Alleen een concept wordt gepubliceerd' USING ERRCODE='22023'; END IF;
    IF pred_id IS NOT NULL THEN
        UPDATE work_schedule SET status='superseded',change_no=pred.change_no+1 WHERE id=pred_id RETURNING change_no INTO pred_no;
        INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by,reason)
        VALUES (pred_id,pred_no,'published','superseded',actor,'Vervangen door '||s.code);
    END IF;
    UPDATE work_schedule SET status='published',change_no=s.change_no+1 WHERE id=p_id RETURNING change_no INTO result_no;
    INSERT INTO work_schedule_status_history(work_schedule_id,change_no,from_status,to_status,changed_by)
    VALUES (p_id,result_no,'draft','published',actor);
    RETURN result_no;
END $$;

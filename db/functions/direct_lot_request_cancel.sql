-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Met de opdracht vervalt ook de werkopdracht van een rechtstreeks lot; het lotnummer wordt niet opnieuw gebruikt.
CREATE FUNCTION direct_lot_request_cancel(p_request uuid,p_actor uuid,p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE;
BEGIN
    SELECT * INTO w FROM work_request WHERE id=p_request AND production_mode='direct_lot' FOR UPDATE;
    IF NOT FOUND THEN RETURN; END IF;
    UPDATE work_request SET status='cancelled',change_no=w.change_no+1 WHERE id=w.id;
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (w.id,w.change_no+1,w.status,'cancelled',p_actor,btrim(p_reason));
END $$;

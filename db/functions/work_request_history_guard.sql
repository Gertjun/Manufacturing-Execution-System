-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Statushistorie als keten, zoals 0162.
CREATE FUNCTION work_request_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; prev work_request_status_history%ROWTYPE;
BEGIN
    IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Statushistorie is onveranderlijk' USING ERRCODE='55000'; END IF;
    SELECT * INTO w FROM work_request WHERE id = NEW.work_request_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    SELECT * INTO prev FROM work_request_status_history WHERE work_request_id = NEW.work_request_id ORDER BY change_no DESC LIMIT 1;
    IF NEW.from_status IS DISTINCT FROM prev.to_status OR NEW.to_status <> w.status OR NEW.change_no <> w.change_no
       OR (prev.id IS NOT NULL AND NEW.change_no <= prev.change_no) THEN
        RAISE EXCEPTION 'Statushistorie sluit niet aan op het work request' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;

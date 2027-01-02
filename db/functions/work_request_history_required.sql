-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_history_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur work_request%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM work_request WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM work_request_status_history WHERE work_request_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status OR (TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM work_request_status_history WHERE work_request_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status)) THEN
        RAISE EXCEPTION 'Work request % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;

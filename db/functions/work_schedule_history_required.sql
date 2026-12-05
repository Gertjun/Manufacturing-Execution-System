-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bij commit: historie aanwezig, en vervangen alleen als de opvolger gepubliceerd is.
CREATE FUNCTION work_schedule_history_required() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur work_schedule%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM work_schedule WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM work_schedule_status_history
     WHERE work_schedule_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status THEN
        RAISE EXCEPTION 'Schedule % mist statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM work_schedule_status_history
         WHERE work_schedule_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status) THEN
        RAISE EXCEPTION 'Statuswijziging schedule % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF cur.status = 'superseded' AND NOT EXISTS (
        SELECT 1 FROM work_schedule WHERE supersedes_id = cur.id AND status = 'published') THEN
        RAISE EXCEPTION 'Schedule % is vervangen zonder gepubliceerde opvolger', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;

ALTER FUNCTION work_schedule_history_required() SECURITY DEFINER;

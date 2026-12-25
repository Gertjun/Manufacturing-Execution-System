-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Geen wissel van lot zonder regel in de historie.
CREATE FUNCTION job_order_lot_assignment_required() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_lot uuid; last_lot uuid;
BEGIN
    SELECT work_request_id INTO current_lot FROM job_order WHERE id=NEW.id;
    SELECT to_work_request_id INTO last_lot FROM job_order_lot_assignment WHERE job_order_id=NEW.id ORDER BY assignment_no DESC LIMIT 1;
    IF NOT FOUND OR last_lot IS DISTINCT FROM current_lot THEN
        RAISE EXCEPTION 'Batch % wisselt van lot zonder historie', NEW.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION job_order_lot_assignment_required(),job_order_lot_match(uuid,uuid,uuid,uuid),job_order_lot_permits(uuid,uuid,uuid),
    planning_order_job_create(uuid,uuid,uuid,uuid,numeric,uuid,timestamptz,timestamptz,integer),planning_job_lot_options(uuid),
    job_order_assign_lot(uuid,uuid,uuid,text),unassigned_lot_batches() FROM PUBLIC;

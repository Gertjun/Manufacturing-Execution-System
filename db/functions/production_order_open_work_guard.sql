-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Order afsluiten of annuleren alleen als al het werk is afgerond of geannuleerd.
CREATE FUNCTION production_order_open_work_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status IN ('closed','cancelled') AND NEW.status <> OLD.status AND EXISTS (
        SELECT 1 FROM work_request w JOIN job_order j ON j.work_request_id = w.id
         WHERE w.production_order_id = NEW.id AND j.status NOT IN ('completed','cancelled')) THEN
        RAISE EXCEPTION 'Order heeft nog open job orders; annuleer of rond die eerst af' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

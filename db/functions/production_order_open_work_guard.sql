-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION production_order_open_work_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status IN ('closed','cancelled') AND NEW.status <> OLD.status AND EXISTS (
        SELECT 1 FROM job_order j
         WHERE j.production_order_id = NEW.id AND j.status NOT IN ('completed','cancelled')) THEN
        RAISE EXCEPTION 'Order heeft nog open job orders; annuleer of rond die eerst af' USING ERRCODE='55000';
    END IF;
    -- D188: een open lot van deze order kan batches van een andere order bevatten.
    IF NEW.status IN ('closed','cancelled') AND NEW.status <> OLD.status AND EXISTS (
        SELECT 1 FROM work_request w JOIN job_order j ON j.work_request_id = w.id
         WHERE w.production_order_id = NEW.id AND w.status = 'planned' AND j.production_order_id <> NEW.id AND j.status <> 'cancelled') THEN
        RAISE EXCEPTION 'Een open lot van deze order bevat batches van een andere order; deel die eerst anders in' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De koppeling job order → batch wordt eenmalig gezet bij vrijgave en blijft daarna gelijk.
CREATE FUNCTION job_order_batch_link_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.batch_id IS NOT NULL THEN
            RAISE EXCEPTION 'Batchnummer ontstaat pas bij de eerste werkvrijgave' USING ERRCODE='22023';
        END IF;
        RETURN NEW;
    END IF;
    IF OLD.batch_id IS NOT NULL AND NEW.batch_id IS DISTINCT FROM OLD.batch_id THEN
        RAISE EXCEPTION 'Batchkoppeling van een job order is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.batch_id IS NULL AND NEW.batch_id IS NOT NULL AND NOT (OLD.status = 'planned' AND NEW.status = 'dispatched') THEN
        RAISE EXCEPTION 'Batchkoppeling alleen bij werkvrijgave' USING ERRCODE='22023';
    END IF;
    IF NEW.status = 'dispatched' AND NEW.batch_id IS NULL THEN
        RAISE EXCEPTION 'Vrijgegeven job order zonder batch' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

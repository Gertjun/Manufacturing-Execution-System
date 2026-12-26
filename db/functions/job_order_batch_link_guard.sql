-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.job_order_batch_link_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.batch_id IS NOT NULL OR NEW.lot_id IS NOT NULL THEN
            RAISE EXCEPTION 'Batchnummer ontstaat pas bij de eerste werkvrijgave' USING ERRCODE='22023';
        END IF;
        RETURN NEW;
    END IF;
    IF OLD.lot_id IS NOT NULL AND NEW.lot_id IS DISTINCT FROM OLD.lot_id THEN
        RAISE EXCEPTION 'Lotkoppeling van een job order is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF OLD.batch_id IS NOT NULL AND NEW.batch_id IS DISTINCT FROM OLD.batch_id THEN
        RAISE EXCEPTION 'Batchkoppeling van een job order is onveranderlijk' USING ERRCODE='55000';
    END IF;
    IF (OLD.batch_id IS NULL AND NEW.batch_id IS NOT NULL OR OLD.lot_id IS NULL AND NEW.lot_id IS NOT NULL) AND NOT (OLD.status = 'planned' AND NEW.status = 'dispatched') THEN
        RAISE EXCEPTION 'Batchkoppeling alleen bij werkvrijgave' USING ERRCODE='22023';
    END IF;
    IF NEW.status <> OLD.status AND NEW.status = 'dispatched' AND (CASE WHEN EXISTS (SELECT 1 FROM work_request w WHERE w.id = NEW.work_request_id AND w.production_mode = 'direct_lot')
        THEN NEW.lot_id IS NULL OR NEW.batch_id IS NOT NULL ELSE NEW.batch_id IS NULL OR NEW.lot_id IS NOT NULL END) THEN
        RAISE EXCEPTION 'Uitgegeven job order zonder juiste batch of juist lot' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $function$;

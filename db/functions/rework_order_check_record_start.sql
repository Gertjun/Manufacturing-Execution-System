-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- The start check ran in the BEFORE trigger of the follow-up registration; koppel_herbewerking then marks the order
-- started, and this AFTER trigger records the moment.
CREATE FUNCTION rework_order_check_record_start() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status='gestart' AND OLD.status IS DISTINCT FROM 'gestart'
       AND EXISTS (SELECT 1 FROM rework_order_application x WHERE x.order_id=NEW.id) THEN
        INSERT INTO rework_order_check(order_id,boundary,registration_id,checked_at)
        VALUES (NEW.id,'start',NEW.stapregistratie_id,clock_timestamp());
    END IF;
    RETURN NULL;
END $$;

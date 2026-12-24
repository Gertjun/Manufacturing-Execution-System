-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION equipment_capacity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_value numeric;
BEGIN
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Capaciteitsaanwijzing vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM equipment_capability WHERE id=NEW.capability_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekende capability' USING ERRCODE='23503';
    END IF;
    SELECT value INTO current_value FROM equipment_capability_revision
        WHERE capability_id=NEW.capability_id ORDER BY revision DESC LIMIT 1;
    IF NOT FOUND OR current_value<=0 OR current_value IN ('NaN'::numeric,'Infinity'::numeric,'-Infinity'::numeric) THEN
        RAISE EXCEPTION 'Technische capaciteit vereist een positieve eindige actuele waarde' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION equipment_capacity_guard(),equipment_capability_revision_guard() FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Dezelfde middelrij serialiseert alle statusovergangen.
CREATE FUNCTION equipment_status_history_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE previous_revision integer; previous_status text;
BEGIN
    IF current_setting('transaction_isolation') <> 'read committed' THEN
        RAISE EXCEPTION 'Middelenstatus vereist read committed' USING ERRCODE='25001';
    END IF;
    PERFORM id FROM equipment WHERE id=NEW.equipment_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekend middel' USING ERRCODE='23503';
    END IF;
    SELECT revision,status INTO previous_revision,previous_status
        FROM equipment_status_history WHERE equipment_id=NEW.equipment_id
        ORDER BY revision DESC LIMIT 1;
    IF NEW.revision::bigint IS DISTINCT FROM coalesce(previous_revision,0)::bigint+1 THEN
        RAISE EXCEPTION 'Ongeldige of verouderde statusrevisie' USING ERRCODE='40001';
    END IF;
    IF previous_status IS NOT NULL AND NEW.status=previous_status THEN
        RAISE EXCEPTION 'Middelenstatus is al geregistreerd' USING ERRCODE='23514';
    END IF;
    NEW.created_at:=clock_timestamp();
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION equipment_status_history_guard(),equipment_status_history_immutable() FROM PUBLIC;

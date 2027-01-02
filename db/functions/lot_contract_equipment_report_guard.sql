-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alles staat vast; alleen het besluit van de ploegleider wordt één keer ingevuld. Nooit verwijderen.
CREATE FUNCTION lot_contract_equipment_report_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'Een middelmelding wordt niet verwijderd' USING ERRCODE='55000'; END IF;
    IF (NEW.id,NEW.registration_id,NEW.requirement_code,NEW.equipment_code,NEW.equipment_id,NEW.reported_by,NEW.operator_id,
        NEW.pc_id,NEW.device_at,NEW.recorded_at,NEW.outcome,NEW.problem,NEW.case_id)
       IS DISTINCT FROM (OLD.id,OLD.registration_id,OLD.requirement_code,OLD.equipment_code,OLD.equipment_id,OLD.reported_by,OLD.operator_id,
        OLD.pc_id,OLD.device_at,OLD.recorded_at,OLD.outcome,OLD.problem,OLD.case_id)
       OR OLD.decision IS NOT NULL OR OLD.use_id IS NOT NULL THEN
        RAISE EXCEPTION 'Een middelmelding is onveranderlijk; alleen het besluit wordt één keer vastgelegd' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

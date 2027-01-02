-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bij commit moet iedere aanmaak en statuswijziging een passende historieregel hebben.
CREATE FUNCTION production_order_history_required() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE cur production_order%ROWTYPE; last_to text;
BEGIN
    SELECT * INTO cur FROM production_order WHERE id = NEW.id;
    SELECT to_status INTO last_to FROM production_order_status_history
     WHERE production_order_id = NEW.id ORDER BY change_no DESC LIMIT 1;
    IF last_to IS DISTINCT FROM cur.status THEN
        RAISE EXCEPTION 'Productieorder % mist statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.status <> OLD.status AND NOT EXISTS (
        SELECT 1 FROM production_order_status_history
         WHERE production_order_id = NEW.id AND change_no = NEW.change_no AND to_status = NEW.status) THEN
        RAISE EXCEPTION 'Statuswijziging productieorder % zonder passende statushistorie', cur.code USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;

-- Correctie op 0162: de uitgestelde historiecontrole draait bij commit, buiten de persoonlijke
-- functie en dus onder de beperkte applicatierol. Eigenaarrechten zijn nodig om de order te lezen;
-- de functie doet niets anders dan controleren.
ALTER FUNCTION production_order_history_required() SECURITY DEFINER;

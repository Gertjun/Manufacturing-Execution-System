-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Receptwaarden per meting alleen voor batches met Control Recipe (D148).
-- Vastleggen van de receptwaarden bij iedere meting (ook correcties) van een gekoppeld veld.
CREATE OR REPLACE FUNCTION control_recipe_measurement_record() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v jsonb;
BEGIN
    v:=CASE WHEN NEW.vervangt_waarde_id IS NULL THEN control_recipe_field(NEW.stapregistratie_id,NEW.veld_id)
            ELSE control_recipe_measurement_json(NEW.vervangt_waarde_id) END;
    IF v IS NOT NULL AND v ? 'revision_id' THEN
        INSERT INTO control_recipe_measurement SELECT * FROM jsonb_populate_record(NULL::control_recipe_measurement,
            v||jsonb_build_object('waarde_id',NEW.id,'recorded_at',clock_timestamp()));
    END IF;
    RETURN NULL;
END $$;

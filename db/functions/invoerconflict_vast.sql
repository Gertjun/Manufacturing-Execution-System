-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een conflict wordt alleen opgelost, verder niet gewijzigd of verwijderd.
CREATE FUNCTION invoerconflict_vast() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' OR OLD.status <> 'open' OR NEW.id <> OLD.id OR NEW.stapregistratie_id <> OLD.stapregistratie_id
       OR NEW.gemeten IS DISTINCT FROM OLD.gemeten OR NEW.setting IS DISTINCT FROM OLD.setting
       OR NEW.partij IS DISTINCT FROM OLD.partij OR NEW.hoeveelheid IS DISTINCT FROM OLD.hoeveelheid
       OR NEW.ingevoerd_door <> OLD.ingevoerd_door THEN
        RAISE EXCEPTION 'Een conflict wordt alleen opgelost, niet gewijzigd';
    END IF;
    RETURN NEW;
END $$;

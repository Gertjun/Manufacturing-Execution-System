-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- ---------------------------------------------------------------------
-- Keuring door Kwaliteit (sinds migratie 0022, #64)
-- ---------------------------------------------------------------------
-- Een afgeronde stap waarin Kwaliteit meet, wacht op Kwaliteit (sinds 0022, #64).
CREATE FUNCTION maak_keuring() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status = 'afgerond' AND OLD.status = 'open' AND stap_meet_kwaliteit(NEW.processtap_id) THEN
        INSERT INTO keuring (stapregistratie_id) VALUES (NEW.id) ON CONFLICT (stapregistratie_id) DO NOTHING;
    END IF;
    RETURN NULL;
END $$;

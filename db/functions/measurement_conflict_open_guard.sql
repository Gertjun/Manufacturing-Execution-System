-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION measurement_conflict_open_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM veld WHERE id=NEW.veld_id AND gemeten_door='kwaliteit') AND NOT measurement_quality_open(NEW.stapregistratie_id) THEN
        RAISE EXCEPTION 'Over deze stap is al beslist; een tweede waarde van Kwaliteit kan niet meer' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

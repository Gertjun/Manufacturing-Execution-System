-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een nieuw veld volgt dezelfde regel (in de database, D9). Een ander doel kies je daarna in Beheer;
-- de API zet een bij het aanmaken gekozen doel direct na het invoegen. Wijzigen (UPDATE) raakt deze regel niet.
CREATE OR REPLACE FUNCTION veld_measurement_purpose_default() RETURNS trigger -- naam-ok: trigger op de bestaande tabel veld
LANGUAGE plpgsql SET search_path = pg_catalog, fabriek, pg_temp AS $$
BEGIN
    IF NEW.measurement_purpose = 'process' AND (NEW.gemeten_door = 'kwaliteit'
       OR (SELECT soort FROM processtap WHERE id = NEW.processtap_id) = 'keuring') THEN
        NEW.measurement_purpose := 'product';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION veld_measurement_purpose_default() FROM PUBLIC;

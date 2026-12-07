-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een legacy-opdracht mag niet worden aangemaakt vanuit een batch in
-- beoordeling: dat zou de onafhankelijke kwaliteitsblokkade opheffen.
CREATE FUNCTION quality_rework_hold_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='INSERT' AND NEW.batch_id IS NOT NULL AND EXISTS
    (SELECT 1 FROM batch WHERE id=NEW.batch_id AND status='in_beoordeling') THEN
    RAISE EXCEPTION 'Kwaliteitsblokkade blijft onafhankelijk van herbewerking';
 END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION quality_rework_hold_guard() FROM PUBLIC;
ALTER FUNCTION quality_rework_hold_guard() SET search_path = pg_catalog,fabriek,pg_temp;

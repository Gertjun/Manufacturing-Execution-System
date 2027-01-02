-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Geen vrijgave zolang een dubbele invoer of een gemelde tikfout openstaat. Afkeuren en herbewerken blijven mogelijk.
CREATE FUNCTION inspection_release_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status='vrijgegeven' AND OLD.status IS DISTINCT FROM NEW.status THEN
        IF EXISTS (SELECT 1 FROM invoerconflict c WHERE c.stapregistratie_id=NEW.stapregistratie_id AND c.status='open') THEN
            RAISE EXCEPTION 'Er staat nog een dubbele invoer open; kies eerst welke waarde blijft' USING ERRCODE='55000';
        END IF;
        IF EXISTS (SELECT 1 FROM measurement_correction_request q WHERE q.registration_id=NEW.stapregistratie_id
                    AND NOT EXISTS (SELECT 1 FROM measurement_correction_decision d WHERE d.request_id=q.id)) THEN
            RAISE EXCEPTION 'Er staat nog een gemelde tikfout open; beoordeel die eerst' USING ERRCODE='55000';
        END IF;
    END IF;
    RETURN NEW;
END $$;

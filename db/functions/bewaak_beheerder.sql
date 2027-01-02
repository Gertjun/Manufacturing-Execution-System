-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Geen legacy-rol als voorwaarde voor accountdeactivering. De afzonderlijke
-- MES-guards voor kritieke identiteiten, grants en sessies blijven gelden.
CREATE OR REPLACE FUNCTION bewaak_beheerder() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.gebruikersnaam <> OLD.gebruikersnaam THEN
        RAISE EXCEPTION 'Een gebruikersnaam verandert niet; maak een nieuw account';
    END IF;
    RETURN NEW;
END $$;

REVOKE EXECUTE ON FUNCTION bewaak_beheerder() FROM PUBLIC;

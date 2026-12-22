-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- #182: een start uit het werkpakket noemt de receptfase waarvoor de gegevens golden. Is het lot intussen verder (dezelfde stap
-- kan vaker in het recept staan), dan hoort de invoer bij een andere fase en weigert de server de start.
CREATE FUNCTION lot_contract_start_check(p_registration uuid,p_application uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_registration AND application_id=p_application) THEN
        RAISE EXCEPTION 'Dit lot is intussen bij een andere receptfase; open de stap opnieuw en controleer je waarden' USING ERRCODE='55000';
    END IF;
END $$;

REVOKE ALL ON FUNCTION lot_contract_start_check(uuid,uuid) FROM PUBLIC;

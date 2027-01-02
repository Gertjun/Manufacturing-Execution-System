-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: de poging hoort bij de toepassing die de controle heeft gekozen.
-- Na het invoegen: exacte toepassing en poging vastleggen voor een registratie van een contractlot.
-- De vormingsregistratie legt de vorming zelf vast (het contract bestaat dan nog niet).
CREATE OR REPLACE FUNCTION lot_contract_attempt_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    IF NEW.lot_id IS NULL OR NEW.batch_id IS NOT NULL
       OR NOT EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=NEW.lot_id)
       OR EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.id) THEN
        RETURN NULL;
    END IF;
    IF NEW.procedural_element_id IS NOT NULL THEN
        SELECT a.id INTO STRICT target FROM lot_contract_application a
         WHERE a.lot_id=NEW.lot_id AND a.recipe_occurrence_id=NEW.procedural_element_id
           AND a.application->>'step_id'=NEW.processtap_id::text;
    ELSE
        SELECT a.id INTO STRICT target FROM lot_contract_application a
         WHERE a.lot_id=NEW.lot_id AND a.application->>'step_id'=NEW.processtap_id::text;
    END IF;
    INSERT INTO lot_contract_attempt(registration_id,application_id,attempt_no) VALUES (NEW.id,target,NEW.poging);
    RETURN NULL;
END $$;

REVOKE ALL ON FUNCTION lot_contract_attempt_capture() FROM PUBLIC;

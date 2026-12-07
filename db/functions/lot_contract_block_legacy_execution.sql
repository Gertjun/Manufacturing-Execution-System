-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: een stap mag meer dan eens in het lotcontract staan; de toepassing volgt uit de voortgang.
-- Een lot met bevroren lotcontract mag alleen stappen uit dat contract uitvoeren. Iedere nieuwe
-- registratie krijgt na het invoegen haar exacte toepassing en poging (zie lot_contract_attempt_capture).
-- Metingen, materialen en keuringen horen bij zo'n registratie. Herbewerkingsbesluiten zijn toegestaan.
CREATE OR REPLACE FUNCTION lot_contract_block_legacy_execution() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE registration uuid; target_lot uuid;
BEGIN
    IF TG_ARGV[0]='lot' THEN
        IF TG_TABLE_NAME='herbewerking' THEN RETURN NEW; END IF;
        IF NOT EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=NEW.lot_id)
           AND (TG_OP='INSERT' OR NOT EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=OLD.lot_id)) THEN
            RETURN NEW;
        END IF;
        IF TG_OP='UPDATE' THEN
            IF NEW.lot_id IS DISTINCT FROM OLD.lot_id OR NEW.processtap_id IS DISTINCT FROM OLD.processtap_id
               OR NEW.poging IS DISTINCT FROM OLD.poging
               OR NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.id) THEN
                RAISE EXCEPTION 'Bevroren lot vereist toepassingsgebonden uitvoering' USING ERRCODE='55000';
            END IF;
            RETURN NEW;
        END IF;
        IF NEW.batch_id IS NOT NULL OR NOT EXISTS (SELECT 1 FROM lot_contract_application a
               WHERE a.lot_id=NEW.lot_id AND a.application->>'step_id'=NEW.processtap_id::text) THEN
            RAISE EXCEPTION 'Stap % hoort niet bij het bevroren lotcontract',
                (SELECT code FROM processtap WHERE id=NEW.processtap_id) USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    registration:=NEW.stapregistratie_id;
    SELECT r.lot_id INTO target_lot FROM stapregistratie r WHERE r.id=registration;
    IF EXISTS (SELECT 1 FROM lot_contract_snapshot s WHERE s.lot_id=target_lot)
       AND NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=registration) THEN
        RAISE EXCEPTION 'Bevroren lot vereist toepassingsgebonden uitvoering' USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION lot_contract_block_legacy_execution() FROM PUBLIC;

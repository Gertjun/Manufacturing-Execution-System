-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D149: met materialen in het recept bepaalt de receptfase welke grondstof hoort, met verplichte hoeveelheid.
CREATE OR REPLACE FUNCTION verwerk_grondstof_gebruik() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE
    v_reg  stapregistratie%ROWTYPE;
    v_oud  grondstof_gebruik%ROWTYPE;
    v_mat  jsonb;
BEGIN
    SELECT * INTO v_reg FROM stapregistratie WHERE id = NEW.stapregistratie_id;
    NEW.partij := btrim(NEW.partij);
    IF NEW.vervangt_id IS NULL THEN
        IF v_reg.status <> 'open' THEN
            RAISE EXCEPTION 'Stap is al afgerond; wijzigen kan alleen als correctie door een ploegleider';
        END IF;
        v_mat := control_recipe_registration_materials(NEW.stapregistratie_id);
        IF (v_mat->>'governed')::boolean THEN
            -- D149: alleen een grondstof die aan een ingaand materiaal van deze receptfase is gekoppeld.
            IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_mat->'materials') m
                            WHERE m->>'direction' = 'input' AND (m->>'raw_material_id')::uuid = NEW.grondstof_id) THEN
                RAISE EXCEPTION 'Deze grondstof hoort niet bij deze receptstap';
            END IF;
            IF NEW.hoeveelheid IS NULL THEN
                RAISE EXCEPTION 'Vul de gebruikte hoeveelheid in; het recept schrijft een hoeveelheid voor';
            END IF;
        ELSIF NOT EXISTS (SELECT 1 FROM stap_grondstof x JOIN grondstof g ON g.id = x.grondstof_id
                        WHERE x.processtap_id = v_reg.processtap_id AND x.grondstof_id = NEW.grondstof_id AND x.actief AND g.actief) THEN
            RAISE EXCEPTION 'Deze grondstof hoort niet bij deze stap';
        END IF;
    ELSE
        SELECT * INTO v_oud FROM grondstof_gebruik WHERE id = NEW.vervangt_id;
        IF v_oud.stapregistratie_id <> NEW.stapregistratie_id OR v_oud.grondstof_id <> NEW.grondstof_id THEN
            RAISE EXCEPTION 'Een correctie hoort bij dezelfde registratie en grondstof';
        END IF;
        IF EXISTS (SELECT 1 FROM grondstof_gebruik WHERE vervangt_id = v_oud.id) THEN
            RAISE EXCEPTION 'Deze regel is al gecorrigeerd';
        END IF;
        IF NOT authorization_permits(NEW.gecorrigeerd_door,'execution.correct',NULL,v_reg.product_id,NULL)
           OR (v_reg.lot_id IS NOT NULL AND EXISTS (
               SELECT 1 FROM batch b WHERE b.lot_id=v_reg.lot_id
                 AND NOT authorization_permits(NEW.gecorrigeerd_door,'execution.correct',NULL,b.product_id,NULL))) THEN
            RAISE EXCEPTION 'Geen actuele MES-correctiebevoegdheid' USING ERRCODE='42501';
        END IF;
        IF NEW.hoeveelheid IS NULL AND (control_recipe_registration_materials(NEW.stapregistratie_id)->>'governed')::boolean THEN
            RAISE EXCEPTION 'Vul de gebruikte hoeveelheid in; het recept schrijft een hoeveelheid voor';
        END IF;
    END IF;
    RETURN NEW;
END $$;

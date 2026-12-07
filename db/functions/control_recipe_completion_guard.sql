-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Afronden pas met alle bevestigingen en, in een lotstap, de gekozen middelen (D148, D151).
-- U1: afronden pas met alle bevestigingen. Papier (nalevering) is zelf het bewijs.
CREATE OR REPLACE FUNCTION control_recipe_completion_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE missing text;
BEGIN
    IF NEW.status<>'afgerond' OR OLD.status<>'open' OR NEW.nageleverd_door IS NOT NULL THEN RETURN NEW; END IF;
    -- D148: lotstap volgens het bevroren lotcontract.
    IF NEW.batch_id IS NULL THEN
        SELECT string_agg(x.code,', ' ORDER BY x.element_code,x.pos) INTO missing
          FROM lot_contract_step_instructions(NEW.id) x
         WHERE x.confirmation_required AND NOT EXISTS (SELECT 1 FROM lot_contract_instruction_confirmation c
                WHERE c.registration_id=NEW.id AND c.instruction_code=x.code);
        IF missing IS NOT NULL THEN
            RAISE EXCEPTION 'Nog niet bevestigd: instructie %', missing USING ERRCODE='55000';
        END IF;
        -- D151: per middelenvereiste het gevraagde aantal gekozen middelen.
        SELECT string_agg(x.requirement_code,', ' ORDER BY x.requirement_code) INTO missing
          FROM lot_contract_step_equipment(NEW.id) x
         WHERE x.required_count>(SELECT count(*) FROM lot_contract_equipment_use u
                                  WHERE u.registration_id=NEW.id AND u.requirement_code=x.requirement_code);
        IF missing IS NOT NULL THEN
            RAISE EXCEPTION 'Nog geen middel gekozen: %', missing USING ERRCODE='55000';
        END IF;
        RETURN NEW;
    END IF;
    SELECT string_agg(x.code,', ' ORDER BY x.element_code,x.pos) INTO missing
      FROM control_recipe_step_instructions(NEW.id) x
     WHERE x.confirmation_required AND NOT EXISTS (SELECT 1 FROM control_recipe_instruction_confirmation c
            WHERE c.stapregistratie_id=NEW.id AND c.instruction_code=x.code);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'Nog niet bevestigd: instructie %', missing USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

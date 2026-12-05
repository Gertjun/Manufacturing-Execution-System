-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- U1: afronden pas met alle bevestigingen. Papier (nalevering) is zelf het bewijs.
CREATE FUNCTION control_recipe_completion_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE missing text;
BEGIN
    IF NEW.batch_id IS NULL OR NEW.status<>'afgerond' OR OLD.status<>'open' OR NEW.nageleverd_door IS NOT NULL THEN RETURN NEW; END IF;
    SELECT string_agg(x.code,', ' ORDER BY x.element_code,x.pos) INTO missing
      FROM control_recipe_step_instructions(NEW.id) x
     WHERE x.confirmation_required AND NOT EXISTS (SELECT 1 FROM control_recipe_instruction_confirmation c
            WHERE c.stapregistratie_id=NEW.id AND c.instruction_code=x.code);
    IF missing IS NOT NULL THEN
        RAISE EXCEPTION 'Nog niet bevestigd: instructie %', missing USING ERRCODE='55000';
    END IF;
    RETURN NEW;
END $$;

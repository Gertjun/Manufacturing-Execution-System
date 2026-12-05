-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_execution_step_capture() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE candidate uuid; candidates bigint; status text;
BEGIN
    SELECT a.control_recipe_step_id INTO STRICT candidate FROM stapregistratie a WHERE a.id=NEW.stapregistratie_id;
    IF candidate IS NOT NULL THEN
        -- 0190 controleert dat de expliciete snapshot bij de vastgelegde revisie hoort.
        INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id) VALUES (NEW.id,candidate);
        RETURN NULL;
    END IF;
    SELECT o.control_recipe_step_id,o.candidate_count,o.resolution INTO STRICT candidate,candidates,status
      FROM control_recipe_execution_occurrence o WHERE o.stapregistratie_id=NEW.stapregistratie_id;
    IF status='resolved' AND candidates=1 THEN
        INSERT INTO control_recipe_execution_step(execution_link_id,control_recipe_step_id) VALUES (NEW.id,candidate);
    ELSIF status<>'unresolved' OR candidates<>0 OR EXISTS (
        SELECT 1 FROM control_recipe_step_occurrence o WHERE o.revision_id=NEW.revision_id
    ) THEN
        RAISE EXCEPTION 'Geen eenduidige staptoepassing in vastgelegde Control Recipe-revisie (%)',status
            USING ERRCODE='23514';
    END IF;
    RETURN NULL;
END $$;

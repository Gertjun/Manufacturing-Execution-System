-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_execution_step_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM control_recipe_execution_link l
        JOIN stapregistratie s ON s.id=l.stapregistratie_id
        JOIN control_recipe_revision r ON r.id=l.revision_id
        JOIN control_recipe c ON c.id=r.control_recipe_id
        JOIN control_recipe_step x ON x.id=NEW.control_recipe_step_id
        WHERE l.id=NEW.execution_link_id AND x.revision_id=l.revision_id
          AND x.processtap_id=s.processtap_id AND s.batch_id=c.batch_id AND s.lot_id IS NULL
    ) THEN
        RAISE EXCEPTION 'Staptoepassing past niet bij uitvoeringslink, revisie of batch' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION control_recipe_execution_step_guard(),control_recipe_execution_step_capture() FROM PUBLIC;

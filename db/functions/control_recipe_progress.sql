-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_progress() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.batch_id IS NULL OR NEW.status<>'afgerond' OR OLD.status<>'open' THEN RETURN NULL; END IF;
    IF NOT EXISTS (SELECT 1 FROM control_recipe WHERE batch_id=NEW.batch_id) THEN RETURN NULL; END IF;
    IF control_recipe_phases_complete(NEW.batch_id) THEN
        PERFORM control_recipe_job_end(NEW.batch_id,'completed',
            execution_session_actor(current_setting('fabriek.execution_proof',true)),NULL);
    END IF;
    RETURN NULL;
END $$;

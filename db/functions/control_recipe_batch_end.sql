-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- In een lot (#104): voltooid; de job order volgt alleen met persoonlijk bewijs.
CREATE FUNCTION control_recipe_batch_end() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status='in_lot' AND OLD.status<>'in_lot' AND EXISTS (SELECT 1 FROM control_recipe WHERE batch_id=NEW.id) THEN
        PERFORM control_recipe_job_end(NEW.id,'completed',execution_session_actor(current_setting('fabriek.execution_proof',true)),NULL);
    END IF;
    RETURN NULL;
END $$;

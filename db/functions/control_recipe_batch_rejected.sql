-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Afkeur loopt altijd via een batchbesluit (0091): de beslisser en de reden komen uit dat besluit.
CREATE FUNCTION control_recipe_batch_rejected() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.besluit='afgekeurd' AND EXISTS (SELECT 1 FROM control_recipe WHERE batch_id=NEW.batch_id) THEN
        PERFORM control_recipe_job_end(NEW.batch_id,'cancelled',NEW.besloten_door,left('Batch afgekeurd: '||btrim(NEW.reden),2000));
    END IF;
    RETURN NULL;
END $$;

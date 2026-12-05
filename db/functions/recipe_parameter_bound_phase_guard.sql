-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_parameter_bound_phase_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.procedural_element_id IS DISTINCT FROM OLD.procedural_element_id THEN
        PERFORM 1 FROM master_recipe_version WHERE id=OLD.recipe_version_id FOR UPDATE;
        IF EXISTS (SELECT 1 FROM recipe_parameter_binding b
                   WHERE b.recipe_version_id=OLD.recipe_version_id AND b.parameter_id=OLD.id) THEN
            RAISE EXCEPTION 'Verwijder eerst de veldkoppeling voordat de receptfase verandert' USING ERRCODE='23514';
        END IF;
    END IF;
    RETURN NEW;
END $$;

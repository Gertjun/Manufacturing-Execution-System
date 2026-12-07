-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_execution_option_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE why text;
BEGIN
    IF TG_OP='DELETE' THEN RETURN OLD; END IF;
    IF TG_OP='UPDATE' AND NEW.id IS DISTINCT FROM OLD.id THEN RAISE EXCEPTION 'Identiteit van een uitvoeringskeuze is onveranderlijk' USING ERRCODE='55000'; END IF;
    NEW.name:=btrim(NEW.name);
    why:=recipe_execution_option_problem(NEW.recipe_version_id,NEW.parameter_id,NEW.target_value,NEW.tolerance_lower,NEW.tolerance_upper,NEW.process_lower,NEW.process_upper);
    IF why IS NOT NULL THEN RAISE EXCEPTION 'Uitvoeringskeuze %: %', NEW.code, why USING ERRCODE='23514'; END IF;
    RETURN NEW;
END $$;

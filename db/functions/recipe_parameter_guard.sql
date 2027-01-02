-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Serialiseer conceptinhoud per versie; bestaande procedureguard heeft
-- specifieke edge-logica en wordt daarom niet hergebruikt voor parameters.
CREATE FUNCTION recipe_parameter_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Parameteridentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
   -- Eenheidswijzigingen mogen bestaande numerieke voorwaarden niet
   -- stilzwijgend een andere betekenis geven.
   IF TG_TABLE_NAME='recipe_parameter' THEN
     IF NEW.unit IS DISTINCT FROM OLD.unit AND EXISTS (
       SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=v AND parameter_id=OLD.id
     ) THEN
       RAISE EXCEPTION 'Verwijder of herdefinieer eerst de voorwaarden bij eenheidswijziging' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_parameter_guard() FROM PUBLIC;

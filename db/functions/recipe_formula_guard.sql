-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_formula_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; material_unit text;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Formule-identiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
   IF TG_TABLE_NAME='recipe_formula' THEN
     IF (NEW.reference_quantity,NEW.reference_unit) IS DISTINCT FROM (OLD.reference_quantity,OLD.reference_unit)
        AND (EXISTS (SELECT 1 FROM recipe_material_requirement WHERE formula_id=OLD.id)
             OR EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=v AND scaling='linear')) THEN
       RAISE EXCEPTION 'Herdefinieer eerst formulehoeveelheden en schaalbare voorwaarden bij wijziging referentiegrootte' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_material_requirement' AND TG_OP<>'DELETE' THEN
   SELECT unit INTO material_unit FROM material_definition_version WHERE id=NEW.material_version_id;
   IF NOT FOUND THEN
     RAISE EXCEPTION 'Onbekende materiaalversie' USING ERRCODE='23503';
   END IF;
   IF material_unit IS NULL OR material_unit IS DISTINCT FROM NEW.unit THEN
     RAISE EXCEPTION 'Materiaaleenheid ontbreekt of wijkt af; geen impliciete conversie' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_formula' AND TG_OP='DELETE' THEN
   IF EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=v AND scaling='linear') THEN
     RAISE EXCEPTION 'Schaalbare voorwaarden vereisen een referentieformule' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_formula_guard(),recipe_limit_scaling_guard() FROM PUBLIC;

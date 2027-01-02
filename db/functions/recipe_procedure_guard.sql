-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Serialiseer alle procedurewijzigingen per receptversie. Een afhankelijkheid
-- moet voorwaarts lopen binnen één siblinggroep; zo zijn cycli uitgesloten.
-- Ook wijziging van een positie/parent mag bestaande edges niet ongeldig maken.
CREATE FUNCTION recipe_procedure_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE version_id uuid; a recipe_procedural_element%ROWTYPE; b recipe_procedural_element%ROWTYPE;
BEGIN
 version_id:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=version_id FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Procedure-identiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_dependency' AND TG_OP<>'DELETE' THEN
   SELECT * INTO a FROM recipe_procedural_element WHERE recipe_version_id=version_id AND id=NEW.predecessor_id;
   SELECT * INTO b FROM recipe_procedural_element WHERE recipe_version_id=version_id AND id=NEW.successor_id;
   IF a.id IS NULL OR b.id IS NULL OR a.parent_id IS DISTINCT FROM b.parent_id OR a.position>=b.position THEN
     RAISE EXCEPTION 'Procedureafhankelijkheid moet voorwaarts binnen dezelfde groep lopen' USING ERRCODE='23514';
   END IF;
 ELSIF TG_TABLE_NAME='recipe_procedural_element' AND TG_OP='UPDATE' THEN
   IF EXISTS (
     SELECT 1 FROM recipe_dependency d JOIN recipe_procedural_element other
       ON other.recipe_version_id=d.recipe_version_id AND other.id=d.successor_id
     WHERE d.recipe_version_id=version_id AND d.predecessor_id=NEW.id
       AND (other.parent_id IS DISTINCT FROM NEW.parent_id OR other.position<=NEW.position)
   ) OR EXISTS (
     SELECT 1 FROM recipe_dependency d JOIN recipe_procedural_element other
       ON other.recipe_version_id=d.recipe_version_id AND other.id=d.predecessor_id
     WHERE d.recipe_version_id=version_id AND d.successor_id=NEW.id
       AND (other.parent_id IS DISTINCT FROM NEW.parent_id OR other.position>=NEW.position)
   ) THEN
     RAISE EXCEPTION 'Procedurewijziging maakt afhankelijkheid ongeldig' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_procedure_guard() FROM PUBLIC;

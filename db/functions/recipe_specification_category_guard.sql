-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een grens mag niet van categorie veranderen zolang een kwaliteitseis
-- naar die grens verwijst. Receptversie en scope worden elders beschermd.
CREATE FUNCTION recipe_specification_category_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM 1 FROM master_recipe_version WHERE id=OLD.recipe_version_id FOR UPDATE;
 IF NEW.category IS DISTINCT FROM OLD.category AND EXISTS (
   SELECT 1 FROM recipe_specification_link WHERE recipe_version_id=OLD.recipe_version_id AND parameter_limit_id=OLD.id
 ) THEN
   RAISE EXCEPTION 'Gekoppelde kwaliteitseis vereist specificatiegrens' USING ERRCODE='23514';
 END IF;
 RETURN NEW;
END $$;

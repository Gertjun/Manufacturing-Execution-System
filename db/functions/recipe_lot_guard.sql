-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_lot_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; p uuid; other_p uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Lotregelidentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_TABLE_NAME='recipe_compatibility_rule' THEN
   SELECT r.product_id INTO p FROM master_recipe_version x JOIN master_recipe r ON r.id=x.master_recipe_id WHERE x.id=v;
   SELECT r.product_id INTO other_p FROM master_recipe_version x JOIN master_recipe r ON r.id=x.master_recipe_id WHERE x.id=NEW.other_recipe_version_id;
   IF p IS NULL OR other_p IS NULL OR p IS DISTINCT FROM other_p THEN
     RAISE EXCEPTION 'Incompatibiliteitsregel vereist twee receptversies van hetzelfde product' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_lot_guard() FROM PUBLIC;

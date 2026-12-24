-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voorkom stille herinterpretatie van bestaande formules. Verwijder
-- eerst de formule voordat invoer of uitvoereenheid wordt gewijzigd.
CREATE FUNCTION recipe_scaling_expression_dependency_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_TABLE_NAME='recipe_scaling_input' THEN
   PERFORM 1 FROM master_recipe_version WHERE id=OLD.recipe_version_id FOR UPDATE;
   IF EXISTS (SELECT 1 FROM recipe_scaling_expression e WHERE e.recipe_version_id=OLD.recipe_version_id AND e.rule_id=OLD.rule_id) THEN
     RAISE EXCEPTION 'Verwijder eerst de schaalformule bij wijziging van invoer' USING ERRCODE='23514';
   END IF;
 ELSE
   IF NEW.output_unit_id IS DISTINCT FROM OLD.output_unit_id AND EXISTS
     (SELECT 1 FROM recipe_scaling_expression e WHERE e.recipe_version_id=OLD.recipe_version_id AND e.rule_id=OLD.id) THEN
     RAISE EXCEPTION 'Verwijder eerst de schaalformule bij wijziging van uitvoereenheid' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

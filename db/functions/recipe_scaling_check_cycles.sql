-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Conservatief conceptmodel: voorkom zelfafhankelijkheid en cycli tussen
-- regeluitvoer (parameter) en andere parameterinvoer. Alleen structurele
-- validatie, geen berekening of evaluatie van gebruikersformules.
CREATE FUNCTION recipe_scaling_check_cycles() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 IF EXISTS (
   WITH RECURSIVE edges(a,b) AS (
     SELECT b.rule_id,i.rule_id
       FROM recipe_scaling_binding b
       JOIN recipe_parameter_limit l ON l.recipe_version_id=b.recipe_version_id AND l.id=b.parameter_limit_id
       JOIN recipe_scaling_input i ON i.recipe_version_id=b.recipe_version_id AND i.parameter_id=l.parameter_id
       WHERE b.recipe_version_id=v AND i.source_kind='parameter'
   ), reach(a,b) AS (
     SELECT a,b FROM edges UNION SELECT r.a,e.b FROM reach r JOIN edges e ON e.a=r.b
   ) SELECT 1 FROM reach WHERE a=b
 ) THEN
   RAISE EXCEPTION 'Circulaire afhankelijkheid in schaalregels' USING ERRCODE='23514';
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

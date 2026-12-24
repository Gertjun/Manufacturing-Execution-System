-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voorkom dat bestaande bronnen/targets hun fysische betekenis verliezen.
CREATE FUNCTION recipe_scaling_source_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid;
BEGIN
 v:=OLD.recipe_version_id;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_TABLE_NAME='recipe_formula' THEN
   IF EXISTS (SELECT 1 FROM recipe_scaling_input WHERE recipe_version_id=v AND source_kind='batch_quantity') THEN
     IF TG_OP='DELETE' THEN
       RAISE EXCEPTION 'Referentieformule is schaalinvoer' USING ERRCODE='23514';
     ELSIF (NEW.reference_quantity,NEW.reference_unit,NEW.reference_unit_id) IS DISTINCT FROM
       (OLD.reference_quantity,OLD.reference_unit,OLD.reference_unit_id) THEN
       RAISE EXCEPTION 'Herdefinieer eerst schaalinvoer bij wijziging referentieformule' USING ERRCODE='23514';
     END IF;
   END IF;
 ELSIF TG_TABLE_NAME='recipe_parameter' THEN
   IF (NEW.data_type,NEW.unit,NEW.measurement_unit_id) IS DISTINCT FROM
      (OLD.data_type,OLD.unit,OLD.measurement_unit_id) AND (
      EXISTS (SELECT 1 FROM recipe_scaling_input WHERE recipe_version_id=v AND parameter_id=OLD.id)
      OR EXISTS (SELECT 1 FROM recipe_scaling_binding b JOIN recipe_parameter_limit l
        ON l.recipe_version_id=b.recipe_version_id AND l.id=b.parameter_limit_id
        WHERE l.recipe_version_id=v AND l.parameter_id=OLD.id)
   ) THEN
     RAISE EXCEPTION 'Herdefinieer eerst gekoppelde schaalregels bij parameterwijziging' USING ERRCODE='23514';
   END IF;
 ELSIF TG_TABLE_NAME='recipe_parameter_limit' THEN
   IF NEW.parameter_id IS DISTINCT FROM OLD.parameter_id AND EXISTS (
     SELECT 1 FROM recipe_scaling_binding WHERE recipe_version_id=v AND parameter_limit_id=OLD.id
   ) THEN
     RAISE EXCEPTION 'Gekoppelde schaaluitvoer kan niet naar andere parameter' USING ERRCODE='23514';
   END IF;
 ELSIF TG_TABLE_NAME='recipe_material_requirement' THEN
   IF (NEW.unit,NEW.measurement_unit_id) IS DISTINCT FROM (OLD.unit,OLD.measurement_unit_id) AND EXISTS (
     SELECT 1 FROM recipe_scaling_binding WHERE recipe_version_id=v AND material_requirement_id=OLD.id
   ) THEN
     RAISE EXCEPTION 'Herdefinieer eerst gekoppelde schaaluitvoer bij materiaaleenheidswijziging' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

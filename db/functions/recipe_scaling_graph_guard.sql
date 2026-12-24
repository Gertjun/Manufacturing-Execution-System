-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alle schrijvers in deze conceptgrafiek worden per receptversie geserialiseerd.
-- De bestaande parameter/formuleguards blijven van kracht.
CREATE FUNCTION recipe_scaling_graph_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v uuid; source_unit uuid; output_unit uuid; conv_from uuid; conv_to uuid;
BEGIN
 v:=CASE WHEN TG_OP='DELETE' THEN OLD.recipe_version_id ELSE NEW.recipe_version_id END;
 PERFORM 1 FROM master_recipe_version WHERE id=v FOR UPDATE;
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.recipe_version_id IS DISTINCT FROM OLD.recipe_version_id THEN
     RAISE EXCEPTION 'Schaalregelidentiteit en versie zijn onveranderlijk' USING ERRCODE='55000';
   END IF;
   IF TG_TABLE_NAME='recipe_scaling_rule' THEN
     IF NEW.output_unit_id IS DISTINCT FROM OLD.output_unit_id AND EXISTS (
       SELECT 1 FROM recipe_scaling_binding WHERE rule_id=OLD.id
     ) THEN
       RAISE EXCEPTION 'Verwijder eerst de uitvoerkoppelingen bij eenheidswijziging' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 IF TG_TABLE_NAME='recipe_scaling_input' THEN
   IF NEW.source_kind='batch_quantity' THEN
     SELECT reference_unit_id INTO source_unit FROM recipe_formula WHERE recipe_version_id=v;
   ELSIF NEW.source_kind='parameter' THEN
     SELECT measurement_unit_id INTO source_unit FROM recipe_parameter
       WHERE recipe_version_id=v AND id=NEW.parameter_id AND data_type IN ('decimal','integer');
   ELSE
     source_unit:=NEW.unit_id;
   END IF;
   IF source_unit IS NULL THEN
     RAISE EXCEPTION 'Schaalinvoer vereist een bekende numerieke bron en cataloguseenheid' USING ERRCODE='23514';
   END IF;
   IF NEW.conversion_version_id IS NULL THEN
     IF source_unit IS DISTINCT FROM NEW.unit_id THEN
       RAISE EXCEPTION 'Expliciete conversieversie vereist voor schaalinvoer' USING ERRCODE='23514';
     END IF;
   ELSE
     SELECT c.from_unit_id,c.to_unit_id INTO conv_from,conv_to
       FROM unit_conversion_version cv JOIN unit_conversion c ON c.id=cv.conversion_id
       WHERE cv.id=NEW.conversion_version_id;
     IF conv_from IS DISTINCT FROM source_unit OR conv_to IS DISTINCT FROM NEW.unit_id THEN
       RAISE EXCEPTION 'Conversieversie past niet bij schaalinvoer' USING ERRCODE='23514';
     END IF;
   END IF;
 ELSIF TG_TABLE_NAME='recipe_scaling_binding' THEN
   SELECT output_unit_id INTO output_unit FROM recipe_scaling_rule WHERE recipe_version_id=v AND id=NEW.rule_id;
   IF NEW.parameter_limit_id IS NOT NULL THEN
     SELECT p.measurement_unit_id INTO source_unit FROM recipe_parameter_limit l JOIN recipe_parameter p
       ON p.recipe_version_id=l.recipe_version_id AND p.id=l.parameter_id
       WHERE l.recipe_version_id=v AND l.id=NEW.parameter_limit_id;
   ELSE
     SELECT measurement_unit_id INTO source_unit FROM recipe_material_requirement
       WHERE recipe_version_id=v AND id=NEW.material_requirement_id;
   END IF;
   IF source_unit IS NULL OR source_unit IS DISTINCT FROM output_unit THEN
     RAISE EXCEPTION 'Schaaluitvoer vereist dezelfde bekende cataloguseenheid als doel' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_scaling_graph_guard(),recipe_scaling_check_cycles(),recipe_scaling_source_guard() FROM PUBLIC;

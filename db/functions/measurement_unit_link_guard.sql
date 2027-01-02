-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voorkom tegenstrijdige tekst en cataloguskoppeling. Bij materialen blijft
-- de exacte materiaalversie leidend; andere eenheid vereist later een
-- expliciete conversiedefinitie, niet een stilzwijgende aanpassing.
CREATE FUNCTION measurement_unit_link_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE uid uuid; label text; canonical text; material_uid uuid;
BEGIN
 IF TG_TABLE_NAME='recipe_formula' THEN
   uid:=NEW.reference_unit_id;
   label:=NEW.reference_unit;
   IF TG_OP='UPDATE' THEN
     IF NEW.reference_unit_id IS DISTINCT FROM OLD.reference_unit_id AND
        (EXISTS (SELECT 1 FROM recipe_material_requirement WHERE formula_id=OLD.id)
         OR EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=OLD.recipe_version_id AND scaling='linear')) THEN
       RAISE EXCEPTION 'Herdefinieer eerst afhankelijke formulewaarden bij eenheidskoppeling' USING ERRCODE='23514';
     END IF;
   END IF;
 ELSE
   uid:=NEW.measurement_unit_id;
   label:=NEW.unit;
   IF TG_TABLE_NAME='recipe_parameter' AND TG_OP='UPDATE' THEN
     IF NEW.measurement_unit_id IS DISTINCT FROM OLD.measurement_unit_id AND
        EXISTS (SELECT 1 FROM recipe_parameter_limit WHERE recipe_version_id=OLD.recipe_version_id AND parameter_id=OLD.id) THEN
       RAISE EXCEPTION 'Herdefinieer eerst voorwaarden bij eenheidskoppeling' USING ERRCODE='23514';
     END IF;
   END IF;
 END IF;
 IF uid IS NOT NULL THEN
   SELECT symbol INTO canonical FROM measurement_unit WHERE id=uid;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende eenheid' USING ERRCODE='23503'; END IF;
   IF canonical IS DISTINCT FROM label THEN
     RAISE EXCEPTION 'Eenheidstekst wijkt af van catalogusdefinitie' USING ERRCODE='23514';
   END IF;
 END IF;
 IF TG_TABLE_NAME='recipe_material_requirement' THEN
   SELECT measurement_unit_id INTO material_uid FROM material_definition_version WHERE id=NEW.material_version_id;
   IF material_uid IS DISTINCT FROM uid THEN
     RAISE EXCEPTION 'Materiaaleenheid vereist dezelfde cataloguskoppeling' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;

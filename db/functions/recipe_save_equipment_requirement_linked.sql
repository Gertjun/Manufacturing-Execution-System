-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0161: geen stilzwijgende eenheidswissel bij catalogusgebonden receptkoppeling (#116.3e).

-- Server leidt de eenheid af uit de gekozen eigenschap. Bij een bestaand record
-- met een andere eenheid weigert de database, zodat een vastgelegde waarde
-- (bijvoorbeeld 10 kg) nooit zonder omzetting een andere betekenis krijgt (D9).
-- Rechten blijven ongewijzigd (CREATE OR REPLACE behoudt de ACL).
CREATE OR REPLACE FUNCTION recipe_save_equipment_requirement_linked(
 p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,
 p_equipment_class_id uuid,p_description text,p_required_count integer,
 p_minimum_capacity numeric,p_capacity_property_definition_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; class_code text; capacity_unit uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT code INTO class_code FROM equipment_class WHERE id=p_equipment_class_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middelklasse' USING ERRCODE='23503'; END IF;
 IF (p_minimum_capacity IS NULL) IS DISTINCT FROM (p_capacity_property_definition_id IS NULL) THEN
   RAISE EXCEPTION 'Minimumcapaciteit vereist een expliciete eigenschapsdefinitie' USING ERRCODE='23514';
 END IF;
 IF p_capacity_property_definition_id IS NOT NULL THEN
   SELECT measurement_unit_id INTO capacity_unit FROM equipment_property_definition WHERE id=p_capacity_property_definition_id;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende capaciteitseigenschap' USING ERRCODE='23503'; END IF;
 END IF;
 -- 0161: een bestaande capaciteit krijgt nooit stilzwijgend een andere eenheid (geen omzetting, niet gokken).
 IF p_id IS NOT NULL AND p_minimum_capacity IS NOT NULL AND EXISTS (
   SELECT 1 FROM recipe_equipment_requirement WHERE recipe_version_id=p_version AND id=p_id
     AND minimum_capacity IS NOT NULL AND capacity_unit_id IS DISTINCT FROM capacity_unit) THEN
   RAISE EXCEPTION 'Bestaande capaciteit heeft een andere eenheid; geen automatische omzetting' USING ERRCODE='23514';
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_equipment_requirement(recipe_version_id,procedural_element_id,code,equipment_class_code,
     description,required_count,minimum_capacity,capacity_unit_id,equipment_class_id,capacity_property_definition_id)
   VALUES(p_version,p_procedural_element_id,p_code,class_code,p_description,p_required_count,
     p_minimum_capacity,capacity_unit,p_equipment_class_id,p_capacity_property_definition_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_equipment_requirement SET procedural_element_id=p_procedural_element_id,code=p_code,
     equipment_class_code=class_code,description=p_description,required_count=p_required_count,
     minimum_capacity=p_minimum_capacity,capacity_unit_id=capacity_unit,equipment_class_id=p_equipment_class_id,
     capacity_property_definition_id=p_capacity_property_definition_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

REVOKE ALL ON FUNCTION recipe_save_equipment_requirement_linked(uuid,integer,uuid,uuid,text,uuid,text,integer,numeric,uuid),
 recipe_save_scaling_input_linked(uuid,integer,uuid,uuid,text,uuid) FROM PUBLIC;

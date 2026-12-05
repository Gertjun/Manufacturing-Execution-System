-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION recipe_save_scaling_input_linked(
 p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_code text,
 p_equipment_property_definition_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; property_code text; property_unit uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT code,measurement_unit_id INTO property_code,property_unit
   FROM equipment_property_definition WHERE id=p_equipment_property_definition_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende middeleneigenschap' USING ERRCODE='23503'; END IF;
 -- 0161: een bestaande schaalbron behoudt zijn eenheid; geen automatische omzetting.
 IF p_id IS NOT NULL AND EXISTS (
   SELECT 1 FROM recipe_scaling_input WHERE recipe_version_id=p_version AND id=p_id
     AND unit_id IS DISTINCT FROM property_unit) THEN
   RAISE EXCEPTION 'Bestaande schaalbron heeft een andere eenheid; geen automatische omzetting' USING ERRCODE='23514';
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,equipment_property,
     unit_id,equipment_property_definition_id)
   VALUES(p_version,p_rule_id,p_code,'equipment_property',property_code,property_unit,p_equipment_property_definition_id)
   RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_input SET rule_id=p_rule_id,code=p_code,source_kind='equipment_property',
     parameter_id=NULL,equipment_property=property_code,constant_value=NULL,unit_id=property_unit,
     conversion_version_id=NULL,equipment_property_definition_id=p_equipment_property_definition_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Geselecteerde catalogus-ID is leidend; symbool wordt serverzijde afgeleid.
-- Geen automatische tekstmapping of retroactieve wijziging van materiaalversies.
CREATE FUNCTION material_create_definition_with_unit(p_code text,p_name text,p_class uuid,p_unit_id uuid,p_product uuid,p_raw_material uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; symbol_value text;
BEGIN
 actor:=material_manage_actor();
 SELECT symbol INTO symbol_value FROM measurement_unit WHERE id=p_unit_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende cataloguseenheid' USING ERRCODE='23503'; END IF;
 INSERT INTO material_definition(code,product_id,raw_material_id)
 VALUES(p_code,p_product,p_raw_material) RETURNING id INTO target;
 INSERT INTO material_definition_version(material_definition_id,revision,name,material_class_id,unit,measurement_unit_id,created_by)
 VALUES(target,1,p_name,p_class,symbol_value,p_unit_id,actor);
 RETURN target;
END $$;

REVOKE ALL ON FUNCTION material_create_definition_with_unit(text,text,uuid,uuid,uuid,uuid),
 material_append_version_with_unit(uuid,integer,text,uuid,uuid),recipe_unit_catalog_list(uuid),
 material_append_version(uuid,integer,text,uuid,text) FROM PUBLIC;

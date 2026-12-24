-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: ook de lotgrondslagen van materialen.
-- Receptvereisten tonen ook de vormingsfase en de lotgrondslagen (D148).
CREATE OR REPLACE FUNCTION recipe_requirements_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT jsonb_build_object('change_no',v.change_no,
   'equipment_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_equipment_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'personnel_requirements',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_personnel_requirement x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'instructions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_instruction x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'specification_links',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_specification_link x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_lot_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_formation',(SELECT to_jsonb(x) FROM recipe_lot_formation x WHERE x.recipe_version_id=v.id),
   'lot_scales',COALESCE((SELECT jsonb_agg(to_jsonb(x)||jsonb_build_object('reference_mass',x.reference_mass::text) ORDER BY x.parameter_id,x.category)
       FROM recipe_lot_parameter_scale x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'lot_material_scales',COALESCE((SELECT jsonb_agg(to_jsonb(x)||jsonb_build_object('reference_mass',x.reference_mass::text) ORDER BY x.material_requirement_id)
       FROM recipe_lot_material_scale x WHERE x.recipe_version_id=v.id),'[]'::jsonb),
   'compatibility_rules',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM recipe_compatibility_rule x WHERE x.recipe_version_id=v.id),'[]'::jsonb)
 ) INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

REVOKE ALL ON FUNCTION recipe_requirements_list(uuid),
 recipe_save_equipment_requirement(uuid,integer,uuid,uuid,text,text,text,integer,numeric,uuid),
 recipe_delete_equipment_requirement(uuid,integer,uuid),
 recipe_save_personnel_requirement(uuid,integer,uuid,uuid,text,text,integer),
 recipe_delete_personnel_requirement(uuid,integer,uuid),
 recipe_save_instruction(uuid,integer,uuid,uuid,text,integer,text,boolean),
 recipe_delete_instruction(uuid,integer,uuid),
 recipe_save_specification_link(uuid,integer,uuid,uuid,text,text),
 recipe_delete_specification_link(uuid,integer,uuid),
 recipe_save_lot_rule(uuid,integer,uuid,integer,boolean),
 recipe_delete_lot_rule(uuid,integer,uuid),
 recipe_save_compatibility_rule(uuid,integer,uuid,uuid,text),
 recipe_delete_compatibility_rule(uuid,integer,uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION recipe_requirements_list(uuid) FROM PUBLIC;

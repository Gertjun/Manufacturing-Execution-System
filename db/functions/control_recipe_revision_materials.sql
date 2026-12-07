-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Ingaande en uitgaande materialen van één receptfase in een Control Recipe-revisie.
CREATE FUNCTION control_recipe_revision_materials(p_revision uuid,p_element text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('code',m.code,'element_code',m.element_code,
               'material_code',d.code,'material_name',v.name,'material_revision',v.revision,'direction',m.direction,
               'scaling',m.scaling,'quantity',m.quantity,'unit',m.unit,
               'raw_material_id',d.raw_material_id,'raw_material_code',g.code,'raw_material_name',g.naam,'raw_material_unit',g.eenheid)
             ORDER BY m.direction,m.code),'[]'::jsonb)
      FROM control_recipe_material m JOIN material_definition_version v ON v.id=m.material_version_id
      JOIN material_definition d ON d.id=v.material_definition_id LEFT JOIN grondstof g ON g.id=d.raw_material_id
     WHERE m.revision_id=p_revision AND m.element_code=p_element
$$;

COMMENT ON FUNCTION control_recipe_revision_materials(uuid,text) IS
'D149: frozen material requirements of one recipe phase in a Control Recipe revision, with the linked raw material.';
REVOKE ALL ON FUNCTION control_recipe_revision_materials(uuid,text),control_recipe_registration_materials(uuid) FROM PUBLIC;

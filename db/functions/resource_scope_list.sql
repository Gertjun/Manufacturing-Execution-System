-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Security mag alleen identifiers en namen lezen die voor mapping nodig zijn;
-- geen classificatie, assethistorie of inhoudelijke mutatie.
CREATE FUNCTION resource_scope_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM resource_scope_actor();
    RETURN jsonb_build_object(
        'areas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'code',h.code,'name',h.name) ORDER BY h.code)
            FROM equipment_hierarchy h WHERE h.level='area'),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'code',e.code,'name',e.name,'hierarchy_id',e.hierarchy_id) ORDER BY e.code)
            FROM equipment e),'[]'::jsonb),
        'area_scopes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'area_code',s.area_code,'hierarchy_id',s.hierarchy_id) ORDER BY s.area_code)
            FROM resource_area_scope s),'[]'::jsonb),
        'equipment_scopes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'equipment_code',s.equipment_code,'equipment_id',s.equipment_id) ORDER BY s.equipment_code)
            FROM resource_equipment_scope s),'[]'::jsonb)
    );
END $$;

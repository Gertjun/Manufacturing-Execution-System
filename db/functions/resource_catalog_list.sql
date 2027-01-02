-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Expliciete projectie; geen directe tabeltoegang of client-scope.
-- Voor begrensde beheerders alleen toegestane middelen en hun eigen historie.
-- Globale klassen mogen als referentie worden gelezen, maar alleen wanneer
-- ten minste één concrete cataloguscontext is toegestaan.
CREATE FUNCTION resource_catalog_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; v_global boolean; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    v_global:=authorization_permits(actor,'resource.catalog.manage',NULL,NULL,NULL);
    WITH visible_equipment AS MATERIALIZED (
        SELECT e.id,e.code,e.name,e.hierarchy_id,e.change_no FROM equipment e
        WHERE resource_catalog_visible(actor,NULL,e.id)
    ), visible_hierarchy AS MATERIALIZED (
        SELECT h.id,h.code,h.name,h.level,h.parent_id,h.change_no FROM equipment_hierarchy h
        WHERE resource_catalog_visible(actor,h.id,NULL)
    ), visible_assignments AS MATERIALIZED (
        SELECT a.id,a.equipment_id,a.physical_asset_id,a.valid_from,a.valid_until
        FROM equipment_asset_assignment a JOIN visible_equipment e ON e.id=a.equipment_id
    )
    SELECT jsonb_build_object(
        'global',v_global,
        'hierarchy',coalesce((SELECT jsonb_agg(to_jsonb(h) ORDER BY h.code) FROM visible_hierarchy h),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(to_jsonb(e) ORDER BY e.code) FROM visible_equipment e),'[]'::jsonb),
        'classes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'code',c.code,'name',c.name,'change_no',c.change_no) ORDER BY c.code)
            FROM equipment_class c WHERE v_global OR EXISTS (SELECT 1 FROM visible_equipment) OR EXISTS (SELECT 1 FROM visible_hierarchy)),'[]'::jsonb),
        'class_assignments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'equipment_id',a.equipment_id,'equipment_class_id',a.equipment_class_id) ORDER BY a.id)
            FROM equipment_class_assignment a JOIN visible_equipment e ON e.id=a.equipment_id),'[]'::jsonb),
        'assets',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'code',a.code,'name',a.name,'change_no',a.change_no) ORDER BY a.code)
            FROM physical_asset a WHERE v_global OR EXISTS (SELECT 1 FROM visible_assignments x WHERE x.physical_asset_id=a.id)),'[]'::jsonb),
        'asset_assignments',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.valid_from,a.id) FROM visible_assignments a),'[]'::jsonb)
    ) INTO result;
    IF NOT v_global AND jsonb_array_length(result->'hierarchy')=0 AND jsonb_array_length(result->'equipment')=0 THEN
        RAISE EXCEPTION 'Geen actuele zichtbare middelenbeheercontext' USING ERRCODE='42501';
    END IF;
    RETURN result;
END $$;

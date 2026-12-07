-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_capability_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; catalog jsonb; result jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Hergebruik de bestaande catalogusautoriteit, inclusief lege globale context.
    catalog:=resource_catalog_list();
    WITH visible AS MATERIALIZED (
        SELECT e.id FROM equipment e WHERE resource_catalog_visible(actor,NULL,e.id) IS TRUE
    )
    SELECT jsonb_build_object(
        'global',catalog->'global',
        'equipment',catalog->'equipment',
        'properties',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',d.id,'code',d.code,'name',d.name,'quantity_kind_id',d.quantity_kind_id,
            'measurement_unit_id',d.measurement_unit_id,'unit',u.symbol) ORDER BY d.code)
            FROM equipment_property_definition d JOIN measurement_unit u ON u.id=d.measurement_unit_id),'[]'::jsonb),
        'capabilities',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',c.id,'equipment_id',c.equipment_id,'property_definition_id',c.property_definition_id,
            'revision',r.revision,'value',r.value::text,'reason',r.reason,'created_at',r.created_at,
            'capacity',EXISTS(SELECT 1 FROM equipment_capacity x WHERE x.capability_id=c.id))
            ORDER BY c.equipment_id,c.property_definition_id)
            FROM equipment_capability c JOIN visible e ON e.id=c.equipment_id
            LEFT JOIN LATERAL (SELECT revision,value,reason,created_at FROM equipment_capability_revision
                WHERE capability_id=c.id ORDER BY revision DESC LIMIT 1) r ON true),'[]'::jsonb)
    ) INTO result;
    RETURN result;
END $$;

REVOKE ALL ON FUNCTION resource_capability_list(),resource_status_visible(uuid,uuid),
    resource_status_list(),resource_status_history(uuid) FROM PUBLIC;

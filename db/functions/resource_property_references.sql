-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_property_references() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM resource_catalog_actor();
    RETURN jsonb_build_object(
        'quantity_kinds',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',k.id,'code',k.code,'name',k.name,'value_semantics',k.value_semantics)
            ORDER BY k.code) FROM quantity_kind k),'[]'::jsonb),
        'units',coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id',u.id,'quantity_kind_id',u.quantity_kind_id,'code',u.code,'symbol',u.symbol,'name',u.name)
            ORDER BY u.code) FROM measurement_unit u),'[]'::jsonb)
    );
END $$;

REVOKE ALL ON FUNCTION resource_property_references(),resource_status_access() FROM PUBLIC;

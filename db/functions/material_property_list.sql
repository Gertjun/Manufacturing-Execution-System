-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION material_property_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    PERFORM execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'material_version_id',p.material_version_id,'material_code',d.code,
        'material_revision',v.revision,'property_kind',p.property_kind,'revision',p.revision,'value',p.value::text,'unit_id',p.unit_id,'symbol',u.symbol,
        'conditions',p.conditions,'source_reference',p.source_reference,'created_by',g.gebruikersnaam,'created_at',p.created_at)
        ORDER BY d.code,v.revision,p.property_kind,p.revision)
      FROM material_property_value p JOIN material_definition_version v ON v.id=p.material_version_id JOIN material_definition d ON d.id=v.material_definition_id
      JOIN measurement_unit u ON u.id=p.unit_id JOIN gebruiker g ON g.id=p.created_by),'[]'::jsonb);
END $$;

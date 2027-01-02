-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Gedeelde catalogus: hergebruik de bestaande globale materiaalbeheerbevoegdheid.
-- Productspecifieke grants geven geen schrijfrecht op gedeelde definities.
-- Geen impliciete conversie, vrijgave of rekenengine; bestaande records blijven onveranderlijk.

CREATE FUNCTION unit_catalog_list() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM material_manage_actor();
 RETURN jsonb_build_object(
 'dimensions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM quantity_dimension x),'[]'::jsonb),
 'quantity_kinds',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.code) FROM quantity_kind x),'[]'::jsonb),
 'units',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.code) FROM measurement_unit x),'[]'::jsonb),
 'conversions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id) FROM unit_conversion x),'[]'::jsonb),
 'versions',COALESCE((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.conversion_id,x.revision) FROM unit_conversion_version x),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION unit_catalog_list(),
 unit_catalog_create_dimension(smallint,smallint,smallint,smallint,smallint,smallint,smallint),
 unit_catalog_create_kind(uuid,text,text,text),
 unit_catalog_create_unit(uuid,text,text,text),
 unit_catalog_create_conversion(uuid,uuid,numeric,numeric,numeric,text),
 unit_catalog_append_conversion(uuid,integer,numeric,numeric,numeric,text) FROM PUBLIC;

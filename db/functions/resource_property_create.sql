-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eigenschapsdefinities zijn globale referentiegegevens.
CREATE FUNCTION resource_property_create(p_code text,p_name text,p_kind uuid,p_unit uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment_property_definition(code,name,quantity_kind_id,measurement_unit_id)
        VALUES (p_code,p_name,p_kind,p_unit) RETURNING id INTO target;
    RETURN target;
END $$;

REVOKE ALL ON FUNCTION resource_property_create(text,text,uuid,uuid),
    resource_capability_create(uuid,uuid,numeric,text),
    resource_capability_revise(uuid,integer,numeric,text) FROM PUBLIC;

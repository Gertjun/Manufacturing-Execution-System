-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_asset_assign(p_equipment uuid,p_asset uuid,p_from timestamptz) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_catalog_actor();
    INSERT INTO equipment_asset_assignment(equipment_id,physical_asset_id,valid_from)
        VALUES (p_equipment,p_asset,p_from) RETURNING id INTO target;
    RETURN target;
END $$;

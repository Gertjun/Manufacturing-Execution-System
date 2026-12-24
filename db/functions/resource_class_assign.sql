-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION resource_class_assign(p_equipment uuid,p_class uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(NULL,p_equipment);
    INSERT INTO equipment_class_assignment(equipment_id,equipment_class_id)
        VALUES (p_equipment,p_class) RETURNING id INTO target;
    RETURN target;
END $$;

REVOKE ALL ON FUNCTION resource_class_assign(uuid,uuid),
    resource_asset_assign(uuid,uuid,timestamptz),
    resource_asset_close(uuid,timestamptz) FROM PUBLIC;

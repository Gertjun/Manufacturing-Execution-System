-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_equipment_scope_create(p_code text,p_equipment uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scope_actor();
    INSERT INTO resource_equipment_scope(equipment_code,equipment_id) VALUES (p_code,p_equipment) RETURNING id INTO target;
    RETURN target;
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION resource_equipment_create(p_code text,p_name text,p_hierarchy uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(p_hierarchy,NULL);
    INSERT INTO equipment(code,name,hierarchy_id) VALUES (p_code,p_name,p_hierarchy) RETURNING id INTO target;
    RETURN target;
END $$;

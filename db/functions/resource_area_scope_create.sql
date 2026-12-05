-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_area_scope_create(p_code text,p_hierarchy uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scope_actor();
    INSERT INTO resource_area_scope(area_code,hierarchy_id) VALUES (p_code,p_hierarchy) RETURNING id INTO target;
    RETURN target;
END $$;

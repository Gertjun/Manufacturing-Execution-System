-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION resource_hierarchy_create(p_code text,p_name text,p_level text,p_parent uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target uuid;
BEGIN
    PERFORM resource_scoped_actor(p_parent,NULL);
    INSERT INTO equipment_hierarchy(code,name,level,parent_id) VALUES (p_code,p_name,p_level,p_parent) RETURNING id INTO target;
    RETURN target;
END $$;

REVOKE ALL ON FUNCTION resource_hierarchy_create(text,text,text,uuid),
    resource_hierarchy_rename(uuid,integer,text),
    resource_equipment_create(text,text,uuid),
    resource_equipment_rename(uuid,integer,text),
    resource_asset_create(text,text),
    resource_asset_rename(uuid,integer,text) FROM PUBLIC;

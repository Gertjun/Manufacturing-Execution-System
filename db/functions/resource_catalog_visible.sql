-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Dezelfde vertrouwde context als bij de mutaties. Interne helper, geen app-ACL.
CREATE FUNCTION resource_catalog_visible(p_actor uuid,p_hierarchy uuid,p_equipment uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE location AS (
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h
        WHERE h.id=CASE WHEN p_equipment IS NULL THEN p_hierarchy
                        ELSE (SELECT e.hierarchy_id FROM equipment e WHERE e.id=p_equipment) END
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN location l ON h.id=l.parent_id
    )
    SELECT authorization_permits(p_actor,'resource.catalog.manage',
        (SELECT s.area_code FROM location l JOIN resource_area_scope s ON s.hierarchy_id=l.id WHERE l.level='area'),
        NULL,
        (SELECT s.equipment_code FROM resource_equipment_scope s WHERE s.equipment_id=p_equipment))
$$;

REVOKE ALL ON FUNCTION resource_catalog_visible(uuid,uuid,uuid),resource_catalog_list(),resource_scope_list() FROM PUBLIC;

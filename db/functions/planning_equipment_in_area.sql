-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Ligt het middel in het gebied van het work request (zelfde knooppunt of daaronder)?
CREATE FUNCTION planning_equipment_in_area(p_equipment uuid,p_hierarchy uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE up AS (
        SELECT h.id,h.parent_id FROM equipment e JOIN equipment_hierarchy h ON h.id=e.hierarchy_id WHERE e.id=p_equipment
        UNION ALL
        SELECT h.id,h.parent_id FROM equipment_hierarchy h JOIN up ON h.id=up.parent_id
    )
    SELECT EXISTS (SELECT 1 FROM up WHERE id=p_hierarchy)
$$;

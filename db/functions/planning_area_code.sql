-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Gebiedscode uitsluitend uit de expliciete scopemapping van het area boven het knooppunt (0136).
CREATE FUNCTION planning_area_code(p_hierarchy uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE ancestors AS (
        SELECT id,parent_id,level FROM equipment_hierarchy WHERE id=p_hierarchy
        UNION ALL
        SELECT h.id,h.parent_id,h.level FROM equipment_hierarchy h JOIN ancestors a ON h.id=a.parent_id
    )
    SELECT s.area_code FROM ancestors a JOIN resource_area_scope s ON s.hierarchy_id=a.id WHERE a.level='area'
$$;

REVOKE ALL ON FUNCTION planning_area_code(uuid),planning_actor(text,uuid,uuid),
    planning_order_create(uuid,numeric,uuid,timestamptz,integer,text,text),planning_order_lock(uuid,integer),
    planning_order_update(uuid,integer,numeric,uuid,timestamptz,integer,text,text),
    planning_order_transition(uuid,integer,text,text),planning_order_release(uuid,integer),
    planning_order_close(uuid,integer,text),planning_order_cancel(uuid,integer,text),
    planning_schedule_create(uuid,timestamptz,timestamptz,text),planning_schedule_lock(uuid,integer),
    planning_schedule_update(uuid,integer,timestamptz,timestamptz,text),
    planning_schedule_revise(uuid,integer,timestamptz,timestamptz,text),
    planning_schedule_publish(uuid,integer),planning_schedule_cancel(uuid,integer,text) FROM PUBLIC;

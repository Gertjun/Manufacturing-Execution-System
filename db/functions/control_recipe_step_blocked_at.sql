-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- V4: blokkade van een middel op een tijdstip (de status die toen gold).
CREATE FUNCTION control_recipe_step_blocked_at(p_rev uuid,p_stap uuid,p_at timestamptz) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT string_agg(DISTINCT e.equipment_code,', ') FROM control_recipe_step_equipment(p_rev,p_stap) e
     WHERE (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=e.equipment_id AND h.created_at<=p_at
             ORDER BY h.revision DESC LIMIT 1)='blocked'
$$;

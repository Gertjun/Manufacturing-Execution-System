-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_execution_previous(lot_id uuid, step_id uuid)
RETURNS uuid LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH execution_route AS (SELECT * FROM lot_execution_route(lot_id))
    SELECT previous.processtap_id
      FROM execution_route previous CROSS JOIN execution_route current_step
     WHERE current_step.processtap_id=step_id AND previous.plek<current_step.plek
     ORDER BY previous.plek DESC LIMIT 1
$$;

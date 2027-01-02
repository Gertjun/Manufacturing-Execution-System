-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_order_release(p_id uuid,p_expected integer) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT planning_order_transition(p_id,p_expected,'released',NULL)
$$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION notification_reader(p_user uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT EXISTS (SELECT 1 FROM (SELECT NULL::uuid AS id UNION ALL SELECT id FROM product) p
                 WHERE notification_permits(p_user,ARRAY['ploegleider','kwaliteit','kwaliteit_meten','planner','productiemanager','process_engineer'],p.id))
$$;

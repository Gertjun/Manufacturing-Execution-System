-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Migratie 0167: beveiligde leesprojecties planning en werkvrijgave (#117.4, #119).
-- Alleen lezen, actuele scope per order/work request. Job responses zijn een projectie op
-- bestaande feiten (job-statushistorie en batch), geen tweede bron van uitvoeringsgegevens.

CREATE FUNCTION planning_can_read(p_actor uuid,p_hierarchy uuid,p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(authorization_permits(p_actor,'planning.read',
        CASE WHEN p_hierarchy IS NULL THEN NULL ELSE planning_area_code(p_hierarchy) END,p_product,NULL),false)
$$;

REVOKE ALL ON FUNCTION planning_can_read(uuid,uuid,uuid), planning_job_json(uuid), planning_overview(boolean),
    planning_schedule_list(), planning_references(uuid), planning_job_detail(uuid) FROM PUBLIC;

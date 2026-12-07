-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bevoegdheid in de scope van de batch (gebied van het work request, product van de order).
CREATE FUNCTION control_recipe_change_permits(p_actor uuid,p_permission text,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,planning_area_code(w.hierarchy_id),o.product_id,NULL)
      FROM job_order j JOIN work_request w ON w.id=j.work_request_id JOIN production_order o ON o.id=w.production_order_id
     WHERE j.id=p_job),false)
$$;

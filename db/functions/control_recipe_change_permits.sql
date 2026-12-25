-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_change_permits(p_actor uuid,p_permission text,p_job uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,p_permission,planning_area_code(j.hierarchy_id),o.product_id,NULL)
      FROM job_order j JOIN production_order o ON o.id=j.production_order_id
     WHERE j.id=p_job),false)
$$;

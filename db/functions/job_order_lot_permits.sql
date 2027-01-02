-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Mag deze persoon de batch indelen in dit lot. Zowel het gebied van de batch als dat van het lot telt.
CREATE FUNCTION job_order_lot_permits(p_actor uuid,p_job uuid,p_request uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce((SELECT authorization_permits(p_actor,'planning.lot.assign',planning_area_code(j.hierarchy_id),o.product_id,NULL)
        AND (p_request IS NULL OR authorization_permits(p_actor,'planning.lot.assign',planning_area_code(w.hierarchy_id),o.product_id,NULL))
      FROM job_order j JOIN production_order o ON o.id=j.production_order_id LEFT JOIN work_request w ON w.id=p_request WHERE j.id=p_job),false)
$$;

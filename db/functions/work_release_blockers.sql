-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION work_release_blockers(p_job uuid, p_actor uuid) RETURNS text[]
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE o production_order%ROWTYPE; j job_order%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RETURN ARRAY['unknown_job']; END IF;
    SELECT * INTO o FROM production_order WHERE id=j.production_order_id;
    IF authorization_permits(p_actor,'dispatch.release',planning_area_code(j.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RETURN ARRAY['no_permission'];
    END IF;
    RETURN work_release_findings(p_job);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Planningswaarschuwingen voor bevoegde lezers; geen besluit, geen wijziging.
CREATE FUNCTION planning_job_warnings(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; product uuid;
BEGIN
    SELECT x.* INTO w FROM job_order j JOIN work_request x ON x.id=j.work_request_id WHERE j.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    PERFORM planning_actor('planning.read',w.hierarchy_id,product);
    RETURN jsonb_build_object('job_order_id',p_job,'warnings',to_jsonb(planning_resource_findings(p_job,false)));
END $$;

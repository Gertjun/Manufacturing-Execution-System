-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION planning_job_warnings(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; product uuid;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    PERFORM planning_actor('planning.read',j.hierarchy_id,product);
    RETURN jsonb_build_object('job_order_id',p_job,'warnings',to_jsonb(planning_resource_findings(p_job,false)));
END $$;

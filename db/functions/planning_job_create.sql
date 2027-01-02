-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_job_create(p_request uuid,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target job_order%ROWTYPE;
BEGIN
    PERFORM planning_request_lock(p_request,NULL);
    actor:=execution_transaction_actor();
    INSERT INTO job_order(work_request_id,recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end,sequence,created_by)
    VALUES (p_request,p_release,p_quantity,p_unit,p_start,p_end,p_sequence,actor) RETURNING * INTO target;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_job_assign_personnel(p_job uuid,p_expected integer,p_requirement uuid,p_user uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
    n:=planning_job_touch(p_job,p_expected);
    INSERT INTO job_order_personnel_plan(job_order_id,recipe_personnel_requirement_id,user_id,created_by)
    VALUES (p_job,p_requirement,p_user,execution_transaction_actor()) RETURNING id INTO target;
    RETURN jsonb_build_object('id',target,'change_no',n);
END $$;

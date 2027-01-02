-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION planning_job_lock(p_id uuid,p_expected integer) RETURNS job_order
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; req uuid; ord uuid; product uuid;
BEGIN
    SELECT work_request_id,production_order_id INTO req,ord FROM job_order WHERE id=p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    -- D188: order en gebied van de batch zelf; het lot, als dat er is, wordt mee vergrendeld.
    PERFORM 1 FROM production_order WHERE id=ord OR id=(SELECT production_order_id FROM work_request WHERE id=req) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=req FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_id FOR UPDATE;
    SELECT product_id INTO product FROM production_order WHERE id=ord;
    PERFORM planning_actor('planning.order.manage',j.hierarchy_id,product);
    IF j.change_no IS DISTINCT FROM p_expected OR j.work_request_id IS DISTINCT FROM req THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN j;
END $$;

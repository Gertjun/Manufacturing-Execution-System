-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Batch plannen bij een order. Het lot is een keuze; zonder gebied volgt het gebied van het lot.
CREATE FUNCTION planning_order_job_create(p_order uuid,p_hierarchy uuid,p_request uuid,p_release uuid,p_quantity numeric,p_unit uuid,
    p_start timestamptz,p_end timestamptz,p_sequence integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; o production_order%ROWTYPE; w work_request%ROWTYPE; area uuid; target job_order%ROWTYPE;
BEGIN
    PERFORM 1 FROM production_order WHERE id=p_order OR id=(SELECT production_order_id FROM work_request WHERE id=p_request) ORDER BY id FOR UPDATE;
    SELECT * INTO o FROM production_order WHERE id=p_order;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende productieorder' USING ERRCODE='23503'; END IF;
    IF p_request IS NOT NULL THEN w:=planning_request_lock(p_request,NULL); END IF;
    area:=coalesce(p_hierarchy,w.hierarchy_id);
    IF area IS NULL THEN RAISE EXCEPTION 'Kies een gebied voor deze batch' USING ERRCODE='22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM equipment_hierarchy WHERE id=area AND level IN ('area','cell')) THEN
        RAISE EXCEPTION 'Onbekend gebied' USING ERRCODE='23503';
    END IF;
    actor:=planning_actor('planning.order.manage',area,o.product_id);
    INSERT INTO job_order(production_order_id,hierarchy_id,work_request_id,recipe_release_id,planned_quantity,measurement_unit_id,planned_start,planned_end,sequence,created_by)
    VALUES (p_order,area,p_request,p_release,p_quantity,p_unit,p_start,p_end,p_sequence,actor) RETURNING * INTO target;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by)
    VALUES (target.id,0,NULL,'planned',actor);
    RETURN jsonb_build_object('id',target.id,'code',target.code,'change_no',0);
END $$;

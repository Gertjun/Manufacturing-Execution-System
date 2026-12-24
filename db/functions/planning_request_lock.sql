-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION planning_request_lock(p_id uuid,p_expected integer) RETURNS work_request
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE w work_request%ROWTYPE; product uuid;
BEGIN
    SELECT o.product_id INTO product FROM work_request x JOIN production_order o ON o.id=x.production_order_id WHERE x.id=p_id;
    PERFORM 1 FROM production_order o JOIN work_request x ON x.production_order_id=o.id WHERE x.id=p_id FOR UPDATE OF o;
    SELECT * INTO w FROM work_request WHERE id=p_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503'; END IF;
    PERFORM planning_actor('planning.order.manage',w.hierarchy_id,product);
    IF p_expected IS NOT NULL AND w.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Work request is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    RETURN w;
END $$;

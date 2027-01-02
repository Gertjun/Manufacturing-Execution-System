-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION product_lots_without_number() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_object_agg(x.product_id,x.lots),'{}'::jsonb) FROM (SELECT o.product_id,count(*) AS lots
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id
     WHERE w.status='planned' AND NOT EXISTS (SELECT 1 FROM lot_number n WHERE n.work_request_id=w.id) GROUP BY o.product_id) x
$$;

REVOKE ALL ON FUNCTION product_lots_without_number(),planning_work_number(uuid),planning_finding_details(uuid[]),planning_candidate_status(uuid) FROM PUBLIC;

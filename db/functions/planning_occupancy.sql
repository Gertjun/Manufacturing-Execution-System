-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bevinding 20 en punt 152: ook het nummer van het andere werk, als de persoon dat mag zien.
CREATE OR REPLACE FUNCTION planning_occupancy(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); j job_order%ROWTYPE; product uuid;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    IF NOT planning_can_read(actor,j.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',x.id,'planned_start',x.planned_start,'planned_end',x.planned_end,
             'number',CASE WHEN planning_can_read(actor,x.hierarchy_id,(SELECT product_id FROM production_order WHERE id=x.production_order_id)) THEN planning_work_number(x.job) END) ORDER BY x.planned_start,x.id)
      FROM (SELECT p.equipment_id AS id,o.planned_start,o.planned_end,o.id AS job,o.hierarchy_id,o.production_order_id FROM job_order_equipment_plan p JOIN job_order o ON o.id=p.job_order_id
             WHERE p.removed_at IS NULL AND o.id<>j.id AND o.status IN ('planned','dispatched','in_execution')
               AND tstzrange(o.planned_start,o.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
            UNION
            SELECT p.user_id,o.planned_start,o.planned_end,o.id,o.hierarchy_id,o.production_order_id FROM job_order_personnel_plan p JOIN job_order o ON o.id=p.job_order_id
             WHERE p.removed_at IS NULL AND p.user_id IS NOT NULL AND o.id<>j.id AND o.status IN ('planned','dispatched','in_execution')
               AND tstzrange(o.planned_start,o.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')) x),'[]'::jsonb);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Punt 161: van alle middelen die je kunt kiezen, welke nu geblokkeerd zijn of nog geen technische status hebben.
CREATE FUNCTION planning_candidate_status(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); j job_order%ROWTYPE;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    IF NOT planning_can_read(actor,j.hierarchy_id,(SELECT product_id FROM production_order WHERE id=j.production_order_id)) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    RETURN coalesce((SELECT jsonb_object_agg(e.id,coalesce(s.status,'unknown')) FROM equipment e
        LEFT JOIN LATERAL (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=e.id ORDER BY h.revision DESC LIMIT 1) s ON true
       WHERE (s.status IS NULL OR s.status='blocked') AND planning_equipment_in_area(e.id,j.hierarchy_id)
         AND EXISTS (SELECT 1 FROM equipment_class_assignment a JOIN recipe_equipment_requirement q ON q.equipment_class_id=a.equipment_class_id
              JOIN LATERAL planning_release_context(j.recipe_release_id) ctx ON q.recipe_version_id=ctx.recipe_version_id WHERE a.equipment_id=e.id)),'{}'::jsonb);
END $$;

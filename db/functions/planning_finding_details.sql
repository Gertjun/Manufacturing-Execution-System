-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bij elke waarschuwing of blokkade: om welk middel, welke persoon, welke vereiste of welk ander werk het gaat.
-- Dezelfde voorwaarden als planning_resource_findings; die blijft beslissen, dit legt alleen uit.
CREATE FUNCTION planning_finding_details(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor();
BEGIN
    RETURN coalesce((WITH job AS (
        SELECT j.*,ctx.recipe_version_id AS version FROM job_order j JOIN production_order o ON o.id=j.production_order_id
          CROSS JOIN LATERAL planning_release_context(j.recipe_release_id) ctx
         WHERE j.id=ANY(p_jobs) AND planning_can_read(actor,j.hierarchy_id,o.product_id)),
      used AS (SELECT DISTINCT j.id AS job,j.planned_start,j.planned_end,e.id,e.code,e.name,q.equipment_class_id,q.minimum_capacity,q.capacity_unit_id,q.capacity_property_definition_id
          FROM job j JOIN job_order_equipment_plan p ON p.job_order_id=j.id AND p.removed_at IS NULL
          JOIN equipment e ON e.id=p.equipment_id JOIN recipe_equipment_requirement q ON q.id=p.recipe_equipment_requirement_id),
      state AS (SELECT u.*,(SELECT s.status FROM equipment_status_history s WHERE s.equipment_id=u.id ORDER BY s.revision DESC LIMIT 1) AS status FROM used u),
      detail AS (
        SELECT job,CASE WHEN status IS NULL THEN 'equipment_status_unknown' ELSE 'equipment_blocked' END AS finding,code AS subject,name AS subject_name,NULL::uuid AS other
          FROM state WHERE status IS NULL OR status='blocked'
        UNION
        SELECT s.job,CASE WHEN o.status='planned' THEN 'equipment_overlap' ELSE 'equipment_conflict' END,s.code,s.name,o.id
          FROM state s JOIN job_order_equipment_plan p ON p.equipment_id=s.id AND p.removed_at IS NULL JOIN job_order o ON o.id=p.job_order_id AND o.id<>s.job
         WHERE o.status IN ('planned','dispatched','in_execution') AND tstzrange(o.planned_start,o.planned_end,'[)') && tstzrange(s.planned_start,s.planned_end,'[)')
        UNION
        SELECT s.job,CASE x.status WHEN 'unsuitable' THEN 'capacity_insufficient' ELSE 'capacity_unknown' END,s.code,s.name,NULL
          FROM state s CROSS JOIN LATERAL (SELECT CASE WHEN s.capacity_property_definition_id IS NULL THEN 'unknown'
                 ELSE equipment_suitability(s.id,s.equipment_class_id,s.capacity_property_definition_id,s.capacity_unit_id,'minimum',s.minimum_capacity,true)->>'status' END AS status) x
         WHERE s.minimum_capacity IS NOT NULL AND x.status IN ('unsuitable','unknown')
        UNION
        SELECT j.id,'equipment_missing',q.code,q.description,NULL FROM job j JOIN recipe_equipment_requirement q ON q.recipe_version_id=j.version
         WHERE NOT recipe_element_lot_only(q.procedural_element_id) AND q.required_count>(SELECT count(*) FROM job_order_equipment_plan p
                  WHERE p.job_order_id=j.id AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL)
        UNION
        SELECT j.id,'personnel_missing',q.code,q.qualification_description,NULL FROM job j JOIN recipe_personnel_requirement q ON q.recipe_version_id=j.version
         WHERE NOT recipe_element_lot_only(q.procedural_element_id) AND q.required_count>(SELECT count(*) FROM job_order_personnel_plan p
                  WHERE p.job_order_id=j.id AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL)
        UNION
        SELECT j.id,'qualification_missing',g.gebruikersnaam,q.qualification_description,NULL FROM job j JOIN job_order_personnel_plan p ON p.job_order_id=j.id AND p.removed_at IS NULL
          JOIN gebruiker g ON g.id=p.user_id JOIN recipe_personnel_requirement q ON q.id=p.recipe_personnel_requirement_id
         WHERE NOT planning_qualified(p.user_id,q.qualification_code,greatest(j.planned_start,clock_timestamp())))
      SELECT jsonb_agg(jsonb_build_object('job_order_id',d.job,'finding',d.finding,'subject',d.subject,'subject_name',d.subject_name,
               'number',CASE WHEN planning_can_read(actor,o.hierarchy_id,po.product_id) THEN planning_work_number(o.id) END,
               'planned_start',o.planned_start,'planned_end',o.planned_end) ORDER BY d.job,d.finding,d.subject,o.planned_start)
        FROM detail d LEFT JOIN job_order o ON o.id=d.other LEFT JOIN production_order po ON po.id=o.production_order_id),'[]'::jsonb);
END $$;

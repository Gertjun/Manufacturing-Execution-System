-- Planning zegt bij een blokkade welk middel, welke persoon en welk ander werk (D206, 28 december 2026). Alleen lezen; geen regel verandert.
-- D145: volledige CREATE OR REPLACE.
SET search_path=fabriek,public;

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

-- Het nummer waaronder de vloer dit werk kent; zonder nummer de opdracht.
CREATE FUNCTION planning_work_number(p_job uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT coalesce((SELECT b.batchnummer FROM batch b WHERE b.id=j.batch_id),(SELECT l.lotnummer FROM lot l WHERE l.id=j.lot_id),j.code) FROM job_order j WHERE j.id=p_job
$$;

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

-- Punt 87: hoeveel lots al een nummer uit de reeks hebben, en hoeveel open lots er nog geen hebben (die krijgen het bij het instellen).
CREATE OR REPLACE FUNCTION product_lot_numbering_list() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('product_id',n.product_id,'prefix',n.prefix,'digits',n.digits,'next_number',n.next_number,'change_no',n.change_no,
        'example',n.prefix||lpad(n.next_number::text,greatest(n.digits,length(n.next_number::text)),'0'),
        'issued',(SELECT count(*) FROM lot_number x WHERE x.product_id=n.product_id))),'[]'::jsonb) FROM product_lot_numbering n
$$;
CREATE FUNCTION product_lots_without_number() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT coalesce(jsonb_object_agg(x.product_id,x.lots),'{}'::jsonb) FROM (SELECT o.product_id,count(*) AS lots
      FROM work_request w JOIN production_order o ON o.id=w.production_order_id
     WHERE w.status='planned' AND NOT EXISTS (SELECT 1 FROM lot_number n WHERE n.work_request_id=w.id) GROUP BY o.product_id) x
$$;

REVOKE ALL ON FUNCTION product_lots_without_number(),planning_work_number(uuid),planning_finding_details(uuid[]),planning_candidate_status(uuid) FROM PUBLIC;

-- H4 (bevindingen 45, 60, 96): product, recept met revisie en productieorder bij een batch, alleen om te tonen.
-- Geen eigen toegangscontrole op rijen: de aanroepende route levert alleen batches die de persoon al mag zien.
SET search_path=fabriek,public;

CREATE FUNCTION batch_work_context(p_numbers text[]) RETURNS TABLE(batch_number text,product_code text,product_name text,
    recipe_code text,recipe_name text,recipe_revision integer,order_code text,lot_number text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT b.batchnummer,p.code,p.naam,recipe.code,recipe.name,recipe.revision,work.code,l.lotnummer
      FROM batch b
      LEFT JOIN product p ON p.id=b.product_id
      LEFT JOIN lot l ON l.id=b.lot_id
      LEFT JOIN LATERAL (SELECT m.code,v.name,v.revision FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
            JOIN master_recipe_version v ON v.id=r.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id
           WHERE c.batch_id=b.id ORDER BY r.revision DESC LIMIT 1) recipe ON true
      LEFT JOIN LATERAL (SELECT o.code FROM job_order j JOIN production_order o ON o.id=j.production_order_id
           WHERE j.batch_id=b.id ORDER BY j.created_at DESC,j.id LIMIT 1) work ON true
     WHERE b.batchnummer=ANY(p_numbers)
$$;
REVOKE ALL ON FUNCTION batch_work_context(text[]) FROM PUBLIC;

-- Bevinding 22: per geplande batch of alle middelen en personen uit het recept zijn gekozen. Alleen batches die de persoon mag zien.
CREATE FUNCTION planning_staffing(p_jobs uuid[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor();
BEGIN
    RETURN coalesce((SELECT jsonb_object_agg(j.id,jsonb_build_object(
        'equipment_missing',EXISTS (SELECT 1 FROM recipe_equipment_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id) AND q.required_count>(SELECT count(*) FROM job_order_equipment_plan p
                  WHERE p.job_order_id=j.id AND p.recipe_equipment_requirement_id=q.id AND p.removed_at IS NULL)),
        'personnel_missing',EXISTS (SELECT 1 FROM recipe_personnel_requirement q WHERE q.recipe_version_id=ctx.recipe_version_id
             AND NOT recipe_element_lot_only(q.procedural_element_id) AND q.required_count>(SELECT count(*) FROM job_order_personnel_plan p
                  WHERE p.job_order_id=j.id AND p.recipe_personnel_requirement_id=q.id AND p.removed_at IS NULL))))
      FROM job_order j JOIN production_order o ON o.id=j.production_order_id CROSS JOIN LATERAL planning_release_context(j.recipe_release_id) ctx
     WHERE j.id=ANY(p_jobs) AND j.status='planned' AND planning_can_read(actor,j.hierarchy_id,o.product_id)),'{}'::jsonb);
END $$;

-- Bevinding 20: welke middelen en personen in dezelfde tijd al ander werk hebben. Alleen om te tonen; kiezen mag nog steeds.
CREATE FUNCTION planning_occupancy(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid:=execution_transaction_actor(); j job_order%ROWTYPE; product uuid;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT product_id INTO product FROM production_order WHERE id=j.production_order_id;
    IF NOT planning_can_read(actor,j.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',x.id,'planned_start',x.planned_start,'planned_end',x.planned_end) ORDER BY x.planned_start,x.id)
      FROM (SELECT p.equipment_id AS id,o.planned_start,o.planned_end FROM job_order_equipment_plan p JOIN job_order o ON o.id=p.job_order_id
             WHERE p.removed_at IS NULL AND o.id<>j.id AND o.status IN ('planned','dispatched','in_execution')
               AND tstzrange(o.planned_start,o.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')
            UNION
            SELECT p.user_id,o.planned_start,o.planned_end FROM job_order_personnel_plan p JOIN job_order o ON o.id=p.job_order_id
             WHERE p.removed_at IS NULL AND p.user_id IS NOT NULL AND o.id<>j.id AND o.status IN ('planned','dispatched','in_execution')
               AND tstzrange(o.planned_start,o.planned_end,'[)') && tstzrange(j.planned_start,j.planned_end,'[)')) x),'[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION planning_staffing(uuid[]),planning_occupancy(uuid) FROM PUBLIC;

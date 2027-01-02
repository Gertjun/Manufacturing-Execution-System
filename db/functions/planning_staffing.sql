-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

REVOKE ALL ON FUNCTION planning_staffing(uuid[]),planning_occupancy(uuid) FROM PUBLIC;

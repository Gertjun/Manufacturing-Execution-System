-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Leesprojectie voor planning: berekeningen per revisie (zelfde inzage als de Control Recipe).
CREATE FUNCTION control_recipe_calculations_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; w work_request%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT x.* INTO w FROM job_order j JOIN work_request x ON x.id=j.work_request_id WHERE j.id=p_job;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF w.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    RETURN jsonb_build_object('preview',CASE WHEN (SELECT status FROM job_order WHERE id=p_job) IN ('planned') AND EXISTS (
            SELECT 1 FROM recipe_scaling_rule s JOIN recipe_release rr ON rr.recipe_version_id=s.recipe_version_id JOIN job_order j ON j.recipe_release_id=rr.id WHERE j.id=p_job)
          THEN control_recipe_rule_results(p_job,(SELECT planned_quantity FROM job_order WHERE id=p_job)) END,
        'calculations',coalesce((SELECT jsonb_agg(jsonb_build_object('revision',r.revision,'rule_code',c.rule_code,'target_kind',c.target_kind,'target_code',c.target_code,
            'inputs',c.inputs,'si_result',c.si_result,'unrounded',c.unrounded,'result',c.result,'output_unit',c.output_unit,'rounding',c.rounding) ORDER BY r.revision,c.rule_code,c.target_code)
          FROM control_recipe cr JOIN control_recipe_revision r ON r.control_recipe_id=cr.id JOIN control_recipe_calculation c ON c.revision_id=r.id
         WHERE cr.job_order_id=p_job),'[]'::jsonb));
END $$;

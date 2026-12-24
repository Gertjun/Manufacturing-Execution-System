-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.control_recipe_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; cr control_recipe%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF j.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr.id IS NULL THEN RETURN jsonb_build_object('control_recipe',NULL,'revisions','[]'::jsonb); END IF;
    RETURN jsonb_build_object('control_recipe',jsonb_build_object('id',cr.id,'code',cr.code,'batch_id',cr.batch_id),
      'revisions',coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',r.id,'revision',r.revision,'baseline',r.baseline,'job_dispatch_id',r.job_dispatch_id,'recipe_version_id',r.recipe_version_id,
          'planned_quantity',r.planned_quantity::text,'reference_quantity',r.reference_quantity::text,'unit',u.symbol,'rounding',r.rounding,
          'created_at',r.created_at,'created_by_name',g.gebruikersnaam,'instructions',r.instructions,'equipment',r.equipment,
          'change',(SELECT jsonb_build_object('id',c.id,'change_class',c.change_class,'item_kind',c.item_kind,'item_code',c.item_code,
                 'limit_category',c.limit_category,'old_value',c.old_value,'new_value',c.new_value,'unit',c.unit,'reason',c.reason)
                 FROM control_recipe_change c WHERE c.id=r.change_id),
          'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                 'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam,'execution_level',s.execution_level)
                 ORDER BY recipe_element_order_key(s.procedural_element_id),s.element_code) FROM control_recipe_step s WHERE s.revision_id=r.id),'[]'::jsonb),
          'parameters',coalesce((SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'data_type',p.data_type,'unit',p.unit,'required',p.required,
                 'critical',p.critical,'element_code',p.element_code,'veld_code',p.veld_code,
                 'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                     'source_target',l.source_target::text,'source_lower',l.source_lower::text,'source_upper',l.source_upper::text,
                     'target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text) ORDER BY l.category)
                   FROM control_recipe_parameter_limit l WHERE l.parameter_id=p.id),'[]'::jsonb)) ORDER BY p.code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id),'[]'::jsonb),
          'materials',coalesce((SELECT jsonb_agg(jsonb_build_object('code',m.code,'direction',m.direction,'scaling',m.scaling,
                 'source_quantity',m.source_quantity::text,'quantity',m.quantity::text,'unit',m.unit,'element_code',m.element_code,
                 'material_version_id',m.material_version_id) ORDER BY m.code)
                 FROM control_recipe_material m WHERE m.revision_id=r.id),'[]'::jsonb),
          'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('qualification_code',q.qualification_code,
                 'qualification_description',q.qualification_description,'required_count',q.required_count,'element_code',q.element_code,
                 'planned_users',(SELECT coalesce(jsonb_agg(x.gebruikersnaam ORDER BY x.gebruikersnaam),'[]'::jsonb) FROM gebruiker x WHERE x.id=ANY(q.planned_user_ids)))
                 ORDER BY q.qualification_code) FROM control_recipe_personnel_requirement q WHERE q.revision_id=r.id),'[]'::jsonb)
        ) ORDER BY r.revision) FROM control_recipe_revision r JOIN measurement_unit u ON u.id=r.measurement_unit_id
            JOIN gebruiker g ON g.id=r.created_by WHERE r.control_recipe_id=cr.id),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION control_recipe_read(uuid) FROM PUBLIC;

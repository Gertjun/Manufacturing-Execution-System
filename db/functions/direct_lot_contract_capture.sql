-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION direct_lot_contract_capture(p_job uuid,p_actor uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; r recipe_release%ROWTYPE; product uuid; moment timestamptz:=clock_timestamp();
    structure jsonb; scales jsonb; candidate jsonb; rules jsonb;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT * INTO r FROM recipe_release WHERE id=j.recipe_release_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF cardinality(direct_lot_findings(p_job))>0 THEN
        RAISE EXCEPTION 'Lotcontract geblokkeerd: %',array_to_string(direct_lot_findings(p_job),', ') USING ERRCODE='55000';
    END IF;
    structure:=lot_procedure_structure(r.id,NULL);
    scales:=direct_lot_scales(r.recipe_version_id,j.planned_quantity);
    SELECT coalesce(jsonb_agg(to_jsonb(s)||jsonb_build_object('occurrence_id',p.procedural_element_id) ORDER BY s.parameter_id,s.category),'[]'::jsonb) INTO rules
      FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON (p.recipe_version_id,p.id)=(s.recipe_version_id,s.parameter_id)
     WHERE s.recipe_version_id=r.recipe_version_id;
    candidate:=jsonb_build_object('production_mode','direct_lot','request_id',w.id,'measurement_cutoff',moment,
        'original_release_id',r.id,'selected_release_id',r.id,'recipe_version_id',r.recipe_version_id,'review_round_id',r.round_id,
        'source_evidence',jsonb_build_object('request_id',w.id,'request_change_no',w.change_no,'original_release_id',r.id,'product_id',product,'jobs','[]'::jsonb,
            'direct_job',jsonb_build_object('job_id',j.id,'planned_quantity',j.planned_quantity,'measurement_unit_id',j.measurement_unit_id)),
        'formation',NULL,'lot_applications',structure->'lot_steps',
        'requirements',lot_procedure_requirements(r.id,NULL),'parameters',lot_procedure_parameters(r.id,NULL),'materials',lot_procedure_materials(r.id,NULL),
        'parameter_identities',lot_procedure_parameter_identities(r.id),'scale_rules',rules,'formation_limits',scales->'limits',
        'material_quantities',scales->'quantities','procedure_evidence',jsonb_build_object('blockers','[]'::jsonb),'scale_evidence',NULL);
    INSERT INTO lot_control_recipe(lot_id,work_request_id,nominal_batch_count,actual_batch_count,approval_required,composition,lot_route,formed_by,formed_at)
    VALUES (w.lot_id,w.id,NULL,0,false,'[]'::jsonb,(SELECT jsonb_agg(x.item->>'step_code' ORDER BY x.pos) FROM jsonb_array_elements(structure->'lot_steps') WITH ORDINALITY x(item,pos)),p_actor,moment);
    INSERT INTO lot_contract_snapshot(lot_id,work_request_id,original_release_id,selected_release_id,recipe_version_id,review_round_id,measurement_cutoff,evidence)
    VALUES (w.lot_id,w.id,r.id,r.id,r.recipe_version_id,r.round_id,moment,
        jsonb_build_object('status','projected','formation_authorized',false,'blockers','[]'::jsonb,'candidate',candidate));
    PERFORM lot_contract_application_capture(w.lot_id);
END $$;

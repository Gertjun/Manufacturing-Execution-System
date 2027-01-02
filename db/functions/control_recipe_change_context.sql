-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION control_recipe_change_context(p_batch uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; cr control_recipe%ROWTYPE; rev control_recipe_revision%ROWTYPE; items jsonb:='[]'; x record; t jsonb;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO cr FROM control_recipe WHERE batch_id=p_batch;
    IF cr.id IS NULL OR NOT control_recipe_change_reader(actor,cr.job_order_id) THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor wijzigingen van deze Control Recipe' USING ERRCODE='42501';
    END IF;
    SELECT * INTO rev FROM control_recipe_revision WHERE id=control_recipe_current_revision(p_batch);
    FOR x IN SELECT 'parameter_limit' AS kind,p.code,l.category,p.name AS label FROM control_recipe_parameter p
               JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id WHERE p.revision_id=rev.id
             UNION ALL SELECT k,m.code,NULL,m.code FROM control_recipe_material m CROSS JOIN (VALUES ('material_quantity'),('material_substitution')) v(k)
               WHERE m.revision_id=rev.id
             UNION ALL SELECT 'instruction',i.value->>'code',NULL,'Instructie '||(i.value->>'code') FROM jsonb_array_elements(rev.instructions) i
               WHERE coalesce((i.value->>'adjustable')::boolean,false) ORDER BY 1,2,3 LOOP
        t:=control_recipe_change_target(rev.id,x.kind,x.code,x.category);
        items:=items||jsonb_build_object('item_kind',x.kind,'item_code',x.code,'limit_category',x.category,'label',x.label,'change_class',(t->>'class')::integer,
            'required_approvals',t->'approvals','unit',t->>'unit','old_value',t->'old','element_code',t->>'element_code','processtap_code',t->>'processtap_code',
            'executed',control_recipe_change_executed(p_batch,t),
            'candidates',CASE WHEN x.kind='material_substitution' THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'code',d.code,
                'revision',v.revision,'name',v.name) ORDER BY d.code,v.revision) FROM material_definition_version v JOIN material_definition d ON d.id=v.material_definition_id
                WHERE v.measurement_unit_id IS NOT DISTINCT FROM (t->>'material_unit_id')::uuid AND v.unit IS NOT DISTINCT FROM t->>'material_unit'
                  AND v.id IS DISTINCT FROM (t->'old'->>'material_version_id')::uuid),'[]'::jsonb) END);
    END LOOP;
    RETURN jsonb_build_object('batch_id',p_batch,'control_recipe_code',cr.code,'revision',rev.revision,'baseline',rev.baseline,
        'in_execution',(SELECT status='in_execution' FROM job_order WHERE id=cr.job_order_id),
        'open_change_id',(SELECT id FROM control_recipe_change WHERE control_recipe_id=cr.id AND status='requested'),'items',items);
END $$;

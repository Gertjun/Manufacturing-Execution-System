-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION genealogy_contract(s lot_contract_snapshot,w work_request,f lot_control_recipe,product_key uuid,original jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE candidate jsonb:=s.evidence->'candidate'; source_data jsonb:=candidate->'source_evidence';
 apps jsonb:=candidate->'lot_applications'; selected jsonb:=genealogy_release(s.selected_release_id,product_key);
 formation_app uuid;
BEGIN
 IF original IS NULL OR selected IS NULL OR (s.work_request_id,s.original_release_id) IS DISTINCT FROM (w.id,w.norm_recipe_release_id)
 OR (selected->>'recipe_version_id',selected->>'review_round_id') IS DISTINCT FROM (s.recipe_version_id::text,s.review_round_id::text)
 OR s.measurement_cutoff>f.formed_at OR s.recorded_at<f.formed_at
 OR (s.evidence @> '{"status":"projected","formation_authorized":false}') IS NOT TRUE
 OR s.evidence->'blockers' IS DISTINCT FROM '[]'::jsonb OR candidate#>'{procedure_evidence,blockers}' IS DISTINCT FROM '[]'::jsonb
 OR (candidate @> jsonb_build_object('request_id',w.id,'original_release_id',s.original_release_id,
   'selected_release_id',s.selected_release_id,'recipe_version_id',s.recipe_version_id,'review_round_id',s.review_round_id)) IS NOT TRUE
 OR (source_data @> jsonb_build_object('request_id',w.id,'request_change_no',w.change_no-1,
   'original_release_id',s.original_release_id,'product_id',product_key)) IS NOT TRUE
 OR (candidate->>'measurement_cutoff')::timestamptz IS DISTINCT FROM s.measurement_cutoff
 OR jsonb_typeof(apps) IS DISTINCT FROM 'array' THEN RETURN NULL; END IF;
 IF jsonb_array_length(apps)=0 OR (SELECT count(*) FROM lot_contract_application WHERE lot_id=s.lot_id)<>jsonb_array_length(apps)
 OR f.lot_route IS DISTINCT FROM (SELECT jsonb_agg(x->'step_code' ORDER BY pos) FROM jsonb_array_elements(apps) WITH ORDINALITY p(x,pos))
 OR EXISTS (SELECT FROM jsonb_array_elements(apps) WITH ORDINALITY p(x,pos)
    LEFT JOIN lot_contract_application a ON a.lot_id=s.lot_id AND a.position=p.pos
    LEFT JOIN recipe_step_binding b ON b.id=a.recipe_binding_id AND b.recipe_version_id=s.recipe_version_id
    WHERE a.application IS DISTINCT FROM x OR b.execution_level IS DISTINCT FROM 'lot'
       OR a.recipe_occurrence_id IS DISTINCT FROM b.procedural_element_id
       OR (x @> jsonb_build_object('step_id',b.processtap_id,'step_code',b.processtap_code,
           'occurrence_id',b.procedural_element_id,'source_step_id',b.id)) IS NOT TRUE) THEN RETURN NULL; END IF;
 SELECT a.id INTO formation_app FROM lot_contract_application a JOIN recipe_step_binding b ON b.id=a.recipe_binding_id
 JOIN recipe_lot_formation lf ON (lf.recipe_version_id,lf.step_binding_id)=(s.recipe_version_id,b.id)
 JOIN lot_contract_attempt t ON t.application_id=a.id JOIN stapregistratie r ON r.id=t.registration_id
 WHERE a.lot_id=s.lot_id AND b.id=s.formation_binding_id AND r.id=s.formation_registration_id AND t.attempt_no=1
 AND r.lot_id=s.lot_id AND r.batch_id IS NULL AND r.processtap_id=b.processtap_id AND r.poging=1
 AND r.gestart_op>=s.measurement_cutoff AND r.product_id=product_key
 AND candidate->'formation' @> jsonb_build_object('step_binding_id',b.id,'occurrence_id',b.procedural_element_id,'step_id',b.processtap_id);
 IF formation_app IS NULL THEN RETURN NULL; END IF;
 -- D150 / 0250 forbids successor releases. Never infer a transition.
 IF s.original_release_id IS DISTINCT FROM s.selected_release_id THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('snapshot_lot_id',s.lot_id,'original_release',original,'selected_release',selected,
  'formation_binding_id',s.formation_binding_id,'formation_registration_id',s.formation_registration_id,
  'formation_application_id',formation_app,'formation_attempt_no',1,'measurement_cutoff',s.measurement_cutoff,
  'recorded_at',s.recorded_at,'transition',genealogy_section('not_applicable'));
EXCEPTION WHEN data_exception THEN RETURN NULL;
END $$;

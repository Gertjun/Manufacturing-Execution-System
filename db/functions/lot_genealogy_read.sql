-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION lot_genealogy_read(p_number text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp SET timezone='UTC' AS $$
DECLARE
 actor uuid:=execution_transaction_actor(); target uuid; f lot_control_recipe; w work_request; o production_order;
 s lot_contract_snapshot; modern boolean; jobs jsonb; candidate jsonb; source_data jsonb; item jsonb;
 current_ids uuid[]; candidates uuid[]; members uuid[]:='{}'; job_keys uuid[]:='{}'; snapshot_keys uuid[]:='{}';
 extra_regs uuid[]:='{}'; releases uuid[]:='{}'; versions uuid[]:='{}'; requests uuid[]:='{}';
 j job_order; b batch; c control_recipe; v control_recipe_revision; key_id uuid; context_id uuid;
 original jsonb; frozen jsonb:='[]'; formation jsonb; contract jsonb; current_rows jsonb;
 state text:='recorded'; reconciliation text:='not_applicable'; result text:='complete'; exclusion text;
 has_parent boolean; selected_version uuid; route_state text;
BEGIN
 -- execution_transaction_actor takes the personal lock. Require that the
 -- same session also existed in the STABLE reader's statement snapshot.
 IF NOT EXISTS (SELECT FROM execution_session es JOIN gebruiker g ON g.id=es.user_id
   WHERE es.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256')
     AND es.user_id=actor AND es.session_version=g.session_version AND g.actief AND NOT g.gedeeld
     AND NOT g.wachtwoord_wijzigen AND g.rol<>'scherm' AND es.issued_at<=statement_timestamp()
     AND es.expires_at>statement_timestamp()) THEN RETURN NULL; END IF;
 SELECT id INTO target FROM lot WHERE lotnummer=p_number;
 SELECT array_agg(id) INTO current_ids FROM batch WHERE lot_id=target;
 IF current_ids IS NULL OR authorization_read_lot(actor,target) IS NOT TRUE THEN RETURN NULL; END IF;
 candidates:=current_ids;
 SELECT * INTO f FROM lot_control_recipe WHERE lot_id=target;
 has_parent:=FOUND;
 SELECT * INTO s FROM lot_contract_snapshot WHERE lot_id=target;
 modern:=FOUND;
 IF has_parent THEN
  SELECT * INTO STRICT w FROM work_request WHERE id=f.work_request_id;
  SELECT * INTO STRICT o FROM production_order WHERE id=w.production_order_id;
  requests:=array_append(requests,w.id);
  releases:=array_append(releases,w.norm_recipe_release_id);
  IF w.lot_id IS DISTINCT FROM target OR w.status<>'lot_formed' OR w.nominal_batch_count<>f.nominal_batch_count
   OR NOT isfinite(f.formed_at) OR f.actual_batch_count<>jsonb_array_length(f.composition)
   OR (f.approval_required AND f.actual_batch_count<>f.nominal_batch_count AND f.approved_by IS DISTINCT FROM f.formed_by)
   THEN state:='inconsistent'; END IF;
  IF w.lot_id IS NOT NULL AND authorization_read_lot(actor,w.lot_id) IS NOT TRUE THEN RETURN NULL; END IF;
 ELSE state:=CASE WHEN modern THEN 'inconsistent' ELSE 'unavailable' END;
 END IF;
 IF modern THEN
  candidate:=s.evidence->'candidate'; source_data:=candidate->'source_evidence'; jobs:=source_data->'jobs';
  IF jsonb_typeof(jobs) IS DISTINCT FROM 'array' THEN RETURN NULL; END IF;
  extra_regs:=ARRAY[s.formation_registration_id];
  requests:=requests||ARRAY[s.work_request_id,(candidate->>'request_id')::uuid,(source_data->>'request_id')::uuid];
  releases:=releases||ARRAY[s.original_release_id,s.selected_release_id,(candidate->>'original_release_id')::uuid,
    (candidate->>'selected_release_id')::uuid,(source_data->>'original_release_id')::uuid];
  versions:=ARRAY[s.recipe_version_id,(candidate->>'recipe_version_id')::uuid,
    (SELECT recipe_version_id FROM recipe_review_round WHERE id=s.review_round_id),
    (SELECT recipe_version_id FROM recipe_review_round WHERE id=(candidate->>'review_round_id')::uuid),
    (SELECT recipe_version_id FROM recipe_step_binding WHERE id=s.formation_binding_id)];
  context_id:=(source_data->>'product_id')::uuid;
  IF NOT EXISTS (SELECT FROM product WHERE id=context_id) OR authorization_read_execution(actor,context_id) IS NOT TRUE THEN RETURN NULL; END IF;
  IF jsonb_typeof(candidate->'lot_applications') IS DISTINCT FROM 'array' THEN RETURN NULL; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(candidate->'lot_applications')
      UNION ALL SELECT a.application FROM lot_contract_application a WHERE a.lot_id=target LOOP
   versions:=versions||ARRAY[
    (SELECT recipe_version_id FROM recipe_step_binding WHERE id=(item->>'source_step_id')::uuid),
    (SELECT recipe_version_id FROM recipe_procedural_element WHERE id=(item->>'occurrence_id')::uuid)];
  END LOOP;
  versions:=versions||ARRAY[
    (SELECT recipe_version_id FROM recipe_step_binding WHERE id=(candidate#>>'{formation,step_binding_id}')::uuid),
    (SELECT recipe_version_id FROM recipe_procedural_element WHERE id=(candidate#>>'{formation,occurrence_id}')::uuid)];
  FOR item IN SELECT value FROM jsonb_array_elements(jobs) LOOP
   SELECT * INTO STRICT j FROM job_order WHERE id=(item->>'job_id')::uuid;
   SELECT * INTO STRICT v FROM control_recipe_revision WHERE id=(item->>'revision_id')::uuid;
   SELECT * INTO STRICT c FROM control_recipe WHERE id=v.control_recipe_id;
   candidates:=candidates||ARRAY[j.batch_id,c.batch_id,(item->>'batch_id')::uuid];
   requests:=array_append(requests,j.work_request_id);
   releases:=releases||ARRAY[j.recipe_release_id,v.recipe_release_id,(item->>'revision_release_id')::uuid,(item->>'job_release_id')::uuid];
   versions:=versions||ARRAY[v.recipe_version_id,(item->>'recipe_version_id')::uuid];
  END LOOP;
  SELECT coalesce(array_agg((x->>'job_id')::uuid),'{}') INTO snapshot_keys FROM jsonb_array_elements(jobs) x;
  IF cardinality(snapshot_keys) IS DISTINCT FROM f.actual_batch_count THEN state:='inconsistent'; END IF;
 END IF;

 FOR item IN SELECT value FROM jsonb_array_elements(f.composition) LOOP
  IF item - ARRAY['batchnummer','job_order_code','control_recipe_code','revision','master_recipe_version_id',
     'recipe_release_id','control_recipe_revision_id'] <> '{}'::jsonb THEN RETURN NULL; END IF;
  SELECT * INTO STRICT b FROM batch WHERE batchnummer=item->>'batchnummer';
  SELECT * INTO STRICT j FROM job_order WHERE code=item->>'job_order_code';
  SELECT * INTO STRICT c FROM control_recipe WHERE code=item->>'control_recipe_code';
  SELECT * INTO v FROM control_recipe_revision WHERE control_recipe_id=c.id AND revision::text=item->>'revision';
  candidates:=candidates||ARRAY[b.id,j.batch_id,c.batch_id];
  requests:=array_append(requests,j.work_request_id);
  releases:=array_append(releases,j.recipe_release_id);
  versions:=array_append(versions,(item->>'master_recipe_version_id')::uuid);
  IF item ? 'recipe_release_id' THEN releases:=array_append(releases,(item->>'recipe_release_id')::uuid); END IF;
  IF item ? 'control_recipe_revision_id' THEN
   SELECT cc.batch_id,rr.recipe_release_id,rr.recipe_version_id INTO STRICT key_id,context_id,selected_version
    FROM control_recipe_revision rr JOIN control_recipe cc ON cc.id=rr.control_recipe_id
    WHERE rr.id=(item->>'control_recipe_revision_id')::uuid;
   candidates:=array_append(candidates,key_id); releases:=array_append(releases,context_id); versions:=array_append(versions,selected_version);
  END IF;
  IF v.id IS NOT NULL THEN
   releases:=array_append(releases,v.recipe_release_id); versions:=array_append(versions,v.recipe_version_id);
  END IF;
  IF b.id=ANY(members) OR j.id=ANY(job_keys) OR j.status<>'completed'
    OR (j.work_request_id,j.batch_id,c.batch_id,c.job_order_id,b.product_id) IS DISTINCT FROM (w.id,b.id,b.id,j.id,o.product_id)
    OR v.id IS NULL OR v.recipe_release_id<>j.recipe_release_id
    OR NOT EXISTS (SELECT FROM recipe_release rr WHERE rr.id=j.recipe_release_id AND rr.recipe_version_id=v.recipe_version_id)
    OR item->'revision' IS DISTINCT FROM to_jsonb(v.revision)
    OR item->>'master_recipe_version_id' IS DISTINCT FROM v.recipe_version_id::text THEN state:='inconsistent'; END IF;
  IF modern THEN
   IF item->>'recipe_release_id' IS DISTINCT FROM v.recipe_release_id::text
    OR item->>'control_recipe_revision_id' IS DISTINCT FROM v.id::text
    OR (SELECT count(*) FROM jsonb_array_elements(jobs) x WHERE x @> jsonb_build_object(
       'job_id',j.id,'job_change_no',j.change_no,'job_status','completed','batch_id',b.id,'batch_status','in_productie',
       'job_release_id',j.recipe_release_id,'revision_id',v.id,'revision_release_id',v.recipe_release_id,
       'recipe_version_id',v.recipe_version_id))<>1 THEN state:='inconsistent'; END IF;
  ELSIF item ?| ARRAY['recipe_release_id','control_recipe_revision_id'] AND
    (item->>'recipe_release_id',item->>'control_recipe_revision_id') IS DISTINCT FROM
    (v.recipe_release_id::text,v.id::text) THEN state:='inconsistent'; END IF;
  members:=array_append(members,b.id); job_keys:=array_append(job_keys,j.id);
  frozen:=frozen||jsonb_build_object('batch_id',b.id,'batch_number',b.batchnummer,'job_order_id',j.id,
    'job_order_code',j.code,'control_recipe_id',c.id,'control_recipe_code',c.code,'revision_id',v.id,
    'revision',v.revision,'recipe_version_id',v.recipe_version_id,'recipe_release_id',v.recipe_release_id);
 END LOOP;
 FOR j IN SELECT * FROM job_order WHERE work_request_id=w.id AND status<>'cancelled' LOOP
  FOR v IN SELECT rv.* FROM control_recipe cr JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id
        WHERE cr.job_order_id=j.id OR cr.batch_id=j.batch_id LOOP
   releases:=array_append(releases,v.recipe_release_id);
   versions:=array_append(versions,v.recipe_version_id);
  END LOOP;
  candidates:=array_append(candidates,j.batch_id); releases:=array_append(releases,j.recipe_release_id);
  IF j.batch_id IS NULL THEN RETURN NULL; END IF;
  IF j.status<>'completed' OR NOT EXISTS (SELECT FROM control_recipe cr JOIN batch bb ON bb.id=cr.batch_id
   JOIN control_recipe_revision rv ON rv.control_recipe_id=cr.id JOIN recipe_release rr ON rr.id=rv.recipe_release_id
   WHERE cr.job_order_id=j.id AND cr.batch_id=j.batch_id AND bb.product_id=o.product_id
    AND rr.id=j.recipe_release_id AND rv.recipe_version_id=rr.recipe_version_id) THEN state:='inconsistent'; END IF;
  IF NOT j.id=ANY(job_keys) THEN
   result:='proven_exclusions';
   exclusion:=CASE WHEN modern THEN 'inconsistent' ELSE genealogy_exclusion(j,w,f) END;
   IF state='recorded' OR exclusion='inconsistent' THEN state:=exclusion; END IF;
  END IF;
 END LOOP;
 IF modern AND (EXISTS (SELECT unnest(snapshot_keys) EXCEPT SELECT unnest(job_keys))
   OR EXISTS (SELECT unnest(job_keys) EXCEPT SELECT unnest(snapshot_keys))) THEN state:='inconsistent'; END IF;

 IF genealogy_scope(actor,target,candidates,extra_regs) IS NOT TRUE THEN RETURN NULL; END IF;
 FOR key_id IN SELECT DISTINCT unnest(requests) LOOP
  SELECT po.product_id,wr.norm_recipe_release_id INTO STRICT context_id,selected_version FROM work_request wr
    JOIN production_order po ON po.id=wr.production_order_id WHERE wr.id=key_id;
  IF authorization_read_execution(actor,context_id) IS NOT TRUE THEN RETURN NULL; END IF;
  releases:=array_append(releases,selected_version);
 END LOOP;
 FOR key_id IN SELECT DISTINCT unnest(releases) LOOP
  SELECT mr.product_id,rr.recipe_version_id INTO STRICT context_id,selected_version FROM recipe_release rr
    JOIN master_recipe mr ON mr.id=rr.master_recipe_id WHERE rr.id=key_id;
  IF authorization_read_execution(actor,context_id) IS NOT TRUE THEN RETURN NULL; END IF;
  versions:=array_append(versions,selected_version);
 END LOOP;
 FOR key_id IN SELECT DISTINCT unnest(versions) LOOP
  SELECT mr.product_id INTO STRICT context_id FROM master_recipe_version mv JOIN master_recipe mr ON mr.id=mv.master_recipe_id WHERE mv.id=key_id;
  IF authorization_read_execution(actor,context_id) IS NOT TRUE THEN RETURN NULL; END IF;
  IF context_id IS DISTINCT FROM o.product_id THEN state:='inconsistent'; END IF;
 END LOOP;
 IF has_parent THEN
  IF w.lot_id=target AND w.status='lot_formed' THEN original:=genealogy_release(w.norm_recipe_release_id,o.product_id); END IF;
  selected_version:=coalesce(s.recipe_version_id,(original->>'recipe_version_id')::uuid);
  IF original IS NULL OR NOT EXISTS (SELECT FROM recipe_lot_rule rule WHERE rule.recipe_version_id=selected_version
      AND rule.nominal_batch_count=f.nominal_batch_count AND rule.deviation_approval_required=f.approval_required)
    OR (NOT modern AND (EXISTS (SELECT FROM work_request_lot_activation act WHERE act.work_request_id=w.id)
      OR EXISTS (SELECT FROM recipe_lot_formation lf WHERE lf.recipe_version_id=selected_version)
      OR EXISTS (SELECT FROM recipe_lot_parameter_scale sc WHERE sc.recipe_version_id=selected_version)))
    THEN state:='inconsistent'; END IF;
  IF NOT modern THEN reconciliation:=state; END IF;
 END IF;
 route_state:=state;
 IF state='recorded' THEN
  IF jsonb_array_length(f.lot_route)=0 THEN route_state:=CASE WHEN modern THEN 'inconsistent' ELSE 'unavailable' END; END IF;
  IF EXISTS (SELECT FROM jsonb_array_elements(f.lot_route) x WHERE jsonb_typeof(x)<>'string' OR btrim(x#>>'{}')='') THEN route_state:='inconsistent'; END IF;
  IF modern THEN
   contract:=genealogy_contract(s,w,f,o.product_id,original);
   IF contract IS NULL THEN route_state:='inconsistent'; END IF;
  END IF;
 END IF;
 SELECT jsonb_agg(jsonb_build_object('batch_id',id,'batch_number',batchnummer) ORDER BY batchnummer,id)
  INTO current_rows FROM batch WHERE id=ANY(current_ids);
 IF route_state='recorded' THEN
  formation:=jsonb_build_object('lot_id',target,'work_request_id',w.id,'work_request_code',w.code,
    'production_order_id',o.id,'production_order_code',o.code,'nominal_batch_count',f.nominal_batch_count,
    'actual_batch_count',f.actual_batch_count,'deviation_reason',genealogy_field(to_jsonb(f.deviation_reason),'not_applicable'),
    'approval_required',f.approval_required,'approved_by',genealogy_actor(f.approved_by),'approval_at',genealogy_field(NULL),
    'formed_by',genealogy_actor(f.formed_by),'formed_at',f.formed_at,'lot_route',f.lot_route);
 END IF;
 RETURN jsonb_build_object('schema_version',1,'lot',jsonb_build_object('id',target,'number',p_number),'read_at',statement_timestamp(),
  'sections',jsonb_build_object('current_members',genealogy_section('recorded',current_rows),
    'formation',genealogy_section(route_state,formation),'frozen_members',genealogy_section(state,frozen),
    'original_norm_release',genealogy_section(CASE WHEN original IS NOT NULL THEN 'recorded' WHEN has_parent THEN 'inconsistent' ELSE 'unavailable' END,original),
    'contract',genealogy_section(CASE WHEN modern THEN route_state ELSE 'unavailable' END,contract),
    'legacy_membership_reconciliation',genealogy_section(reconciliation,jsonb_build_object('result',result)))
    ||genealogy_history(target,current_ids||members,modern,CASE WHEN NOT has_parent AND NOT modern THEN 'recorded' ELSE route_state END));
EXCEPTION WHEN no_data_found OR too_many_rows OR data_exception THEN RETURN NULL;
END $$;

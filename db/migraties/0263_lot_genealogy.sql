-- H3a. All evidence queries use the calling statement snapshot.
SET search_path=fabriek,public;

CREATE OR REPLACE FUNCTION genealogy_section(state text, payload jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('status',state,'data',CASE WHEN state='recorded' THEN payload END)
$$;

CREATE OR REPLACE FUNCTION genealogy_field(payload jsonb, missing text DEFAULT 'unknown') RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('status',CASE WHEN payload IS NULL OR payload='null' THEN missing ELSE 'recorded' END,'value',payload)
$$;

CREATE OR REPLACE FUNCTION genealogy_actor(actor uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('id',actor,'identifier',(SELECT gebruikersnaam FROM gebruiker WHERE id=actor),
    'label_kind',CASE WHEN actor IS NULL THEN 'unknown' ELSE 'current_identifier' END)
$$;

CREATE OR REPLACE FUNCTION genealogy_release(target uuid,product_key uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('release_id',r.id,'recipe_version_id',v.id,'review_round_id',q.id,
   'recipe_id',m.id,'recipe_code',m.code,'recipe_version_name',v.name,'revision',v.revision)
 FROM recipe_release r JOIN master_recipe_version v ON (v.id,v.master_recipe_id)=(r.recipe_version_id,r.master_recipe_id)
 JOIN master_recipe m ON m.id=v.master_recipe_id JOIN recipe_review_round q ON (q.id,q.recipe_version_id)=(r.round_id,v.id)
 WHERE r.id=target AND m.product_id=product_key
$$;

-- An absent decision or uncertain ordering cannot establish corruption.
CREATE OR REPLACE FUNCTION genealogy_exclusion(job job_order,request work_request,parent lot_control_recipe) RETURNS text
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE completion job_order_status_history; formation work_request_status_history; rejection batch_besluit;
BEGIN
 SELECT * INTO completion FROM job_order_status_history WHERE job_order_id=job.id AND change_no=job.change_no;
 SELECT * INTO formation FROM work_request_status_history WHERE work_request_id=request.id AND change_no=request.change_no;
 SELECT * INTO rejection FROM batch_besluit WHERE batch_id=job.batch_id AND besluit='afgekeurd';
 IF (completion.job_order_id IS NOT NULL AND (completion.from_status,completion.to_status) IS DISTINCT FROM ('in_execution'::text,'completed'::text))
 OR (formation.work_request_id IS NOT NULL AND (formation.from_status,formation.to_status,formation.changed_by,formation.reason)
    IS DISTINCT FROM ('planned'::text,'lot_formed'::text,parent.formed_by,parent.deviation_reason))
 OR (rejection.id IS NOT NULL AND (EXISTS (SELECT FROM batch WHERE id=job.batch_id AND status<>'afgekeurd')
   OR EXISTS (SELECT FROM batch_besluit d WHERE d.batch_id=job.batch_id AND d.id<>rejection.id
              AND (d.besluit='afgekeurd' OR d.besloten_op>rejection.besloten_op)))) THEN RETURN 'inconsistent'; END IF;
 IF isfinite(completion.changed_at) AND isfinite(rejection.besloten_op) AND isfinite(parent.formed_at)
 AND isfinite(formation.changed_at) AND completion.changed_at<rejection.besloten_op
 AND rejection.besloten_op<parent.formed_at AND parent.formed_at<=formation.changed_at
 AND rejection.besloten_door IS NOT NULL AND btrim(rejection.reden)<>''
 AND EXISTS (SELECT FROM batch_besluit d WHERE d.batch_id=job.batch_id AND d.besluit='in_beoordeling'
             AND d.besloten_op<=rejection.besloten_op)
 THEN RETURN 'recorded'; END IF;
 RETURN 'unavailable';
END $$;

CREATE OR REPLACE FUNCTION genealogy_history(target uuid,members uuid[],modern boolean,state text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE registrations jsonb; orders jsonb; decisions jsonb; history_state text:=state;
BEGIN
 IF state='recorded' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('decision_id',d.id,'batch_id',d.batch_id,'decision',d.besluit,
    'reason',d.reden,'decided_by',genealogy_actor(d.besloten_door),'decided_at',d.besloten_op)
    ORDER BY d.besloten_op,d.id),'[]') INTO decisions FROM batch_besluit d WHERE d.batch_id=ANY(members);

  IF EXISTS (
    SELECT FROM stapregistratie r LEFT JOIN keuring k ON k.stapregistratie_id=r.id
    LEFT JOIN herbewerking h ON h.id=k.herbewerking_id
    LEFT JOIN lot_contract_attempt t ON t.registration_id=r.id
    LEFT JOIN lot_contract_application a ON a.id=t.application_id
    WHERE (r.batch_id=ANY(members) OR r.lot_id=target) AND (
      (k.status='herbewerken')<>(k.herbewerking_id IS NOT NULL)
      OR (k.status='open')<>(k.besloten_op IS NULL)
      OR (k.status IN ('herbewerken','afgekeurd') AND nullif(btrim(k.reden),'') IS NULL)
      OR (k.herbewerking_id IS NOT NULL AND (h.batch_id,h.lot_id) IS DISTINCT FROM (r.batch_id,r.lot_id))
      OR (r.lot_id IS NOT NULL AND modern AND a.id IS NULL)
      OR (t.registration_id IS NOT NULL AND (a.lot_id,t.attempt_no,a.application->>'step_id')
          IS DISTINCT FROM (r.lot_id,r.poging,r.processtap_id::text))
    )
  ) OR EXISTS (
    SELECT FROM herbewerking h LEFT JOIN stapregistratie f ON f.id=h.stapregistratie_id
    LEFT JOIN rework_order_application x ON x.order_id=h.id
    LEFT JOIN stapregistratie src ON src.id=x.source_registration_id
    LEFT JOIN control_recipe_step st ON st.id=x.requested_snapshot_id
    LEFT JOIN control_recipe_revision v ON v.id=st.revision_id LEFT JOIN control_recipe c ON c.id=v.control_recipe_id
    WHERE (h.batch_id=ANY(members) OR h.lot_id=target) AND (
      (h.status='gestart')<>(h.stapregistratie_id IS NOT NULL)
      OR (h.status='ingetrokken')<>(h.ingetrokken_reden IS NOT NULL)
      OR (h.status='gestart' AND (f.batch_id,f.lot_id,f.processtap_id,f.herbewerking_start)
        IS DISTINCT FROM (h.batch_id,h.lot_id,h.processtap_id,true))
      OR (SELECT count(*) FROM herbewerking other WHERE other.stapregistratie_id=h.stapregistratie_id)>1
      OR (SELECT count(*) FROM keuring k WHERE k.herbewerking_id=h.id)>1
      OR EXISTS (SELECT FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id
          WHERE k.herbewerking_id=h.id AND (r.batch_id,r.lot_id) IS DISTINCT FROM (h.batch_id,h.lot_id))
      OR (x.order_id IS NOT NULL AND (h.batch_id IS NULL OR src.status IS DISTINCT FROM 'afgerond'
        OR st.execution_level IS DISTINCT FROM 'batch'
        OR NOT EXISTS (SELECT FROM control_recipe_registration_attempt ra WHERE ra.registration_id=src.id
           AND ra.procedural_element_id=st.procedural_element_id)
        OR (h.status='gestart' AND NOT EXISTS (SELECT FROM control_recipe_registration_attempt ra
           WHERE ra.registration_id=f.id AND ra.procedural_element_id=st.procedural_element_id))
        OR
        (src.batch_id,c.batch_id,st.processtap_id,src.control_recipe_step_id,src.processtap_id)
        IS DISTINCT FROM (h.batch_id,h.batch_id,h.processtap_id,st.id,h.processtap_id)
        OR (h.status='gestart' AND (f.control_recipe_step_id IS DISTINCT FROM st.id OR f.id=src.id))))
    )
  ) THEN history_state:='inconsistent'; END IF;
 END IF;
 IF history_state='recorded' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('registration_id',r.id,'subject_id',coalesce(r.batch_id,r.lot_id),
    'subject_kind',CASE WHEN r.batch_id IS NULL THEN 'lot' ELSE 'batch' END,
    'product_id',r.product_id,'step_id',r.processtap_id,'attempt_no',r.poging,
    'application',genealogy_field(CASE WHEN a.id IS NOT NULL THEN jsonb_build_object(
      'application_id',a.id,'binding_id',a.recipe_binding_id,'occurrence_id',a.recipe_occurrence_id) END,
      CASE WHEN r.batch_id IS NULL THEN 'unknown' ELSE 'not_applicable' END),
    'status',r.status,'started_at',r.gestart_op,'completed_at',genealogy_field(to_jsonb(r.afgerond_op),
      CASE WHEN r.status='open' THEN 'not_applicable' ELSE 'unknown' END),
    'inspection',genealogy_section(CASE WHEN k.id IS NULL THEN 'not_applicable' ELSE 'recorded' END,
      jsonb_build_object('inspection_id',k.id,'registration_id',r.id,'status',k.status,'created_at',k.aangemaakt_op,
      'decided_by',genealogy_actor(k.besloten_door),'decided_at',genealogy_field(to_jsonb(k.besloten_op),'not_applicable'),
      'reason',genealogy_field(to_jsonb(k.reden),'not_applicable'),'rework_id',k.herbewerking_id)))
    ORDER BY coalesce(r.batch_id,r.lot_id),r.gestart_op,r.id),'[]') INTO registrations
    FROM stapregistratie r LEFT JOIN keuring k ON k.stapregistratie_id=r.id
    LEFT JOIN lot_contract_attempt t ON t.registration_id=r.id LEFT JOIN lot_contract_application a ON a.id=t.application_id
    WHERE r.batch_id=ANY(members) OR r.lot_id=target;
  SELECT coalesce(jsonb_agg(jsonb_build_object('rework_id',h.id,'subject_id',coalesce(h.batch_id,h.lot_id),
    'subject_kind',CASE WHEN h.batch_id IS NULL THEN 'lot' ELSE 'batch' END,
    'target_step_id',h.processtap_id,'status',h.status,'reason',h.reden,'created_by',genealogy_actor(h.aangemaakt_door),
    'created_at',h.aangemaakt_op,'withdrawn_by',genealogy_actor(h.ingetrokken_door),
    'withdrawn_at',genealogy_field(to_jsonb(h.ingetrokken_op),CASE WHEN h.status='ingetrokken' THEN 'unknown' ELSE 'not_applicable' END),
    'withdrawal_reason',genealogy_field(to_jsonb(h.ingetrokken_reden),'not_applicable'),
    'origin_inspection',genealogy_field(CASE WHEN k.id IS NOT NULL THEN jsonb_build_object('inspection_id',k.id) END),
    'followup_registration',genealogy_field(CASE WHEN r.id IS NOT NULL THEN jsonb_build_object(
      'registration_id',r.id,'attempt_no',r.poging) END,'not_applicable')) ORDER BY h.aangemaakt_op,h.id),'[]') INTO orders
    FROM herbewerking h LEFT JOIN keuring k ON k.herbewerking_id=h.id
    LEFT JOIN stapregistratie r ON r.id=h.stapregistratie_id WHERE h.batch_id=ANY(members) OR h.lot_id=target;
 END IF;
 RETURN jsonb_build_object('registrations',genealogy_section(history_state,registrations),
   'rework_orders',genealogy_section(history_state,orders),'batch_decisions',genealogy_section(state,decisions));
END $$;

-- Traverse both endpoints of claims, including claims pointing into this lot.
-- UNION (not UNION ALL) in the recursive term terminates cycles.
CREATE OR REPLACE FUNCTION genealogy_scope(actor uuid,target uuid,candidates uuid[],extra_regs uuid[]) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH RECURSIVE nodes(kind,key) AS (
   SELECT * FROM (SELECT 'batch'::text,unnest(candidates) UNION SELECT 'lot',target
                  UNION SELECT 'reg',unnest(extra_regs)) seed
   UNION
   SELECT edge.* FROM nodes n CROSS JOIN LATERAL (
     SELECT 'reg',r.id FROM stapregistratie r WHERE (n.kind='batch' AND r.batch_id=n.key) OR (n.kind='lot' AND r.lot_id=n.key)
     UNION ALL SELECT 'order',h.id FROM herbewerking h WHERE (n.kind='batch' AND h.batch_id=n.key)
        OR (n.kind='lot' AND h.lot_id=n.key) OR (n.kind='reg' AND h.stapregistratie_id=n.key)
     UNION ALL SELECT 'order',k.herbewerking_id FROM keuring k WHERE n.kind='reg' AND k.stapregistratie_id=n.key
     UNION ALL SELECT 'reg',k.stapregistratie_id FROM keuring k WHERE n.kind='order' AND k.herbewerking_id=n.key
     UNION ALL SELECT 'reg',h.stapregistratie_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT 'reg',x.source_registration_id FROM rework_order_application x WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'order',x.order_id FROM rework_order_application x WHERE n.kind='reg' AND x.source_registration_id=n.key
     UNION ALL SELECT 'batch',c.batch_id FROM rework_order_application x JOIN control_recipe_step st ON st.id=x.requested_snapshot_id
        JOIN control_recipe_revision v ON v.id=st.revision_id JOIN control_recipe c ON c.id=v.control_recipe_id
        WHERE n.kind='order' AND x.order_id=n.key
     UNION ALL SELECT 'lot',a.lot_id FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
        WHERE n.kind='reg' AND t.registration_id=n.key
     UNION ALL SELECT 'reg',t.registration_id FROM lot_contract_application a JOIN lot_contract_attempt t ON t.application_id=a.id
        WHERE n.kind='lot' AND a.lot_id=n.key
     UNION ALL SELECT 'batch',r.batch_id FROM stapregistratie r WHERE n.kind='reg' AND r.id=n.key
     UNION ALL SELECT 'lot',r.lot_id FROM stapregistratie r WHERE n.kind='reg' AND r.id=n.key
     UNION ALL SELECT 'batch',h.batch_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
     UNION ALL SELECT 'lot',h.lot_id FROM herbewerking h WHERE n.kind='order' AND h.id=n.key
   ) edge(kind,key) WHERE edge.key IS NOT NULL
 ), contexts AS (
    SELECT b.product_id,b.id IS NOT NULL AS resolved FROM nodes n LEFT JOIN batch b ON b.id=n.key WHERE n.kind='batch'
    UNION SELECT r.product_id,r.id IS NOT NULL FROM nodes n LEFT JOIN stapregistratie r ON r.id=n.key WHERE n.kind='reg'
 )
 SELECT NOT EXISTS (SELECT FROM contexts WHERE NOT resolved OR authorization_read_execution(actor,product_id) IS NOT TRUE)
 AND NOT EXISTS (SELECT FROM nodes WHERE kind='lot' AND authorization_read_lot(actor,key) IS NOT TRUE)
$$;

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

CREATE OR REPLACE FUNCTION lot_control_recipe_read(p_lotnummer text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb:=lot_genealogy_read(p_lotnummer); data jsonb:=evidence#>'{sections,formation,data}';
BEGIN
 IF evidence#>>'{sections,formation,status}' IS DISTINCT FROM 'recorded' THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('work_request_code',data->'work_request_code','nominal_batch_count',data->'nominal_batch_count',
 'actual_batch_count',data->'actual_batch_count','deviation_reason',data#>'{deviation_reason,value}',
 'approval_required',data->'approval_required','approved_by',data#>'{approved_by,identifier}',
 'formed_by',data#>'{formed_by,identifier}','formed_at',data->'formed_at','lot_route',data->'lot_route',
 'composition',(SELECT composition FROM lot_control_recipe WHERE lot_id=(data->>'lot_id')::uuid));
END $$;

REVOKE ALL ON FUNCTION genealogy_section(text,jsonb),genealogy_field(jsonb,text),genealogy_actor(uuid),
 genealogy_release(uuid,uuid),genealogy_exclusion(job_order,work_request,lot_control_recipe),
 genealogy_history(uuid,uuid[],boolean,text),genealogy_scope(uuid,uuid,uuid[],uuid[]),
 genealogy_contract(lot_contract_snapshot,work_request,lot_control_recipe,uuid,jsonb),
 lot_genealogy_read(text),lot_control_recipe_read(text) FROM PUBLIC;

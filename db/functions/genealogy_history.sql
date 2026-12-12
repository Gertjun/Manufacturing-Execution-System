-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

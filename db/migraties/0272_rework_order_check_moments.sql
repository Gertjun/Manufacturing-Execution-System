-- H3a-B10 (G-H3a-B9 F02): the 0210 writer records when it checked the source, at the order and at the follow-up
-- start, in the immutable table rework_order_check (database triggers, clock_timestamp(), no API change); complete
-- CREATE OR REPLACE of genealogy_history (D145) reads those moments as boundaries, and the source's own start
-- receipt is bounded like every attempt. 0264-0271 stay unchanged. No rights for mes_app on the new table.
SET search_path=fabriek,public;

CREATE TABLE rework_order_check (
    order_id uuid NOT NULL REFERENCES rework_order_application(order_id),
    boundary text NOT NULL CHECK (boundary IN ('order','start')),
    registration_id uuid REFERENCES stapregistratie(id),
    checked_at timestamptz NOT NULL,
    PRIMARY KEY (order_id,boundary),
    CHECK ((boundary='start')=(registration_id IS NOT NULL))
);
COMMENT ON TABLE rework_order_check IS
    'Immutable moments at which the 0210 writer checked the rework source (order and follow-up start). Orders from before 0272 have none.';
CREATE TRIGGER rework_order_check_immutable BEFORE UPDATE OR DELETE ON rework_order_check
FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

-- The order check ran inside control_recipe_occurrence_rework_order before it inserted the application; this
-- AFTER trigger fires after that check, so every row the check could see was received before checked_at.
CREATE FUNCTION rework_order_check_record_order() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    INSERT INTO rework_order_check(order_id,boundary,checked_at) VALUES (NEW.order_id,'order',clock_timestamp());
    RETURN NULL;
END $$;
CREATE TRIGGER rework_order_check_order AFTER INSERT ON rework_order_application
FOR EACH ROW EXECUTE FUNCTION rework_order_check_record_order();

-- The start check ran in the BEFORE trigger of the follow-up registration; koppel_herbewerking then marks the order
-- started, and this AFTER trigger records the moment.
CREATE FUNCTION rework_order_check_record_start() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.status='gestart' AND OLD.status IS DISTINCT FROM 'gestart'
       AND EXISTS (SELECT 1 FROM rework_order_application x WHERE x.order_id=NEW.id) THEN
        INSERT INTO rework_order_check(order_id,boundary,registration_id,checked_at)
        VALUES (NEW.id,'start',NEW.stapregistratie_id,clock_timestamp());
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER rework_order_check_start AFTER UPDATE OF status ON herbewerking
FOR EACH ROW EXECUTE FUNCTION rework_order_check_record_start();

REVOKE ALL ON rework_order_check FROM PUBLIC;
REVOKE ALL ON FUNCTION rework_order_check_record_order(),rework_order_check_record_start() FROM PUBLIC;

CREATE OR REPLACE FUNCTION genealogy_history(target uuid,members uuid[],modern boolean,state text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp SET jit=off AS $$
DECLARE registrations jsonb; orders jsonb; decisions jsonb; history_state text:=state; decision_state text:=state; bad_time boolean;
BEGIN
 IF state='recorded' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('decision_id',d.id,'batch_id',d.batch_id,'decision',d.besluit,
    'reason',d.reden,'decided_by',jsonb_build_object('id',d.besloten_door,'identifier',g.gebruikersnaam,
      'label_kind',CASE WHEN g.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),'decided_at',d.besloten_op)
    ORDER BY d.besloten_op,d.id),'[]'),bool_or(NOT isfinite(d.besloten_op))
   INTO decisions,bad_time FROM batch_besluit d LEFT JOIN gebruiker g ON g.id=d.besloten_door WHERE d.batch_id=ANY(members);
  IF bad_time THEN decision_state:='inconsistent'; END IF;

  IF EXISTS (
    SELECT FROM stapregistratie r LEFT JOIN keuring k ON k.stapregistratie_id=r.id
    LEFT JOIN herbewerking h ON h.id=k.herbewerking_id
    LEFT JOIN lot_contract_attempt t ON t.registration_id=r.id
    LEFT JOIN lot_contract_application a ON a.id=t.application_id
    LEFT JOIN recipe_step_binding sb ON sb.id=a.recipe_binding_id
    LEFT JOIN lot_contract_snapshot s ON s.lot_id=r.lot_id
    WHERE (r.batch_id=ANY(members) OR r.lot_id=target) AND (
      (r.batch_id IS NULL)=(r.lot_id IS NULL)
      OR (k.status='herbewerken')<>(k.herbewerking_id IS NOT NULL)
      OR (k.status='open')<>(k.besloten_op IS NULL)
      OR (k.status IN ('herbewerken','afgekeurd') AND nullif(btrim(k.reden),'') IS NULL)
      OR (k.herbewerking_id IS NOT NULL AND (h.batch_id,h.lot_id) IS DISTINCT FROM (r.batch_id,r.lot_id))
      OR (r.lot_id IS NOT NULL AND modern AND a.id IS NULL)
      OR (t.registration_id IS NOT NULL AND (NOT modern OR r.batch_id IS NOT NULL
          OR (a.lot_id,t.attempt_no,a.application->>'step_id') IS DISTINCT FROM (r.lot_id,r.poging,r.processtap_id::text)
          OR (sb.processtap_id,sb.procedural_element_id,sb.execution_level) IS DISTINCT FROM (r.processtap_id,a.recipe_occurrence_id,'lot')
          OR (r.procedural_element_id IS NOT NULL AND r.procedural_element_id IS DISTINCT FROM a.recipe_occurrence_id)
          OR a.application->>'occurrence_id' IS DISTINCT FROM a.recipe_occurrence_id::text
          OR a.application->>'source_step_id' IS DISTINCT FROM a.recipe_binding_id::text
          -- G-H3a-B2 N06: writer invariants of lot_contract_attempt_insert_guard.
          OR s.lot_id IS NULL OR r.gestart_op<s.measurement_cutoff
          OR (t.registration_id=s.formation_registration_id) IS DISTINCT FROM (a.recipe_binding_id=s.formation_binding_id AND t.attempt_no=1)
          OR (SELECT count(*)<>max(x.attempt_no) OR min(x.attempt_no)<>1 FROM lot_contract_attempt x WHERE x.application_id=a.id)
          -- G-H3a-B3 F09: the guard refuses a next attempt while an earlier one is open; registrations do
          -- not reopen, so an open earlier attempt beside a later one contradicts the writer.
          OR EXISTS (SELECT FROM lot_contract_attempt x JOIN stapregistratie xr ON xr.id=x.registration_id
             WHERE x.application_id=a.id AND x.attempt_no<t.attempt_no AND xr.status='open')
          -- v0.3: a lot attempt is registered in the product context of the frozen contract.
          OR r.product_id::text IS DISTINCT FROM s.evidence#>>'{candidate,source_evidence,product_id}'))
      OR (SELECT count(*) FROM lot_contract_attempt other WHERE other.registration_id=r.id)>1
    )
  ) OR EXISTS (
    SELECT FROM herbewerking h LEFT JOIN stapregistratie f ON f.id=h.stapregistratie_id
    LEFT JOIN rework_order_application x ON x.order_id=h.id
    LEFT JOIN stapregistratie src ON src.id=x.source_registration_id
    LEFT JOIN control_recipe_step st ON st.id=x.requested_snapshot_id
    LEFT JOIN control_recipe_revision v ON v.id=st.revision_id LEFT JOIN control_recipe c ON c.id=v.control_recipe_id
    -- G-H3a-B9 F02: the moments at which the 0210 writer checked the source (0272), recorded by the database.
    LEFT JOIN rework_order_check oc ON oc.order_id=h.id AND oc.boundary='order'
    LEFT JOIN rework_order_check sc ON sc.order_id=h.id AND sc.boundary='start'
    WHERE (h.batch_id=ANY(members) OR h.lot_id=target) AND (
      (h.batch_id IS NULL)=(h.lot_id IS NULL)
      OR (h.status='gestart')<>(h.stapregistratie_id IS NOT NULL)
      OR (h.status='ingetrokken')<>(h.ingetrokken_reden IS NOT NULL)
      OR (h.status='gestart' AND (f.batch_id,f.lot_id,f.processtap_id,f.herbewerking_start)
        IS DISTINCT FROM (h.batch_id,h.lot_id,h.processtap_id,true))
      OR (SELECT count(*) FROM herbewerking other WHERE other.stapregistratie_id=h.stapregistratie_id)>1
      OR (SELECT count(*) FROM keuring k WHERE k.herbewerking_id=h.id)>1
      OR (SELECT count(*) FROM rework_order_application other WHERE other.order_id=h.id)>1
      OR EXISTS (SELECT FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id
          WHERE k.herbewerking_id=h.id AND (r.batch_id,r.lot_id) IS DISTINCT FROM (h.batch_id,h.lot_id))
      OR (x.order_id IS NOT NULL AND (h.batch_id IS NULL OR src.status IS DISTINCT FROM 'afgerond'
        OR st.execution_level IS DISTINCT FROM 'batch'
        -- G-H3a-B3 F10: 0210 keys the source on the logical occurrence of the requested snapshot, not on
        -- the physical step or the snapshot id: after a valid MOC revision the requested snapshot belongs to
        -- the newer revision while the source registration keeps its historical execution link.
        OR NOT EXISTS (SELECT FROM control_recipe_registration_attempt ra WHERE ra.registration_id=src.id
           AND ra.procedural_element_id=st.procedural_element_id AND ra.batch_id=h.batch_id
           AND (ra.processtap_id,ra.poging)=(src.processtap_id,src.poging))
        -- The source was completed when the writer checked it. G-H3a-B9 F02: the writer reads server state, not
        -- the PC clock: the completion must be finite and RECEIVED by the order check (below); a PC completion time
        -- after the order transaction began (clock skew, or completion during that transaction) is a valid state.
        OR src.afgerond_op IS NULL OR NOT isfinite(src.afgerond_op)
        -- G-H3a-B8 F02: what the writer could see is what the server had received. The source's completion was
        -- received by the order; the follow-up start was received (not only started on the PC) after the order.
        -- Missing or non-finite receipt times on the 0210 path fail closed.
        OR isfinite(src.afgerond_ontvangen_op) IS NOT TRUE
        OR (h.status='gestart' AND (isfinite(f.gestart_ontvangen_op) IS NOT TRUE OR f.gestart_ontvangen_op<h.aangemaakt_op))
        -- G-H3a-B9 F02: the order boundary is the recorded check moment of the writer (not the transaction start
        -- of the order); the start boundary is the recorded check moment of the follow-up start. Both are finite
        -- and causal; without them (e.g. an order from before 0272) the history is unprovable. The source's own
        -- start and completion were received by the order check, like every other attempt (no exception).
        OR isfinite(oc.checked_at) IS NOT TRUE OR oc.checked_at<h.aangemaakt_op
        OR src.afgerond_ontvangen_op>oc.checked_at
        OR (h.status='gestart' AND (isfinite(sc.checked_at) IS NOT TRUE OR sc.registration_id IS DISTINCT FROM f.id
            OR sc.checked_at<oc.checked_at OR f.gestart_ontvangen_op>sc.checked_at))
        OR (h.status<>'gestart' AND sc.order_id IS NOT NULL)
        -- G-H3a-B6 F02: both boundaries are finite and causal (order, then start); the requested snapshot's own
        -- position in its revision's route is proven on its own, not only when a rework start exists.
        OR isfinite(h.aangemaakt_op) IS NOT TRUE
        OR (h.status='gestart' AND (isfinite(f.gestart_op) IS NOT TRUE OR f.gestart_op<h.aangemaakt_op))
        OR NOT EXISTS (SELECT FROM control_recipe_occurrence_route(st.revision_id) own
           WHERE own.control_recipe_step_id=st.id AND own.occurrence_id=st.procedural_element_id)
        -- G-H3a-B4 N04: the 0210 writer required progress.state='done' for this source at order time; that is
        -- re-proven from history, never from current progress. 0203: the attempts of this occurrence known
        -- then (other than the follow-up) are unique and contiguous 1..n with the source as n.
        -- G-H3a-B7 F02: the 0210 writer required done at the order AND again at the start, so the attempt
        -- history is proven at each boundary on its own: an attempt that only appears between order and start
        -- cannot fill a gap that existed at the order.
        -- G-H3a-B8 F02: an attempt is part of the history at a boundary only once the server had received its start
        -- (gestart_ontvangen_op), not from the PC time; the start boundary is the server's receipt of the follow-up.
        -- An attempt of this occurrence without a finite receipt time leaves the history unprovable.
        OR EXISTS (SELECT FROM control_recipe_registration_attempt ra JOIN stapregistratie rr ON rr.id=ra.registration_id
           WHERE ra.batch_id=h.batch_id AND ra.procedural_element_id=st.procedural_element_id AND rr.id IS DISTINCT FROM f.id
             AND isfinite(rr.gestart_ontvangen_op) IS NOT TRUE)
        OR EXISTS (SELECT FROM (VALUES (oc.checked_at),(CASE WHEN h.status='gestart' THEN sc.checked_at ELSE oc.checked_at END)) bound(at)
           WHERE (SELECT count(*)<>src.poging OR count(DISTINCT ra.poging)<>src.poging OR min(ra.poging)<>1 OR max(ra.poging)<>src.poging
             FROM control_recipe_registration_attempt ra JOIN stapregistratie rr ON rr.id=ra.registration_id
             WHERE ra.batch_id=h.batch_id AND ra.procedural_element_id=st.procedural_element_id
               AND rr.gestart_ontvangen_op<=bound.at AND rr.id IS DISTINCT FROM f.id) IS NOT FALSE)
        -- Quality: an inspection of the source that existed at order time was released by then; G-H3a-B5 R04:
        -- the start trigger re-checks done, so the same holds at the follow-up's start.
        OR EXISTS (SELECT FROM keuring k WHERE k.stapregistratie_id=src.id AND k.aangemaakt_op<=h.aangemaakt_op
           AND (k.status<>'vrijgegeven' OR k.besloten_op IS NULL OR k.besloten_op>h.aangemaakt_op))
        OR (h.status='gestart' AND EXISTS (SELECT FROM keuring k WHERE k.stapregistratie_id=src.id AND k.aangemaakt_op<=f.gestart_op
           AND (k.status<>'vrijgegeven' OR k.besloten_op IS NULL OR k.besloten_op>f.gestart_op)))
        -- Rework invalidation (control_recipe_occurrence_progress): no rework start at or before this occurrence
        -- in the route of the requested snapshot's revision, started before the order and not before the
        -- source; unknown position or timestamps fail closed.
        OR EXISTS (SELECT FROM stapregistratie rw LEFT JOIN control_recipe_registration_attempt ra ON ra.registration_id=rw.id
           LEFT JOIN control_recipe_occurrence_route(st.revision_id) rr ON rr.occurrence_id=ra.procedural_element_id
           WHERE rw.batch_id=h.batch_id AND rw.herbewerking_start AND rw.id<>src.id AND rw.id IS DISTINCT FROM f.id
             AND rw.gestart_op<=CASE WHEN h.status='gestart' THEN greatest(h.aangemaakt_op,f.gestart_op) ELSE h.aangemaakt_op END
             -- unknown own or other route position fails closed (R04)
             AND (rr.plek IS NULL OR rr.plek<=coalesce((SELECT own.plek FROM control_recipe_occurrence_route(st.revision_id) own
               WHERE own.occurrence_id=st.procedural_element_id),2147483647))
             AND coalesce(coalesce(rw.gestart_ontvangen_op,rw.gestart_op)>=coalesce(src.gestart_ontvangen_op,src.gestart_op),true))
        OR EXISTS (SELECT FROM control_recipe_registration_attempt unknown JOIN stapregistratie ur ON ur.id=unknown.registration_id
           WHERE unknown.batch_id=h.batch_id AND unknown.processtap_id=src.processtap_id AND unknown.procedural_element_id IS NULL
             AND ur.gestart_op<=CASE WHEN h.status='gestart' THEN greatest(h.aangemaakt_op,f.gestart_op) ELSE h.aangemaakt_op END
             AND ur.id IS DISTINCT FROM f.id)
        OR (h.status='gestart' AND NOT EXISTS (SELECT FROM control_recipe_registration_attempt ra
           WHERE ra.registration_id=f.id AND ra.procedural_element_id=st.procedural_element_id AND ra.batch_id=h.batch_id
             AND (ra.processtap_id,ra.poging)=(f.processtap_id,f.poging)))
        OR (src.batch_id,c.batch_id,st.processtap_id,src.processtap_id)
        IS DISTINCT FROM (h.batch_id,h.batch_id,h.processtap_id,h.processtap_id)
        -- 0210 start trigger: the follow-up is the next attempt on exactly the requested snapshot.
        OR (h.status='gestart' AND (f.id=src.id OR f.control_recipe_step_id IS DISTINCT FROM st.id
          OR f.poging IS DISTINCT FROM src.poging+1))))
    )
  ) THEN history_state:='inconsistent'; END IF;
 END IF;
 IF history_state='recorded' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('registration_id',r.id,'subject_id',coalesce(r.batch_id,r.lot_id),
    'subject_kind',CASE WHEN r.batch_id IS NULL THEN 'lot' ELSE 'batch' END,
    'product_id',r.product_id,'step_id',r.processtap_id,'attempt_no',r.poging,
    'application',jsonb_build_object('status',CASE WHEN a.id IS NOT NULL THEN 'recorded' WHEN r.batch_id IS NULL THEN 'unknown' ELSE 'not_applicable' END,
      'value',CASE WHEN a.id IS NOT NULL THEN jsonb_build_object('application_id',a.id,'binding_id',a.recipe_binding_id,'occurrence_id',a.recipe_occurrence_id) END),
    'status',r.status,'started_at',r.gestart_op,
    'completed_at',jsonb_build_object('status',CASE WHEN r.afgerond_op IS NOT NULL THEN 'recorded' WHEN r.status='open' THEN 'not_applicable' ELSE 'unknown' END,'value',r.afgerond_op),
    'inspection',jsonb_build_object('status',CASE WHEN k.id IS NULL THEN 'not_applicable' ELSE 'recorded' END,'data',CASE WHEN k.id IS NOT NULL THEN
      jsonb_build_object('inspection_id',k.id,'registration_id',r.id,'status',k.status,'created_at',k.aangemaakt_op,
      'decided_by',jsonb_build_object('id',k.besloten_door,'identifier',gk.gebruikersnaam,'label_kind',CASE WHEN gk.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
      'decided_at',jsonb_build_object('status',CASE WHEN k.besloten_op IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',k.besloten_op),
      'reason',jsonb_build_object('status',CASE WHEN k.reden IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',k.reden),
      'rework_id',k.herbewerking_id) END))
    ORDER BY coalesce(r.batch_id,r.lot_id),r.gestart_op,r.id),'[]') INTO registrations
    FROM stapregistratie r LEFT JOIN keuring k ON k.stapregistratie_id=r.id LEFT JOIN gebruiker gk ON gk.id=k.besloten_door
    LEFT JOIN lot_contract_attempt t ON t.registration_id=r.id LEFT JOIN lot_contract_application a ON a.id=t.application_id
    WHERE r.batch_id=ANY(members) OR r.lot_id=target;
  SELECT coalesce(jsonb_agg(jsonb_build_object('rework_id',h.id,'subject_id',coalesce(h.batch_id,h.lot_id),
    'subject_kind',CASE WHEN h.batch_id IS NULL THEN 'lot' ELSE 'batch' END,
    'target_step_id',h.processtap_id,'status',h.status,'reason',h.reden,
    'created_by',jsonb_build_object('id',h.aangemaakt_door,'identifier',gc.gebruikersnaam,'label_kind',CASE WHEN gc.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'created_at',h.aangemaakt_op,
    'withdrawn_by',jsonb_build_object('id',h.ingetrokken_door,'identifier',gw.gebruikersnaam,'label_kind',CASE WHEN gw.gebruikersnaam IS NULL THEN 'unknown' ELSE 'current_identifier' END),
    'withdrawn_at',jsonb_build_object('status',CASE WHEN h.ingetrokken_op IS NOT NULL THEN 'recorded' WHEN h.status='ingetrokken' THEN 'unknown' ELSE 'not_applicable' END,'value',h.ingetrokken_op),
    'withdrawal_reason',jsonb_build_object('status',CASE WHEN h.ingetrokken_reden IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',h.ingetrokken_reden),
    'origin_inspection',jsonb_build_object('status',CASE WHEN k.id IS NOT NULL THEN 'recorded' ELSE 'unknown' END,'value',CASE WHEN k.id IS NOT NULL THEN jsonb_build_object('inspection_id',k.id) END),
    'followup_registration',jsonb_build_object('status',CASE WHEN r.id IS NOT NULL THEN 'recorded' ELSE 'not_applicable' END,'value',CASE WHEN r.id IS NOT NULL THEN jsonb_build_object(
      'registration_id',r.id,'attempt_no',r.poging) END)) ORDER BY h.aangemaakt_op,h.id),'[]') INTO orders
    FROM herbewerking h LEFT JOIN keuring k ON k.herbewerking_id=h.id
    LEFT JOIN stapregistratie r ON r.id=h.stapregistratie_id
    LEFT JOIN gebruiker gc ON gc.id=h.aangemaakt_door LEFT JOIN gebruiker gw ON gw.id=h.ingetrokken_door
    WHERE h.batch_id=ANY(members) OR h.lot_id=target;
 END IF;
 RETURN jsonb_build_object('registrations',genealogy_section(history_state,registrations),
   'rework_orders',genealogy_section(history_state,orders),'batch_decisions',genealogy_section(decision_state,decisions));
END $$;

REVOKE ALL ON FUNCTION genealogy_history(uuid,uuid[],boolean,text) FROM PUBLIC;

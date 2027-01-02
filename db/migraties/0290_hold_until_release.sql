-- Herstel G-H1-B2-03 (D178, 23 december 2026). D145: volledige CREATE OR REPLACE; geen nieuwe bevoegdheden.
-- Vasthouden bij een herbewerking na voltooiing geldt tot vrijgeven, ook als de herbewerking daarna wordt ingetrokken.
-- Vasthouden van vóór de voltooiing houdt precies de werking van 0289: een intussen ingetrokken herbewerking telt daar niet.
SET search_path=fabriek,public;

CREATE OR REPLACE FUNCTION batch_held_after_completion(p_batch uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM batch_execution_hold h JOIN job_order j ON j.id=h.job_order_id AND j.status='completed'
        WHERE h.batch_id=p_batch AND h.released_at IS NULL
          AND EXISTS (SELECT 1 FROM herbewerking w WHERE w.batch_id=p_batch AND w.aangemaakt_op<=h.held_at
                AND (w.status<>'ingetrokken' OR EXISTS (SELECT 1 FROM job_order_status_history s
                       WHERE s.job_order_id=j.id AND s.to_status='completed' AND s.changed_at<=h.held_at))))
$$;

-- Ook een batch met alleen een ingetrokken herbewerking kan nog vastgehouden zijn en blijft dan zichtbaar en vrij te geven.
CREATE OR REPLACE FUNCTION control_recipe_execution_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce((SELECT jsonb_agg(control_recipe_execution_state_json(c.batch_id)
                         ||jsonb_build_object('may_hold',control_recipe_change_permits(actor,'execution.hold',j.id)) ORDER BY b.batchnummer)
        FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
       WHERE CASE WHEN j.status IN ('dispatched','in_execution') THEN true
              WHEN j.status='completed' AND b.status IN ('in_productie','in_beoordeling')
               AND EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=b.id) THEN batch_rework(b.id) IS NOT NULL OR batch_held_after_completion(b.id)
              ELSE false END
         AND (control_recipe_change_permits(actor,'execution.hold',j.id) OR control_recipe_change_permits(actor,'execution.start',j.id))),'[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION production_execution_package() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE actor uuid; lots_ jsonb; issued timestamptz:=clock_timestamp(); until_ timestamptz; session_end timestamptz; ready jsonb;
BEGIN
    actor:=execution_transaction_actor();
    -- Stappen waarin de batch nu klaarstaat (werkvoorraad), zodat de pc na herladen zonder verbinding weet wat kan starten.
    SELECT jsonb_object_agg(x.nummer,x.codes) INTO ready FROM (
        SELECT w.nummer,jsonb_agg(ps.code ORDER BY ps.volgorde) AS codes
          FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) w
         WHERE ps.actief AND ps.niveau='batch' AND w.soort='batch' GROUP BY w.nummer) x;
    -- #182 (D176): lots die nu op een lotstap wachten, met de receptgegevens van precies die toepassing. Alleen binnen het startrecht
    -- voor alle batches van het lot. Is de toepassing bij een herbewerking niet eenduidig, dan ontbreekt het lot (alleen met verbinding).
    SELECT coalesce(jsonb_agg(jsonb_build_object('lot_id',l.id,'lotnummer',l.lotnummer,'product',(SELECT code FROM product WHERE id=lot_product(l.id)),
            'step_code',w.step_code,'application_id',a.id,'expectation',execution_start_expectation(NULL,l.id,w.step_code),'context',lot_contract_application_context(a.id),
            'rework',(SELECT h.reden FROM herbewerking h WHERE h.lot_id=l.id AND h.status='open')) ORDER BY l.lotnummer),'[]'::jsonb) INTO lots_
      FROM (SELECT ps.id AS step_id,ps.code AS step_code,x.nummer FROM processtap ps CROSS JOIN LATERAL werkvoorraad(ps.code) x
             WHERE ps.actief AND ps.niveau='lot' AND NOT ps.is_lot_stap AND x.soort='lot') w
      JOIN lot l ON l.lotnummer=w.nummer
      CROSS JOIN LATERAL (SELECT CASE WHEN EXISTS (SELECT 1 FROM herbewerking h WHERE h.lot_id=l.id AND h.status='open')
              THEN (SELECT CASE WHEN count(*)=1 THEN (array_agg(c.id))[1] END FROM lot_contract_application c WHERE c.lot_id=l.id AND c.application->>'step_id'=w.step_id::text)
              ELSE (SELECT n.application_id FROM lot_contract_progress(l.id) n WHERE n.state<>'done' ORDER BY n.position LIMIT 1) END AS id) a
     WHERE a.id IS NOT NULL
       AND EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=l.id)
       AND NOT EXISTS (SELECT 1 FROM batch b WHERE b.lot_id=l.id AND NOT (authorization_permits(actor,'execution.start',NULL,b.product_id,NULL)
                                                                       OR authorization_permits(actor,'execution.record',NULL,b.product_id,NULL)));
    SELECT s.expires_at INTO session_end FROM execution_session s
     WHERE s.proof_hash=public.digest(current_setting('fabriek.execution_proof',true),'sha256');
    until_:=least(issued+interval '12 hours',coalesce(session_end,issued+interval '12 hours'));
    RETURN jsonb_build_object('version',2,'issued_at',issued,'offline_valid_until',until_,'lots',(SELECT coalesce(jsonb_agg(x||jsonb_build_object('valid_until',until_)),'[]'::jsonb) FROM jsonb_array_elements(lots_) x),
      'batches',coalesce((SELECT jsonb_agg(x ORDER BY x->>'batchnummer') FROM (
        SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,
            'product',(SELECT code FROM product WHERE id=b.product_id),'job_order_code',j.code,'job_status',j.status,
            'state',control_recipe_state(b.id),'ready_steps',coalesce(ready->b.batchnummer,'[]'::jsonb),
            'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=b.id AND h.released_at IS NULL),
            -- Het einde van de werkvrijgave geldt voor de batchstart; een herbewerking na voltooiing begint geen nieuwe batch.
            'valid_until',CASE WHEN j.status='completed' THEN until_ ELSE least(until_,coalesce((job_order_active_dispatch(j.id)).valid_until,until_)) END,
            'control_recipe',jsonb_build_object('code',c.code,'revision',r.revision,'revision_id',r.id),
            'attempts',(SELECT coalesce(jsonb_object_agg(q.code,q.n),'{}'::jsonb) FROM (SELECT s.code,count(*) AS n FROM stapregistratie rr JOIN processtap s ON s.id=rr.processtap_id WHERE rr.batch_id=b.id GROUP BY s.code) q),
            'rework',(SELECT jsonb_build_object('id',h.id,'processtap_code',ps.code,'reason',h.reden) FROM herbewerking h JOIN processtap ps ON ps.id=h.processtap_id
                WHERE h.batch_id=b.id AND h.status='open' ORDER BY h.aangemaakt_op DESC LIMIT 1),
            'materials_governed',EXISTS (SELECT 1 FROM control_recipe_material m WHERE m.revision_id=r.id),
            'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('processtap_code',st.processtap_code,'element_code',st.element_code,'element_name',st.element_name,'control_recipe_stap_id',CASE WHEN st.execution_level='batch' THEN st.step_id ELSE NULL END,
                  'fields',coalesce((SELECT jsonb_agg(control_recipe_revision_field(r.id,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                          FROM control_recipe_parameter p WHERE p.revision_id=r.id AND p.veld_id IS NOT NULL AND p.veld_processtap_id=st.processtap_id),'[]'::jsonb),
                  'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                          'confirmation_required',i.confirmation_required) ORDER BY i.phase,i.element_code,i.pos)
                          FROM control_recipe_revision_instructions(r.id,st.processtap_id) i),'[]'::jsonb),
                  'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                          ORDER BY e.requirement_code,e.equipment_code) FROM control_recipe_step_equipment(r.id,st.processtap_id) e),'[]'::jsonb),
                  'materials',control_recipe_revision_materials(r.id,st.element_code))
                  ORDER BY st.processtap_code)
                FROM (SELECT s.processtap_id,s.processtap_code,s.id AS step_id,s.execution_level,s.element_code,s.element_name FROM control_recipe_step s WHERE s.revision_id=r.id AND s.processtap_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM control_recipe_step other WHERE other.revision_id=s.revision_id AND other.processtap_id=s.processtap_id AND other.id<>s.id)) st),'[]'::jsonb)) AS x
          FROM control_recipe c JOIN job_order j ON j.id=c.job_order_id JOIN batch b ON b.id=c.batch_id
          JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
         WHERE CASE WHEN j.status IN ('dispatched','in_execution') THEN true
              WHEN j.status='completed' AND b.status IN ('in_productie','in_beoordeling')
               AND EXISTS (SELECT 1 FROM herbewerking h WHERE h.batch_id=b.id) THEN batch_rework(b.id) IS NOT NULL OR batch_held_after_completion(b.id)
              ELSE false END AND b.status IN ('gepland','in_productie','in_beoordeling')
           AND (control_recipe_change_permits(actor,'execution.start',j.id) OR control_recipe_change_permits(actor,'execution.record',j.id))) q),'[]'::jsonb));
END $$;

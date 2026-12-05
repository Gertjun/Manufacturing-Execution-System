-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Historical bindings did not record execution level. Preserve visible
-- progress only when the immutable registration link proves the occurrence.
CREATE OR REPLACE FUNCTION fabriek.control_recipe_execution_state_json(p_batch uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT jsonb_build_object('batch_id',b.id,'batchnummer',b.batchnummer,'batch_status',b.status,'job_order_id',j.id,'job_order_code',j.code,
        'job_status',j.status,'control_recipe_code',c.code,'revision',r.revision,'revision_id',r.id,'state',control_recipe_state(b.id),
        'hold',(SELECT jsonb_build_object('id',h.id,'reason',h.reason,'held_at',h.held_at,'held_by_name',g.gebruikersnaam)
                  FROM batch_execution_hold h JOIN gebruiker g ON g.id=h.held_by WHERE h.batch_id=b.id AND h.released_at IS NULL),
        'holds',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id,'reason',h.reason,'held_at',h.held_at,'held_by_name',g.gebruikersnaam,
                  'release_reason',h.release_reason,'released_at',h.released_at,'released_by_name',gr.gebruikersnaam) ORDER BY h.held_at)
                  FROM batch_execution_hold h JOIN gebruiker g ON g.id=h.held_by LEFT JOIN gebruiker gr ON gr.id=h.released_by
                 WHERE h.batch_id=b.id),'[]'::jsonb),
        'phases',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                  'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam,
                  'execution_level',s.execution_level,
                  'snapshot_id',s.id,'occurrence_id',s.procedural_element_id,
                  'route_position',p.route_position,'progress_state',coalesce(p.state,h.state),
                  'last_registration_id',coalesce(p.last_registration_id,h.registration_id),
                  'last_attempt',coalesce(p.last_attempt,h.poging),
                  'status',CASE WHEN s.processtap_id IS NULL THEN 'not_bound'
                    WHEN coalesce(p.state,h.state) IN ('running','done') THEN coalesce(p.state,h.state)
                    ELSE 'open' END,
                  'blocked_equipment',(SELECT jsonb_agg(DISTINCT e.equipment_code) FROM control_recipe_equipment_for_scope(r.id,control_recipe_occurrence_scope(s.id)) e
                                        WHERE s.processtap_id IS NOT NULL AND e.status='blocked'))
                  ORDER BY p.route_position NULLS LAST,s.processtap_code NULLS LAST,s.element_code) FROM control_recipe_step s
                  LEFT JOIN control_recipe_occurrence_progress(b.id,r.id) p ON p.snapshot_id=s.id
                  LEFT JOIN LATERAL (
                      SELECT a.registration_id,a.poging,
                             CASE WHEN a.status='open' THEN 'running'
                                  WHEN a.status<>'afgerond' THEN 'not_completed'
                                  WHEN k.status IS NOT NULL AND k.status<>'vrijgegeven' THEN 'quality_blocked'
                                  ELSE 'done' END AS state
                        FROM control_recipe_registration_attempt a
                        LEFT JOIN keuring k ON k.stapregistratie_id=a.registration_id
                       WHERE s.execution_level IS NULL AND NOT control_recipe_repeats_step(r.id)
                         AND a.batch_id=b.id AND a.procedural_element_id=s.procedural_element_id
                       ORDER BY a.poging DESC,a.registration_id LIMIT 1
                  ) h ON true
                  WHERE s.revision_id=r.id),'[]'::jsonb))
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id
      JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
     WHERE c.batch_id=p_batch
$function$;

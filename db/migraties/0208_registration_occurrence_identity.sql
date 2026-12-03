-- Project immutable batch application identity using the same evidence as attempt history.
-- The captured registration snapshot can differ from the snapshot requested at start.
CREATE OR REPLACE FUNCTION fabriek.control_recipe_registration(p_reg uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT jsonb_build_object('code',c.code,'revision',r.revision,'baseline',r.baseline,
        'occurrence',(SELECT jsonb_build_object('element_code',cs.element_code,'element_name',cs.element_name)
            FROM control_recipe_execution_step es JOIN control_recipe_step cs ON cs.id=es.control_recipe_step_id
            WHERE es.execution_link_id=l.id AND cs.revision_id=r.id),
        'occurrence_identity',(SELECT jsonb_build_object(
            'revision_id',r.id,'snapshot_id',x.control_recipe_step_id,'occurrence_id',x.occurrence_id)
            FROM control_recipe_execution_step es
            JOIN control_recipe_step_occurrence x
              ON x.control_recipe_step_id=es.control_recipe_step_id AND x.revision_id=r.id
            JOIN control_recipe_registration_attempt a
              ON a.registration_id=l.stapregistratie_id AND a.batch_id=x.batch_id
             AND a.procedural_element_id=x.occurrence_id
            WHERE es.execution_link_id=l.id),
        'current_revision',(SELECT x.revision FROM control_recipe_revision x WHERE x.id=control_recipe_current_revision(c.batch_id)),
        'fields',coalesce((SELECT jsonb_agg(control_recipe_field(p_reg,p.veld_id)||jsonb_build_object('veld_code',p.veld_code) ORDER BY p.veld_code)
                 FROM control_recipe_registration_parameters(p_reg) p),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                 'confirmation_required',i.confirmation_required,
                 'confirmed_at',k.received_at,'confirmed_by_name',coalesce(o.naam,g.gebruikersnaam)) ORDER BY i.phase,i.element_code,i.pos)
                 FROM control_recipe_step_instructions(p_reg) i
                 LEFT JOIN control_recipe_instruction_confirmation k ON k.stapregistratie_id=p_reg AND k.instruction_code=i.code
                 LEFT JOIN gebruiker g ON g.id=k.confirmed_by LEFT JOIN operator o ON o.id=k.operator_id),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',e.requirement_code,'equipment_code',e.equipment_code,'status',e.status)
                 ORDER BY e.requirement_code,e.equipment_code)
                 FROM control_recipe_registration_equipment(p_reg) e),'[]'::jsonb),
        'held',EXISTS (SELECT 1 FROM batch_execution_hold h WHERE h.batch_id=c.batch_id AND h.released_at IS NULL))
      FROM control_recipe_execution_link l JOIN control_recipe_revision r ON r.id=l.revision_id JOIN control_recipe c ON c.id=r.control_recipe_id
     WHERE l.stapregistratie_id=p_reg
$function$;

-- Reuse the completion proof for job-order progress. Keep the existing status vocabulary
-- and expose the precise reason and registration separately.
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
                  'route_position',p.route_position,'progress_state',p.state,'last_registration_id',p.last_registration_id,'last_attempt',p.last_attempt,
                  'status',CASE WHEN s.processtap_id IS NULL THEN 'not_bound'
                    WHEN p.state IN ('running','done') THEN p.state
                    ELSE 'open' END,
                  'blocked_equipment',(SELECT jsonb_agg(DISTINCT e.equipment_code) FROM control_recipe_equipment_for_scope(r.id,control_recipe_occurrence_scope(s.id)) e
                                        WHERE s.processtap_id IS NOT NULL AND e.status='blocked'))
                  ORDER BY p.route_position NULLS LAST,s.processtap_code NULLS LAST,s.element_code) FROM control_recipe_step s
                  LEFT JOIN control_recipe_occurrence_progress(b.id,r.id) p ON p.snapshot_id=s.id
                  WHERE s.revision_id=r.id),'[]'::jsonb))
      FROM control_recipe c JOIN batch b ON b.id=c.batch_id JOIN job_order j ON j.id=c.job_order_id
      JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(c.batch_id)
     WHERE c.batch_id=p_batch
$function$;

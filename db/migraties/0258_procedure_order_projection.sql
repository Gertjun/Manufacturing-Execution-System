-- 0258 (Windows-hertest 6.1, bevinding 26/32): receptfasen in procedurevolgorde in plaats van
-- op tekst (PS1, PS10, PS11 … PS2). recipe_element_order_key geeft per procedureel element de reeks
-- posities van de procedure tot en met het element; daarop sorteren de Control Recipe in Planning
-- (control_recipe_read, nu ook met het uitvoeringsniveau batch/lot per stap) en Batchuitvoering
-- (control_recipe_execution_state_json, als terugval na de routepositie). Alleen volgorde en een
-- extra veld; geen gedrags- of rechtenwijziging (D18).
SET search_path = fabriek, public;

CREATE FUNCTION recipe_element_order_key(p_element uuid) RETURNS integer[]
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
  WITH RECURSIVE chain(id,parent_id,position,depth) AS (
    SELECT e.id,e.parent_id,e.position,0 FROM recipe_procedural_element e WHERE e.id=p_element
    UNION ALL
    SELECT p.id,p.parent_id,p.position,c.depth+1 FROM recipe_procedural_element p JOIN chain c ON p.id=c.parent_id
     WHERE c.depth<16
  )
  SELECT array_agg(position ORDER BY depth DESC) FROM chain
$$;
REVOKE ALL ON FUNCTION recipe_element_order_key(uuid) FROM PUBLIC;

CREATE OR REPLACE FUNCTION fabriek.control_recipe_read(p_job uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; j job_order%ROWTYPE; w work_request%ROWTYPE; product uuid; cr control_recipe%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    SELECT * INTO j FROM job_order WHERE id=p_job;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    IF j.id IS NULL OR NOT planning_can_read(actor,w.hierarchy_id,product) THEN
        RAISE EXCEPTION 'Geen actuele planningsinzage voor deze batch' USING ERRCODE='42501';
    END IF;
    SELECT * INTO cr FROM control_recipe WHERE job_order_id=p_job;
    IF cr.id IS NULL THEN RETURN jsonb_build_object('control_recipe',NULL,'revisions','[]'::jsonb); END IF;
    RETURN jsonb_build_object('control_recipe',jsonb_build_object('id',cr.id,'code',cr.code,'batch_id',cr.batch_id),
      'revisions',coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',r.id,'revision',r.revision,'baseline',r.baseline,'job_dispatch_id',r.job_dispatch_id,'recipe_version_id',r.recipe_version_id,
          'planned_quantity',r.planned_quantity::text,'reference_quantity',r.reference_quantity::text,'unit',u.symbol,'rounding',r.rounding,
          'created_at',r.created_at,'created_by_name',g.gebruikersnaam,'instructions',r.instructions,'equipment',r.equipment,
          'change',(SELECT jsonb_build_object('id',c.id,'change_class',c.change_class,'item_kind',c.item_kind,'item_code',c.item_code,
                 'limit_category',c.limit_category,'old_value',c.old_value,'new_value',c.new_value,'unit',c.unit,'reason',c.reason)
                 FROM control_recipe_change c WHERE c.id=r.change_id),
          'steps',coalesce((SELECT jsonb_agg(jsonb_build_object('element_code',s.element_code,'element_name',s.element_name,'required',s.required,
                 'processtap_code',s.processtap_code,'processtap_naam',s.processtap_naam,'execution_level',s.execution_level)
                 ORDER BY recipe_element_order_key(s.procedural_element_id),s.element_code) FROM control_recipe_step s WHERE s.revision_id=r.id),'[]'::jsonb),
          'parameters',coalesce((SELECT jsonb_agg(jsonb_build_object('code',p.code,'name',p.name,'data_type',p.data_type,'unit',p.unit,'required',p.required,
                 'critical',p.critical,'element_code',p.element_code,'veld_code',p.veld_code,
                 'limits',coalesce((SELECT jsonb_agg(jsonb_build_object('category',l.category,'scaling',l.scaling,
                     'source_target',l.source_target::text,'source_lower',l.source_lower::text,'source_upper',l.source_upper::text,
                     'target_value',l.target_value::text,'lower_value',l.lower_value::text,'upper_value',l.upper_value::text) ORDER BY l.category)
                   FROM control_recipe_parameter_limit l WHERE l.parameter_id=p.id),'[]'::jsonb)) ORDER BY p.code)
                 FROM control_recipe_parameter p WHERE p.revision_id=r.id),'[]'::jsonb),
          'materials',coalesce((SELECT jsonb_agg(jsonb_build_object('code',m.code,'direction',m.direction,'scaling',m.scaling,
                 'source_quantity',m.source_quantity::text,'quantity',m.quantity::text,'unit',m.unit,'element_code',m.element_code,
                 'material_version_id',m.material_version_id) ORDER BY m.code)
                 FROM control_recipe_material m WHERE m.revision_id=r.id),'[]'::jsonb),
          'personnel_requirements',coalesce((SELECT jsonb_agg(jsonb_build_object('qualification_code',q.qualification_code,
                 'qualification_description',q.qualification_description,'required_count',q.required_count,'element_code',q.element_code,
                 'planned_users',(SELECT coalesce(jsonb_agg(x.gebruikersnaam ORDER BY x.gebruikersnaam),'[]'::jsonb) FROM gebruiker x WHERE x.id=ANY(q.planned_user_ids)))
                 ORDER BY q.qualification_code) FROM control_recipe_personnel_requirement q WHERE q.revision_id=r.id),'[]'::jsonb)
        ) ORDER BY r.revision) FROM control_recipe_revision r JOIN measurement_unit u ON u.id=r.measurement_unit_id
            JOIN gebruiker g ON g.id=r.created_by WHERE r.control_recipe_id=cr.id),'[]'::jsonb));
END $$;

REVOKE ALL ON FUNCTION control_recipe_read(uuid) FROM PUBLIC;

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
                  ORDER BY p.route_position NULLS LAST,recipe_element_order_key(s.procedural_element_id),s.element_code) FROM control_recipe_step s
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

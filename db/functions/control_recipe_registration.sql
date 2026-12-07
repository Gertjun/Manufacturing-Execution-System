-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- D151: bij een herhaalde lotstap ook het hoeveelste voorkomen.
-- Lotstap toont haar bevroren instructies (D148) en de middelenkeuze (D151).
-- control_recipe_registration: ook voor een lotregistratie met bevroren lotcontract (D148).
-- Project immutable batch application identity using the same evidence as attempt history.
-- The captured registration snapshot can differ from the snapshot requested at start.
CREATE OR REPLACE FUNCTION fabriek.control_recipe_registration(p_reg uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    -- D148: een lotregistratie toont het bevroren lotcontract in dezelfde vorm.
    SELECT jsonb_build_object('code','LCR-'||n.lotnummer,'revision',1,'baseline','start',
        'occurrence',jsonb_build_object('element_code',e.code,'element_name',e.name,
            'repeat_no',(SELECT p.repeat_no FROM lot_contract_progress(a.lot_id) p WHERE p.application_id=a.id),
            'repeat_count',(SELECT p.repeat_count FROM lot_contract_progress(a.lot_id) p WHERE p.application_id=a.id)),
        'occurrence_identity',NULL,'current_revision',1,
        'fields',coalesce((SELECT jsonb_agg(lot_contract_field(p_reg,(x.item->>'field_id')::uuid)
                    ||jsonb_build_object('veld_code',x.item->'definition'->'binding'->>'code')
                    ORDER BY x.item->'definition'->'binding'->>'code')
                 FROM jsonb_array_elements(lot_contract_registration_parameters(p_reg)->'parameters') x(item)),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i.code,'element_code',i.element_code,'phase',i.phase,'text',i.text,
                 'confirmation_required',i.confirmation_required,
                 'confirmed_at',k.received_at,'confirmed_by_name',coalesce(o.naam,g.gebruikersnaam)) ORDER BY i.phase,i.element_code,i.pos)
                 FROM lot_contract_step_instructions(p_reg) i
                 LEFT JOIN lot_contract_instruction_confirmation k ON k.registration_id=p_reg AND k.instruction_code=i.code
                 LEFT JOIN gebruiker g ON g.id=k.confirmed_by LEFT JOIN operator o ON o.id=k.operator_id),'[]'::jsonb),
        'equipment',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',u.requirement_code,'equipment_code',e.code,
                 'status',coalesce((SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=e.id ORDER BY h.revision DESC LIMIT 1),'available'))
                 ORDER BY u.requirement_code,e.code)
                 FROM lot_contract_equipment_use u JOIN equipment e ON e.id=u.equipment_id WHERE u.registration_id=p_reg),'[]'::jsonb),
        'equipment_options',lot_contract_equipment_options(p_reg),'held',false)
      FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
      JOIN lot n ON n.id=a.lot_id JOIN recipe_procedural_element e ON e.id=a.recipe_occurrence_id
     WHERE t.registration_id=p_reg
    UNION ALL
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
       AND NOT EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=p_reg)
$function$;

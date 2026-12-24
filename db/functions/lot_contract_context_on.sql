-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- 01: dezelfde receptgegevens, naar keuze op genoemde eerdere wegingen van dit lot (waarde-ID's) in plaats van de actuele.
-- weighing_basis noemt de gebruikte wegingen; de pc stuurt ze mee bij de start.
CREATE FUNCTION lot_contract_context_on(p_application uuid,p_basis uuid[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
DECLARE app lot_contract_application%ROWTYPE; snap lot_contract_snapshot%ROWTYPE; formed lot_control_recipe%ROWTYPE; contract jsonb;
    parameters jsonb; limits jsonb; scales jsonb; expected integer; requirements jsonb; area uuid; element recipe_procedural_element%ROWTYPE;
    materials jsonb; repeat_ record; number_ text; basis_ jsonb;
BEGIN
    SELECT * INTO app FROM lot_contract_application WHERE id=p_application;
    IF NOT FOUND THEN RETURN NULL; END IF;
    SELECT * INTO snap FROM lot_contract_snapshot WHERE lot_id=app.lot_id;
    SELECT * INTO formed FROM lot_control_recipe WHERE lot_id=app.lot_id;
    SELECT * INTO element FROM recipe_procedural_element WHERE id=app.recipe_occurrence_id;
    SELECT lotnummer INTO number_ FROM lot WHERE id=app.lot_id;
    contract:=snap.evidence->'candidate';
    IF snap.lot_id IS NULL OR formed.lot_id IS NULL
       OR app.recipe_occurrence_id::text IS DISTINCT FROM app.application->>'occurrence_id'
       OR app.recipe_binding_id::text IS DISTINCT FROM app.application->>'source_step_id'
       OR contract->>'selected_release_id' IS DISTINCT FROM snap.selected_release_id::text
       OR contract->>'recipe_version_id' IS DISTINCT FROM snap.recipe_version_id::text THEN RETURN NULL; END IF;
    parameters:=lot_contract_frozen_application_parameters(contract,app.position,app.application);
    IF parameters IS NULL THEN RETURN NULL; END IF;

    -- Waarden op een eerdere weging van hetzelfde lot, met de actuele weging uit de laatst afgeronde poging.
    SELECT coalesce(jsonb_object_agg(r.rule_id::text,jsonb_build_object('target',control_recipe_scale(r.target_value,'linear',w.gemeten,r.reference_mass),
            'lower',control_recipe_scale(r.lower_value,'linear',w.gemeten,r.reference_mass),'upper',control_recipe_scale(r.upper_value,'linear',w.gemeten,r.reference_mass),
            'quantity',control_recipe_scale(r.quantity,'linear',w.gemeten,r.reference_mass))),'{}'::jsonb),
           coalesce(jsonb_agg(DISTINCT w.id),'[]'::jsonb) INTO scales,basis_
      FROM (SELECT s.id AS rule_id,s.mass_parameter_id,s.reference_mass,l.target_value,l.lower_value,l.upper_value,NULL::numeric AS quantity
              FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
              JOIN recipe_parameter_limit l ON (l.recipe_version_id,l.parameter_id,l.category)=(s.recipe_version_id,s.parameter_id,s.category)
             WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
               AND p.procedural_element_id=app.recipe_occurrence_id
            UNION ALL
            SELECT s.material_requirement_id,s.mass_parameter_id,s.reference_mass,NULL,NULL,NULL,m.quantity
              FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
             WHERE s.recipe_version_id=snap.recipe_version_id AND s.basis='measured_mass' AND s.aggregation='single_lot_attempt'
               AND m.procedural_element_id=app.recipe_occurrence_id) r
      JOIN LATERAL (SELECT v.id,v.gemeten FROM recipe_parameter p
              JOIN recipe_parameter_binding b ON b.recipe_version_id=snap.recipe_version_id AND b.parameter_id=p.id
              JOIN lot_contract_application sa ON sa.lot_id=app.lot_id AND sa.recipe_occurrence_id=p.procedural_element_id
              JOIN lot_contract_attempt a ON a.application_id=sa.id
              JOIN stapregistratie reg ON reg.id=a.registration_id AND reg.status='afgerond'
              JOIN waarde v ON v.stapregistratie_id=reg.id AND v.veld_id=b.veld_id
               AND CASE WHEN p_basis IS NULL THEN NOT EXISTS (SELECT 1 FROM waarde c WHERE c.vervangt_waarde_id=v.id) ELSE v.id=ANY(p_basis) END
             WHERE p.id=r.mass_parameter_id AND sa.position<app.position ORDER BY a.attempt_no DESC LIMIT 1) w ON w.gemeten>0 AND w.gemeten<'Infinity'::numeric;

    SELECT count(*) INTO expected FROM jsonb_array_elements(parameters) p(item) CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item);
    SELECT coalesce(jsonb_agg(jsonb_build_object('field_id',p.item->'field_id','category',l.item->'category',
            'target',CASE WHEN (f.item->>'deferred')::boolean THEN scales->(r.item->>'id')->'target' ELSE f.item->'target' END,
            'lower',CASE WHEN (f.item->>'deferred')::boolean THEN scales->(r.item->>'id')->'lower' ELSE f.item->'lower' END,
            'upper',CASE WHEN (f.item->>'deferred')::boolean THEN scales->(r.item->>'id')->'upper' ELSE f.item->'upper' END)),'[]'::jsonb) INTO limits
      FROM jsonb_array_elements(parameters) p(item) CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item)
      JOIN jsonb_array_elements(contract->'scale_rules') r(item) ON r.item->'parameter_id'=p.item->'recipe_parameter_id' AND r.item->'category'=l.item->'category'
      JOIN jsonb_array_elements(contract->'formation_limits') f(item) ON f.item->'rule_id'=r.item->'id'
     WHERE NOT coalesce((f.item->>'deferred')::boolean,false) OR scales ? (r.item->>'id');
    IF jsonb_array_length(limits)<>expected THEN
        IF app.recipe_binding_id IS NOT DISTINCT FROM snap.formation_binding_id OR formed.work_request_id IS DISTINCT FROM snap.work_request_id THEN RETURN NULL; END IF;
        limits:=lot_contract_count_limits(contract,app.position,app.application,formed.actual_batch_count,formed.nominal_batch_count);
        IF limits IS NULL THEN RETURN NULL; END IF;
    END IF;

    requirements:=contract->'requirements'->'requirements'->'applications'->(app.position-1);
    -- Een materiaal op een weging die er nog niet is, heeft geen hoeveelheid; dan weigert de server de start ook.
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(contract->'material_quantities','[]'::jsonb)) q
                 JOIN recipe_material_requirement m ON m.id=(q->>'material_requirement_id')::uuid
                WHERE coalesce((q->>'deferred')::boolean,false) AND m.procedural_element_id=app.recipe_occurrence_id
                  AND NOT scales ? (q->>'material_requirement_id')) THEN RETURN NULL; END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('code',m->>'code','element_code',m->>'element_code','material_code',d.code,'material_name',v.name,
               'material_revision',v.revision,'direction',m->>'direction','scaling',coalesce(qq.q->>'basis',m->>'scaling'),
               'quantity',CASE WHEN coalesce((qq.q->>'deferred')::boolean,false) THEN (scales->(qq.q->>'material_requirement_id')->>'quantity')::numeric
                               WHEN qq.q IS NOT NULL THEN (qq.q->>'quantity')::numeric WHEN m->>'scaling'='fixed' THEN (m->>'source_quantity')::numeric END,
               'unit',m->>'unit','raw_material_id',d.raw_material_id,'raw_material_code',g.code,'raw_material_name',g.naam,'raw_material_unit',g.eenheid)
               ORDER BY m->>'direction',m->>'code'),'[]'::jsonb) INTO materials
      FROM jsonb_array_elements(coalesce(contract->'materials'->'materials'->'applications'->(app.position-1)->'materials','[]'::jsonb)) m
      LEFT JOIN LATERAL (SELECT x AS q FROM jsonb_array_elements(coalesce(contract->'material_quantities','[]'::jsonb)) x WHERE x->>'code'=m->>'code' LIMIT 1) qq ON true
      JOIN material_definition_version v ON v.id=(m->>'material_version_id')::uuid
      JOIN material_definition d ON d.id=v.material_definition_id LEFT JOIN grondstof g ON g.id=d.raw_material_id
     WHERE m->>'element_code'=element.code;
    SELECT w.hierarchy_id INTO area FROM work_request w WHERE w.id=formed.work_request_id;
    SELECT p.repeat_no,p.repeat_count INTO repeat_ FROM lot_contract_progress(app.lot_id) p WHERE p.application_id=app.id;

    RETURN jsonb_build_object('code','LCR-'||number_,'revision',1,'weighing_basis',basis_,
        'occurrence',jsonb_build_object('element_code',element.code,'element_name',element.name,'repeat_no',repeat_.repeat_no,'repeat_count',repeat_.repeat_count),
        'fields',coalesce((SELECT jsonb_agg(jsonb_build_object('veld_code',p.item->'definition'->'binding'->>'code','parameter_code',p.item->'definition'->>'code',
                'unit',p.item->'definition'->>'unit','target_value',x.t,'operating_lower',x.ol,'operating_upper',x.ou,'process_lower',x.pl,'process_upper',x.pu,
                'specification_lower',x.sl,'specification_upper',x.su,'statistical_lower',x.tl,'statistical_upper',x.tu) ORDER BY p.item->'definition'->'binding'->>'code')
              FROM jsonb_array_elements(parameters) p(item) CROSS JOIN LATERAL (SELECT
                max(l.item->>'target') FILTER (WHERE l.item->>'category'='target')::numeric AS t,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ol,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='operating_tolerance')::numeric AS ou,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pl,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='process_limit')::numeric AS pu,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS sl,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='specification_limit')::numeric AS su,
                max(l.item->>'lower') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tl,
                max(l.item->>'upper') FILTER (WHERE l.item->>'category'='statistical_control_limit')::numeric AS tu
                FROM jsonb_array_elements(limits) l(item) WHERE l.item->'field_id'=p.item->'field_id') x),'[]'::jsonb),
        'instructions',coalesce((SELECT jsonb_agg(jsonb_build_object('code',i->>'code','element_code',i->>'element_code','phase',i->>'element_code'=element.code,
                'text',i->>'text','confirmation_required',coalesce((i->>'confirmation_required')::boolean,false))
                ORDER BY i->>'element_code'=element.code,i->>'element_code',(i->>'position')::integer)
              FROM jsonb_array_elements(coalesce(requirements->'instructions','[]'::jsonb)) i),'[]'::jsonb),
        -- Kandidaten zijn een hulpmiddel voor het scherm; kiezen kan alleen met verbinding en een melding toetst de server (D165, D172).
        'equipment_options',coalesce((SELECT jsonb_agg(jsonb_build_object('requirement_code',q->>'code','element_code',q->>'element_code','description',q->>'description',
                'required_count',(q->>'required_count')::integer,'chosen','[]'::jsonb,
                'candidates',coalesce((SELECT jsonb_agg(jsonb_build_object('equipment_id',e.id,'equipment_code',e.code,'equipment_name',e.name,
                        'problem',lot_equipment_problem_before_start(e.id,area,q)) ORDER BY e.code)
                    FROM equipment e JOIN equipment_class_assignment a ON a.equipment_id=e.id AND a.equipment_class_id=(q->>'equipment_class_id')::uuid),'[]'::jsonb))
                ORDER BY q->>'code') FROM jsonb_array_elements(coalesce(requirements->'equipment_requirements','[]'::jsonb)) q),'[]'::jsonb),
        'materials_governed',jsonb_path_exists(snap.evidence,'$.candidate.materials.materials.applications[*].materials[*]'),'materials',materials);
END $$;

REVOKE ALL ON FUNCTION lot_contract_context_on(uuid,uuid[]) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_context_on(uuid,uuid[]) IS 'Receptgegevens van een lotstap op de actuele of op genoemde eerdere wegingen (G-H1-B1-01, D177).';

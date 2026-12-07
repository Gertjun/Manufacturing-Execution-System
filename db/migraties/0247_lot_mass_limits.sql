-- 0247 (WP5, D148, #159): lotgrenzen per gemeten batchmassa in alle lotfasen.
-- De massa van de deelnemende batches ligt vóór de vorming vast (D140). De vorming berekent nu de
-- toegepaste grenzen van alle lotfasen in één keer (vast, per aantal batches of per batchmassa) en
-- bevriest ze in het lotcontract. Massa op basis van een meting tijdens het lot (lot_measurement)
-- wordt nog niet ondersteund: dat blokkeert de vrijgave met een duidelijke melding.
SET search_path = fabriek, public;


-- Vormingsberekening voor alle lotfasen (D140, D148).
CREATE OR REPLACE FUNCTION work_request_lot_formation_limits(p_request uuid,p_release uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH context AS (
        SELECT w.id,r.id AS release_id,r.recipe_version_id,formation.procedural_element_id AS occurrence_id,
               w.nominal_batch_count AS request_nominal,n.nominal_batch_count AS recipe_nominal
        FROM work_request w JOIN recipe_release r ON r.id=p_release
        JOIN recipe_lot_formation f ON f.recipe_version_id=r.recipe_version_id
        JOIN recipe_step_binding formation ON formation.id=f.step_binding_id
        LEFT JOIN recipe_lot_rule n ON n.recipe_version_id=r.recipe_version_id
        WHERE w.id=p_request AND w.status='planned' AND w.lot_id IS NULL
          AND isfinite(p_before) AND p_before<=statement_timestamp()
          AND NOT EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(r.recipe_version_id))
          -- Normal path only. D139 requires independently proven compatibility.
          AND w.norm_recipe_release_id=r.id
    ), batches AS MATERIALIZED (
        SELECT e.* FROM context c CROSS JOIN LATERAL work_request_lot_batch_evidence(c.id) e
    ), counts AS (
        SELECT count(*) AS total,count(*) FILTER (WHERE ready) AS ready,
               count(DISTINCT batch_id) AS unique_batches FROM batches
    ), rules AS (
        SELECT s.*,p.data_type,c.recipe_nominal,l.target_value,l.lower_value,l.upper_value
        -- D148: alle lotgrondslagen van de receptversie, niet alleen die van de vormingsfase.
        FROM context c JOIN recipe_parameter p ON p.recipe_version_id=c.recipe_version_id
        JOIN recipe_lot_parameter_scale s ON s.parameter_id=p.id AND s.recipe_version_id=c.recipe_version_id
        JOIN recipe_parameter_limit l ON (l.recipe_version_id,l.parameter_id,l.category)
                                      = (s.recipe_version_id,s.parameter_id,s.category)
    ), mass_values AS (
        SELECT s.id AS rule_id,b.batch_id,a.id AS attempt_id,v.id AS value_id,v.gemeten,v.ontvangen_op
        FROM rules s JOIN recipe_parameter p ON p.id=s.mass_parameter_id
        JOIN recipe_parameter_binding field ON field.recipe_version_id=s.recipe_version_id AND field.parameter_id=p.id
        CROSS JOIN batches b
        JOIN control_recipe_parameter cp ON cp.revision_id=b.revision_id AND cp.recipe_parameter_id=p.id
            AND cp.veld_id=field.veld_id AND cp.measurement_unit_id=s.mass_unit_id
            AND cp.unit=field.veld_eenheid AND cp.veld_processtap_id=field.veld_processtap_id
        CROSS JOIN LATERAL control_recipe_occurrence_progress(b.batch_id,b.revision_id) progress
        JOIN stapregistratie a ON a.id=progress.last_registration_id AND a.batch_id=b.batch_id AND a.lot_id IS NULL
        JOIN control_recipe_execution_link link ON link.stapregistratie_id=a.id AND link.revision_id=b.revision_id
        JOIN control_recipe_execution_step step ON step.execution_link_id=link.id AND step.control_recipe_step_id=progress.snapshot_id
        JOIN waarde_actueel v ON v.stapregistratie_id=a.id AND v.veld_id=field.veld_id
        WHERE s.basis='measured_mass' AND s.aggregation='sum_participating_batches'
          AND b.ready AND b.recipe_version_id=s.recipe_version_id
          AND progress.occurrence_id=p.procedural_element_id AND progress.state='done'
          AND a.afgerond_ontvangen_op<p_before AND v.ontvangen_op<p_before AND v.gemeten>0 AND v.gemeten<'Infinity'::numeric
    ), mass_totals AS (
        SELECT rule_id,sum(gemeten) AS mass,count(*) AS value_count,
               count(DISTINCT attempt_id) AS attempt_count,count(DISTINCT batch_id) AS batch_count,
               jsonb_agg(jsonb_build_object('batch_id',batch_id,'attempt_id',attempt_id,'value_id',value_id,
                   'measured',gemeten,'received_at',ontvangen_op) ORDER BY batch_id) AS sources
        FROM mass_values GROUP BY rule_id
    ), quantities AS (
        SELECT s.*,CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN counts.ready
                    WHEN 'measured_mass' THEN m.mass END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN s.recipe_nominal
                    WHEN 'measured_mass' THEN s.reference_mass END AS reference,
               CASE WHEN s.basis='measured_mass' AND
                    (m.value_count IS DISTINCT FROM counts.ready OR m.attempt_count IS DISTINCT FROM counts.ready
                     OR m.batch_count IS DISTINCT FROM counts.ready) THEN 'missing_or_duplicate_mass_evidence' END AS blocker,
               coalesce(m.sources,'[]'::jsonb) AS sources
        FROM rules s CROSS JOIN counts LEFT JOIN mass_totals m ON m.rule_id=s.id
    ), limits AS (
        SELECT q.*,CASE WHEN q.blocker IS NULL THEN control_recipe_scale(target_value,k.scaling,actual,reference) END AS scaled_target,
               CASE WHEN q.blocker IS NULL THEN control_recipe_scale(lower_value,k.scaling,actual,reference) END AS scaled_lower,
               CASE WHEN q.blocker IS NULL THEN control_recipe_scale(upper_value,k.scaling,actual,reference) END AS scaled_upper
        FROM quantities q CROSS JOIN counts
        CROSS JOIN LATERAL (VALUES (CASE WHEN q.basis='fixed' THEN 'fixed' ELSE 'linear' END)) k(scaling)
        WHERE counts.total=counts.ready AND counts.total=counts.unique_batches AND counts.total>0
    ), blockers AS (
        SELECT 'unproven_formation_contract' AS code WHERE NOT EXISTS (SELECT 1 FROM context)
        UNION ALL
        SELECT 'unproven_batch_membership' FROM counts WHERE total=0 OR total<>ready OR total<>unique_batches
        UNION ALL
        SELECT 'nominal_batch_count_differs' FROM context WHERE request_nominal IS DISTINCT FROM recipe_nominal
            AND EXISTS (SELECT 1 FROM rules WHERE basis='batch_count')
        UNION ALL
        SELECT DISTINCT blocker FROM limits WHERE blocker IS NOT NULL
        UNION ALL
        SELECT 'scaled_integer_limit_is_fractional' FROM limits WHERE data_type='integer'
            AND (scaled_target<>trunc(scaled_target) OR scaled_lower<>trunc(scaled_lower) OR scaled_upper<>trunc(scaled_upper))
    )
    SELECT jsonb_build_object(
        'formation_authorized',false,'release_id',p_release,'cutoff',p_before,
        'blockers',coalesce((SELECT jsonb_agg(DISTINCT code ORDER BY code) FROM blockers),'[]'::jsonb),
        'limits',CASE WHEN EXISTS (SELECT 1 FROM blockers) THEN NULL ELSE
            coalesce((SELECT jsonb_agg(jsonb_build_object('rule_id',id,'basis',basis,'actual',actual,
                'reference',reference,'unit_id',mass_unit_id,'sources',sources,'category',category,
                'target',scaled_target,'lower',scaled_lower,'upper',scaled_upper,
                'rounding',CASE WHEN basis='fixed' THEN 'unchanged' ELSE 'half_away_from_zero_6' END)
                ORDER BY parameter_id,category) FROM limits),'[]'::jsonb) END)
$$;
COMMENT ON FUNCTION work_request_lot_formation_limits(uuid,uuid,timestamptz) IS
'Read-only D140 calculation of the applied limits of all lot phases for a request using its original release. Requires exact ready batch evidence and current completed measurement attempts before the cutoff. Does not authorize formation.';
REVOKE ALL ON FUNCTION work_request_lot_formation_limits(uuid,uuid,timestamptz) FROM PUBLIC;


-- De kandidaat bevriest de berekende grenzen van alle lotgrondslagen (D148).
CREATE OR REPLACE FUNCTION work_request_lot_contract_candidate_locked(p_request uuid,p_transition_evidence uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE preview jsonb; procedure_check jsonb; selected_release uuid; selected_version uuid;
    selected_round uuid; formation jsonb; formation_occurrence uuid; structure jsonb;
    requirements jsonb; parameters jsonb; materials jsonb; scale_rules jsonb; parameter_identities jsonb;
    formation_rule_count integer; scale_result jsonb; formation_limits jsonb;
    source_evidence jsonb; candidate jsonb; blockers text[]:='{}';
BEGIN
    preview:=work_request_lot_contract_check_locked(p_request,p_transition_evidence,p_before);
    procedure_check:=preview->'procedure';
    IF procedure_check->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',coalesce(procedure_check->'blockers',jsonb_build_array('unproven_procedure')));
    END IF;
    IF p_before IS NULL OR NOT isfinite(p_before) OR p_before>statement_timestamp() THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('invalid_measurement_cutoff'));
    END IF;
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    SELECT r.recipe_version_id,r.round_id INTO selected_version,selected_round
        FROM recipe_release r JOIN recipe_review_round q ON (q.id,q.recipe_version_id)=(r.round_id,r.recipe_version_id)
        WHERE r.id=selected_release;
    IF selected_version IS NULL OR EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(selected_version)) THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('unproven_formation_contract'));
    END IF;
    SELECT to_jsonb(f)||jsonb_build_object('occurrence_id',b.procedural_element_id,
               'step_id',b.processtap_id,'step_code',b.processtap_code),b.procedural_element_id
      INTO formation,formation_occurrence
      FROM recipe_lot_formation f JOIN recipe_step_binding b
        ON (b.recipe_version_id,b.id)=(f.recipe_version_id,f.step_binding_id)
      WHERE f.recipe_version_id=selected_version AND b.execution_level='lot';
    structure:=lot_procedure_structure(selected_release,NULL);
    IF formation IS NULL OR structure->'blockers' IS DISTINCT FROM '[]'::jsonb
       OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(structure->'lot_steps') AS s(item)
                      WHERE s.item->>'occurrence_id'=formation_occurrence::text
                        AND s.item->>'source_step_id'=formation->>'step_binding_id') THEN
        RETURN jsonb_build_object('status','blocked','formation_authorized',false,'candidate',NULL,
            'blockers',jsonb_build_array('unproven_formation_identity'));
    END IF;
    source_evidence:=work_request_lot_transition_sources(p_request);
    requirements:=lot_procedure_requirements(selected_release,NULL);
    parameters:=lot_procedure_parameters(selected_release,NULL);
    materials:=lot_procedure_materials(selected_release,NULL);
    parameter_identities:=lot_procedure_parameter_identities(selected_release);
    IF parameter_identities IS NULL THEN
        blockers:=array_append(blockers,'unproven_lot_parameter_identities');
    END IF;
    IF requirements->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_requirements');
    END IF;
    IF parameters->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_parameters');
    END IF;
    IF materials->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_lot_material_requirements');
    END IF;
    SELECT coalesce(jsonb_agg(to_jsonb(s)||jsonb_build_object('occurrence_id',p.procedural_element_id)
        ORDER BY s.parameter_id,s.category),'[]'::jsonb),
        count(*)
      INTO scale_rules,formation_rule_count
      FROM recipe_lot_parameter_scale s JOIN recipe_parameter p
        ON (p.recipe_version_id,p.id)=(s.recipe_version_id,s.parameter_id)
      WHERE s.recipe_version_id=selected_version;
    scale_result:=preview->'scale';
    IF scale_result->'blockers'='[]'::jsonb AND jsonb_typeof(scale_result->'limits')='array'
       AND (CASE WHEN jsonb_typeof(scale_result->'limits')='array'
                 THEN jsonb_array_length(scale_result->'limits')=formation_rule_count ELSE false END) THEN
        formation_limits:=scale_result->'limits';
    ELSIF p_transition_evidence IS NOT NULL AND formation_rule_count=0 THEN
        -- An explicit successor with no formation limits needs no formation-time scaling.
        -- Never treat an unresolved scale rule as an empty result.
        formation_limits:='[]'::jsonb;
    ELSE
        blockers:=array_append(blockers,'unproven_formation_limits');
    END IF;
    candidate:=jsonb_build_object('request_id',p_request,'measurement_cutoff',p_before,
        'original_release_id',source_evidence->'original_release_id','selected_release_id',selected_release,
        'recipe_version_id',selected_version,'review_round_id',selected_round,
        'transition_evidence_id',p_transition_evidence,'source_evidence',source_evidence,
        'formation',formation,'lot_applications',structure->'lot_steps',
        'requirements',requirements,'parameters',parameters,'materials',materials,
        'parameter_identities',parameter_identities,
        'scale_rules',scale_rules,'formation_limits',formation_limits,
        'procedure_evidence',procedure_check,'scale_evidence',scale_result);
    RETURN jsonb_build_object('status',CASE WHEN cardinality(blockers)=0 THEN 'projected' ELSE 'blocked' END,
        'formation_authorized',false,'candidate',candidate,'blockers',to_jsonb(blockers));
END $$;
REVOKE ALL ON FUNCTION work_request_lot_contract_candidate_locked(uuid,uuid,timestamptz) FROM PUBLIC;


-- Toegepaste lotgrenzen van één registratie: de bij vorming bevroren grenzen van deze lotfase.
-- Een contract van vóór 0247 bevat alleen de vormingsfase; latere fasen rekenen dan vast of per aantal.
CREATE OR REPLACE FUNCTION lot_contract_registration_limits(p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE evidence jsonb; target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    contract jsonb; result jsonb; expected integer;
BEGIN
    evidence:=lot_contract_registration_parameters(p_registration);
    IF evidence IS NULL THEN RETURN NULL; END IF;
    SELECT * INTO target FROM lot_contract_application WHERE id=(evidence->>'application_id')::uuid;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id;
    contract:=snapshot.evidence->'candidate';
    SELECT count(*) INTO expected FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item);
    SELECT coalesce(jsonb_agg(jsonb_build_object(
            'recipe_parameter_id',p.item->'recipe_parameter_id',
            'recipe_parameter_limit_id',l.item->'recipe_parameter_limit_id',
            'field_id',p.item->'field_id','rule_id',r.item->'id','category',l.item->'category',
            'basis',f.item->'basis','actual',f.item->'actual','reference',f.item->'reference',
            'target',f.item->'target','lower',f.item->'lower','upper',f.item->'upper',
            'rounding',f.item->'rounding')),'[]'::jsonb)
      INTO result
      FROM jsonb_array_elements(evidence->'parameters') p(item)
      CROSS JOIN LATERAL jsonb_array_elements(p.item->'limit_identities') l(item)
      JOIN jsonb_array_elements(contract->'scale_rules') r(item)
        ON r.item->'parameter_id'=p.item->'recipe_parameter_id' AND r.item->'category'=l.item->'category'
      JOIN jsonb_array_elements(contract->'formation_limits') f(item) ON f.item->'rule_id'=r.item->'id';
    IF jsonb_array_length(result)=expected THEN RETURN result; END IF;
    IF target.recipe_binding_id IS DISTINCT FROM snapshot.formation_binding_id THEN
        RETURN lot_contract_registration_count_limits(p_registration)->'limits';
    END IF;
    RETURN NULL;
END $$;
COMMENT ON FUNCTION lot_contract_registration_limits(uuid) IS
'D148: applied lot limits of one exact lot registration, frozen at formation (fixed, batch count or measured batch mass). NULL is unproven.';
REVOKE ALL ON FUNCTION lot_contract_registration_limits(uuid) FROM PUBLIC;


-- Massaschaling op de batchmassa geldt in alle lotfasen (D148).
-- Bij vorming: parameters en schaalregels zijn nu uitvoerbaar. Instructies, middelen, personeel,
-- afhankelijkheden en materialen in lotfasen nog niet; massaschaling alleen in de vormingsfase.
CREATE OR REPLACE FUNCTION lot_contract_formation_execution_check(p_contract jsonb) RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE formation_step uuid:=(p_contract->'formation'->>'step_id')::uuid;
BEGIN
    IF formation_step IS NULL OR jsonb_typeof(p_contract->'lot_applications') IS DISTINCT FROM 'array'
       OR jsonb_array_length(p_contract->'lot_applications')=0
       OR p_contract->'lot_applications'->0->>'source_step_id' IS DISTINCT FROM p_contract->'formation'->>'step_binding_id'
       OR p_contract->'lot_applications'->0->>'step_id' IS DISTINCT FROM formation_step::text THEN
        RAISE EXCEPTION 'Exacte vormingstoepassing vereist' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'requirements'->'requirements'->'applications') a(item)
               WHERE a.item->'instructions' IS DISTINCT FROM '[]'::jsonb
                  OR a.item->'personnel' IS DISTINCT FROM '[]'::jsonb
                  OR a.item->'equipment_requirements' IS DISTINCT FROM '[]'::jsonb)
       OR p_contract->'requirements'->'requirements'->'dependencies' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Instructies, middelen of personeel in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'materials'->'materials'->'applications') a(item)
               WHERE a.item->'materials' IS DISTINCT FROM '[]'::jsonb) THEN
        RAISE EXCEPTION 'Materialen in lotfasen worden nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_contract->'scale_rules') r(item)
               WHERE r.item->>'basis'='measured_mass'
                 AND r.item->>'aggregation' IS DISTINCT FROM 'sum_participating_batches') THEN
        RAISE EXCEPTION 'Massaschaling op een lotmeting wordt nog niet ondersteund' USING ERRCODE='55000';
    END IF;
END $$;
REVOKE ALL ON FUNCTION lot_contract_formation_execution_check(jsonb) FROM PUBLIC;


-- Vrijgaveblokkade voor een nog niet ondersteunde massagrondslag (D148).
CREATE OR REPLACE FUNCTION recipe_lot_contract_blockers(p_version uuid)
RETURNS TABLE(code text,record_id uuid,detail text)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE tree AS (
        SELECT id,required,ARRAY[position] AS positions FROM recipe_procedural_element
        WHERE recipe_version_id=p_version AND parent_id IS NULL
        UNION ALL
        SELECT e.id,t.required AND e.required,t.positions||e.position
        FROM recipe_procedural_element e JOIN tree t ON t.id=e.parent_id
        WHERE e.recipe_version_id=p_version
    ), phases AS (
        SELECT b.id AS binding_id,b.procedural_element_id,b.processtap_id,b.execution_level,t.required,t.positions
        FROM recipe_step_binding b JOIN tree t ON t.id=b.procedural_element_id
        WHERE b.recipe_version_id=p_version
    ), first_lot AS (
        SELECT * FROM phases WHERE execution_level='lot' ORDER BY positions LIMIT 1
    ), formation AS (
        SELECT * FROM recipe_lot_formation WHERE recipe_version_id=p_version
    ), scales AS (
        SELECT * FROM recipe_lot_parameter_scale WHERE recipe_version_id=p_version
    )
    SELECT 'lot_formation_invalid',p_version,'Wijs de eerste verplichte lottoepassing aan voor lotvorming'
    WHERE NOT EXISTS (SELECT 1 FROM formation f JOIN first_lot l ON l.binding_id=f.step_binding_id WHERE l.required)
    UNION ALL
    SELECT 'lot_parameter_scale_missing',l.id,'Een lotgrens vereist een expliciete schaalgrondslag'
    FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
    JOIN phases ph ON ph.procedural_element_id=p.procedural_element_id AND ph.execution_level='lot'
    WHERE l.recipe_version_id=p_version AND NOT EXISTS (
        SELECT 1 FROM scales s WHERE s.parameter_id=l.parameter_id AND s.category=l.category)
    UNION ALL
    SELECT 'lot_parameter_scale_unsupported',s.id,'Massaschaling op een meting tijdens het lot wordt nog niet ondersteund; kies de massa van de deelnemende batches'
    FROM scales s WHERE s.basis='measured_mass' AND s.aggregation IS DISTINCT FROM 'sum_participating_batches'
    UNION ALL
    SELECT 'lot_parameter_scale_invalid',s.id,'Lotgrondslag, norm of meetbron is ongeldig'
    FROM scales s JOIN recipe_parameter p ON p.id=s.parameter_id
    LEFT JOIN phases target ON target.procedural_element_id=p.procedural_element_id
    LEFT JOIN recipe_parameter source ON source.id=s.mass_parameter_id
    LEFT JOIN phases source_phase ON source_phase.procedural_element_id=source.procedural_element_id
    LEFT JOIN recipe_parameter_binding field ON field.recipe_version_id=p_version AND field.parameter_id=source.id
    LEFT JOIN measurement_unit unit ON unit.id=s.mass_unit_id
    LEFT JOIN quantity_kind kind ON kind.id=unit.quantity_kind_id
    LEFT JOIN quantity_dimension dim ON dim.id=kind.dimension_id
    WHERE target.execution_level IS DISTINCT FROM 'lot'
       OR (s.basis='batch_count' AND NOT EXISTS (SELECT 1 FROM recipe_lot_rule WHERE recipe_version_id=p_version))
       OR (s.basis='measured_mass' AND (
            source_phase.positions IS NULL OR source_phase.positions>=target.positions
            OR source_phase.required IS DISTINCT FROM true OR source.required IS DISTINCT FROM true
            OR source.measurement_unit_id IS DISTINCT FROM s.mass_unit_id
            OR source.unit IS DISTINCT FROM unit.symbol OR field.veld_eenheid IS DISTINCT FROM unit.symbol
            OR field.veld_processtap_id IS DISTINCT FROM source_phase.processtap_id
            OR kind.value_semantics IS DISTINCT FROM 'ratio'
            OR ROW(dim.length_exp,dim.mass_exp,dim.time_exp,dim.current_exp,dim.temperature_exp,dim.amount_exp,dim.luminous_exp)
                IS DISTINCT FROM ROW(0,1,0,0,0,0,0)
            OR source_phase.execution_level IS DISTINCT FROM
                CASE s.aggregation WHEN 'sum_participating_batches' THEN 'batch' ELSE 'lot' END
       ))
$$;
REVOKE ALL ON FUNCTION recipe_lot_contract_blockers(uuid) FROM PUBLIC;

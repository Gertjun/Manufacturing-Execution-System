-- D140: compute pre-formation limits from request membership and exact completed batch measurements.
SET search_path=fabriek,public;

CREATE FUNCTION work_request_lot_formation_limits(p_request uuid,p_release uuid,p_before timestamptz)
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
        FROM context c JOIN recipe_parameter p ON p.recipe_version_id=c.recipe_version_id
                                             AND p.procedural_element_id=c.occurrence_id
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
'Read-only D140 calculation for a request using its original release. Requires exact ready batch evidence and current completed measurement attempts before the cutoff. Does not authorize formation.';
REVOKE ALL ON FUNCTION work_request_lot_formation_limits(uuid,uuid,timestamptz) FROM PUBLIC;

CREATE FUNCTION work_request_lot_contract_preview(p_request uuid,p_transition_evidence uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE procedure_check jsonb; transition_check jsonb; scale_check jsonb; original_release uuid; selected_release uuid;
    batch_projection jsonb;
BEGIN
    procedure_check:=work_request_lot_procedure_check(p_request,p_transition_evidence);
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    IF p_transition_evidence IS NULL THEN
        scale_check:=work_request_lot_formation_limits(p_request,selected_release,p_before);
    ELSIF procedure_check->>'transition_status'='current_candidate' THEN
        SELECT norm_recipe_release_id INTO original_release FROM work_request WHERE id=p_request;
        transition_check:=lot_transition_batch_release_check(original_release,selected_release);
        SELECT coalesce(jsonb_agg(jsonb_build_object('batch_id',e.batch_id,'revision_id',e.revision_id,
                   'release_comparison',lot_transition_batch_release_check(e.recipe_release_id,selected_release),
                   'batch_snapshot_matches',lot_transition_control_recipe_structure_check(e.recipe_release_id,e.revision_id))
                   ORDER BY e.sequence_no,e.job_code),'[]'::jsonb) INTO batch_projection
        FROM work_request_lot_batch_evidence(p_request) e WHERE e.ready;
    END IF;
    RETURN jsonb_build_object('formation_authorized',false,'procedure',procedure_check,
                              'transition_batch_release',transition_check,'transition_batches',batch_projection,'scale',scale_check);
END $$;

REVOKE ALL ON FUNCTION work_request_lot_contract_preview(uuid,uuid,timestamptz) FROM PUBLIC;

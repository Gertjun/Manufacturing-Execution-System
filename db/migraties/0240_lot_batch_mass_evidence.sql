-- D140: exact pre-formation batch mass evidence for an explicitly selected lot rule.
-- Internal preview for original release only; no persisted evidence or execution grant.
SET search_path=fabriek,public;

CREATE FUNCTION work_request_lot_batch_mass_evidence(p_request uuid,p_release uuid,p_rule uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH context AS (
        SELECT w.id AS request_id,r.id AS release_id,r.recipe_version_id,
               s.id AS rule_id,s.parameter_id AS target_parameter_id,s.category,
               target.procedural_element_id AS target_occurrence_id,
               src.id AS source_parameter_id,src.procedural_element_id AS source_occurrence_id,
               field.id AS source_binding_id,field.veld_id,field.veld_processtap_id,
               field.veld_eenheid,src.data_type,s.mass_unit_id,s.reference_mass
        FROM work_request w
        JOIN recipe_release r ON r.id=p_release AND r.id=w.norm_recipe_release_id
        JOIN recipe_lot_parameter_scale s ON s.id=p_rule AND s.recipe_version_id=r.recipe_version_id
        JOIN recipe_parameter target ON target.id=s.parameter_id AND target.recipe_version_id=r.recipe_version_id
        JOIN recipe_parameter src ON src.id=s.mass_parameter_id AND src.recipe_version_id=r.recipe_version_id
        JOIN recipe_parameter_binding field ON field.recipe_version_id=r.recipe_version_id AND field.parameter_id=src.id
        WHERE w.id=p_request AND w.status='planned' AND w.lot_id IS NULL
          AND isfinite(p_before) AND p_before<=statement_timestamp()
          AND s.basis='measured_mass' AND s.aggregation='sum_participating_batches'
          AND src.data_type IN ('decimal','integer')
          AND NOT EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(r.recipe_version_id))
    ), batches AS MATERIALIZED (
        SELECT e.* FROM context c CROSS JOIN LATERAL work_request_lot_batch_evidence(c.request_id) e
    ), counts AS (
        SELECT count(*) AS total,count(*) FILTER (WHERE ready) AS ready,
               count(DISTINCT batch_id) AS unique_batches FROM batches
    ), measurements AS (
        SELECT b.batch_id,b.revision_id,b.recipe_release_id,cp.id AS parameter_snapshot_id,
               a.id AS registration_id,v.id AS value_id,v.gemeten,v.ontvangen_op,a.afgerond_ontvangen_op
        FROM context c CROSS JOIN batches b
        JOIN control_recipe_parameter cp ON cp.revision_id=b.revision_id
          AND cp.recipe_parameter_id=c.source_parameter_id AND cp.veld_id=c.veld_id
          AND cp.measurement_unit_id=c.mass_unit_id AND cp.unit=c.veld_eenheid
          AND cp.veld_processtap_id=c.veld_processtap_id AND cp.data_type=c.data_type AND cp.required
        CROSS JOIN LATERAL control_recipe_occurrence_progress(b.batch_id,b.revision_id) progress
        JOIN stapregistratie a ON a.id=progress.last_registration_id AND a.batch_id=b.batch_id AND a.lot_id IS NULL
        JOIN control_recipe_execution_link link ON link.stapregistratie_id=a.id AND link.revision_id=b.revision_id
        JOIN control_recipe_execution_step step ON step.execution_link_id=link.id AND step.control_recipe_step_id=progress.snapshot_id
        JOIN waarde_actueel v ON v.stapregistratie_id=a.id AND v.veld_id=c.veld_id
        WHERE b.ready AND b.recipe_version_id=c.recipe_version_id AND b.recipe_release_id=c.release_id
          AND progress.occurrence_id=c.source_occurrence_id AND progress.state='done'
          AND a.afgerond_ontvangen_op<p_before AND v.ontvangen_op<p_before
          AND v.gemeten>0 AND v.gemeten<'Infinity'::numeric
    ), totals AS (
        SELECT count(*) AS value_count,count(DISTINCT batch_id) AS batch_count,
               count(DISTINCT registration_id) AS registration_count,
               count(DISTINCT value_id) AS unique_values,sum(gemeten) AS mass,
               jsonb_agg(jsonb_build_object('batch_id',batch_id,'revision_id',revision_id,
                   'recipe_release_id',recipe_release_id,'parameter_snapshot_id',parameter_snapshot_id,
                   'registration_id',registration_id,'value_id',value_id,'measured',gemeten,
                   'received_at',ontvangen_op,'completed_received_at',afgerond_ontvangen_op)
                   ORDER BY batch_id) AS sources
        FROM measurements
    )
    SELECT jsonb_build_object('formation_authorized',false,'request_id',c.request_id,'release_id',c.release_id,
               'recipe_version_id',c.recipe_version_id,'rule_id',c.rule_id,'target_parameter_id',c.target_parameter_id,
               'target_occurrence_id',c.target_occurrence_id,'category',c.category,
               'source_parameter_id',c.source_parameter_id,'source_occurrence_id',c.source_occurrence_id,
               'source_binding_id',c.source_binding_id,'field_id',c.veld_id,
               'unit_id',c.mass_unit_id,'reference_mass',c.reference_mass,'measurement_cutoff',p_before,
               'aggregation','sum_participating_batches','mass',t.mass,'sources',t.sources)
    FROM context c CROSS JOIN counts n CROSS JOIN totals t
    WHERE n.total>0 AND n.total=n.ready AND n.total=n.unique_batches
      AND t.value_count=n.total AND t.batch_count=n.total AND t.registration_count=n.total AND t.unique_values=n.total
      AND t.mass>0 AND t.mass<'Infinity'::numeric
$$;

COMMENT ON FUNCTION work_request_lot_batch_mass_evidence(uuid,uuid,uuid,timestamptz) IS
'Internal D140 pre-formation preview for an exact original-release batch mass rule, including later lot applications. Unique current completed attempt/value per participant before cutoff. No successor mapping, lot-attempt source, persistence or authorization.';
REVOKE ALL ON FUNCTION work_request_lot_batch_mass_evidence(uuid,uuid,uuid,timestamptz) FROM PUBLIC;
DO $$ DECLARE login text;
BEGIN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
            EXECUTE format('REVOKE ALL ON FUNCTION work_request_lot_batch_mass_evidence(uuid,uuid,uuid,timestamptz) FROM %I',login);
        END IF;
    END LOOP;
END $$;

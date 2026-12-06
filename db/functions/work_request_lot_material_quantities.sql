-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Vormingsberekening van de materiaalhoeveelheden in lotfasen (zelfde grondslagen als de lotgrenzen).
CREATE OR REPLACE FUNCTION work_request_lot_material_quantities(p_request uuid,p_release uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH context AS (
        SELECT w.id,r.id AS release_id,r.recipe_version_id,n.nominal_batch_count AS recipe_nominal
        FROM work_request w JOIN recipe_release r ON r.id=p_release
        LEFT JOIN recipe_lot_rule n ON n.recipe_version_id=r.recipe_version_id
        WHERE w.id=p_request AND w.status='planned' AND w.lot_id IS NULL
          AND isfinite(p_before) AND p_before<=statement_timestamp() AND w.norm_recipe_release_id=r.id
    ), batches AS MATERIALIZED (
        SELECT e.* FROM context c CROSS JOIN LATERAL work_request_lot_batch_evidence(c.id) e
    ), counts AS (
        SELECT count(*) AS total,count(*) FILTER (WHERE ready) AS ready FROM batches
    ), rules AS (
        SELECT s.*,m.code,m.quantity,m.unit,m.measurement_unit_id,c.recipe_nominal
        FROM context c JOIN recipe_lot_material_scale s ON s.recipe_version_id=c.recipe_version_id
        JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
    ), mass_values AS (
        SELECT s.id AS rule_id,b.batch_id,a.id AS attempt_id,v.id AS value_id,v.gemeten
        FROM rules s JOIN recipe_parameter p ON p.id=s.mass_parameter_id
        JOIN recipe_parameter_binding field ON field.recipe_version_id=s.recipe_version_id AND field.parameter_id=p.id
        CROSS JOIN batches b
        JOIN control_recipe_parameter cp ON cp.revision_id=b.revision_id AND cp.recipe_parameter_id=p.id
            AND cp.veld_id=field.veld_id AND cp.measurement_unit_id=s.mass_unit_id
        CROSS JOIN LATERAL control_recipe_occurrence_progress(b.batch_id,b.revision_id) progress
        JOIN stapregistratie a ON a.id=progress.last_registration_id AND a.batch_id=b.batch_id AND a.lot_id IS NULL
        JOIN waarde_actueel v ON v.stapregistratie_id=a.id AND v.veld_id=field.veld_id
        WHERE s.basis='measured_mass' AND s.aggregation='sum_participating_batches'
          AND b.ready AND progress.occurrence_id=p.procedural_element_id AND progress.state='done'
          AND a.afgerond_ontvangen_op<p_before AND v.ontvangen_op<p_before AND v.gemeten>0 AND v.gemeten<'Infinity'::numeric
    ), mass_totals AS (
        SELECT rule_id,sum(gemeten) AS mass,count(*) AS value_count,count(DISTINCT batch_id) AS batch_count
        FROM mass_values GROUP BY rule_id
    ), quantities AS (
        SELECT s.*,CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN counts.ready WHEN 'measured_mass' THEN m.mass END AS actual,
               CASE s.basis WHEN 'fixed' THEN 1 WHEN 'batch_count' THEN s.recipe_nominal WHEN 'measured_mass' THEN s.reference_mass END AS reference,
               CASE WHEN s.basis='measured_mass' AND s.aggregation<>'sum_participating_batches' THEN NULL
                    WHEN s.basis='measured_mass' AND (m.value_count IS DISTINCT FROM counts.ready OR m.batch_count IS DISTINCT FROM counts.ready)
                    THEN 'missing_or_duplicate_mass_evidence' END AS blocker
        FROM rules s CROSS JOIN counts LEFT JOIN mass_totals m ON m.rule_id=s.id
    ), blockers AS (
        SELECT 'unproven_material_context' AS code WHERE NOT EXISTS (SELECT 1 FROM context)
        UNION ALL SELECT 'unproven_batch_membership' FROM counts WHERE total=0 OR total<>ready
        UNION ALL SELECT DISTINCT blocker FROM quantities WHERE blocker IS NOT NULL
        UNION ALL SELECT 'missing_nominal_batch_count' FROM quantities WHERE basis='batch_count' AND reference IS NULL
    )
    SELECT jsonb_build_object('formation_authorized',false,
        'blockers',coalesce((SELECT jsonb_agg(DISTINCT code ORDER BY code) FROM blockers),'[]'::jsonb),
        'quantities',CASE WHEN EXISTS (SELECT 1 FROM blockers) THEN NULL ELSE
            coalesce((SELECT jsonb_agg(jsonb_build_object('material_requirement_id',material_requirement_id,'code',code,
                'basis',basis,'aggregation',aggregation,'deferred',basis='measured_mass' AND aggregation='single_lot_attempt','source_quantity',quantity,'unit',unit,'actual',actual,'reference',reference,
                -- Massa uit een lotmeting volgt bij de start van de latere stap (0253).
                'quantity',CASE WHEN basis='measured_mass' AND aggregation<>'sum_participating_batches' THEN NULL
                    ELSE control_recipe_scale(quantity,CASE WHEN basis='fixed' THEN 'fixed' ELSE 'linear' END,actual,reference) END)
                ORDER BY code) FROM quantities),'[]'::jsonb) END)
$$;

COMMENT ON FUNCTION work_request_lot_material_quantities(uuid,uuid,timestamptz) IS
'D151: read-only formation calculation of the material quantities of all lot phases. Does not authorize formation.';
REVOKE ALL ON FUNCTION work_request_lot_material_quantities(uuid,uuid,timestamptz) FROM PUBLIC;

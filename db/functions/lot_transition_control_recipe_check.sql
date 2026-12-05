-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_transition_control_recipe_check(p_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH source AS (
        SELECT current.id AS revision_id, baseline.id AS baseline_id, baseline.recipe_version_id,
               cr.batch_id, cr.id AS control_recipe_id
        FROM control_recipe_revision current
        JOIN control_recipe cr ON cr.id=current.control_recipe_id
        CROSS JOIN LATERAL (
            SELECT r.* FROM control_recipe_revision r
            WHERE r.control_recipe_id=cr.id AND r.baseline='release' AND r.revision<=current.revision
            ORDER BY r.revision DESC LIMIT 1
        ) baseline
        JOIN job_dispatch d ON d.id=baseline.job_dispatch_id AND d.job_order_id=cr.job_order_id
                           AND d.batch_id=cr.batch_id AND d.recipe_release_id=baseline.recipe_release_id
                           AND d.planned_quantity=baseline.planned_quantity AND d.measurement_unit_id=baseline.measurement_unit_id
        JOIN recipe_formula f ON f.recipe_version_id=baseline.recipe_version_id
                             AND f.reference_quantity=baseline.reference_quantity AND f.reference_unit_id=baseline.reference_unit_id
        WHERE current.id=p_revision AND current.recipe_release_id=p_release
          AND baseline.recipe_release_id=p_release AND baseline.recipe_version_id=current.recipe_version_id
          AND lot_transition_control_recipe_structure_check(p_release,current.id)
          AND lot_transition_control_recipe_structure_check(p_release,baseline.id)
    ), expected(kind, identity, parent) AS (
        SELECT 'parameter',p.id,NULL::uuid FROM source s JOIN recipe_parameter p USING (recipe_version_id)
        UNION ALL
        SELECT 'limit',l.id,l.parameter_id FROM source s JOIN recipe_parameter_limit l USING (recipe_version_id)
        UNION ALL
        SELECT 'material',m.id,NULL FROM source s JOIN recipe_material_requirement m USING (recipe_version_id)
        UNION ALL
        SELECT 'personnel',q.id,NULL FROM source s JOIN recipe_personnel_requirement q USING (recipe_version_id)
        UNION ALL
        SELECT 'execution_option',o.id,NULL FROM source s JOIN recipe_execution_option o USING (recipe_version_id)
    ), captured(kind, identity, parent) AS (
        SELECT 'parameter',p.recipe_parameter_id,NULL::uuid
        FROM source s JOIN control_recipe_parameter p ON p.revision_id=s.baseline_id
        UNION ALL
        SELECT 'limit',l.recipe_parameter_limit_id,p.recipe_parameter_id
        FROM source s JOIN control_recipe_parameter p ON p.revision_id=s.baseline_id
        JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id
        UNION ALL
        SELECT 'material',m.recipe_material_requirement_id,NULL
        FROM source s JOIN control_recipe_material m ON m.revision_id=s.baseline_id
        UNION ALL
        SELECT 'personnel',q.recipe_personnel_requirement_id,NULL
        FROM source s JOIN control_recipe_personnel_requirement q ON q.revision_id=s.baseline_id
        UNION ALL
        SELECT 'execution_option',o.recipe_execution_option_id,NULL
        FROM source s JOIN control_recipe_execution_option o ON o.revision_id=s.baseline_id
    ), expected_calculations AS (
        SELECT b.rule_id,CASE WHEN b.parameter_limit_id IS NOT NULL THEN 'parameter_limit' ELSE 'material_requirement' END AS target_kind,
               coalesce(p.code,m.code) AS target_code
        FROM source s JOIN recipe_scaling_binding b USING (recipe_version_id)
        LEFT JOIN recipe_parameter_limit l ON l.id=b.parameter_limit_id
        LEFT JOIN recipe_parameter p ON p.id=l.parameter_id
        LEFT JOIN recipe_material_requirement m ON m.id=b.material_requirement_id
    ), captured_calculations AS (
        SELECT c.rule_id,c.target_kind,c.target_code
        FROM source s JOIN control_recipe_calculation c ON c.revision_id=s.baseline_id
    ), expected_instructions AS (
        SELECT coalesce(jsonb_agg(jsonb_build_object('code',i.code,'element_code',e.code,'position',i.position,
            'text',i.instruction_text,'confirmation_required',i.confirmation_required,'adjustable',a.instruction_id IS NOT NULL)
            ORDER BY e.code,i.position),'[]'::jsonb) AS instructions
        FROM source s JOIN recipe_instruction i USING (recipe_version_id)
        JOIN recipe_procedural_element e ON e.id=i.procedural_element_id
        LEFT JOIN recipe_instruction_adjustment a ON a.recipe_version_id=s.recipe_version_id AND a.instruction_id=i.id
    ), execution_snapshots AS (
        SELECT DISTINCT l.revision_id,x.id IS NOT NULL AS exact_step
        FROM source s JOIN stapregistratie a ON a.batch_id=s.batch_id
        LEFT JOIN control_recipe_execution_link l ON l.stapregistratie_id=a.id
        LEFT JOIN control_recipe_execution_step e ON e.execution_link_id=l.id
        LEFT JOIN control_recipe_step x ON x.id=e.control_recipe_step_id AND x.revision_id=l.revision_id
                                        AND x.processtap_id=a.processtap_id AND x.execution_level='batch'
    ), result AS (
        SELECT CASE
            WHEN NOT EXISTS (SELECT 1 FROM source) THEN 'unproven_batch_snapshot'
            WHEN EXISTS ((TABLE expected EXCEPT ALL TABLE captured) UNION ALL (TABLE captured EXCEPT ALL TABLE expected))
              OR EXISTS ((TABLE expected_calculations EXCEPT ALL TABLE captured_calculations)
                         UNION ALL (TABLE captured_calculations EXCEPT ALL TABLE expected_calculations))
              OR EXISTS (SELECT 1 FROM source s JOIN control_recipe_revision r ON r.id=s.baseline_id
                         CROSS JOIN expected_instructions e WHERE r.instructions IS DISTINCT FROM e.instructions)
                THEN 'incomplete_dispatch_snapshot'
            WHEN EXISTS (SELECT 1 FROM source s WHERE lot_transition_control_recipe_content(s.revision_id)
                       IS DISTINCT FROM lot_transition_control_recipe_content(s.baseline_id))
                THEN 'batch_snapshot_content_differs'
            WHEN EXISTS (SELECT 1 FROM execution_snapshots x WHERE NOT x.exact_step)
                THEN 'unproven_executed_batch_snapshot'
            WHEN EXISTS (
                SELECT 1 FROM source s CROSS JOIN execution_snapshots x
                LEFT JOIN control_recipe_revision r ON r.id=x.revision_id
                WHERE r.control_recipe_id IS DISTINCT FROM s.control_recipe_id
                   OR lot_transition_control_recipe_content(x.revision_id)
                       IS DISTINCT FROM lot_transition_control_recipe_content(s.baseline_id)
            ) THEN 'executed_batch_snapshot_content_differs'
            ELSE 'batch_snapshot_content_matches'
        END AS status
    )
    SELECT jsonb_build_object('status',result.status,'dispatch_baseline_id',(SELECT baseline_id FROM source)) FROM result
$$;

COMMENT ON FUNCTION lot_transition_control_recipe_check(uuid,uuid) IS
'Check frozen CR semantics against the exact earlier dispatch baseline. Combine with the D141 release comparison. Planned resource assignments are not recipe requirements.';

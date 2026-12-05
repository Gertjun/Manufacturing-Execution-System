-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_transition_control_recipe_content(p_revision uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH items(kind, content) AS (
        SELECT 'step',to_jsonb(s)-ARRAY['id','revision_id']
        FROM control_recipe_step s WHERE s.revision_id=p_revision
        UNION ALL
        SELECT 'parameter',to_jsonb(p)-ARRAY['id','revision_id']
        FROM control_recipe_parameter p WHERE p.revision_id=p_revision
        UNION ALL
        SELECT 'limit',(to_jsonb(l)-ARRAY['id','parameter_id'])
            || jsonb_build_object('recipe_parameter_id',p.recipe_parameter_id)
        FROM control_recipe_parameter p JOIN control_recipe_parameter_limit l ON l.parameter_id=p.id
        WHERE p.revision_id=p_revision
        UNION ALL
        SELECT 'material',to_jsonb(m)-ARRAY['id','revision_id']
        FROM control_recipe_material m WHERE m.revision_id=p_revision
        UNION ALL
        SELECT 'personnel',to_jsonb(q)-ARRAY['id','revision_id','planned_user_ids']
        FROM control_recipe_personnel_requirement q WHERE q.revision_id=p_revision
        UNION ALL
        SELECT 'execution_option',to_jsonb(o)-ARRAY['id','revision_id']
        FROM control_recipe_execution_option o WHERE o.revision_id=p_revision
        UNION ALL
        SELECT 'calculation',to_jsonb(c)-ARRAY['id','revision_id']
        FROM control_recipe_calculation c WHERE c.revision_id=p_revision
    )
    SELECT jsonb_build_object(
        'planned_quantity',r.planned_quantity,'measurement_unit_id',r.measurement_unit_id,
        'reference_quantity',r.reference_quantity,'reference_unit_id',r.reference_unit_id,'rounding',r.rounding,
        'instructions',r.instructions,
        'items',coalesce((SELECT jsonb_agg(to_jsonb(items) ORDER BY kind,content) FROM items),'[]'::jsonb))
    FROM control_recipe_revision r WHERE r.id=p_revision
$$;

REVOKE ALL ON FUNCTION lot_transition_control_recipe_content(uuid),lot_transition_control_recipe_check(uuid,uuid) FROM PUBLIC;

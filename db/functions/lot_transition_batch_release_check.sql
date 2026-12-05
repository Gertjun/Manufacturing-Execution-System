-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_transition_batch_release_check(p_original uuid,p_selected uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH sources AS (
        SELECT o.recipe_version_id AS original_version,s.recipe_version_id AS selected_version
        FROM recipe_release o JOIN recipe_release s ON s.master_recipe_id=o.master_recipe_id
        WHERE o.id=p_original AND s.id=p_selected AND o.id<>s.id
    ), result AS (
        SELECT CASE
            WHEN NOT EXISTS (SELECT 1 FROM sources) THEN 'invalid_release_source'
            WHEN EXISTS (
                SELECT 1 FROM sources x JOIN recipe_compatibility_rule c ON
                    (c.recipe_version_id=x.original_version AND c.other_recipe_version_id=x.selected_version)
                    OR (c.recipe_version_id=x.selected_version AND c.other_recipe_version_id=x.original_version)
            ) THEN 'explicit_incompatibility'
            WHEN EXISTS (
                SELECT 1 FROM sources x
                WHERE recipe_transition_batch_projection(x.original_version)
                   IS DISTINCT FROM recipe_transition_batch_projection(x.selected_version)
            ) THEN 'batch_release_content_differs'
            ELSE 'batch_release_content_matches'
        END AS status
    )
    SELECT jsonb_build_object('status',status,'formation_authorized',false) FROM result
$$;

COMMENT ON FUNCTION lot_transition_batch_release_check(uuid,uuid) IS
'Compare only MBR release semantics. Does not establish CR snapshot compatibility or authorize a D139 transition.';

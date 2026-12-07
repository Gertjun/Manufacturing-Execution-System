-- D141: retain all batch and shared MBR semantics when a successor adds lot content.
SET search_path=fabriek,public;

CREATE FUNCTION recipe_transition_batch_projection(p_version uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH RECURSIVE protected_elements AS (
        SELECT e.id,e.parent_id,e.code
        FROM recipe_procedural_element e
        LEFT JOIN recipe_step_binding b ON b.recipe_version_id=e.recipe_version_id AND b.procedural_element_id=e.id
        WHERE e.recipe_version_id=p_version AND e.kind='phase' AND b.execution_level IS DISTINCT FROM 'lot'
        UNION
        SELECT e.id,e.parent_id,e.code FROM recipe_procedural_element e
        JOIN protected_elements p ON p.parent_id=e.id WHERE e.recipe_version_id=p_version
    ), lot_elements AS (
        -- Keep unclassified and empty branches in the comparison.
        SELECT e.id,e.parent_id,e.code FROM recipe_procedural_element e
        JOIN recipe_step_binding b ON b.recipe_version_id=e.recipe_version_id AND b.procedural_element_id=e.id
        WHERE e.recipe_version_id=p_version AND e.kind='phase' AND b.execution_level='lot'
        UNION
        SELECT e.id,e.parent_id,e.code FROM recipe_procedural_element e
        JOIN lot_elements l ON l.parent_id=e.id
        WHERE e.recipe_version_id=p_version AND NOT EXISTS (SELECT 1 FROM protected_elements p WHERE p.id=e.id)
    ), rows AS (
        SELECT c.* FROM recipe_comparison_rows(p_version) c
        WHERE CASE c.entity
            WHEN 'master_recipe_version' THEN false
            WHEN 'recipe_lot_formation' THEN false
            WHEN 'recipe_lot_parameter_scale' THEN false
            WHEN 'recipe_procedural_element' THEN
                NOT EXISTS (SELECT 1 FROM lot_elements l WHERE l.code=c.item_key)
            WHEN 'recipe_dependency' THEN
                NOT EXISTS (SELECT 1 FROM lot_elements l WHERE l.code=c.content->>'successor_code')
            WHEN 'recipe_parameter_limit' THEN
                NOT EXISTS (SELECT 1 FROM recipe_parameter p JOIN lot_elements l ON l.id=p.procedural_element_id
                            WHERE p.recipe_version_id=p_version AND p.code=c.content->>'parameter_code')
            WHEN 'recipe_parameter_binding' THEN
                NOT EXISTS (SELECT 1 FROM recipe_parameter p JOIN lot_elements l ON l.id=p.procedural_element_id
                            WHERE p.recipe_version_id=p_version AND p.code=c.content->>'parameter_code')
            ELSE
                NOT EXISTS (SELECT 1 FROM lot_elements l WHERE l.code=c.content->>'element_code')
        END
    )
    SELECT coalesce(jsonb_agg(to_jsonb(rows) ORDER BY area,entity,item_key,content),'[]'::jsonb) FROM rows
$$;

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
REVOKE ALL ON FUNCTION recipe_transition_batch_projection(uuid),lot_transition_batch_release_check(uuid,uuid) FROM PUBLIC;

CREATE FUNCTION lot_transition_control_recipe_structure_check(p_release uuid,p_revision uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH exact_source AS (
        SELECT r.recipe_version_id
        FROM recipe_release r JOIN control_recipe_revision c ON c.recipe_release_id=r.id
                                                           AND c.recipe_version_id=r.recipe_version_id
        WHERE r.id=p_release AND c.id=p_revision
    ), expected AS (
        SELECT e.id,e.code,e.name,e.required,b.processtap_id,b.processtap_code,b.processtap_naam,b.execution_level
        FROM exact_source x JOIN recipe_procedural_element e ON e.recipe_version_id=x.recipe_version_id
        LEFT JOIN recipe_step_binding b ON b.recipe_version_id=x.recipe_version_id AND b.procedural_element_id=e.id
        WHERE e.kind='phase'
    ), snapshot AS (
        SELECT procedural_element_id,element_code,element_name,required,processtap_id,
               processtap_code,processtap_naam,execution_level
        FROM control_recipe_step WHERE revision_id=p_revision
    )
    SELECT EXISTS (SELECT 1 FROM expected WHERE execution_level='batch')
       AND NOT EXISTS (SELECT 1 FROM expected WHERE execution_level IS NULL)
       AND NOT EXISTS ((TABLE expected EXCEPT ALL TABLE snapshot) UNION ALL (TABLE snapshot EXCEPT ALL TABLE expected))
$$;

COMMENT ON FUNCTION lot_transition_control_recipe_structure_check(uuid,uuid) IS
'Check exact release and CR phase identity, bindings and levels. Other frozen CR content requires its own validation.';
REVOKE ALL ON FUNCTION lot_transition_control_recipe_structure_check(uuid,uuid) FROM PUBLIC;

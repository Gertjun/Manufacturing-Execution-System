-- WP5.3: structural source evidence only; no permission to form a lot.
-- The released procedure and exact CR snapshot are read separately. No current
-- product route, inferred execution level, mutable formation flag or fallback.
SET search_path=fabriek,public;

CREATE FUNCTION lot_procedure_structure(p_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE version_id uuid; result jsonb;
BEGIN
    SELECT rr.recipe_version_id INTO version_id
      FROM recipe_release rr JOIN master_recipe_version v ON v.id=rr.recipe_version_id
      WHERE rr.id=p_release AND v.master_recipe_id=rr.master_recipe_id;
    IF version_id IS NULL OR (p_revision IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM control_recipe_revision r
        WHERE r.id=p_revision AND r.recipe_release_id=p_release AND r.recipe_version_id=version_id
    )) THEN
        RETURN jsonb_build_object('scope','structure_only','release_id',p_release,'revision_id',p_revision,
               'lot_steps','[]'::jsonb,'structure','[]'::jsonb,'blockers',jsonb_build_array('invalid_source'));
    END IF;
    WITH RECURSIVE tree AS (
        SELECT e.id,e.kind,e.code,e.name,e.required,ARRAY[e.position] AS positions,
               jsonb_build_array(jsonb_build_object('kind',e.kind,'code',e.code,'position',e.position,'required',e.required)) AS path
          FROM recipe_procedural_element e WHERE e.recipe_version_id=version_id AND e.parent_id IS NULL
        UNION ALL
        SELECT e.id,e.kind,e.code,e.name,e.required,t.positions||e.position,
               t.path||jsonb_build_array(jsonb_build_object('kind',e.kind,'code',e.code,'position',e.position,'required',e.required))
          FROM recipe_procedural_element e JOIN tree t ON t.id=e.parent_id
         WHERE e.recipe_version_id=version_id
    ), phases AS (
        SELECT t.id AS occurrence_id,t.code,t.required,t.positions,t.path,
               CASE WHEN p_revision IS NULL THEN b.id ELSE s.id END AS source_step_id,
               CASE WHEN p_revision IS NULL THEN b.processtap_id ELSE s.processtap_id END AS step_id,
               CASE WHEN p_revision IS NULL THEN b.processtap_code ELSE s.processtap_code END AS step_code,
               CASE WHEN p_revision IS NULL THEN b.execution_level ELSE s.execution_level END AS execution_level,
               p_revision IS NOT NULL AND (
                   s.id IS NULL OR
                   (s.element_code,s.element_name,s.required,s.processtap_id,s.processtap_code,s.execution_level)
                   IS DISTINCT FROM (t.code,t.name,t.required,b.processtap_id,b.processtap_code,b.execution_level)
               ) AS snapshot_mismatch
          FROM tree t LEFT JOIN recipe_step_binding b ON b.recipe_version_id=version_id AND b.procedural_element_id=t.id
          LEFT JOIN control_recipe_step s ON s.revision_id=p_revision AND s.procedural_element_id=t.id
         WHERE t.kind='phase'
    ), lot_steps AS (
        SELECT p.*,jsonb_build_object('path',p.path,'step_id',p.step_id,'step_code',p.step_code,'required',p.required) AS semantic
          FROM phases p WHERE p.execution_level='lot'
    ), findings AS (
        SELECT 'incomplete_procedure_tree' AS code WHERE
            (SELECT count(*) FROM tree)<>(SELECT count(*) FROM recipe_procedural_element e WHERE e.recipe_version_id=version_id)
        UNION ALL SELECT 'unbound_phase' WHERE EXISTS (SELECT 1 FROM phases WHERE step_id IS NULL OR source_step_id IS NULL)
        UNION ALL SELECT 'unknown_execution_level' WHERE EXISTS (SELECT 1 FROM phases WHERE step_id IS NOT NULL AND execution_level IS NULL)
        UNION ALL SELECT 'snapshot_structure_mismatch' WHERE EXISTS (SELECT 1 FROM phases WHERE snapshot_mismatch)
            OR (p_revision IS NOT NULL AND EXISTS (
                SELECT 1 FROM control_recipe_step s WHERE s.revision_id=p_revision
                AND NOT EXISTS (SELECT 1 FROM tree t WHERE t.id=s.procedural_element_id)
            ))
        UNION ALL SELECT 'repeated_step_unsupported' WHERE EXISTS (
            SELECT 1 FROM phases WHERE step_id IS NOT NULL GROUP BY step_id HAVING count(*)>1
        )
        UNION ALL SELECT 'no_explicit_lot_phase' WHERE NOT EXISTS (SELECT 1 FROM lot_steps)
    )
    SELECT jsonb_build_object('scope','structure_only','release_id',p_release,'revision_id',p_revision,
        'lot_steps',coalesce((SELECT jsonb_agg(semantic||jsonb_build_object('occurrence_id',occurrence_id,'source_step_id',source_step_id)
                            ORDER BY positions) FROM lot_steps),'[]'::jsonb),
        'structure',coalesce((SELECT jsonb_agg(semantic ORDER BY positions) FROM lot_steps),'[]'::jsonb),
        'blockers',coalesce((SELECT jsonb_agg(code ORDER BY code) FROM findings),'[]'::jsonb))
      INTO result;
    RETURN result;
END $$;

COMMENT ON FUNCTION lot_procedure_structure(uuid,uuid) IS
'Internal structural evidence only. No formation approval, full semantic compatibility, requirements, dependencies, scaling or runtime grant.';
REVOKE ALL ON FUNCTION lot_procedure_structure(uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION lot_procedure_structure(uuid,uuid) FROM mes_app;
    END IF;
END $$;

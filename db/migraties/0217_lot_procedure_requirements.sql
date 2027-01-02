-- WP5.3: partial semantic comparison, never a compatibility or formation approval.
SET search_path=fabriek,public;

CREATE FUNCTION lot_procedure_requirements(p_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE st jsonb; v_version uuid; v_instructions jsonb; result jsonb;
BEGIN
    st:=lot_procedure_structure(p_release,p_revision);
    IF st->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RETURN jsonb_build_object('scope','requirements_only','blockers',st->'blockers',
            'release_id',p_release,'revision_id',p_revision,'requirements',NULL);
    END IF;
    SELECT recipe_version_id INTO v_version FROM recipe_release WHERE id=p_release;
    IF p_revision IS NOT NULL THEN
        SELECT instructions INTO v_instructions FROM control_recipe_revision WHERE id=p_revision;
        IF jsonb_typeof(v_instructions) IS DISTINCT FROM 'array' THEN
            RETURN jsonb_build_object('scope','requirements_only','blockers',jsonb_build_array('invalid_instruction_snapshot'),
                'release_id',p_release,'revision_id',p_revision,'requirements',NULL);
        END IF;
    END IF;
    WITH RECURSIVE applicable AS (
        SELECT (x->>'occurrence_id')::uuid AS occurrence_id,e.id,e.parent_id,e.code
        FROM jsonb_array_elements(st->'lot_steps') x
        JOIN recipe_procedural_element e ON e.id=(x->>'occurrence_id')::uuid AND e.recipe_version_id=v_version
        UNION
        SELECT a.occurrence_id,e.id,e.parent_id,e.code FROM applicable a
        JOIN recipe_procedural_element e ON e.id=a.parent_id AND e.recipe_version_id=v_version
    ), scope_elements AS (
        SELECT DISTINCT id,code FROM applicable
    ), instruction_rows AS (
        SELECT a.occurrence_id,jsonb_build_object('code',i.code,'element_code',a.code,'position',i.position,
            'text',i.instruction_text,'confirmation_required',i.confirmation_required) AS content
        FROM applicable a JOIN recipe_instruction i ON i.recipe_version_id=v_version AND i.procedural_element_id=a.id
        WHERE p_revision IS NULL
        UNION ALL
        SELECT a.occurrence_id,jsonb_build_object('code',i->'code','element_code',i->'element_code','position',i->'position',
            'text',i->'text','confirmation_required',i->'confirmation_required')
        FROM applicable a CROSS JOIN LATERAL jsonb_array_elements(coalesce(v_instructions,'[]'::jsonb)) i
        WHERE p_revision IS NOT NULL AND i->>'element_code'=a.code
    ), personnel_rows AS (
        SELECT a.occurrence_id,jsonb_build_object('code',q.code,'element_code',a.code,'qualification_code',q.qualification_code,
            'qualification_description',q.qualification_description,'required_count',q.required_count) AS content
        FROM applicable a JOIN recipe_personnel_requirement q ON q.recipe_version_id=v_version AND q.procedural_element_id=a.id
        WHERE p_revision IS NULL
        UNION ALL
        SELECT a.occurrence_id,jsonb_build_object('code',q.code,'element_code',x.element_code,'qualification_code',x.qualification_code,
            'qualification_description',x.qualification_description,'required_count',x.required_count)
        FROM applicable a JOIN control_recipe_personnel_requirement x ON x.revision_id=p_revision AND x.element_code=a.code
        LEFT JOIN recipe_personnel_requirement q ON q.id=x.recipe_personnel_requirement_id AND q.recipe_version_id=v_version
        WHERE p_revision IS NOT NULL
    ), findings AS (
        SELECT 'instruction_identity_mismatch' AS code WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM scope_elements a WHERE
              (SELECT coalesce(jsonb_agg(i.code ORDER BY i.code),'[]'::jsonb) FROM recipe_instruction i
               WHERE i.recipe_version_id=v_version AND i.procedural_element_id=a.id)
              IS DISTINCT FROM
              (SELECT coalesce(jsonb_agg(i->>'code' ORDER BY i->>'code'),'[]'::jsonb) FROM jsonb_array_elements(v_instructions) i
               WHERE i->>'element_code'=a.code)
        )
        UNION ALL SELECT 'personnel_identity_mismatch' WHERE p_revision IS NOT NULL AND EXISTS (
            SELECT 1 FROM scope_elements a WHERE
              (SELECT coalesce(array_agg(q.id ORDER BY q.id),'{}'::uuid[]) FROM recipe_personnel_requirement q
               WHERE q.recipe_version_id=v_version AND q.procedural_element_id=a.id)
              IS DISTINCT FROM
              (SELECT coalesce(array_agg(x.recipe_personnel_requirement_id ORDER BY x.recipe_personnel_requirement_id),'{}'::uuid[])
               FROM control_recipe_personnel_requirement x WHERE x.revision_id=p_revision AND x.element_code=a.code)
        )
        UNION ALL SELECT 'invalid_instruction_content' WHERE EXISTS (
            SELECT 1 FROM instruction_rows i WHERE jsonb_typeof(i.content->'code') IS DISTINCT FROM 'string'
                OR jsonb_typeof(i.content->'text') IS DISTINCT FROM 'string'
                OR jsonb_typeof(i.content->'position') IS DISTINCT FROM 'number'
                OR jsonb_typeof(i.content->'confirmation_required') IS DISTINCT FROM 'boolean'
        )
    )
    SELECT jsonb_build_object('scope','requirements_only','release_id',p_release,'revision_id',p_revision,
        'blockers',coalesce((SELECT jsonb_agg(code ORDER BY code) FROM findings),'[]'::jsonb),
        'requirements',jsonb_build_object(
            'structure',st->'structure',
            'dependencies',coalesce((SELECT jsonb_agg(jsonb_build_object('predecessor',a.code,'successor',b.code) ORDER BY a.code,b.code)
                FROM recipe_dependency d JOIN recipe_procedural_element a ON a.id=d.predecessor_id
                JOIN recipe_procedural_element b ON b.id=d.successor_id
                WHERE d.recipe_version_id=v_version AND (d.predecessor_id IN (SELECT id FROM scope_elements)
                    OR d.successor_id IN (SELECT id FROM scope_elements))),'[]'::jsonb),
            'applications',coalesce((SELECT jsonb_agg(jsonb_build_object('path',x->'path',
                'instructions',coalesce((SELECT jsonb_agg(i.content ORDER BY i.content) FROM instruction_rows i
                    WHERE i.occurrence_id=(x->>'occurrence_id')::uuid),'[]'::jsonb),
                'personnel',coalesce((SELECT jsonb_agg(q.content ORDER BY q.content) FROM personnel_rows q
                    WHERE q.occurrence_id=(x->>'occurrence_id')::uuid),'[]'::jsonb),
                'equipment_requirements',coalesce((SELECT jsonb_agg((to_jsonb(q)-ARRAY['id','recipe_version_id','procedural_element_id'])||
                    jsonb_build_object('element_code',a.code) ORDER BY a.code,q.code)
                    FROM applicable a JOIN recipe_equipment_requirement q ON q.recipe_version_id=v_version AND q.procedural_element_id=a.id
                    WHERE a.occurrence_id=(x->>'occurrence_id')::uuid),'[]'::jsonb))
                ORDER BY ord)
                FROM jsonb_array_elements(st->'lot_steps') WITH ORDINALITY AS steps(x,ord)),'[]'::jsonb)))
        INTO result;
    RETURN result;
END $$;

CREATE FUNCTION lot_procedure_requirements_compare(p_norm_release uuid,p_batch_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n jsonb; b jsonb; n_version uuid; b_version uuid; v_status text;
BEGIN
    n:=lot_procedure_requirements(p_norm_release,NULL);
    b:=lot_procedure_requirements(p_batch_release,p_revision);
    SELECT recipe_version_id INTO n_version FROM recipe_release WHERE id=p_norm_release;
    SELECT recipe_version_id INTO b_version FROM recipe_release WHERE id=p_batch_release;
    IF p_revision IS NULL OR n->'blockers' IS DISTINCT FROM '[]'::jsonb OR b->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        v_status:='unproven_source';
    ELSIF EXISTS (SELECT 1 FROM recipe_compatibility_rule c WHERE
        (c.recipe_version_id=n_version AND c.other_recipe_version_id=b_version) OR
        (c.recipe_version_id=b_version AND c.other_recipe_version_id=n_version)) THEN
        v_status:='explicit_incompatibility';
    ELSIF n->'requirements' IS DISTINCT FROM b->'requirements' THEN
        v_status:='requirements_differ';
    ELSE
        v_status:='requirements_match';
    END IF;
    RETURN jsonb_build_object('status',v_status,'scope','requirements_only','formation_authorized',false,
        'norm',n,'batch',b);
END $$;

COMMENT ON FUNCTION lot_procedure_requirements(uuid,uuid) IS
'Partial lot semantics: dependencies and inherited instructions/personnel/equipment requirements. CR instructions/personnel from exact snapshot; equipment requirements from released MBR, not concrete allocations. No parameter, material, scaling or formation approval.';
COMMENT ON FUNCTION lot_procedure_requirements_compare(uuid,uuid,uuid) IS
'Exact norm/batch comparison, partial requirements only. A match never authorizes formation.';
REVOKE ALL ON FUNCTION lot_procedure_requirements(uuid,uuid),lot_procedure_requirements_compare(uuid,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION lot_procedure_requirements(uuid,uuid),lot_procedure_requirements_compare(uuid,uuid,uuid) FROM mes_app;
    END IF;
END $$;

-- WP5.3: compose the existing projections without authorizing runtime formation.
SET search_path=fabriek,public;

CREATE FUNCTION lot_procedure_compare(p_norm_release uuid,p_batch_release uuid,p_revision uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    norm_structure jsonb;
    batch_structure jsonb;
    requirements jsonb;
    parameters jsonb;
    materials jsonb;
    blockers text[];
BEGIN
    norm_structure:=lot_procedure_structure(p_norm_release,NULL);
    batch_structure:=lot_procedure_structure(p_batch_release,p_revision);
    requirements:=lot_procedure_requirements_compare(p_norm_release,p_batch_release,p_revision);
    parameters:=lot_procedure_parameters_compare(p_norm_release,p_batch_release,p_revision);
    materials:=lot_procedure_materials_compare(p_norm_release,p_batch_release,p_revision);

    blockers:=array_remove(ARRAY[
        CASE WHEN p_revision IS NULL THEN 'missing_control_recipe_revision' END,
        CASE WHEN norm_structure->'blockers' IS DISTINCT FROM '[]'::jsonb
               OR batch_structure->'blockers' IS DISTINCT FROM '[]'::jsonb THEN 'unproven_structure' END,
        CASE WHEN norm_structure->'structure' IS DISTINCT FROM batch_structure->'structure' THEN 'structure_differs' END,
        CASE WHEN requirements->>'status' IS DISTINCT FROM 'requirements_match'
             THEN coalesce(requirements->>'status','unproven_requirements') END,
        CASE WHEN parameters->>'status' IS DISTINCT FROM 'parameters_match'
             THEN coalesce(parameters->>'status','unproven_parameters') END,
        CASE WHEN materials->>'status' IS DISTINCT FROM 'materials_match'
             THEN coalesce(materials->>'status','unproven_materials') END
    ],NULL);

    RETURN jsonb_build_object(
        'status',CASE WHEN cardinality(blockers)=0 THEN 'projections_match' ELSE 'blocked' END,
        'formation_authorized',false,'blockers',to_jsonb(blockers),
        'structure',jsonb_build_object('norm',norm_structure,'batch',batch_structure),
        'requirements',requirements,'parameters',parameters,'materials',materials);
END $$;

COMMENT ON FUNCTION lot_procedure_compare(uuid,uuid,uuid) IS
'Internal comparison of the 0214 and 0217–0219 projections for exact release and revision IDs. A projection match does not establish a formation function, lot scaling or runtime authorization.';
REVOKE ALL ON FUNCTION lot_procedure_compare(uuid,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION lot_procedure_compare(uuid,uuid,uuid) FROM mes_app;
    END IF;
END $$;

CREATE FUNCTION work_request_lot_procedure_check(p_request uuid,p_transition_evidence uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    norm_release uuid;
    candidate_status text;
    batch_row record;
    comparison jsonb;
    batches jsonb:='[]'::jsonb;
    blockers text[]:='{}';
    seen uuid[]:='{}';
BEGIN
    SELECT norm_recipe_release_id INTO norm_release
      FROM work_request WHERE id=p_request AND status='planned' AND lot_id IS NULL;
    IF NOT FOUND THEN
        blockers:=array_append(blockers,'request_not_open');
    ELSIF p_transition_evidence IS NOT NULL THEN
        candidate_status:=work_request_lot_transition_status(p_request,p_transition_evidence)->>'status';
        IF candidate_status IS DISTINCT FROM 'current_candidate' THEN
            blockers:=array_append(blockers,coalesce(candidate_status,'unproven_transition'));
        ELSE
            SELECT selected_release_id INTO norm_release FROM work_request_lot_transition_evidence
             WHERE id=p_transition_evidence;
        END IF;
    END IF;

    IF norm_release IS NULL OR lot_procedure_structure(norm_release,NULL)->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        blockers:=array_append(blockers,'unproven_norm_release');
    END IF;
    FOR batch_row IN SELECT * FROM work_request_lot_batch_evidence(p_request) ORDER BY sequence_no,job_code LOOP
        comparison:=NULL;
        IF batch_row.batch_id=ANY(seen) THEN
            blockers:=array_append(blockers,'duplicate_batch');
        END IF;
        IF batch_row.batch_id IS NOT NULL THEN
            seen:=array_append(seen,batch_row.batch_id);
        END IF;
        IF batch_row.ready IS DISTINCT FROM true THEN
            blockers:=array_append(blockers,'batch_not_ready');
        ELSE
            comparison:=lot_procedure_compare(norm_release,batch_row.recipe_release_id,batch_row.revision_id);
            IF comparison->>'status' IS DISTINCT FROM 'projections_match' THEN
                blockers:=array_append(blockers,'batch_projections_unproven');
            END IF;
        END IF;
        batches:=batches||jsonb_build_array(jsonb_build_object('batch_id',batch_row.batch_id,
            'job_code',batch_row.job_code,'ready',batch_row.ready,'comparison',comparison));
    END LOOP;
    IF jsonb_array_length(batches)=0 THEN
        blockers:=array_append(blockers,'no_participating_batch');
    END IF;

    RETURN jsonb_build_object('status',CASE WHEN cardinality(blockers)=0 THEN 'projections_match' ELSE 'blocked' END,
        'formation_authorized',false,'norm_release_id',norm_release,'transition_status',candidate_status,
        'blockers',to_jsonb(ARRAY(SELECT DISTINCT x FROM unnest(blockers) AS x ORDER BY x)),'batches',batches);
END $$;

COMMENT ON FUNCTION work_request_lot_procedure_check(uuid,uuid) IS
'Owner-only diagnostic for exact request and optional D139 candidate. Read snapshot only; no operational preview or formation check under locks.';
REVOKE ALL ON FUNCTION work_request_lot_procedure_check(uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION work_request_lot_procedure_check(uuid,uuid) FROM mes_app;
    END IF;
END $$;

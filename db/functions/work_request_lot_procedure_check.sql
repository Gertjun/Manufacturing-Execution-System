-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION work_request_lot_procedure_check(p_request uuid,p_transition_evidence uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    norm_release uuid;
    original_release uuid;
    original_comparison jsonb;
    candidate_status text;
    batch_row record;
    comparison jsonb;
    batches jsonb:='[]'::jsonb;
    blockers text[]:='{}';
    participating_releases uuid[]:='{}';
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

    IF candidate_status='current_candidate' THEN
        SELECT norm_recipe_release_id INTO original_release FROM work_request WHERE id=p_request;
        original_comparison:=lot_transition_batch_release_check(original_release,norm_release);
        IF original_comparison->>'status' IS DISTINCT FROM 'batch_release_content_matches' THEN
            blockers:=array_append(blockers,'transition_batch_release_unproven');
        END IF;
        IF NOT EXISTS (
            SELECT 1 FROM recipe_release r WHERE r.id=norm_release
              AND NOT EXISTS (SELECT 1 FROM recipe_lot_contract_blockers(r.recipe_version_id))
        ) THEN
            blockers:=array_append(blockers,'unproven_selected_lot_contract');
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
            participating_releases:=array_append(participating_releases,batch_row.recipe_release_id);
            IF candidate_status='current_candidate' THEN
                comparison:=jsonb_build_object(
                    'release',lot_transition_batch_release_check(batch_row.recipe_release_id,norm_release),
                    'snapshot',lot_transition_control_recipe_check(batch_row.recipe_release_id,batch_row.revision_id));
                IF comparison->'release'->>'status' IS DISTINCT FROM 'batch_release_content_matches' THEN
                    blockers:=array_append(blockers,'participant_batch_release_unproven');
                END IF;
                IF comparison->'snapshot'->>'status' IS DISTINCT FROM 'batch_snapshot_content_matches' THEN
                    blockers:=array_append(blockers,'participant_batch_snapshot_unproven');
                END IF;
            ELSE
                comparison:=lot_procedure_compare(norm_release,batch_row.recipe_release_id,batch_row.revision_id);
                IF comparison->>'status' IS DISTINCT FROM 'projections_match' THEN
                    blockers:=array_append(blockers,'batch_projections_unproven');
                END IF;
            END IF;
        END IF;
        batches:=batches||jsonb_build_array(jsonb_build_object('batch_id',batch_row.batch_id,
            'job_code',batch_row.job_code,'revision_id',batch_row.revision_id,'ready',batch_row.ready,'comparison',comparison));
    END LOOP;
    -- Equal projections against the norm do not establish compatibility between participants.
    IF EXISTS (
        WITH participating_versions AS (
            SELECT DISTINCT recipe_version_id
            FROM recipe_release
            WHERE id=ANY(participating_releases)
        )
        SELECT 1
        FROM recipe_compatibility_rule AS rule
        JOIN participating_versions AS source ON source.recipe_version_id=rule.recipe_version_id
        JOIN participating_versions AS target ON target.recipe_version_id=rule.other_recipe_version_id
    ) THEN
        blockers:=array_append(blockers,'participating_revision_incompatibility');
    END IF;
    IF jsonb_array_length(batches)=0 THEN
        blockers:=array_append(blockers,'no_participating_batch');
    END IF;

    RETURN jsonb_build_object('status',CASE WHEN cardinality(blockers)=0 THEN 'projections_match' ELSE 'blocked' END,
        'formation_authorized',false,'norm_release_id',norm_release,'transition_status',candidate_status,
        'transition_batch_release',original_comparison,
        'blockers',to_jsonb(ARRAY(SELECT DISTINCT x FROM unnest(blockers) AS x ORDER BY x)),'batches',batches);
END $$;

COMMENT ON FUNCTION work_request_lot_procedure_check(uuid,uuid) IS
'Owner-only diagnostic for exact request and optional D139 candidate. Read snapshot only; no operational preview or formation check under locks.';
REVOKE ALL ON FUNCTION work_request_lot_procedure_check(uuid,uuid) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION work_request_lot_contract_preview(p_request uuid,p_transition_evidence uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE procedure_check jsonb; scale_check jsonb; selected_release uuid;
    batch_projection jsonb;
BEGIN
    procedure_check:=work_request_lot_procedure_check(p_request,p_transition_evidence);
    selected_release:=(procedure_check->>'norm_release_id')::uuid;
    IF p_transition_evidence IS NULL THEN
        scale_check:=work_request_lot_formation_limits(p_request,selected_release,p_before);
    ELSIF procedure_check->>'transition_status'='current_candidate' THEN
        SELECT coalesce(jsonb_agg(jsonb_build_object('batch_id',e.batch_id,'revision_id',e.revision_id,
                   'release_comparison',e.comparison->'release',
                   'batch_snapshot_matches',e.comparison->'snapshot'->>'status'='batch_snapshot_content_matches',
                   'batch_snapshot',e.comparison->'snapshot') ORDER BY e.position),'[]'::jsonb) INTO batch_projection
        FROM jsonb_array_elements(procedure_check->'batches') WITH ORDINALITY AS item(batch,position)
        CROSS JOIN LATERAL (
            SELECT item.batch->'batch_id' AS batch_id,item.batch->'revision_id' AS revision_id,
                   item.batch->'comparison' AS comparison,item.position
        ) e
        WHERE (item.batch->>'ready')::boolean;
    END IF;
    RETURN jsonb_build_object('formation_authorized',false,'procedure',procedure_check,
                              'transition_batch_release',procedure_check->'transition_batch_release','transition_batches',batch_projection,'scale',scale_check);
END $$;

REVOKE ALL ON FUNCTION work_request_lot_contract_preview(uuid,uuid,timestamptz) FROM PUBLIC;

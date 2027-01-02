-- D139: explicit candidate revalidation; never a lot formation authorization.
SET search_path=fabriek,public;

CREATE FUNCTION work_request_lot_transition_status(p_request uuid,p_evidence uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE e work_request_lot_transition_evidence%ROWTYPE;
    w work_request%ROWTYPE; original recipe_release%ROWTYPE;
    selected recipe_release%ROWTYPE; review recipe_review_round%ROWTYPE;
    v_product uuid; v_structure jsonb; v_status text;
    v_now timestamptz:=statement_timestamp();
BEGIN
    SELECT * INTO e FROM work_request_lot_transition_evidence WHERE id=p_evidence;
    IF NOT FOUND THEN
        v_status:='missing_evidence';
    ELSIF e.work_request_id IS DISTINCT FROM p_request THEN
        v_status:='foreign_request';
    ELSE
        SELECT * INTO w FROM work_request WHERE id=p_request;
        IF NOT FOUND OR w.status<>'planned' OR w.lot_id IS NOT NULL THEN
            v_status:='request_not_open';
        ELSIF w.norm_recipe_release_id IS DISTINCT FROM e.original_release_id
           OR work_request_lot_transition_sources(w.id) IS DISTINCT FROM e.source_evidence THEN
            v_status:='stale_sources';
        ELSE
            SELECT o.product_id INTO v_product FROM production_order o WHERE o.id=w.production_order_id;
            SELECT * INTO original FROM recipe_release WHERE id=e.original_release_id;
            SELECT * INTO selected FROM recipe_release WHERE id=e.selected_release_id;
            IF original.id IS NULL OR selected.id IS NULL
               OR selected.master_recipe_id IS DISTINCT FROM original.master_recipe_id
               OR selected.round_id IS DISTINCT FROM e.selected_review_round_id
               OR NOT EXISTS (SELECT 1 FROM master_recipe m WHERE m.id=original.master_recipe_id AND m.product_id=v_product)
               OR jsonb_array_length(lot_procedure_structure(original.id,NULL)->'lot_steps') IS DISTINCT FROM 0 THEN
                v_status:='invalid_release_source';
            ELSIF EXISTS (SELECT 1 FROM recipe_release_withdrawal x WHERE x.release_id=selected.id) THEN
                v_status:='withdrawn_release';
            ELSIF recipe_effective_release(selected.master_recipe_id,v_now,v_now) IS DISTINCT FROM selected.recipe_version_id
               OR NOT EXISTS (SELECT 1 FROM master_recipe_version v WHERE v.id=selected.recipe_version_id AND v.lifecycle_status='released') THEN
                v_status:='inactive_release';
            ELSE
                v_structure:=lot_procedure_structure(selected.id,NULL);
                IF v_structure IS DISTINCT FROM e.selected_structure
                   OR v_structure->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
                    v_status:='changed_structure';
                ELSE
                    SELECT * INTO review FROM recipe_review_round WHERE id=e.selected_review_round_id AND recipe_version_id=selected.recipe_version_id;
                    IF NOT FOUND OR review.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(selected.recipe_version_id)
                       OR NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=selected.recipe_version_id)
                       OR selected.released_by=ANY(review.contributors)
                       OR EXISTS (SELECT 1 FROM unnest(review.required_reviews) AS d(domain)
                            WHERE NOT EXISTS (SELECT 1 FROM recipe_review_decision x WHERE x.round_id=review.id
                                AND x.domain=d.domain AND x.decision='approve' AND NOT (x.reviewer_id=ANY(review.contributors)))) THEN
                        v_status:='invalid_moc';
                    ELSE
                        v_status:='current_candidate';
                    END IF;
                END IF;
            END IF;
        END IF;
    END IF;
    RETURN jsonb_build_object('status',v_status,'formation_authorized',false);
END $$;

COMMENT ON FUNCTION work_request_lot_transition_status(uuid,uuid) IS
'Internal snapshot diagnostic for an exact D139 candidate; strict source equality, no automatic supersession, no lock or operational permission. Revalidate under locks before any future formation contract.';
REVOKE ALL ON FUNCTION work_request_lot_transition_status(uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        REVOKE ALL ON FUNCTION work_request_lot_transition_status(uuid,uuid) FROM mes_app;
    END IF;
END $$;

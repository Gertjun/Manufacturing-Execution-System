-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_lot_transition_confirm(p_id uuid,p_request uuid,p_selected_release uuid,
    p_expected_sources jsonb,p_reason text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; w work_request%ROWTYPE; original recipe_release%ROWTYPE;
    selected recipe_release%ROWTYPE; review recipe_review_round%ROWTYPE;
    v_product uuid; v_area text; sources jsonb; structure jsonb; auth text;
    previous work_request_lot_transition_evidence%ROWTYPE;
BEGIN
    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation')<>'read committed' THEN
        RAISE EXCEPTION 'Lotovergang vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    IF p_id IS NULL OR p_request IS NULL OR p_selected_release IS NULL
       OR jsonb_typeof(p_expected_sources) IS DISTINCT FROM 'object'
       OR char_length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 2000 THEN
        RAISE EXCEPTION 'Verzoek, receptvrijgave, bronbewijs en reden vereist' USING ERRCODE='22023';
    END IF;
    -- Serialize planning, formation, batch start/rework and recipe-source selection.
    SELECT o.product_id INTO v_product FROM production_order o JOIN work_request x ON x.production_order_id=o.id
      WHERE x.id=p_request FOR UPDATE OF o;
    SELECT * INTO w FROM work_request WHERE id=p_request FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Geen actuele ploegleidersbevoegdheid voor dit work request' USING ERRCODE='42501'; END IF;
    v_area:=planning_area_code(w.hierarchy_id);
    IF work_request_lot_transition_permitted(actor,v_area,v_product) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele ploegleidersbevoegdheid voor dit work request' USING ERRCODE='42501';
    END IF;
    IF w.status<>'planned' OR w.lot_id IS NOT NULL THEN
        RAISE EXCEPTION 'Lotovergang alleen voor open werk' USING ERRCODE='55000';
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=w.id) ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=w.id ORDER BY id FOR UPDATE;
    sources:=work_request_lot_transition_sources(w.id);
    IF sources IS DISTINCT FROM p_expected_sources THEN
        RAISE EXCEPTION 'Bronbewijs is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(sources->'jobs') j WHERE j->>'job_status' IN ('dispatched','in_execution','completed'))
       OR EXISTS (SELECT 1 FROM jsonb_array_elements(sources->'jobs') j
                  WHERE j->>'job_status' IN ('dispatched','in_execution','completed')
                    AND (j->>'batch_id' IS NULL OR j->>'revision_id' IS NULL
                         OR j->>'job_release_id' IS DISTINCT FROM j->>'revision_release_id'
                         OR j->>'recipe_version_id' IS NULL)) THEN
        RAISE EXCEPTION 'Vrijgegeven werk met volledig batchbronbewijs vereist' USING ERRCODE='55000';
    END IF;
    SELECT * INTO original FROM recipe_release WHERE id=w.norm_recipe_release_id;
    IF NOT FOUND OR jsonb_array_length(lot_procedure_structure(original.id,NULL)->'lot_steps')<>0 THEN
        RAISE EXCEPTION 'Geen historisch normrecept zonder expliciete lottoepassing' USING ERRCODE='55000';
    END IF;
    -- A successor of the same norm recipe is required. Other recipe sources
    -- are not silently substituted. Lock the master before rechecking validity.
    PERFORM 1 FROM master_recipe WHERE id=original.master_recipe_id AND master_recipe.product_id=v_product FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Normrecept past niet bij het product' USING ERRCODE='23514'; END IF;
    SELECT * INTO selected FROM recipe_release WHERE id=p_selected_release AND master_recipe_id=original.master_recipe_id;
    IF NOT FOUND OR selected.id=original.id THEN
        RAISE EXCEPTION 'Actuele vrijgegeven opvolger van het normrecept vereist' USING ERRCODE='23514';
    END IF;
    PERFORM 1 FROM master_recipe_version WHERE id=selected.recipe_version_id FOR UPDATE;
    IF recipe_effective_release(selected.master_recipe_id,clock_timestamp(),clock_timestamp()) IS DISTINCT FROM selected.recipe_version_id
       OR NOT EXISTS (SELECT 1 FROM master_recipe_version v WHERE v.id=selected.recipe_version_id AND v.lifecycle_status='released')
       OR EXISTS (SELECT 1 FROM recipe_release_withdrawal WHERE release_id=selected.id) THEN
        RAISE EXCEPTION 'Actuele vrijgegeven opvolger van het normrecept vereist' USING ERRCODE='23514';
    END IF;
    SELECT * INTO review FROM recipe_review_round WHERE id=selected.round_id AND recipe_version_id=selected.recipe_version_id;
    IF NOT FOUND OR review.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(selected.recipe_version_id)
       OR NOT EXISTS (SELECT 1 FROM recipe_change_request WHERE recipe_version_id=selected.recipe_version_id)
       OR selected.released_by=ANY(review.contributors)
       OR EXISTS (SELECT 1 FROM unnest(review.required_reviews) AS d(domain)
                  WHERE NOT EXISTS (SELECT 1 FROM recipe_review_decision x WHERE x.round_id=review.id
                        AND x.domain=d.domain AND x.decision='approve' AND NOT (x.reviewer_id=ANY(review.contributors)))) THEN
        RAISE EXCEPTION 'Aantoonbaar goedgekeurde MOC en receptvrijgave vereist' USING ERRCODE='23514';
    END IF;
    structure:=lot_procedure_structure(selected.id,NULL);
    IF structure->'blockers' IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION 'Vrijgegeven lotstructuur is onvolledig' USING ERRCODE='23514';
    END IF;
    SELECT * INTO previous FROM work_request_lot_transition_evidence WHERE id=p_id;
    IF FOUND AND (previous.work_request_id,previous.selected_release_id,previous.confirmed_by,previous.reason,
                  previous.source_evidence,previous.selected_structure)
        IS DISTINCT FROM (w.id,selected.id,actor,btrim(p_reason),sources,structure) THEN
        RAISE EXCEPTION 'Verzoek-ID hoort bij ander overgangsbewijs' USING ERRCODE='23505';
    END IF;
    auth:=work_release_authenticate(actor,p_password);
    IF auth<>'ok' THEN RETURN jsonb_build_object('status',auth); END IF;
    IF work_request_lot_transition_permitted(actor,v_area,v_product) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele ploegleidersbevoegdheid voor dit work request' USING ERRCODE='42501';
    END IF;
    IF previous.id IS NOT NULL THEN
        RETURN jsonb_build_object('status','replayed','evidence_id',previous.id,'formation_authorized',false);
    END IF;
    INSERT INTO work_request_lot_transition_evidence(id,work_request_id,original_release_id,selected_release_id,
        selected_review_round_id,confirmed_by,reason,source_evidence,selected_structure)
    VALUES(p_id,w.id,original.id,selected.id,review.id,actor,btrim(p_reason),sources,structure);
    RETURN jsonb_build_object('status','recorded','evidence_id',p_id,'formation_authorized',false);
END $$;

COMMENT ON FUNCTION work_request_lot_transition_confirm(uuid,uuid,uuid,jsonb,text,text) IS
'Internal D139 confirmation candidate with personal supervisor and exact MOC evidence. No app grant, no operation or compatibility approval.';

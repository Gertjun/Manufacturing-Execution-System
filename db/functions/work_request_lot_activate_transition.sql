-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_lot_activate_transition(p_request uuid,p_evidence uuid) RETURNS void
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    actor uuid:=execution_transaction_actor();
    product uuid;
    request work_request%ROWTYPE;
    evidence work_request_lot_transition_evidence%ROWTYPE;
    activation work_request_lot_activation%ROWTYPE;
BEGIN
    IF current_setting('transaction_isolation')<>'read committed' THEN
        RAISE EXCEPTION 'Lotactivering vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    SELECT o.product_id INTO product FROM production_order o
    JOIN work_request w ON w.production_order_id=o.id WHERE w.id=p_request FOR UPDATE OF o;
    SELECT * INTO request FROM work_request WHERE id=p_request FOR UPDATE;
    IF work_request_lot_transition_permitted(actor,planning_area_code(request.hierarchy_id),product) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid voor lotactivering' USING ERRCODE='42501';
    END IF;
    SELECT * INTO evidence FROM work_request_lot_transition_evidence
        WHERE id=p_evidence AND work_request_id=p_request AND confirmed_by=actor;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Exact persoonlijk overgangsbewijs vereist' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=p_request)
        ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=p_request ORDER BY id FOR UPDATE;
    PERFORM 1 FROM master_recipe m WHERE m.id IN (
        SELECT r.master_recipe_id FROM recipe_release r
        WHERE r.id IN (evidence.original_release_id,evidence.selected_release_id)
    ) ORDER BY m.id FOR UPDATE;
    IF work_request_lot_transition_status(p_request,p_evidence)->>'status' IS DISTINCT FROM 'current_candidate' THEN
        RAISE EXCEPTION 'Overgangsbewijs is niet actueel' USING ERRCODE='55000';
    END IF;
    SELECT * INTO activation FROM work_request_lot_activation WHERE work_request_id=p_request;
    IF FOUND THEN
        IF activation.transition_evidence_id IS DISTINCT FROM p_evidence THEN
            RAISE EXCEPTION 'Work request heeft al een andere lotactivering' USING ERRCODE='23505';
        END IF;
        RETURN;
    END IF;
    INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,
        transition_evidence_id,activated_by)
    VALUES (p_request,evidence.original_release_id,evidence.selected_release_id,p_evidence,actor);
END $$;

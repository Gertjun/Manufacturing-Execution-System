-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_work_request_form_lot_contract(
    p_lot uuid,p_request uuid,p_lot_number text,p_reason text,p_password text,
    p_pc uuid,p_operator uuid,p_registration uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    actor uuid:=execution_transaction_actor();
    product uuid;
    request work_request%ROWTYPE;
    activation work_request_lot_activation%ROWTYPE;
    snapshot lot_contract_snapshot%ROWTYPE;
    cutoff timestamptz;
    candidate jsonb;
BEGIN
    IF current_setting('transaction_isolation')<>'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    PERFORM execution_transaction_workstation(p_pc);
    SELECT o.product_id INTO product FROM production_order o
    JOIN work_request w ON w.production_order_id=o.id WHERE w.id=p_request FOR UPDATE OF o;
    SELECT * INTO request FROM work_request WHERE id=p_request FOR UPDATE;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(request.hierarchy_id),product,NULL) IS NOT TRUE
       OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief) THEN
        RAISE EXCEPTION 'Geen actuele persoonlijke bevoegdheid voor lotvorming' USING ERRCODE='42501';
    END IF;
    SELECT * INTO activation FROM work_request_lot_activation WHERE work_request_id=p_request;
    IF activation.work_request_id IS NULL OR activation.original_release_id IS DISTINCT FROM request.norm_recipe_release_id THEN
        RAISE EXCEPTION 'Duurzame lotactivering vereist' USING ERRCODE='55000';
    END IF;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE work_request_id=p_request;
    IF FOUND THEN
        IF (snapshot.original_release_id,snapshot.selected_release_id,snapshot.transition_evidence_id)
           IS DISTINCT FROM (activation.original_release_id,activation.selected_release_id,activation.transition_evidence_id) THEN
            RAISE EXCEPTION 'Lotactivering wijkt af van het gevormde contract' USING ERRCODE='55000';
        END IF;
        cutoff:=snapshot.measurement_cutoff;
    ELSE
        cutoff:=statement_timestamp();
        candidate:=work_request_lot_contract_candidate_locked(p_request,activation.transition_evidence_id,cutoff);
        IF candidate->>'status' IS DISTINCT FROM 'projected'
           OR candidate->'candidate'->>'selected_release_id' IS DISTINCT FROM activation.selected_release_id::text THEN
            RAISE EXCEPTION 'Lotactivering of contractkandidaat is geblokkeerd' USING ERRCODE='55000';
        END IF;
        PERFORM lot_contract_formation_execution_check(candidate->'candidate');
    END IF;
    RETURN work_request_form_lot_contract(p_lot,p_request,p_lot_number,p_reason,p_password,
        p_pc,p_operator,p_registration,activation.transition_evidence_id,cutoff);
END $$;

COMMENT ON FUNCTION execution_work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid) IS
'D142 gateway using durable activation and a server cutoff. Runtime execute remains withheld pending full execution validation.';
REVOKE ALL ON FUNCTION execution_work_request_form_lot_contract(uuid,uuid,text,text,text,uuid,uuid,uuid) FROM PUBLIC;

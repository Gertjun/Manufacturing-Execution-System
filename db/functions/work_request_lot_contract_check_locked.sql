-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION work_request_lot_contract_check_locked(p_request uuid,p_transition_evidence uuid,p_before timestamptz)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; request work_request%ROWTYPE; product uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF current_setting('transaction_isolation')<>'read committed' THEN
        RAISE EXCEPTION 'Lotvorming vereist READ COMMITTED' USING ERRCODE='25001';
    END IF;
    SELECT * INTO request FROM work_request WHERE id=p_request FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Onbekend work request' USING ERRCODE='23503';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=request.production_order_id;
    IF authorization_permits(actor,'execution.lot.create',planning_area_code(request.hierarchy_id),product,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele bevoegdheid om dit lot te vormen' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM batch WHERE id IN (SELECT batch_id FROM job_order WHERE work_request_id=p_request)
        ORDER BY id FOR UPDATE;
    PERFORM 1 FROM job_order WHERE work_request_id=p_request ORDER BY id FOR UPDATE;
    RETURN work_request_lot_contract_preview(p_request,p_transition_evidence,p_before);
END $$;

COMMENT ON FUNCTION work_request_lot_contract_check_locked(uuid,uuid,timestamptz) IS
'Owner-only scoped recheck using 0213 work request, batch, then job locks. Performs no lot or attempt writes and grants no formation authorization.';
REVOKE ALL ON FUNCTION work_request_lot_contract_check_locked(uuid,uuid,timestamptz) FROM PUBLIC;

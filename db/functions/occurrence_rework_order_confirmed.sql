-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION occurrence_rework_order_confirmed(
    batch_number text, step_code text, revision_id uuid, snapshot_id uuid, registration_id uuid,
    reason text, request_id uuid, password text
) RETURNS TABLE(status text, order_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    actor uuid := execution_transaction_actor();
    target_id uuid;
    auth text;
BEGIN
    SELECT id INTO target_id FROM batch WHERE batchnummer=batch_number FOR UPDATE;
    IF NOT FOUND OR NOT rework_order_permission(actor,target_id,NULL) THEN
        RETURN QUERY SELECT 'denied'::text,NULL::uuid;
        RETURN;
    END IF;
    PERFORM 1 FROM job_order j WHERE j.batch_id=target_id FOR UPDATE;
    PERFORM 1 FROM control_recipe c WHERE c.batch_id=target_id FOR UPDATE;
    IF control_recipe_repeats_step(control_recipe_current_revision(target_id)) THEN
        RAISE EXCEPTION 'Herhaalde staptoepassingen zijn nog niet vrijgegeven' USING ERRCODE='55000';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM control_recipe_step s WHERE s.id=snapshot_id AND s.processtap_code=step_code) THEN
        RAISE EXCEPTION 'Processtapcode past niet bij geselecteerde recepttoepassing' USING ERRCODE='23514';
    END IF;
    auth := work_release_authenticate(actor,password);
    IF auth <> 'ok' THEN
        RETURN QUERY SELECT auth,NULL::uuid;
        RETURN;
    END IF;
    RETURN QUERY SELECT 'created'::text,control_recipe_occurrence_rework_order(
        target_id,revision_id,snapshot_id,registration_id,reason,request_id);
END $$;

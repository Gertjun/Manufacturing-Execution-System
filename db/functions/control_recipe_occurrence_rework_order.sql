-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION control_recipe_occurrence_rework_order(
    batch_id uuid, revision_id uuid, snapshot_id uuid, registration_id uuid, reason text, request_id uuid DEFAULT NULL
) RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE
    actor uuid := execution_transaction_actor();
    target_batch batch%ROWTYPE;
    target_step control_recipe_step%ROWTYPE;
    order_id uuid;
BEGIN
    IF nullif(btrim(reason),'') IS NULL OR char_length(btrim(reason)) > 500 THEN
        RAISE EXCEPTION 'Geef de reden van de herbewerking' USING ERRCODE='22023';
    END IF;
    SELECT * INTO target_batch FROM batch b WHERE b.id=batch_id FOR UPDATE;
    IF NOT FOUND OR NOT rework_order_permission(actor,target_batch.id,NULL) THEN
        RAISE EXCEPTION 'Geen actuele MES-herbewerkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    PERFORM 1 FROM job_order j WHERE j.batch_id=target_batch.id FOR UPDATE;
    PERFORM 1 FROM control_recipe c WHERE c.batch_id=target_batch.id FOR UPDATE;
    IF target_batch.status <> 'in_productie' THEN
        RAISE EXCEPTION 'Batch staat niet in productie; herwerk vereist een geldige uitvoeringsstatus' USING ERRCODE='55000';
    END IF;
    IF revision_id IS NULL OR revision_id IS DISTINCT FROM control_recipe_current_revision(target_batch.id) THEN
        RAISE EXCEPTION 'Control Recipe-revisie is ondertussen gewijzigd' USING ERRCODE='40001';
    END IF;
    SELECT * INTO target_step FROM control_recipe_step s WHERE s.id=snapshot_id
      AND s.revision_id=control_recipe_occurrence_rework_order.revision_id AND s.execution_level='batch';
    IF NOT FOUND OR NOT EXISTS (
        SELECT 1 FROM control_recipe_occurrence_progress(target_batch.id,revision_id) p
         WHERE p.snapshot_id=target_step.id AND p.last_registration_id=registration_id AND p.state='done'
    ) THEN
        RAISE EXCEPTION 'Herbewerking vereist de laatst geldig afgeronde poging van deze batchtoepassing' USING ERRCODE='23514';
    END IF;
    INSERT INTO herbewerking(id,batch_id,processtap_id,reden,aangemaakt_door)
    VALUES (coalesce(request_id,gen_random_uuid()),target_batch.id,target_step.processtap_id,btrim(reason),actor) RETURNING id INTO order_id;
    INSERT INTO rework_order_application VALUES (order_id,target_step.id,registration_id);
    RETURN order_id;
END $$;

REVOKE ALL ON FUNCTION control_recipe_occurrence_rework_order(uuid,uuid,uuid,uuid,text,uuid) FROM PUBLIC;

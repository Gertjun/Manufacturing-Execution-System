-- Internal occurrence-bound rework. Runtime release and package gates stay in force.
SET search_path = fabriek, public;

CREATE TABLE rework_order_application (
    order_id uuid PRIMARY KEY REFERENCES herbewerking(id),
    requested_snapshot_id uuid NOT NULL REFERENCES control_recipe_step(id),
    source_registration_id uuid NOT NULL REFERENCES stapregistratie(id)
);
COMMENT ON TABLE rework_order_application IS
    'Immutable order evidence for rework of an exact batch occurrence. Older orders have no inferred identity.';
CREATE TRIGGER rework_order_application_immutable BEFORE UPDATE OR DELETE ON rework_order_application
FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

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

REVOKE ALL ON rework_order_application FROM PUBLIC;
REVOKE ALL ON FUNCTION control_recipe_occurrence_rework_order(uuid,uuid,uuid,uuid,text,uuid) FROM PUBLIC;

DO $rework$
DECLARE definition text; updated text; change record;
BEGIN
    definition := pg_get_functiondef('fabriek.controleer_stapregistratie()'::regprocedure);
    FOR change IN SELECT * FROM (VALUES
        ($old$    IF v_repeated AND (FOUND OR NEW.herbewerking_start OR NEW.poging>1) THEN
        RAISE EXCEPTION 'Herbewerking van herhaalde staptoepassingen is nog niet ondersteund' USING ERRCODE='55000';
    END IF;
    IF FOUND THEN$old$,
         $new$    IF FOUND THEN
        IF (v_repeated OR EXISTS (SELECT 1 FROM rework_order_application x WHERE x.order_id=v_opdracht.id))
           AND NOT EXISTS (
               SELECT 1 FROM rework_order_application x
               JOIN control_recipe_occurrence_progress(NEW.batch_id,v_revision) p ON p.snapshot_id=x.requested_snapshot_id
               WHERE x.order_id=v_opdracht.id AND p.snapshot_id=NEW.control_recipe_step_id
                 AND p.last_registration_id=x.source_registration_id AND p.state='done'
           ) THEN
            RAISE EXCEPTION 'Herbewerkingsopdracht past niet bij de huidige batchtoepassing en poging' USING ERRCODE='55000';
        END IF;$new$),
        ($old$    -- Wacht de batch of het lot op Kwaliteit,$old$,
         $new$    IF v_repeated AND (
        (NEW.herbewerking_start AND NOT EXISTS (
            SELECT 1 FROM herbewerking h JOIN rework_order_application x ON x.order_id=h.id
             WHERE h.batch_id=NEW.batch_id AND h.status='open' AND x.requested_snapshot_id=NEW.control_recipe_step_id
        )) OR
        (NOT NEW.herbewerking_start AND NEW.poging>1 AND NOT EXISTS (
            SELECT 1 FROM control_recipe_occurrence_progress(NEW.batch_id,v_revision) p
             WHERE p.snapshot_id=NEW.control_recipe_step_id AND p.state='rework_invalidated'
        ))
    ) THEN
        RAISE EXCEPTION 'Herbewerking van herhaalde staptoepassingen vereist een geldige toepassingsopdracht of ongeldige voortgang' USING ERRCODE='55000';
    END IF;

    -- Wacht de batch of het lot op Kwaliteit,$new$),
        ($old$IF v_previous_snapshot IS NOT NULL AND NOT control_recipe_occurrence_done(NEW.batch_id,v_previous_snapshot) THEN$old$,
         $new$IF v_previous_snapshot IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM control_recipe_occurrence_progress(NEW.batch_id,v_revision) p
             WHERE p.snapshot_id=v_previous_snapshot AND p.state='done'
        ) THEN$new$)
    ) AS edits(anchor,replacement) LOOP
        updated := replace(definition,change.anchor,change.replacement);
        IF updated=definition THEN RAISE EXCEPTION '0210: expected rework anchor is missing'; END IF;
        definition := updated;
    END LOOP;
    EXECUTE definition;
END $rework$;

CREATE FUNCTION rework_application_choices(batch_number text)
RETURNS TABLE(step_code text, application jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT s.processtap_code,
           CASE WHEN p.state='done' AND NOT control_recipe_repeats_step(r.id) AND b.status='in_productie' THEN
               jsonb_build_object('revision_id',r.id,'snapshot_id',s.id,'registration_id',p.last_registration_id)
           END
      FROM batch b JOIN control_recipe_revision r ON r.id=control_recipe_current_revision(b.id)
      JOIN control_recipe_step s ON s.revision_id=r.id AND s.execution_level='batch'
      LEFT JOIN control_recipe_occurrence_progress(b.id,r.id) p ON p.snapshot_id=s.id
     WHERE b.batchnummer=batch_number AND b.status='in_productie' AND rework_order_permission(execution_transaction_actor(),b.id,NULL)
$$;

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

REVOKE ALL ON FUNCTION rework_application_choices(text),
    occurrence_rework_order_confirmed(text,text,uuid,uuid,uuid,text,uuid,text) FROM PUBLIC;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
        GRANT EXECUTE ON FUNCTION rework_application_choices(text),
            occurrence_rework_order_confirmed(text,text,uuid,uuid,uuid,text,uuid,text) TO mes_app;
    END IF;
END $$;

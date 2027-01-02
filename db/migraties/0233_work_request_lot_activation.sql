-- D142: append-only server-side activation for an exact release or confirmed transition.
SET search_path=fabriek,public;

CREATE TABLE work_request_lot_activation (
    work_request_id uuid PRIMARY KEY REFERENCES work_request(id),
    original_release_id uuid NOT NULL REFERENCES recipe_release(id),
    selected_release_id uuid NOT NULL REFERENCES recipe_release(id),
    transition_evidence_id uuid UNIQUE REFERENCES work_request_lot_transition_evidence(id),
    activated_by uuid NOT NULL REFERENCES gebruiker(id),
    activated_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(activated_at)),
    CHECK ((original_release_id=selected_release_id)=(transition_evidence_id IS NULL))
);
COMMENT ON TABLE work_request_lot_activation IS
'Durable server-side routing for an explicitly configured norm or personally confirmed transition. No historical backfill.';
CREATE TRIGGER work_request_lot_activation_immutable BEFORE UPDATE OR DELETE ON work_request_lot_activation
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

CREATE FUNCTION work_request_lot_activate_new() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    -- Before cutover, existing planning clients can still create work on
    -- historical unconfigured norms. Configured norms always require D142.
    IF EXISTS (
        SELECT 1 FROM recipe_release r WHERE r.id=NEW.norm_recipe_release_id AND (
            EXISTS (SELECT 1 FROM recipe_lot_formation f WHERE f.recipe_version_id=r.recipe_version_id)
            OR EXISTS (SELECT 1 FROM recipe_lot_parameter_scale s WHERE s.recipe_version_id=r.recipe_version_id))
    ) THEN
        INSERT INTO work_request_lot_activation(work_request_id,original_release_id,selected_release_id,activated_by)
        VALUES (NEW.id,NEW.norm_recipe_release_id,NEW.norm_recipe_release_id,NEW.created_by);
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_request_lot_activate_new AFTER INSERT ON work_request
    FOR EACH ROW EXECUTE FUNCTION work_request_lot_activate_new();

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

DO $boundary$
DECLARE definition text; updated text;
BEGIN
    definition:=pg_get_functiondef('fabriek.work_request_form_lot(uuid,uuid,text,text,text,uuid,uuid,uuid)'::regprocedure);
    updated:=replace(definition,
        '    IF EXISTS (SELECT 1 FROM lot_contract_snapshot x WHERE x.lot_id=p_lot OR x.work_request_id=w.id) THEN',
        '    IF EXISTS (SELECT 1 FROM lot_contract_snapshot x WHERE x.lot_id=p_lot OR x.work_request_id=w.id)
       OR EXISTS (SELECT 1 FROM work_request_lot_activation a WHERE a.work_request_id=w.id) THEN');
    IF updated=definition THEN RAISE EXCEPTION '0233: expected formation boundary missing'; END IF;
    EXECUTE updated;
END $boundary$;

REVOKE ALL ON work_request_lot_activation FROM PUBLIC;
REVOKE ALL ON FUNCTION work_request_lot_activate_new(),work_request_lot_activate_transition(uuid,uuid) FROM PUBLIC;

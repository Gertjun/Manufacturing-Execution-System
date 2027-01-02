-- Migratie 0199: onveranderlijk bewijs van oorspronkelijk expliciet startverzoek.
SET search_path = fabriek, public;
CREATE TABLE execution_occurrence_request (
    registration_id uuid PRIMARY KEY REFERENCES stapregistratie(id),
    requested_revision_id uuid NOT NULL REFERENCES control_recipe_revision(id),
    requested_step_id uuid NOT NULL REFERENCES control_recipe_step(id),
    actor_id uuid NOT NULL REFERENCES gebruiker(id),
    workstation_id uuid NOT NULL REFERENCES pc(id)
);
CREATE TRIGGER execution_occurrence_request_immutable BEFORE UPDATE OR DELETE ON execution_occurrence_request
FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();
REVOKE ALL ON execution_occurrence_request FROM PUBLIC;
CREATE OR REPLACE FUNCTION execution_occurrence_start(p_code text,p_batch uuid,p_revision uuid,p_step uuid,
    p_pc uuid,p_operator uuid,p_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; reg uuid; evidence execution_occurrence_request%ROWTYPE; kind text;
BEGIN
    actor:=execution_transaction_actor();
    IF p_id IS NULL OR NOT EXISTS (SELECT 1 FROM operator WHERE id=p_operator AND gebruiker_id=actor AND actief)
       OR NOT EXISTS (SELECT 1 FROM pc WHERE id=p_pc AND actief) THEN
        RAISE EXCEPTION 'Persoonlijke operator, registratie-ID en actief werkstation vereist' USING ERRCODE='42501';
    END IF;
    SELECT s.soort INTO kind FROM control_recipe_step x JOIN processtap s ON s.id=x.processtap_id
     WHERE x.id=p_step AND x.revision_id=p_revision AND s.code=p_code;
    IF NOT FOUND THEN RAISE EXCEPTION 'Processtapcode past niet bij geselecteerde recepttoepassing' USING ERRCODE='23514'; END IF;
    -- Serialize duplicate requests on the batch before reading request evidence.
    PERFORM 1 FROM batch WHERE id=p_batch FOR UPDATE;
    IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM batch b WHERE b.id=p_batch AND
        authorization_permits(actor,CASE WHEN kind='keuring' THEN 'inspection.start' ELSE 'execution.start' END,NULL,b.product_id,NULL)) THEN
        RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF EXISTS (SELECT 1 FROM stapregistratie WHERE id=p_id) THEN
        SELECT * INTO evidence FROM execution_occurrence_request WHERE registration_id=p_id;
        IF NOT FOUND OR evidence.requested_revision_id IS DISTINCT FROM p_revision
          OR evidence.requested_step_id IS DISTINCT FROM p_step OR evidence.actor_id IS DISTINCT FROM actor
          OR evidence.workstation_id IS DISTINCT FROM p_pc
          OR NOT EXISTS (SELECT 1 FROM stapregistratie a JOIN processtap s ON s.id=a.processtap_id
              WHERE a.id=p_id AND a.batch_id=p_batch AND a.lot_id IS NULL AND s.code=p_code AND a.operator_id=p_operator) THEN
            RAISE EXCEPTION 'Dit id hoort bij een ander startverzoek' USING ERRCODE='23514';
        END IF;
        RETURN p_id;
    END IF;
    reg:=control_recipe_occurrence_start(p_batch,p_revision,p_step,p_pc,p_operator,p_id);
    INSERT INTO execution_occurrence_request VALUES(reg,p_revision,p_step,actor,p_pc);
    RETURN reg;
END $$;
REVOKE ALL ON FUNCTION execution_occurrence_start(text,uuid,uuid,uuid,uuid,uuid,uuid) FROM PUBLIC;
DO $$ BEGIN
 IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname='mes_app') THEN
   REVOKE ALL ON execution_occurrence_request FROM mes_app;
 END IF;
END $$;

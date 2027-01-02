-- WP5.3: exact lot application/registration/attempt evidence.
-- Keep existing operational lot path and legacy step-code uniqueness untouched.
SET search_path=fabriek,public;

CREATE TABLE lot_contract_attempt (
    registration_id uuid PRIMARY KEY REFERENCES stapregistratie(id),
    application_id uuid NOT NULL REFERENCES lot_contract_application(id),
    attempt_no integer NOT NULL CHECK (attempt_no>0),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(recorded_at)),
    UNIQUE (application_id,attempt_no)
);
COMMENT ON TABLE lot_contract_attempt IS
'Append-only exact lot application and attempt evidence; no inferred historical mapping or operational activation.';

CREATE FUNCTION lot_contract_attempts(p_application uuid)
RETURNS TABLE(registration_count bigint,max_attempt integer,next_attempt integer,
              unresolved_history boolean,open_attempt boolean)
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    WITH target AS (
        SELECT a.id,a.lot_id,(a.application->>'step_id')::uuid AS step_id
        FROM lot_contract_application a WHERE a.id=p_application
    ), evidence AS (
        SELECT x.attempt_no,r.status
        FROM target t JOIN lot_contract_attempt x ON x.application_id=t.id
        JOIN stapregistratie r ON r.id=x.registration_id
        WHERE r.lot_id=t.lot_id AND r.batch_id IS NULL
          AND r.processtap_id=t.step_id AND r.poging=x.attempt_no
    ), history AS (
        SELECT EXISTS (
            SELECT 1 FROM stapregistratie r
            WHERE r.lot_id=t.lot_id AND r.processtap_id=t.step_id
              AND NOT EXISTS (
                  SELECT 1 FROM lot_contract_attempt x JOIN lot_contract_application a ON a.id=x.application_id
                  WHERE x.registration_id=r.id AND a.lot_id=t.lot_id
                    AND (a.application->>'step_id')::uuid=t.step_id AND x.attempt_no=r.poging
              )
        ) AS unresolved FROM target t
    ), counts AS (
        SELECT count(*) AS n,max(attempt_no) AS last_attempt,
               coalesce(bool_or(status='open'),false) AS is_open FROM evidence
    )
    SELECT c.n,c.last_attempt,
           CASE WHEN NOT h.unresolved AND NOT c.is_open
                     AND c.n=coalesce(c.last_attempt,0) AND coalesce(c.last_attempt,0)<2147483647
                THEN coalesce(c.last_attempt,0)+1 END,
           h.unresolved,c.is_open
    FROM counts c CROSS JOIN history h
$$;
COMMENT ON FUNCTION lot_contract_attempts(uuid) IS
'Internal exact attempt history only. Unknown same-step history, gaps or open attempt block next number; never a start authorization.';

CREATE FUNCTION lot_contract_attempt_insert_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE target lot_contract_application%ROWTYPE; snapshot lot_contract_snapshot%ROWTYPE;
    registration stapregistratie%ROWTYPE; prior_count bigint; prior_max integer; prior_open boolean;
BEGIN
    SELECT * INTO target FROM lot_contract_application WHERE id=NEW.application_id;
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=target.lot_id FOR UPDATE;
    SELECT * INTO registration FROM stapregistratie WHERE id=NEW.registration_id;
    IF snapshot.lot_id IS NULL OR registration.id IS NULL
       OR registration.lot_id IS DISTINCT FROM snapshot.lot_id OR registration.batch_id IS NOT NULL
       OR registration.processtap_id::text IS DISTINCT FROM target.application->>'step_id'
       OR registration.poging IS DISTINCT FROM NEW.attempt_no
       OR registration.gestart_op<snapshot.measurement_cutoff THEN
        RAISE EXCEPTION 'Lotpoging past niet bij exacte toepassing en registratie' USING ERRCODE='23514';
    END IF;
    IF (NEW.registration_id=snapshot.formation_registration_id) IS DISTINCT FROM
       (target.recipe_binding_id=snapshot.formation_binding_id AND NEW.attempt_no=1) THEN
        RAISE EXCEPTION 'Lotpoging wijkt af van de exacte vormingsregistratie' USING ERRCODE='23514';
    END IF;
    IF EXISTS (SELECT 1 FROM lot_contract_attempt WHERE registration_id=NEW.registration_id
               OR (application_id=NEW.application_id AND attempt_no=NEW.attempt_no)) THEN
        RAISE EXCEPTION 'Dubbele lotpoging of registratie' USING ERRCODE='23505';
    END IF;
    IF EXISTS (
        SELECT 1 FROM stapregistratie r WHERE r.lot_id=target.lot_id
          AND r.processtap_id=registration.processtap_id AND r.id<>registration.id
          AND NOT EXISTS (
              SELECT 1 FROM lot_contract_attempt x JOIN lot_contract_application a ON a.id=x.application_id
              WHERE x.registration_id=r.id AND a.lot_id=target.lot_id
                AND a.application->>'step_id'=registration.processtap_id::text AND x.attempt_no=r.poging
          )
    ) THEN
        RAISE EXCEPTION 'Onbekende lotpoginghistorie' USING ERRCODE='23514';
    END IF;
    SELECT count(*),max(x.attempt_no),coalesce(bool_or(r.status='open'),false)
      INTO prior_count,prior_max,prior_open
      FROM lot_contract_attempt x JOIN stapregistratie r ON r.id=x.registration_id
      WHERE x.application_id=NEW.application_id;
    IF prior_open OR prior_count<>coalesce(prior_max,0)
       OR NEW.attempt_no::bigint<>coalesce(prior_max,0)::bigint+1 THEN
        RAISE EXCEPTION 'Lotpoging vereist een aaneengesloten afgesloten historie' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lot_contract_attempt_insert BEFORE INSERT ON lot_contract_attempt
    FOR EACH ROW EXECUTE FUNCTION lot_contract_attempt_insert_guard();
CREATE TRIGGER lot_contract_attempt_immutable BEFORE UPDATE OR DELETE ON lot_contract_attempt
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

CREATE FUNCTION lot_contract_formation_attempt_capture(p_lot uuid)
RETURNS uuid LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE snapshot lot_contract_snapshot%ROWTYPE; target uuid; existing lot_contract_attempt%ROWTYPE;
BEGIN
    SELECT * INTO snapshot FROM lot_contract_snapshot WHERE lot_id=p_lot FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Geen bewezen lotcontract voor vormingspoging' USING ERRCODE='23514';
    END IF;
    SELECT id INTO target FROM lot_contract_application
      WHERE lot_id=p_lot AND recipe_binding_id=snapshot.formation_binding_id;
    IF target IS NULL OR (SELECT count(*) FROM lot_contract_application WHERE lot_id=p_lot)
          <>jsonb_array_length(snapshot.evidence->'candidate'->'lot_applications') THEN
        RAISE EXCEPTION 'Geen volledige bevroren lottoepassingen' USING ERRCODE='23514';
    END IF;
    SELECT * INTO existing FROM lot_contract_attempt WHERE registration_id=snapshot.formation_registration_id;
    IF FOUND THEN
        IF existing.application_id IS DISTINCT FROM target OR existing.attempt_no<>1 THEN
            RAISE EXCEPTION 'Afwijkend bewijs voor vormingspoging' USING ERRCODE='23514';
        END IF;
        RETURN existing.registration_id;
    END IF;
    INSERT INTO lot_contract_attempt(registration_id,application_id,attempt_no)
      VALUES (snapshot.formation_registration_id,target,1);
    RETURN snapshot.formation_registration_id;
END $$;
COMMENT ON FUNCTION lot_contract_formation_attempt_capture(uuid) IS
'Internal exact formation link from snapshot only. Identical replay preserves registration; no historical inference or runtime authorization.';

REVOKE ALL ON lot_contract_attempt FROM PUBLIC;
REVOKE ALL ON FUNCTION lot_contract_attempts(uuid),lot_contract_attempt_insert_guard(),
    lot_contract_formation_attempt_capture(uuid) FROM PUBLIC;
DO $$
DECLARE login text;
BEGIN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
            EXECUTE format('REVOKE ALL ON lot_contract_attempt FROM %I',login);
            EXECUTE format('REVOKE ALL ON FUNCTION lot_contract_attempts(uuid),lot_contract_attempt_insert_guard(),lot_contract_formation_attempt_capture(uuid) FROM %I',login);
        END IF;
    END LOOP;
END $$;

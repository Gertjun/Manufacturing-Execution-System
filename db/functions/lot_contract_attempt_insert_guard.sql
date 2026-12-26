-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.lot_contract_attempt_insert_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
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
    IF coalesce(NEW.registration_id=snapshot.formation_registration_id,false) IS DISTINCT FROM
       coalesce(target.recipe_binding_id=snapshot.formation_binding_id AND NEW.attempt_no=1,false) THEN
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
END $function$;

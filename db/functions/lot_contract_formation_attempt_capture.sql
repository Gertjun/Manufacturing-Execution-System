-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

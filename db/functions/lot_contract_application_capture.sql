-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_contract_application_capture(p_lot uuid)
RETURNS integer LANGUAGE plpgsql VOLATILE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE expected jsonb; existing jsonb; inserted_count integer;
BEGIN
    -- Serializes capture for one exact snapshot, never reconstructs an older lot.
    SELECT s.evidence->'candidate'->'lot_applications' INTO expected
      FROM lot_contract_snapshot s WHERE s.lot_id=p_lot FOR UPDATE;
    IF jsonb_typeof(expected) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Geen bewezen lotprocedure voor dit lot' USING ERRCODE='23514';
    END IF;
    IF jsonb_array_length(expected)=0 THEN
        RAISE EXCEPTION 'Geen bewezen lotprocedure voor dit lot' USING ERRCODE='23514';
    END IF;
    SELECT jsonb_agg(a.application ORDER BY a.position) INTO existing
      FROM lot_contract_application a WHERE a.lot_id=p_lot;
    IF existing IS NOT NULL THEN
        IF existing IS DISTINCT FROM expected OR EXISTS (
            SELECT 1 FROM lot_contract_application a WHERE a.lot_id=p_lot
              AND a.application IS DISTINCT FROM (expected->(a.position-1))
        ) THEN
            RAISE EXCEPTION 'Onvolledige of afwijkende lottoepassingen' USING ERRCODE='23514';
        END IF;
        RETURN jsonb_array_length(expected);
    END IF;
    INSERT INTO lot_contract_application(lot_id,recipe_occurrence_id,recipe_binding_id,position,application)
    SELECT p_lot,(x.item->>'occurrence_id')::uuid,(x.item->>'source_step_id')::uuid,x.ordinal::integer,x.item
      FROM jsonb_array_elements(expected) WITH ORDINALITY AS x(item,ordinal) ORDER BY x.ordinal;
    GET DIAGNOSTICS inserted_count=ROW_COUNT;
    RETURN inserted_count;
END $$;

COMMENT ON FUNCTION lot_contract_application_capture(uuid) IS
'Internal all-or-nothing capture from the exact lot snapshot; identical replay retains identities; partial evidence blocks. No legacy fallback or runtime grant.';
REVOKE ALL ON FUNCTION lot_contract_application_capture(uuid),lot_contract_application_insert_guard() FROM PUBLIC;

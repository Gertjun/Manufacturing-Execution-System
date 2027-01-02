-- WP5.3: stable identities for applications in the frozen lot procedure.
-- Internal owner-only foundation; no operational activation or historical backfill.
SET search_path=fabriek,public;

CREATE TABLE lot_contract_application (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    lot_id uuid NOT NULL REFERENCES lot_contract_snapshot(lot_id),
    recipe_occurrence_id uuid NOT NULL REFERENCES recipe_procedural_element(id),
    recipe_binding_id uuid NOT NULL REFERENCES recipe_step_binding(id),
    position integer NOT NULL CHECK (position>0),
    application jsonb NOT NULL CHECK (jsonb_typeof(application)='object'),
    recorded_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK (isfinite(recorded_at)),
    UNIQUE (lot_id,recipe_occurrence_id),
    UNIQUE (lot_id,recipe_binding_id),
    UNIQUE (lot_id,position)
);
COMMENT ON TABLE lot_contract_application IS
'Stable lot-scoped application identity and exact frozen procedure projection. Process step codes are not application keys. No operational writer in 0229.';

CREATE FUNCTION lot_contract_application_insert_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE expected jsonb; selected_version uuid;
BEGIN
    SELECT s.recipe_version_id,x.item INTO selected_version,expected
      FROM lot_contract_snapshot s
      CROSS JOIN LATERAL jsonb_array_elements(s.evidence->'candidate'->'lot_applications')
          WITH ORDINALITY AS x(item,ordinal)
      WHERE s.lot_id=NEW.lot_id AND x.ordinal=NEW.position;
    IF expected IS NULL OR NEW.application IS DISTINCT FROM expected
       OR expected->>'occurrence_id' IS DISTINCT FROM NEW.recipe_occurrence_id::text
       OR expected->>'source_step_id' IS DISTINCT FROM NEW.recipe_binding_id::text
       OR NOT EXISTS (
           SELECT 1 FROM recipe_step_binding b
           WHERE b.id=NEW.recipe_binding_id AND b.recipe_version_id=selected_version
             AND b.procedural_element_id=NEW.recipe_occurrence_id AND b.execution_level='lot'
             AND b.processtap_id::text=expected->>'step_id'
             AND b.processtap_code=expected->>'step_code'
       ) THEN
        RAISE EXCEPTION 'Lottoepassing wijkt af van het bevroren lotcontract' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER lot_contract_application_insert BEFORE INSERT ON lot_contract_application
    FOR EACH ROW EXECUTE FUNCTION lot_contract_application_insert_guard();
CREATE TRIGGER lot_contract_application_immutable BEFORE UPDATE OR DELETE ON lot_contract_application
    FOR EACH ROW EXECUTE FUNCTION control_recipe_immutable();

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
REVOKE ALL ON lot_contract_application FROM PUBLIC;
REVOKE ALL ON FUNCTION lot_contract_application_capture(uuid),lot_contract_application_insert_guard() FROM PUBLIC;
DO $$
DECLARE login text;
BEGIN
    FOREACH login IN ARRAY ARRAY['mes_app','batchgui_app'] LOOP
        IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname=login) THEN
            EXECUTE format('REVOKE ALL ON lot_contract_application FROM %I',login);
            EXECUTE format('REVOKE ALL ON FUNCTION lot_contract_application_capture(uuid),lot_contract_application_insert_guard() FROM %I',login);
        END IF;
    END LOOP;
END $$;

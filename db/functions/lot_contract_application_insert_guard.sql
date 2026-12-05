-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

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

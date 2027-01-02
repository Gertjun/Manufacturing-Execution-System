-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION lot_contract_snapshot_parameter_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE contract jsonb:=NEW.evidence->'candidate'; expected jsonb;
BEGIN
    expected:=lot_procedure_parameter_identities(NEW.selected_release_id);
    IF expected IS NULL
       OR contract->'parameter_identities' IS DISTINCT FROM expected
       OR contract->'parameters' IS DISTINCT FROM lot_procedure_parameters(NEW.selected_release_id,NULL)
       OR contract->'lot_applications' IS DISTINCT FROM
          (lot_procedure_structure(NEW.selected_release_id,NULL)->'lot_steps') THEN
        RAISE EXCEPTION 'Onvolledig of afwijkend bevroren lotparameterbewijs' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION lot_contract_snapshot_parameter_guard(),
    lot_contract_frozen_application_parameters(jsonb,integer,jsonb),
    lot_contract_registration_parameters(uuid),lot_contract_registration_field(uuid,uuid) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bevroren vereisten (instructies, personeel) van de lotfase van een registratie.
CREATE OR REPLACE FUNCTION lot_contract_registration_requirements(p_reg uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT s.evidence->'candidate'->'requirements'->'requirements'->'applications'->(a.position-1)
      FROM lot_contract_attempt t JOIN lot_contract_application a ON a.id=t.application_id
      JOIN lot_contract_snapshot s ON s.lot_id=a.lot_id
     WHERE t.registration_id=p_reg
$$;

COMMENT ON FUNCTION lot_contract_registration_requirements(uuid) IS
'D148: frozen instructions and personnel requirements of the lot phase of one exact lot registration; NULL when not a lot contract registration.';
REVOKE ALL ON FUNCTION lot_contract_registration_requirements(uuid),lot_contract_step_instructions(uuid) FROM PUBLIC;

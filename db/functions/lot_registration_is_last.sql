-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Is deze registratie de laatste stap van het lot?
CREATE FUNCTION lot_registration_is_last(p_reg uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE WHEN EXISTS (SELECT 1 FROM lot_contract_attempt x WHERE x.registration_id=p_reg)
        THEN (SELECT a.position=(SELECT max(o.position) FROM lot_contract_application o WHERE o.lot_id=a.lot_id)
                FROM lot_contract_attempt x JOIN lot_contract_application a ON a.id=x.application_id WHERE x.registration_id=p_reg)
        ELSE (SELECT r.processtap_id=lot_execution_last(r.lot_id) FROM stapregistratie r WHERE r.id=p_reg) END
$$;

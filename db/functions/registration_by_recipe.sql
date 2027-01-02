-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Hoort deze registratie bij een Control Recipe of een bevroren lotcontract?
CREATE FUNCTION registration_by_recipe(p_registration uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT EXISTS (SELECT 1 FROM control_recipe_execution_link x WHERE x.stapregistratie_id=p_registration)
        OR EXISTS (SELECT 1 FROM lot_contract_attempt x WHERE x.registration_id=p_registration)
$$;

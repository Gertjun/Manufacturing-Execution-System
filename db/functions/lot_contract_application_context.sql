-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION lot_contract_application_context(p_application uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,public,pg_temp AS $$
    SELECT lot_contract_context_on(p_application,NULL)
$$;

REVOKE ALL ON FUNCTION lot_contract_application_context(uuid) FROM PUBLIC;
COMMENT ON FUNCTION lot_contract_application_context(uuid) IS 'Receptgegevens van een lotstap vóór de start, uit het bevroren lotcontract, voor het offline werkpakket (#182, D176). NULL is niet aantoonbaar.';

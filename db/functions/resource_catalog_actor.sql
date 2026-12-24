-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen expliciet globale grants; geen impliciete interpretatie van legacy-scopes.
CREATE FUNCTION resource_catalog_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'resource.catalog.manage',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele globale middelenbeheerbevoegdheid' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;

REVOKE ALL ON FUNCTION resource_catalog_actor(),resource_class_create(text,text),resource_class_rename(uuid,integer,text) FROM PUBLIC;

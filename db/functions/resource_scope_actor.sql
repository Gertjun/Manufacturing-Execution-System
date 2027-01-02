-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION resource_scope_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    IF authorization_permits(actor,'resource.scope.manage',NULL,NULL,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen globale persoonlijke scopemappingbevoegdheid' USING ERRCODE='42501';
    END IF;
    RETURN actor;
END $$;

REVOKE ALL ON FUNCTION resource_scope_actor(),resource_area_scope_create(text,uuid),
    resource_equipment_scope_create(text,uuid) FROM PUBLIC;

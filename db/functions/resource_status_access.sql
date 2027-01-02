-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION resource_status_access() RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    RETURN coalesce(authorization_permits(actor,'resource.status.manage',NULL,NULL,NULL),false)
        OR coalesce(authorization_permits(actor,'resource.status.read',NULL,NULL,NULL),false)
        OR EXISTS(SELECT 1 FROM equipment e WHERE resource_status_visible(actor,e.id) IS TRUE);
END $$;

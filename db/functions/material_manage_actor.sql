-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een materiaal kan in meerdere producten gebruikt worden. Tot expliciete
-- materiaal-scope bestaat, vereist beheer een globale engineeringgrant.
CREATE FUNCTION material_manage_actor() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,'material.definition.manage',NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-materiaalbeheerbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;

REVOKE ALL ON FUNCTION material_manage_actor(),material_create_class(text,text),
 material_create_definition(text,text,uuid,text,uuid,uuid),
 material_append_version(uuid,integer,text,uuid,text),material_list() FROM PUBLIC;

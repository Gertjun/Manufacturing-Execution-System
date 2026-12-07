-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alle conceptmutaties gebruiken dezelfde lock, actuele bevoegdheid en
-- verwachte change_no als procedure en header. Geen dynamische SQL.
CREATE OR REPLACE FUNCTION recipe_draft_actor(p_product uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 IF p_product IS NULL OR authorization_permits(actor,'recipe.draft.manage',NULL,p_product,NULL) IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-receptbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;

REVOKE ALL ON FUNCTION recipe_draft_actor(uuid),recipe_create(uuid,text,text,text),
 recipe_create_next_version(uuid,integer,text,text),recipe_list(uuid) FROM PUBLIC;

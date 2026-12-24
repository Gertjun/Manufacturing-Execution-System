-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_release_actor(p_product uuid,p_withdraw boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; allowed boolean;
BEGIN
 actor:=execution_transaction_actor();
 allowed:=CASE WHEN p_withdraw THEN
   authorization_permits(actor,'recipe.withdraw.engineering',NULL,p_product,NULL)
   OR authorization_permits(actor,'recipe.withdraw.quality',NULL,p_product,NULL)
 ELSE authorization_permits(actor,'recipe.release',NULL,p_product,NULL) END;
 IF p_product IS NULL OR allowed IS NOT TRUE THEN
   RAISE EXCEPTION 'Geen actuele MES-vrijgave- of intrekkingsbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN actor;
END $$;

REVOKE ALL ON FUNCTION recipe_release_actor(uuid,boolean),recipe_release_insert_guard(),recipe_withdrawal_insert_guard(),
 recipe_release_confirmed(uuid,uuid,integer,timestamptz,text,text),recipe_withdraw_confirmed(uuid,text,text) FROM PUBLIC;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_withdraw_confirmed(p_release uuid,p_reason text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; name text; login record; rel recipe_release%ROWTYPE; product uuid; target uuid;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND OR execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO rel FROM recipe_release WHERE id=p_release;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende vrijgave' USING ERRCODE='23503'; END IF;
 SELECT product_id INTO product FROM master_recipe WHERE id=rel.master_recipe_id;
 PERFORM recipe_release_actor(product,true);
 PERFORM 1 FROM master_recipe WHERE id=rel.master_recipe_id FOR UPDATE;
 PERFORM 1 FROM master_recipe_version WHERE id=rel.recipe_version_id FOR UPDATE;
 IF EXISTS (SELECT 1 FROM recipe_release_withdrawal WHERE release_id=p_release) THEN
   RAISE EXCEPTION 'Vrijgave is al ingetrokken' USING ERRCODE='23505';
 END IF;
 IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Intrekkingsreden vereist' USING ERRCODE='23514'; END IF;
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 INSERT INTO recipe_release_withdrawal(release_id,withdrawn_by,reason)
 VALUES(p_release,actor,p_reason) RETURNING id INTO target;
 UPDATE master_recipe_version SET lifecycle_status='withdrawn' WHERE id=rel.recipe_version_id;
 RETURN jsonb_build_object('status','withdrawn','withdrawal_id',target);
END $$;

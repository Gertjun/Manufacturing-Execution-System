-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- De indiener en beoordelaar komen uitsluitend uit de persoonlijke sessie.
-- Lock het account vóór de receptlock; hergebruik begrensde logincontrole.
-- Retourneer denied/locked zonder uitzondering zodat de caller de
-- geregistreerde inlogpoging kan COMMITten; geen wachtwoord in bewijs.
CREATE FUNCTION recipe_submit_review_confirmed(p_version uuid,p_expected integer,p_baseline_expected integer,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; name text; login record; target uuid;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 target:=recipe_prepare_review_round(p_version,p_expected,p_baseline_expected);
 UPDATE master_recipe_version SET lifecycle_status='in_review' WHERE id=p_version;
 RETURN jsonb_build_object('status','submitted','round_id',target);
END $$;

-- Geen vrijgave of mutatie van goedgekeurde recepten. Intrekken van
-- goedkeuring en expliciete vrijgave volgen in afzonderlijke migratie.
REVOKE ALL ON FUNCTION recipe_submit_review_confirmed(uuid,integer,integer,text),
 recipe_decide_review_confirmed(uuid,integer,text,text,text,text) FROM PUBLIC;

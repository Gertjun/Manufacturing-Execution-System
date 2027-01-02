-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_release_confirmed(p_version uuid,p_round uuid,p_expected integer,p_effective timestamptz,p_reason text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; name text; login record; recipe uuid; product uuid; v master_recipe_version%ROWTYPE; r recipe_review_round%ROWTYPE; target uuid; stamp timestamptz;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND OR execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT m.id,m.product_id INTO recipe,product FROM master_recipe_version x JOIN master_recipe m ON m.id=x.master_recipe_id WHERE x.id=p_version;
 PERFORM recipe_release_actor(product,false);
 PERFORM 1 FROM master_recipe WHERE id=recipe FOR UPDATE;
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 SELECT * INTO r FROM recipe_review_round WHERE id=p_round AND recipe_version_id=p_version;
 IF NOT FOUND OR v.lifecycle_status<>'approved' OR v.change_no IS DISTINCT FROM p_expected OR r.change_no<>v.change_no THEN
   RAISE EXCEPTION 'Actuele goedgekeurde MBR-ronde vereist' USING ERRCODE='40001';
 END IF;
 IF actor=ANY(r.contributors) THEN RAISE EXCEPTION 'Onafhankelijke persoonlijke vrijgever vereist' USING ERRCODE='42501'; END IF;
 IF btrim(coalesce(p_reason,''))='' OR (p_effective IS NOT NULL AND (NOT isfinite(p_effective) OR p_effective<clock_timestamp())) THEN
   RAISE EXCEPTION 'Reden en niet-teruggedateerde ingangsdatum vereist' USING ERRCODE='23514';
 END IF;
 PERFORM recipe_assert_release_content(p_version);
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 stamp:=clock_timestamp();
 INSERT INTO recipe_release(master_recipe_id,recipe_version_id,round_id,effective_from,released_at,released_by,reason)
 VALUES(recipe,p_version,p_round,coalesce(p_effective,stamp),stamp,actor,p_reason) RETURNING id INTO target;
 UPDATE master_recipe_version SET lifecycle_status='released' WHERE id=p_version;
 RETURN jsonb_build_object('status','released','release_id',target);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_decide_review_confirmed(p_round uuid,p_expected integer,p_domain text,p_decision text,p_reason text,p_password text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE; v master_recipe_version%ROWTYPE; actor uuid; name text; login record; target uuid; state text;
BEGIN
 actor:=execution_transaction_actor();
 SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','denied'); END IF;
 IF execution_transaction_actor() IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 SELECT * INTO r FROM recipe_review_round WHERE id=p_round;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende beoordelingsronde' USING ERRCODE='23503'; END IF;
 PERFORM recipe_review_actor(r.recipe_version_id,p_domain);
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=r.recipe_version_id FOR UPDATE;
 IF v.lifecycle_status<>'in_review' OR p_expected IS DISTINCT FROM v.change_no OR r.change_no<>v.change_no
   OR EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no)
   OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(v.id) THEN
   RAISE EXCEPTION 'Beoordelingsronde is niet actueel' USING ERRCODE='40001';
 END IF;
 IF actor=ANY(r.contributors) THEN RAISE EXCEPTION 'Zelfgoedkeuring of beoordeling door bijdrager niet toegestaan' USING ERRCODE='42501'; END IF;
 IF p_domain IS NULL OR NOT (p_domain=ANY(r.required_reviews)) OR p_decision IS NULL OR p_decision NOT IN ('approve','reject')
   OR btrim(coalesce(p_reason,''))='' THEN
   RAISE EXCEPTION 'Geldig vereist domein, besluit en reden vereist' USING ERRCODE='23514';
 END IF;
 IF EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=p_round AND (domain=p_domain OR reviewer_id=actor)) THEN
   RAISE EXCEPTION 'Domein of persoon heeft al beoordeeld' USING ERRCODE='23505';
 END IF;
 SELECT * INTO login FROM inloggen(name,p_password,NULL);
 IF login.wacht_seconden IS NOT NULL THEN RETURN jsonb_build_object('status','locked'); END IF;
 IF login.id IS DISTINCT FROM actor THEN RETURN jsonb_build_object('status','denied'); END IF;
 -- Hercontrole in de trigger; geen directe app-insert, geen vrije actor.
 INSERT INTO recipe_review_decision(round_id,domain,decision,reason,reviewer_id)
 VALUES(p_round,p_domain,p_decision,p_reason,actor) RETURNING id INTO target;
 state:='in_review';
 IF p_decision='reject' THEN
   state:='draft';
 ELSIF NOT EXISTS (SELECT 1 FROM unnest(r.required_reviews) d WHERE NOT EXISTS (
   SELECT 1 FROM recipe_review_decision x WHERE x.round_id=p_round AND x.domain=d AND x.decision='approve')) THEN
   state:='approved';
 END IF;
 IF state<>'in_review' THEN UPDATE master_recipe_version SET lifecycle_status=state WHERE id=v.id; END IF;
 RETURN jsonb_build_object('status','decided','decision_id',target,'lifecycle_status',state);
END $$;

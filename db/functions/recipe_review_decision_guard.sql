-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Interne controle onder receptlock. Status, laatste ronde, exacte
-- snapshot, beide tellers, vereiste domeinen en bijdragers blijven leidend.
CREATE OR REPLACE FUNCTION recipe_review_decision_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE; v master_recipe_version%ROWTYPE; actor uuid;
BEGIN
 SELECT * INTO STRICT r FROM recipe_review_round WHERE id=NEW.round_id;
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=r.recipe_version_id FOR UPDATE;
 IF NEW.reviewer_id=ANY(r.contributors) THEN
   RAISE EXCEPTION 'Zelfgoedkeuring of beoordeling door bijdrager niet toegestaan' USING ERRCODE='42501';
 END IF;
 IF NOT (NEW.domain=ANY(r.required_reviews)) THEN
   RAISE EXCEPTION 'Beoordelingsdomein niet vereist voor deze ronde' USING ERRCODE='23514';
 END IF;
 IF v.lifecycle_status<>'in_review' OR r.change_no<>v.change_no
   OR EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no)
   OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(v.id) THEN
   RAISE EXCEPTION 'Beoordelingsronde is niet actueel' USING ERRCODE='40001';
 END IF;
 actor:=recipe_review_actor(v.id,NEW.domain);
 IF actor IS DISTINCT FROM NEW.reviewer_id THEN
   RAISE EXCEPTION 'Persoonlijke beoordelaar vereist' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alle vrijgaven binnen dezelfde receptidentiteit worden geserialiseerd.
-- Conservatief: uitsluitend oplopende revisie/ingangsdatum, en referentie
-- moet de laatste vrijgegeven revisie zijn (ook bij intrekking).
CREATE FUNCTION recipe_release_insert_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v master_recipe_version%ROWTYPE; r recipe_review_round%ROWTYPE;
 product uuid; previous uuid; previous_revision integer; previous_from timestamptz; actor uuid;
BEGIN
 SELECT product_id INTO product FROM master_recipe WHERE id=NEW.master_recipe_id FOR UPDATE;
 actor:=recipe_release_actor(product,false);
 SELECT * INTO STRICT v FROM master_recipe_version WHERE id=NEW.recipe_version_id FOR UPDATE;
 SELECT * INTO STRICT r FROM recipe_review_round WHERE id=NEW.round_id;
 IF v.master_recipe_id<>NEW.master_recipe_id OR r.recipe_version_id<>v.id OR v.lifecycle_status<>'approved'
   OR r.change_no<>v.change_no OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(v.id)
   OR EXISTS (SELECT 1 FROM recipe_review_round x WHERE x.recipe_version_id=v.id AND x.round_no>r.round_no) THEN
   RAISE EXCEPTION 'Actuele goedgekeurde MBR-ronde vereist' USING ERRCODE='40001';
 END IF;
 IF actor IS DISTINCT FROM NEW.released_by OR actor=ANY(r.contributors) THEN
   RAISE EXCEPTION 'Onafhankelijke persoonlijke vrijgever vereist' USING ERRCODE='42501';
 END IF;
 IF EXISTS (SELECT 1 FROM unnest(r.required_reviews) d WHERE NOT EXISTS (
   SELECT 1 FROM recipe_review_decision x WHERE x.round_id=r.id AND x.domain=d AND x.decision='approve'
 )) THEN RAISE EXCEPTION 'Niet alle verplichte beoordelingen zijn goedgekeurd' USING ERRCODE='23514'; END IF;
 SELECT z.recipe_version_id,p.revision,z.effective_from INTO previous,previous_revision,previous_from
 FROM recipe_release z JOIN master_recipe_version p ON p.id=z.recipe_version_id
 WHERE z.master_recipe_id=v.master_recipe_id ORDER BY z.effective_from DESC LIMIT 1;
 IF r.baseline_version_id IS DISTINCT FROM previous OR
    (previous IS NOT NULL AND (v.revision<=previous_revision OR NEW.effective_from<=previous_from)) THEN
   RAISE EXCEPTION 'Vrijgave vereist laatste vrijgegeven referentie en oplopende revisie en ingangsdatum' USING ERRCODE='23514';
 END IF;
 IF r.baseline_version_id IS NOT NULL AND
    r.snapshot->'baseline' IS DISTINCT FROM recipe_review_snapshot(r.baseline_version_id) THEN
   RAISE EXCEPTION 'Referentie-inhoud wijkt af' USING ERRCODE='40001';
 END IF;
 IF NEW.released_at IS NULL OR NEW.effective_from IS NULL OR NOT isfinite(NEW.effective_from)
   OR NEW.effective_from<NEW.released_at THEN
   RAISE EXCEPTION 'Geldige niet-teruggedateerde ingangsdatum vereist' USING ERRCODE='23514';
 END IF;
 PERFORM recipe_assert_release_content(v.id);
 RETURN NEW;
END $$;

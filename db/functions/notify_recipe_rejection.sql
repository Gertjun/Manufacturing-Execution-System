-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een afgewezen recept gaat terug naar concept: de engineer van dat product moet verder.
CREATE FUNCTION notify_recipe_rejection() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
    IF NEW.decision<>'reject' THEN RETURN NULL; END IF;
    INSERT INTO melding(soort,ernst,tekst,product_id,voor_rollen,bron_id)
    SELECT 'recept_afgewezen','let_op',format('Recept %s revisie %s afgewezen door %s: %s',r.code,v.revision,(SELECT gebruikersnaam FROM gebruiker WHERE id=NEW.reviewer_id),NEW.reason),
           r.product_id,ARRAY['process_engineer'],v.id
      FROM recipe_review_round x JOIN master_recipe_version v ON v.id=x.recipe_version_id JOIN master_recipe r ON r.id=v.master_recipe_id WHERE x.id=NEW.round_id;
    RETURN NULL;
END $$;

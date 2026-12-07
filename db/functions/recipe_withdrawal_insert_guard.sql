-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_withdrawal_insert_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE rel recipe_release%ROWTYPE; product uuid; actor uuid;
BEGIN
 SELECT * INTO STRICT rel FROM recipe_release WHERE id=NEW.release_id;
 SELECT product_id INTO product FROM master_recipe WHERE id=rel.master_recipe_id FOR UPDATE;
 PERFORM 1 FROM master_recipe_version WHERE id=rel.recipe_version_id FOR UPDATE;
 actor:=recipe_release_actor(product,true);
 IF actor IS DISTINCT FROM NEW.withdrawn_by OR NEW.withdrawn_at<rel.released_at THEN
   RAISE EXCEPTION 'Persoonlijk geldig intrekkingsbesluit vereist' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END $$;

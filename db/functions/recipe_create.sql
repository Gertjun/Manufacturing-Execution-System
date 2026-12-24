-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_create(p_product uuid,p_code text,p_name text,p_description text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid;
BEGIN
 actor:=recipe_draft_actor(p_product);
 INSERT INTO master_recipe(product_id,code,created_by)
 VALUES(p_product,p_code,actor) RETURNING id INTO target;
 INSERT INTO master_recipe_version(master_recipe_id,revision,name,description,created_by)
 VALUES(target,1,p_name,p_description,actor);
 RETURN target;
END $$;

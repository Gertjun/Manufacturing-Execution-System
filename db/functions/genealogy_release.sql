-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION genealogy_release(target uuid,product_key uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT jsonb_build_object('release_id',r.id,'recipe_version_id',v.id,'review_round_id',q.id,
   'recipe_id',m.id,'recipe_code',m.code,'recipe_version_name',v.name,'revision',v.revision)
 FROM recipe_release r JOIN master_recipe_version v ON (v.id,v.master_recipe_id)=(r.recipe_version_id,r.master_recipe_id)
 JOIN master_recipe m ON m.id=v.master_recipe_id JOIN recipe_review_round q ON (q.id,q.recipe_version_id)=(r.round_id,v.id)
 WHERE r.id=target AND m.product_id=product_key
$$;

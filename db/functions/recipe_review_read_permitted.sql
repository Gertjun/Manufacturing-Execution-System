-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_review_read_permitted(p_actor uuid,p_product uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT p_product IS NOT NULL AND EXISTS (
   SELECT 1 FROM unnest(ARRAY['recipe.draft.manage','recipe.review.engineering',
     'recipe.review.production','recipe.review.quality','recipe.release',
     'recipe.withdraw.engineering','recipe.withdraw.quality']) AS perm(code)
   WHERE authorization_permits(p_actor,perm.code,NULL,p_product,NULL) IS TRUE
 )
$$;

REVOKE ALL ON FUNCTION recipe_review_read_permitted(uuid,uuid),recipe_review_inbox(uuid),recipe_review_dossier(uuid) FROM PUBLIC;

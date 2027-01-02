-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_products() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 actor:=execution_transaction_actor();
 RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('id',p.id,'code',p.code,'name',p.naam,
 'can_edit',authorization_permits(actor,'recipe.draft.manage',NULL,p.id,NULL) IS TRUE,
 'can_review',recipe_review_read_permitted(actor,p.id) IS TRUE) ORDER BY p.code)
 FROM product p WHERE p.actief AND recipe_review_read_permitted(actor,p.id) IS TRUE),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION recipe_products() FROM PUBLIC;

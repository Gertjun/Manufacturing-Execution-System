-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een gekopieerde revisie toont waar ze vandaan komt (receptcode, revisie en wijzigingsteller van de bron).
-- Alleen kopieën krijgen het veld copied_from; andere revisies blijven ongewijzigd.
CREATE OR REPLACE FUNCTION recipe_list(p_product uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 PERFORM recipe_draft_actor(p_product);
 RETURN COALESCE((SELECT jsonb_agg(to_jsonb(r)||jsonb_build_object('versions',
   COALESCE((SELECT jsonb_agg(to_jsonb(v)||COALESCE((SELECT jsonb_build_object('copied_from',jsonb_build_object(
         'code',sr.code,'revision',sv.revision,'change_no',o.source_change_no))
       FROM recipe_duplication_origin o JOIN master_recipe_version sv ON sv.id=o.source_version_id
       JOIN master_recipe sr ON sr.id=sv.master_recipe_id WHERE o.recipe_version_id=v.id),'{}'::jsonb)
     ORDER BY v.revision) FROM master_recipe_version v WHERE v.master_recipe_id=r.id),'[]'::jsonb))
   ORDER BY r.code) FROM master_recipe r WHERE r.product_id=p_product),'[]'::jsonb);
END $$;

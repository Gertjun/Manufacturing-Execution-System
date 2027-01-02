-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_procedure_list(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 -- Eén statement/snapshot voor teller en inhoud.
 SELECT jsonb_build_object('change_no',v.change_no,
   'elements',COALESCE((SELECT jsonb_agg(to_jsonb(e) ORDER BY e.parent_id NULLS FIRST,e.position)
     FROM recipe_procedural_element e WHERE e.recipe_version_id=v.id),'[]'::jsonb),
   'dependencies',COALESCE((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.predecessor_id,d.successor_id)
     FROM recipe_dependency d WHERE d.recipe_version_id=v.id),'[]'::jsonb))
 INTO result FROM master_recipe_version v WHERE v.id=p_version;
 RETURN result;
END $$;

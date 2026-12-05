-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_compare_change(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; baseline uuid; baseline_no integer; current_no integer; result jsonb;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 -- Eén lockvolgorde voor beide versies, inclusief eerste lezing van
 -- onveranderlijke baselineverwijzing. Geen statusmutatie.
 SELECT baseline_version_id INTO baseline FROM recipe_change_request WHERE recipe_version_id=p_version;
 IF NOT FOUND THEN RAISE EXCEPTION 'MOC-dossier ontbreekt' USING ERRCODE='23514'; END IF;
 PERFORM 1 FROM master_recipe_version WHERE id=p_version OR id=baseline ORDER BY id FOR SHARE;
 SELECT change_no INTO current_no FROM master_recipe_version WHERE id=p_version;
 SELECT change_no INTO baseline_no FROM master_recipe_version WHERE id=baseline;
 WITH old_rows AS (SELECT * FROM recipe_comparison_rows(baseline)),
 new_rows AS (SELECT * FROM recipe_comparison_rows(p_version)),
 differences AS (
 SELECT COALESCE(n.area,o.area) AS area,COALESCE(n.entity,o.entity) AS entity,COALESCE(n.item_key,o.item_key) AS item_key,
 CASE WHEN o.item_key IS NULL THEN 'added' WHEN n.item_key IS NULL THEN 'removed' ELSE 'changed' END AS change,
 o.content AS before,n.content AS after
 FROM old_rows o FULL JOIN new_rows n USING(area,entity,item_key)
 WHERE o.content IS DISTINCT FROM n.content
 )
 SELECT jsonb_build_object('recipe_version_id',p_version,'change_no',current_no,'baseline_version_id',baseline,
 'baseline_change_no',baseline_no,'differences',COALESCE(jsonb_agg(to_jsonb(d) ORDER BY d.area,d.entity,d.item_key),'[]'::jsonb))
 INTO result FROM differences d;
 RETURN result;
END $$;

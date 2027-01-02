-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alle keuringen per product: volgens de route, het geldende recept, of met een eerder ingestelde tijd.
CREATE FUNCTION inspection_wait_limit_list(p_user uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
 WITH combination AS (
   SELECT p.id AS product_id,r.processtap_id FROM product p CROSS JOIN LATERAL route(p.id) r WHERE p.actief
   UNION SELECT p.id,b.processtap_id FROM product p JOIN recipe_step_binding b ON b.recipe_version_id=product_recipe_version(p.id) WHERE p.actief
   UNION SELECT product_id,processtap_id FROM inspection_wait_limit)
 SELECT coalesce(jsonb_agg(jsonb_build_object('product_id',p.id,'product',p.code,'product_name',p.naam,'step_id',s.id,'step',s.code,'step_name',s.naam,
        'inspection_step',s.soort='keuring','wait_minutes',coalesce(l.wait_minutes,60),'change_no',l.change_no,
        'can_change',authorization_permits(p_user,'inspection.decide',NULL,p.id,NULL)) ORDER BY p.code,s.volgorde),'[]'::jsonb)
   FROM combination c JOIN product p ON p.id=c.product_id JOIN processtap s ON s.id=c.processtap_id
   LEFT JOIN inspection_wait_limit l ON l.product_id=p.id AND l.processtap_id=s.id
  WHERE s.actief AND stap_meet_kwaliteit(s.id) AND authorization_read_execution(p_user,p.id)
$$;

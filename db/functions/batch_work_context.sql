-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.batch_work_context(p_numbers text[])
 RETURNS TABLE(batch_number text, product_code text, product_name text, recipe_code text, recipe_name text, recipe_revision integer, order_code text, lot_number text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
    SELECT b.batchnummer,p.code,p.naam,recipe.code,recipe.name,recipe.revision,work.code,l.lotnummer
      FROM batch b
      LEFT JOIN product p ON p.id=b.product_id
      LEFT JOIN lot l ON l.id=b.lot_id
      LEFT JOIN LATERAL (SELECT m.code,v.name,v.revision FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
            JOIN master_recipe_version v ON v.id=r.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id
           WHERE c.batch_id=b.id ORDER BY r.revision DESC LIMIT 1) recipe ON true
      LEFT JOIN LATERAL (SELECT o.code FROM job_order j JOIN production_order o ON o.id=j.production_order_id
           WHERE j.batch_id=b.id ORDER BY j.created_at DESC,j.id LIMIT 1) work ON true
     WHERE b.batchnummer=ANY(p_numbers)
    UNION ALL
    -- Rechtstreeks lot: dezelfde regel, onder zijn eigen nummer.
    SELECT l.lotnummer,p.code,p.naam,m.code,v.name,v.revision,o.code,NULL
      FROM lot l JOIN product p ON p.id=l.direct_product_id JOIN job_order j ON j.lot_id=l.id JOIN production_order o ON o.id=j.production_order_id
      JOIN recipe_release r ON r.id=j.recipe_release_id JOIN master_recipe_version v ON v.id=r.recipe_version_id JOIN master_recipe m ON m.id=v.master_recipe_id
     WHERE l.lotnummer=ANY(p_numbers)
$function$;

REVOKE ALL ON FUNCTION batch_work_context(text[]) FROM PUBLIC;

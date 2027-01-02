-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- limit, stated_none, specification of missing.
CREATE FUNCTION recipe_field_limit_state(p_version uuid,p_phase uuid,p_field uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN EXISTS (SELECT 1 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id JOIN recipe_parameter_limit l ON l.parameter_id=p.id
                      WHERE b.recipe_version_id=p_version AND b.veld_id=p_field AND p.procedural_element_id=p_phase
                        AND l.category IN ('operating_tolerance','process_limit','specification_limit')) THEN 'limit'
        -- "Geen grens" mag een vastgestelde productspecificatie van Kwaliteit niet opzij zetten.
        WHEN EXISTS (SELECT 1 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
                      WHERE b.recipe_version_id=p_version AND b.veld_id=p_field AND p.procedural_element_id=p_phase AND p.no_limit_reason IS NOT NULL)
         AND NOT EXISTS (SELECT 1 FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id
                      JOIN specificatie s ON s.product_id=r.product_id AND s.status='vastgesteld' JOIN specificatie_regel q ON q.specificatie_id=s.id AND q.veld_id=p_field
                     WHERE v.id=p_version) THEN 'stated_none'
        WHEN NOT EXISTS (SELECT 1 FROM recipe_parameter_binding b JOIN recipe_parameter p ON p.id=b.parameter_id
                      WHERE b.recipe_version_id=p_version AND b.veld_id=p_field AND p.procedural_element_id=p_phase)
         AND EXISTS (SELECT 1 FROM master_recipe_version v JOIN master_recipe r ON r.id=v.master_recipe_id
                      JOIN specificatie s ON s.product_id=r.product_id AND s.status='vastgesteld' JOIN specificatie_regel q ON q.specificatie_id=s.id AND q.veld_id=p_field
                     WHERE v.id=p_version) THEN 'specification'
        ELSE 'missing' END
$$;

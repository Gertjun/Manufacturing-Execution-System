-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Markering tegen receptwaarden (zie kop).
CREATE FUNCTION control_recipe_markering(p_gemeten numeric,p_cr jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
    SELECT CASE
        WHEN p_gemeten < (p_cr->>'process_lower')::numeric OR p_gemeten > (p_cr->>'process_upper')::numeric
          OR p_gemeten < (p_cr->>'specification_lower')::numeric OR p_gemeten > (p_cr->>'specification_upper')::numeric THEN 'buiten_grens'
        WHEN p_gemeten < (p_cr->>'operating_lower')::numeric OR p_gemeten > (p_cr->>'operating_upper')::numeric THEN 'buiten_tolerantie'
        ELSE 'ok' END
$$;

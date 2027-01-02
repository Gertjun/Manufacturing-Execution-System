-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Matrixversie 1 is een vaste, reproduceerbare projectregel. De unie
-- van opgegeven en afgeleide impactgebieden bepaalt alle vereisten.
-- Onbekende gebieden en initiële recepten vereisen alle drie domeinen.
CREATE FUNCTION recipe_review_matrix_v1(p_initial boolean,p_areas text[]) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
 SELECT ARRAY['engineering']::text[]
 || CASE WHEN p_initial IS DISTINCT FROM false OR p_areas IS NULL OR EXISTS (
   SELECT 1 FROM unnest(p_areas) a WHERE a IS NULL OR a NOT IN ('header','quality')
 ) THEN ARRAY['production']::text[] ELSE ARRAY[]::text[] END
 || CASE WHEN p_initial IS DISTINCT FROM false OR p_areas IS NULL OR EXISTS (
   SELECT 1 FROM unnest(p_areas) a WHERE a IS NULL OR a NOT IN ('header','personnel')
 ) THEN ARRAY['quality']::text[] ELSE ARRAY[]::text[] END
$$;

REVOKE ALL ON FUNCTION recipe_review_matrix_v1(boolean,text[]),recipe_review_requirements(uuid),recipe_review_actor(uuid,text) FROM PUBLIC;

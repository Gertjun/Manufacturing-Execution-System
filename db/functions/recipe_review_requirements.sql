-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_review_requirements(p_version uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE diff jsonb; req recipe_change_request%ROWTYPE; areas text[]; reviewers text[];
BEGIN
 -- Vergelijkingsfunctie controleert persoonlijke productscope en neemt
 -- de gedeelde locks op huidige en referentierevisie.
 diff:=recipe_compare_change(p_version);
 SELECT * INTO STRICT req FROM recipe_change_request WHERE recipe_version_id=p_version;
 SELECT COALESCE(array_agg(a ORDER BY a),ARRAY[]::text[]) INTO areas FROM (
   SELECT area AS a FROM recipe_change_impact WHERE recipe_version_id=p_version
   UNION
   SELECT value->>'area' FROM jsonb_array_elements(diff->'differences')
 ) s;
 reviewers:=recipe_review_matrix_v1(req.change_kind='initial',areas);
 RETURN jsonb_build_object('matrix_version',1,'recipe_version_id',p_version,
   'change_no',diff->'change_no','baseline_version_id',diff->'baseline_version_id',
   'baseline_change_no',diff->'baseline_change_no','impact_areas',to_jsonb(areas),
   'required_reviews',to_jsonb(reviewers));
END $$;

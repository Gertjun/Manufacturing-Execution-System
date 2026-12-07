-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Neem alle persoonlijke mutaties mee, ook verwijderde inhoud en MOC.
-- Niet bewezen herkomst blokkeert beoordeling; geen verzonnen auteurs.
CREATE FUNCTION recipe_review_contributors(p_version uuid) RETURNS uuid[]
LANGUAGE plpgsql STABLE SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE people uuid[]; unknown_count bigint;
BEGIN
 WITH entries AS (
 SELECT actor_user_id,actor_origin FROM config_log
 WHERE (tabel='master_recipe_version' AND record_id=p_version
   AND (actie='INSERT' OR (oud->>'name',oud->>'description') IS DISTINCT FROM (nieuw->>'name',nieuw->>'description')
      OR (oud->>'change_no') IS DISTINCT FROM (nieuw->>'change_no')))
 OR (tabel IN ('recipe_procedural_element','recipe_dependency','recipe_parameter','recipe_parameter_limit','recipe_formula','recipe_material_requirement','recipe_equipment_requirement','recipe_personnel_requirement','recipe_instruction','recipe_specification_link','recipe_lot_rule','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input','recipe_scaling_binding','recipe_scaling_expression','recipe_change_request','recipe_change_impact')
   AND COALESCE(nieuw->>'recipe_version_id',oud->>'recipe_version_id')=p_version::text)
 )
 SELECT count(*) FILTER (WHERE actor_origin IS DISTINCT FROM 'personal' OR actor_user_id IS NULL)
 INTO unknown_count FROM entries;
 IF unknown_count>0 THEN
   RAISE EXCEPTION 'MBR bevat niet persoonlijk bewezen wijzigingen' USING ERRCODE='23514';
 END IF;
 SELECT ARRAY(SELECT DISTINCT actor FROM (
 SELECT created_by AS actor FROM master_recipe_version WHERE id=p_version
 UNION ALL SELECT created_by FROM recipe_change_request WHERE recipe_version_id=p_version
 UNION ALL SELECT actor_user_id FROM config_log
 WHERE (tabel='master_recipe_version' AND record_id=p_version
   AND (actie='INSERT' OR (oud->>'name',oud->>'description') IS DISTINCT FROM (nieuw->>'name',nieuw->>'description')
      OR (oud->>'change_no') IS DISTINCT FROM (nieuw->>'change_no')))
 OR (tabel IN ('recipe_procedural_element','recipe_dependency','recipe_parameter','recipe_parameter_limit','recipe_formula','recipe_material_requirement','recipe_equipment_requirement','recipe_personnel_requirement','recipe_instruction','recipe_specification_link','recipe_lot_rule','recipe_compatibility_rule','recipe_scaling_rule','recipe_scaling_input','recipe_scaling_binding','recipe_scaling_expression','recipe_change_request','recipe_change_impact')
   AND COALESCE(nieuw->>'recipe_version_id',oud->>'recipe_version_id')=p_version::text)
 ) s WHERE actor IS NOT NULL ORDER BY actor) INTO people;
 RETURN people;
END $$;

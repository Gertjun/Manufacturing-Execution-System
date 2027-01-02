-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.recipe_record_label(p_version uuid, p_record uuid)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
 SELECT COALESCE(
  (SELECT CASE e.kind WHEN 'procedure' THEN 'Procedure ' WHEN 'unit_procedure' THEN 'Deelprocedure '
     WHEN 'operation' THEN 'Bewerking ' ELSE 'Receptfase ' END||e.code||' — '||e.name
     FROM recipe_procedural_element e WHERE e.id=p_record AND e.recipe_version_id=p_version),
  (SELECT 'Parameter '||p.code||' — '||p.name FROM recipe_parameter p WHERE p.id=p_record AND p.recipe_version_id=p_version),
  (SELECT CASE l.category WHEN 'target' THEN 'Doelwaarde' WHEN 'operating_tolerance' THEN 'Tolerantie'
     WHEN 'process_limit' THEN 'Procesgrens' WHEN 'specification_limit' THEN 'Specificatiegrens'
     ELSE 'Regelkaartgrens' END||' van parameter '||p.code
     FROM recipe_parameter_limit l JOIN recipe_parameter p ON p.id=l.parameter_id
     WHERE l.id=p_record AND l.recipe_version_id=p_version),
  (SELECT 'Formule' FROM recipe_formula f WHERE f.id=p_record AND f.recipe_version_id=p_version),
  (SELECT 'Materiaal '||m.code FROM recipe_material_requirement m WHERE m.id=p_record AND m.recipe_version_id=p_version),
  (SELECT 'Middelenvereiste '||q.code||' ('||q.equipment_class_code||')' FROM recipe_equipment_requirement q
     WHERE q.id=p_record AND q.recipe_version_id=p_version),
  (SELECT 'Personeelsvereiste '||q.code||' ('||q.qualification_code||')' FROM recipe_personnel_requirement q
     WHERE q.id=p_record AND q.recipe_version_id=p_version),
  (SELECT 'Instructie '||i.code FROM recipe_instruction i WHERE i.id=p_record AND i.recipe_version_id=p_version),
  (SELECT 'Koppeling '||e.code||' → '||b.processtap_code FROM recipe_step_binding b
     JOIN recipe_procedural_element e ON e.id=b.procedural_element_id WHERE b.id=p_record AND b.recipe_version_id=p_version),
  (SELECT 'Veldkoppeling '||p.code||' → '||b.veld_code FROM recipe_parameter_binding b
     JOIN recipe_parameter p ON p.id=b.parameter_id WHERE b.id=p_record AND b.recipe_version_id=p_version),
  (SELECT 'Uitvoeringskeuze '||o.code||' van parameter '||p.code FROM recipe_execution_option o
     JOIN recipe_parameter p ON p.id=o.parameter_id WHERE o.id=p_record AND o.recipe_version_id=p_version),
  (SELECT 'Schaalregel '||r.code FROM recipe_scaling_rule r WHERE r.id=p_record AND r.recipe_version_id=p_version),
  (SELECT 'Schaalinvoer '||i.code FROM recipe_scaling_input i WHERE i.id=p_record AND i.recipe_version_id=p_version),
  (SELECT 'Afhankelijkheid '||a.code||' → '||b.code FROM recipe_dependency d
     JOIN recipe_procedural_element a ON a.id=d.predecessor_id JOIN recipe_procedural_element b ON b.id=d.successor_id
     WHERE d.id=p_record AND d.recipe_version_id=p_version),
  (SELECT 'Rechtstreeks een lot' FROM recipe_direct_lot x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotnorm' FROM recipe_lot_rule x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotvorming' FROM recipe_lot_formation x WHERE x.id=p_record AND x.recipe_version_id=p_version),
  (SELECT 'Lotgrens van parameter '||p.code FROM recipe_lot_parameter_scale s JOIN recipe_parameter p ON p.id=s.parameter_id
     WHERE s.id=p_record AND s.recipe_version_id=p_version),
  (SELECT 'Lotmateriaal '||m.code FROM recipe_lot_material_scale s JOIN recipe_material_requirement m ON m.id=s.material_requirement_id
     WHERE s.id=p_record AND s.recipe_version_id=p_version))
$function$;

REVOKE ALL ON FUNCTION recipe_record_label(uuid,uuid) FROM PUBLIC;

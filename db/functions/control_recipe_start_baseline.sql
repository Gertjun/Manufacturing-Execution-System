-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- fabriek.control_recipe_start_baseline(uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_start_baseline(p_job uuid, p_actor uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT r.* INTO src FROM control_recipe c JOIN control_recipe_revision r ON r.control_recipe_id=c.id
     WHERE c.job_order_id=p_job AND r.job_dispatch_id=(SELECT (job_order_active_dispatch(p_job)).id);
    IF src.id IS NULL THEN RAISE EXCEPTION 'Geen Control Recipe voor de actieve werkvrijgave' USING ERRCODE='55000'; END IF;
    -- 0181: uitvoeringskeuzes (klasse 1) sinds deze vrijgave gaan mee in de startbaseline.
    SELECT * INTO src FROM control_recipe_revision WHERE control_recipe_id=src.control_recipe_id AND revision>=src.revision ORDER BY revision DESC LIMIT 1;
    IF p_actor IS NULL THEN RAISE EXCEPTION 'Startbaseline vereist een persoonlijke uitvoerder' USING ERRCODE='42501'; END IF;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=src.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by)
    VALUES (src.control_recipe_id,n,'start',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,src.instructions,src.equipment,p_actor) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,l.source_target,l.source_lower,l.source_upper,l.target_value,l.lower_value,l.upper_value
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code FROM control_recipe_material WHERE revision_id=src.id;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids FROM control_recipe_personnel_requirement WHERE revision_id=src.id;
    RETURN rev;
END $function$;

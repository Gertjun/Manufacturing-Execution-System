-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- fabriek.control_recipe_change_apply(uuid,uuid)
CREATE OR REPLACE FUNCTION fabriek.control_recipe_change_apply(p_change uuid, p_actor uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE c control_recipe_change%ROWTYPE; src control_recipe_revision%ROWTYPE; rev uuid; n integer;
BEGIN
    SELECT * INTO c FROM control_recipe_change WHERE id=p_change;
    SELECT * INTO src FROM control_recipe_revision WHERE id=c.base_revision_id;
    SELECT max(revision)+1 INTO n FROM control_recipe_revision WHERE control_recipe_id=c.control_recipe_id;
    INSERT INTO control_recipe_revision(control_recipe_id,revision,baseline,job_dispatch_id,recipe_release_id,recipe_version_id,planned_quantity,
        measurement_unit_id,reference_quantity,reference_unit_id,rounding,instructions,equipment,created_by,change_id)
    VALUES (src.control_recipe_id,n,'change',NULL,src.recipe_release_id,src.recipe_version_id,src.planned_quantity,src.measurement_unit_id,
        src.reference_quantity,src.reference_unit_id,src.rounding,
        CASE WHEN c.item_kind='instruction' THEN (SELECT jsonb_agg(CASE WHEN i.value->>'code'=c.item_code THEN i.value||jsonb_build_object('text',c.new_value->>'text')
              ELSE i.value END ORDER BY i.n) FROM jsonb_array_elements(src.instructions) WITH ORDINALITY i(value,n)) ELSE src.instructions END,
        src.equipment,p_actor,c.id) RETURNING id INTO rev;
    INSERT INTO control_recipe_step(revision_id,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level)
    SELECT rev,procedural_element_id,element_code,element_name,required,processtap_id,processtap_code,processtap_naam,execution_level FROM control_recipe_step WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter(revision_id,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id)
    SELECT rev,recipe_parameter_id,code,name,data_type,unit,measurement_unit_id,required,critical,element_code,veld_id,veld_code,veld_processtap_id FROM control_recipe_parameter WHERE revision_id=src.id;
    INSERT INTO control_recipe_parameter_limit(parameter_id,recipe_parameter_limit_id,category,scaling,source_target,source_lower,source_upper,target_value,lower_value,upper_value)
    SELECT np.id,l.recipe_parameter_limit_id,l.category,l.scaling,
           CASE WHEN pick THEN (ov->>'source_target')::numeric ELSE l.source_target END,
           CASE WHEN pick THEN (ov->>'source_lower')::numeric ELSE l.source_lower END,
           CASE WHEN pick THEN (ov->>'source_upper')::numeric ELSE l.source_upper END,
           CASE WHEN hit THEN (c.new_value->>'target_value')::numeric WHEN pick THEN (ov->>'target_value')::numeric ELSE l.target_value END,
           CASE WHEN hit THEN (c.new_value->>'lower_value')::numeric WHEN pick THEN (ov->>'lower_value')::numeric ELSE l.lower_value END,
           CASE WHEN hit THEN (c.new_value->>'upper_value')::numeric WHEN pick THEN (ov->>'upper_value')::numeric ELSE l.upper_value END
      FROM control_recipe_parameter_limit l JOIN control_recipe_parameter op ON op.id=l.parameter_id AND op.revision_id=src.id
      JOIN control_recipe_parameter np ON np.revision_id=rev AND np.recipe_parameter_id=op.recipe_parameter_id
      CROSS JOIN LATERAL (SELECT c.item_kind='parameter_limit' AND op.code=c.item_code AND l.category=c.limit_category AS hit,
                                 coalesce(c.item_kind='execution_option' AND op.code=c.item_code AND c.new_value->'limits' ? l.category,false) AS pick,
                                 c.new_value->'limits'->l.category AS ov) x;
    INSERT INTO control_recipe_material(revision_id,recipe_material_requirement_id,code,material_version_id,direction,scaling,source_quantity,quantity,unit,measurement_unit_id,element_code)
    SELECT rev,recipe_material_requirement_id,code,
           CASE WHEN c.item_kind='material_substitution' AND code=c.item_code THEN (c.new_value->>'material_version_id')::uuid ELSE material_version_id END,
           direction,scaling,source_quantity,
           CASE WHEN c.item_kind='material_quantity' AND code=c.item_code THEN (c.new_value->>'quantity')::numeric ELSE quantity END,
           unit,measurement_unit_id,element_code
      FROM control_recipe_material WHERE revision_id=src.id;
    INSERT INTO control_recipe_personnel_requirement(revision_id,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids)
    SELECT rev,recipe_personnel_requirement_id,element_code,qualification_code,qualification_description,required_count,planned_user_ids FROM control_recipe_personnel_requirement WHERE revision_id=src.id;
    RETURN rev;
END $function$;

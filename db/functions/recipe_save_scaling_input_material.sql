-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_scaling_input_material(p_version uuid,p_expected integer,p_id uuid,p_rule_id uuid,p_code text,
    p_material_requirement_id uuid,p_property_kind text,p_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
    current_no:=recipe_lock_draft(p_version,p_expected);
    IF p_id IS NULL THEN
        INSERT INTO recipe_scaling_input(recipe_version_id,rule_id,code,source_kind,unit_id,material_requirement_id,material_property_kind)
        VALUES (p_version,p_rule_id,p_code,'material_property',p_unit_id,p_material_requirement_id,p_property_kind) RETURNING id INTO target;
    ELSE
        UPDATE recipe_scaling_input SET rule_id=p_rule_id,code=p_code,source_kind='material_property',parameter_id=NULL,equipment_property=NULL,
            equipment_property_definition_id=NULL,constant_value=NULL,conversion_version_id=NULL,unit_id=p_unit_id,
            material_requirement_id=p_material_requirement_id,material_property_kind=p_property_kind
         WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
        IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
    END IF;
    UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
    RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_scaling_rule(p_version uuid,p_expected integer,p_id uuid,p_code text,p_description text,p_rule_kind text,p_output_unit_id uuid,p_source_reference text,p_applicability text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_scaling_rule(recipe_version_id,code,description,rule_kind,output_unit_id,source_reference,applicability)
   VALUES(p_version,p_code,p_description,p_rule_kind,p_output_unit_id,p_source_reference,p_applicability) RETURNING id INTO target;
 ELSE
   UPDATE recipe_scaling_rule SET code=p_code,description=p_description,rule_kind=p_rule_kind,output_unit_id=p_output_unit_id,source_reference=p_source_reference,applicability=p_applicability
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende schaalregelinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_personnel_requirement(p_version uuid,p_expected integer,p_id uuid,p_procedural_element_id uuid,p_code text,p_qualification_code text,p_required_count integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; q_description text;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 SELECT description INTO q_description FROM qualification WHERE code=p_qualification_code FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende kwalificatie' USING ERRCODE='23503'; END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_personnel_requirement(recipe_version_id,procedural_element_id,code,qualification_code,required_count,qualification_description)
   VALUES(p_version,p_procedural_element_id,p_code,p_qualification_code,p_required_count,q_description) RETURNING id INTO target;
 ELSE
   UPDATE recipe_personnel_requirement SET procedural_element_id=p_procedural_element_id,code=p_code,qualification_code=p_qualification_code,required_count=p_required_count,qualification_description=q_description
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

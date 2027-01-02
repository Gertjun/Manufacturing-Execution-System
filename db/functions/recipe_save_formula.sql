-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_formula(p_version uuid,p_expected integer,p_id uuid,p_reference_quantity numeric,p_reference_unit text,p_reference_unit_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_formula(recipe_version_id,reference_quantity,reference_unit,reference_unit_id)
   VALUES(p_version,p_reference_quantity,p_reference_unit,p_reference_unit_id) RETURNING id INTO target;
 ELSE
   UPDATE recipe_formula SET reference_quantity=p_reference_quantity,reference_unit=p_reference_unit,reference_unit_id=p_reference_unit_id
   WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende receptinhoud binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

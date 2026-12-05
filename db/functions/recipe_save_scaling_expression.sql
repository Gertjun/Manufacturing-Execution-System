-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_scaling_expression(p_version uuid,p_expected integer,p_rule uuid,p_tokens jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 INSERT INTO recipe_scaling_expression(recipe_version_id,rule_id,tokens)
 VALUES(p_version,p_rule,p_tokens)
 ON CONFLICT(recipe_version_id,rule_id) DO UPDATE SET tokens=EXCLUDED.tokens RETURNING id INTO target;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

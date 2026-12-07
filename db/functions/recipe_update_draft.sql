-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION recipe_update_draft(p_version uuid,p_expected integer,p_name text,p_description text)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; result_no integer;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 UPDATE master_recipe_version SET name=p_name,description=p_description,change_no=current_no+1
 WHERE id=p_version RETURNING change_no INTO result_no;
 RETURN result_no;
END $$;

REVOKE ALL ON FUNCTION recipe_update_draft(uuid,integer,text,text) FROM PUBLIC;

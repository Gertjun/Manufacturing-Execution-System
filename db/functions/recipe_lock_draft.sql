-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION recipe_lock_draft(p_version uuid,p_expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE product uuid; current_no integer; state text;
BEGIN
 SELECT r.product_id INTO product FROM master_recipe_version v
 JOIN master_recipe r ON r.id=v.master_recipe_id WHERE v.id=p_version;
 PERFORM recipe_draft_actor(product);
 SELECT change_no,lifecycle_status INTO current_no,state FROM master_recipe_version WHERE id=p_version FOR UPDATE;
 IF current_no IS NULL OR current_no IS DISTINCT FROM p_expected THEN
   RAISE EXCEPTION 'MBR-concept is ondertussen gewijzigd' USING ERRCODE='40001';
 END IF;
 IF state IS DISTINCT FROM 'draft' THEN
   RAISE EXCEPTION 'MBR-inhoud is alleen wijzigbaar in conceptstatus' USING ERRCODE='55000';
 END IF;
 RETURN current_no;
END $$;

REVOKE ALL ON FUNCTION recipe_lock_draft(uuid,integer),recipe_procedure_audit(),
 recipe_procedure_list(uuid),recipe_save_element(uuid,integer,uuid,uuid,text,text,text,integer,boolean),
 recipe_delete_element(uuid,integer,uuid),recipe_add_dependency(uuid,integer,uuid,uuid),
 recipe_delete_dependency(uuid,integer,uuid) FROM PUBLIC;

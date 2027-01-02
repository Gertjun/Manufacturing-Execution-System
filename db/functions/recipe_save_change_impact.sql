-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_save_change_impact(p_version uuid,p_expected integer,p_id uuid,p_request uuid,p_area text,p_explanation text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
 n:=recipe_lock_draft(p_version,p_expected);
 IF p_id IS NULL THEN
   INSERT INTO recipe_change_impact(recipe_version_id,request_id,area,explanation)
   VALUES(p_version,p_request,p_area,p_explanation) RETURNING id INTO target;
 ELSE
   UPDATE recipe_change_impact SET area=p_area,explanation=p_explanation
   WHERE recipe_version_id=p_version AND id=p_id AND request_id=p_request RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend MOC-impactrecord binnen dit dossier' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=n+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',n+1);
END $$;

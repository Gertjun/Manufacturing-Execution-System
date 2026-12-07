-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_update_change_request(p_version uuid,p_expected integer,p_id uuid,p_reason text,p_impact text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE n integer; target uuid;
BEGIN
 n:=recipe_lock_draft(p_version,p_expected);
 UPDATE recipe_change_request SET reason=p_reason,impact_description=p_impact
 WHERE recipe_version_id=p_version AND id=p_id RETURNING id INTO target;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend MOC-dossier binnen deze versie' USING ERRCODE='23503'; END IF;
 UPDATE master_recipe_version SET change_no=n+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',n+1);
END $$;

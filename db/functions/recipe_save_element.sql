-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eén expliciete bewerking per transactie; bij fout rollen teller, audit en
-- inhoud samen terug. Parentsoort komt uit een vertrouwd record.
CREATE FUNCTION recipe_save_element(p_version uuid,p_expected integer,p_id uuid,p_parent uuid,
 p_kind text,p_code text,p_name text,p_position integer,p_required boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE current_no integer; target uuid; parent_type text;
BEGIN
 current_no:=recipe_lock_draft(p_version,p_expected);
 IF p_parent IS NOT NULL THEN
   SELECT kind INTO parent_type FROM recipe_procedural_element WHERE recipe_version_id=p_version AND id=p_parent;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend procedureparent binnen deze versie' USING ERRCODE='23503'; END IF;
 END IF;
 IF p_id IS NULL THEN
   INSERT INTO recipe_procedural_element(recipe_version_id,parent_id,parent_kind,kind,code,name,position,required)
   VALUES(p_version,p_parent,parent_type,p_kind,p_code,p_name,p_position,p_required) RETURNING id INTO target;
 ELSE
   UPDATE recipe_procedural_element SET parent_id=p_parent,parent_kind=parent_type,
      code=p_code,name=p_name,position=p_position,required=p_required
   WHERE id=p_id AND recipe_version_id=p_version AND kind=p_kind RETURNING id INTO target;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekend procedure-element of gewijzigd type' USING ERRCODE='23503'; END IF;
 END IF;
 UPDATE master_recipe_version SET change_no=current_no+1 WHERE id=p_version;
 RETURN jsonb_build_object('id',target,'change_no',current_no+1);
END $$;

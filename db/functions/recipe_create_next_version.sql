-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Voorlopig uitsluitend lege conceptheaders. Kopiëren van volledige
-- receptinhoud volgt zodra alle versiegebonden kinderen bestaan.
CREATE FUNCTION recipe_create_next_version(p_recipe uuid,p_expected integer,p_name text,p_description text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid; target uuid; product uuid; latest integer;
BEGIN
 SELECT product_id INTO product FROM master_recipe WHERE id=p_recipe;
 actor:=recipe_draft_actor(product);
 PERFORM 1 FROM master_recipe WHERE id=p_recipe FOR UPDATE;
 SELECT max(revision) INTO latest FROM master_recipe_version WHERE master_recipe_id=p_recipe;
 IF latest IS NULL OR latest IS DISTINCT FROM p_expected THEN
   RAISE EXCEPTION 'MBR-revisie is gewijzigd' USING ERRCODE='40001';
 END IF;
 INSERT INTO master_recipe_version(master_recipe_id,revision,name,description,created_by)
 VALUES(p_recipe,latest+1,p_name,p_description,actor) RETURNING id INTO target;
 RETURN target;
END $$;

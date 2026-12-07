-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Statusovergangen veranderen de inhoudsteller niet. Identiteits- en
-- inhoudsmutaties blijven gescheiden. Vrijgave blijft gesloten.
CREATE OR REPLACE FUNCTION master_recipe_version_identity_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'MBR-versie mag niet worden verwijderd' USING ERRCODE='55000';
 END IF;
 IF (NEW.id,NEW.master_recipe_id,NEW.revision,NEW.created_at,NEW.created_by)
    IS DISTINCT FROM (OLD.id,OLD.master_recipe_id,OLD.revision,OLD.created_at,OLD.created_by) THEN
   RAISE EXCEPTION 'MBR-versie-identiteit is onveranderlijk' USING ERRCODE='55000';
 END IF;
 IF NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status THEN
   IF (NEW.name,NEW.description,NEW.change_no) IS DISTINCT FROM (OLD.name,OLD.description,OLD.change_no) THEN
     RAISE EXCEPTION 'Statusovergang mag inhoud niet wijzigen' USING ERRCODE='55000';
   END IF;
 ELSIF NEW.change_no IS DISTINCT FROM OLD.change_no+1 THEN
   RAISE EXCEPTION 'MBR-wijzigingsteller moet precies één toenemen' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;

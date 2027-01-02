-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION recipe_change_request_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE recipe uuid; rev integer; baseline_recipe uuid; baseline_rev integer;
BEGIN
 IF TG_OP='DELETE' THEN
   RAISE EXCEPTION 'MOC-dossier mag niet worden verwijderd' USING ERRCODE='55000';
 END IF;
 IF TG_OP='UPDATE' AND (NEW.id,NEW.recipe_version_id,NEW.baseline_version_id,NEW.change_kind,NEW.created_by,NEW.created_at)
   IS DISTINCT FROM (OLD.id,OLD.recipe_version_id,OLD.baseline_version_id,OLD.change_kind,OLD.created_by,OLD.created_at) THEN
   RAISE EXCEPTION 'MOC-identiteit en referentie zijn onveranderlijk' USING ERRCODE='55000';
 END IF;
 SELECT master_recipe_id,revision INTO recipe,rev FROM master_recipe_version WHERE id=NEW.recipe_version_id;
 IF NEW.change_kind='initial' THEN
   IF rev IS DISTINCT FROM 1 THEN
     RAISE EXCEPTION 'Initiële MOC vereist eerste receptrevisie' USING ERRCODE='23514';
   END IF;
 ELSE
   SELECT master_recipe_id,revision INTO baseline_recipe,baseline_rev FROM master_recipe_version WHERE id=NEW.baseline_version_id;
   IF baseline_recipe IS NULL OR baseline_recipe IS DISTINCT FROM recipe OR baseline_rev>=rev THEN
     RAISE EXCEPTION 'MOC vereist eerdere revisie van dezelfde receptidentiteit' USING ERRCODE='23514';
   END IF;
 END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_change_request_guard(),recipe_change_list(uuid),
 recipe_create_change_request(uuid,integer,uuid,text,text),
 recipe_update_change_request(uuid,integer,uuid,text,text),
 recipe_save_change_impact(uuid,integer,uuid,uuid,text,text),
 recipe_delete_change_impact(uuid,integer,uuid) FROM PUBLIC;

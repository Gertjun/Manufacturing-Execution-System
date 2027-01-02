-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Status released betekent formeel vrijgegeven (eventueel toekomstig).
-- Effectieve vervanging wordt afgeleid uit het geldigheidsinterval;
-- geen timer, geen overschrijving van historische releasegegevens.
CREATE OR REPLACE FUNCTION recipe_lifecycle_header_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE r recipe_review_round%ROWTYPE;
BEGIN
 IF TG_OP='INSERT' THEN
   IF NEW.lifecycle_status IS DISTINCT FROM 'draft' THEN
     RAISE EXCEPTION 'Nieuwe MBR-versie moet een concept zijn' USING ERRCODE='55000';
   END IF;
   RETURN NEW;
 END IF;
 IF NEW.lifecycle_status IS NOT DISTINCT FROM OLD.lifecycle_status THEN
   IF OLD.lifecycle_status<>'draft' THEN
     RAISE EXCEPTION 'MBR-inhoud is alleen wijzigbaar in conceptstatus' USING ERRCODE='55000';
   END IF;
   RETURN NEW;
 END IF;
 SELECT * INTO r FROM recipe_review_round WHERE recipe_version_id=OLD.id ORDER BY round_no DESC LIMIT 1;
 IF NOT FOUND OR r.change_no IS DISTINCT FROM OLD.change_no OR r.snapshot->'current' IS DISTINCT FROM recipe_review_snapshot(OLD.id) THEN
   RAISE EXCEPTION 'Actuele exacte beoordelingsronde vereist' USING ERRCODE='55000';
 END IF;
 IF OLD.lifecycle_status='draft' AND NEW.lifecycle_status='in_review' THEN
   IF EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=r.id) THEN
     RAISE EXCEPTION 'Nieuwe beoordelingsronde vereist' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='in_review' AND NEW.lifecycle_status='approved' THEN
   IF EXISTS (SELECT 1 FROM unnest(r.required_reviews) d WHERE NOT EXISTS (
     SELECT 1 FROM recipe_review_decision x WHERE x.round_id=r.id AND x.domain=d AND x.decision='approve')) THEN
     RAISE EXCEPTION 'Niet alle verplichte beoordelingen zijn goedgekeurd' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='in_review' AND NEW.lifecycle_status='draft' THEN
   IF NOT EXISTS (SELECT 1 FROM recipe_review_decision WHERE round_id=r.id AND decision='reject') THEN
     RAISE EXCEPTION 'Afwijzing vereist' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='approved' AND NEW.lifecycle_status='released' THEN
   IF NOT EXISTS (SELECT 1 FROM recipe_release WHERE recipe_version_id=OLD.id AND round_id=r.id) THEN
     RAISE EXCEPTION 'Formeel vrijgavebewijs vereist' USING ERRCODE='55000';
   END IF;
 ELSIF OLD.lifecycle_status='released' AND NEW.lifecycle_status='withdrawn' THEN
   IF NOT EXISTS (SELECT 1 FROM recipe_release z JOIN recipe_release_withdrawal w ON w.release_id=z.id WHERE z.recipe_version_id=OLD.id) THEN
     RAISE EXCEPTION 'Formeel intrekkingsbewijs vereist' USING ERRCODE='55000';
   END IF;
 ELSE
   RAISE EXCEPTION 'MBR-statusovergang nog niet beschikbaar' USING ERRCODE='55000';
 END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION recipe_lifecycle_header_guard(),recipe_lifecycle_content_guard(),recipe_lock_draft(uuid,integer) FROM PUBLIC;

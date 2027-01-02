-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Bescherm besluiten ook wanneer een oude route rechtstreeks een tabel benadert.
CREATE FUNCTION quality_legacy_decision_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF NOT (current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID))) AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname IN ('mes_app','batchgui_app')
            AND pg_has_role(current_user,oid,'MEMBER')) THEN
   IF TG_TABLE_NAME='batch_besluit' THEN
     IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Besluitregistratie is onveranderlijk'; END IF;
     IF NEW.besluit <> 'in_beoordeling' THEN RAISE EXCEPTION 'Persoonlijke kwaliteitsbevestiging vereist'; END IF;
   ELSE
     IF TG_OP <> 'INSERT' THEN RAISE EXCEPTION 'Persoonlijke kwaliteitsbevestiging vereist'; END IF;
     IF NEW.status <> 'open' OR NEW.besloten_door IS NOT NULL OR NEW.besloten_op IS NOT NULL THEN
       RAISE EXCEPTION 'Persoonlijke kwaliteitsbevestiging vereist';
     END IF;
   END IF;
 END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION quality_legacy_decision_guard(),beslis_keuring(uuid,text,text,uuid,text) FROM PUBLIC;
ALTER FUNCTION quality_legacy_decision_guard() SET search_path = pg_catalog,fabriek,pg_temp;

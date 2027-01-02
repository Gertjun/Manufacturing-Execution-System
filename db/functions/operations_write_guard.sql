-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION operations_write_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
 IF current_user=pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN
   IF TG_OP='DELETE' THEN RETURN OLD; END IF;
   RETURN NEW;
 END IF;
 actor:=execution_transaction_actor();
 IF NOT authorization_permits(actor,TG_ARGV[0],NULL,NULL,NULL) THEN
   RAISE EXCEPTION 'Geen actuele MES-operationele bevoegdheid: %',TG_ARGV[0] USING ERRCODE='42501';
 END IF;
 IF TG_TABLE_NAME='stilstand' THEN
   IF TG_OP='INSERT' THEN
     IF NEW.gemeld_door IS DISTINCT FROM actor OR NEW.eind_op IS NOT NULL OR NEW.beeindigd_door IS NOT NULL OR NEW.eind_notitie IS NOT NULL
       OR (NEW.operator_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.operator_id AND gebruiker_id=actor AND actief)) THEN
       RAISE EXCEPTION 'Ongeldige persoonlijke stilstandmelding' USING ERRCODE='42501';
     END IF;
   ELSIF TG_OP='UPDATE' THEN
     IF NEW.id IS DISTINCT FROM OLD.id OR NEW.eind_op IS NULL
       OR (NEW.beeindigd_door IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.beeindigd_door AND gebruiker_id=actor AND actief)) THEN
       RAISE EXCEPTION 'Ongeldige persoonlijke stilstandbeëindiging' USING ERRCODE='42501';
     END IF;
   END IF;
 ELSIF TG_TABLE_NAME='overdracht' AND TG_OP='INSERT' THEN
   IF NEW.gebruiker_id IS DISTINCT FROM actor
     OR (NEW.operator_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.operator_id AND gebruiker_id=actor AND actief)) THEN
     RAISE EXCEPTION 'Ongeldige persoonlijke overdracht' USING ERRCODE='42501';
   END IF;
 ELSIF TG_TABLE_NAME='stapplanning' AND TG_OP='INSERT' THEN
   IF NEW.aangemaakt_door IS DISTINCT FROM actor THEN
     RAISE EXCEPTION 'Ongeldige persoonlijke stapplanning' USING ERRCODE='42501';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION operations_write_guard() FROM PUBLIC;

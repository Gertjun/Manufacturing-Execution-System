-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Globale bevoegdheid conform de bestaande API-contracten. Geen scope
-- afleiden uit een clientwaarde. De eigenaar blijft voor gecontroleerd
-- onderhoud en bestaande SECURITY DEFINER-processen verantwoordelijk.
CREATE FUNCTION configuration_write_guard() RETURNS trigger
LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
 IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) THEN
   v_actor:=execution_transaction_actor();
   IF NOT authorization_permits(v_actor,TG_ARGV[0],NULL,NULL,NULL) THEN
     RAISE EXCEPTION 'Geen actuele MES-configuratiebevoegdheid: %',TG_ARGV[0] USING ERRCODE='42501';
   END IF;
 END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION configuration_write_guard() FROM PUBLIC;

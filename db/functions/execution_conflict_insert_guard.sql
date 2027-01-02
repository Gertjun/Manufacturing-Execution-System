-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.execution_conflict_insert_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_actor uuid; v_reg stapregistratie%ROWTYPE; v_permission text;
BEGIN
 IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
 v_actor:=execution_transaction_actor();
 IF NEW.status<>'open' OR NEW.opgelost_door IS NOT NULL OR NEW.opgelost_op IS NOT NULL OR NEW.reden IS NOT NULL
 OR NOT EXISTS (SELECT 1 FROM operator WHERE id=NEW.ingevoerd_door AND gebruiker_id=v_actor AND actief) THEN
   RAISE EXCEPTION 'Ongeldige persoonlijke conflictinvoer' USING ERRCODE='42501';
 END IF;
 SELECT * INTO v_reg FROM stapregistratie WHERE id=NEW.stapregistratie_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende stapregistratie'; END IF;
 IF NEW.veld_id IS NOT NULL THEN
   SELECT CASE WHEN gemeten_door='kwaliteit' THEN 'inspection.record' ELSE 'execution.record' END INTO v_permission
     FROM veld WHERE id=NEW.veld_id AND processtap_id=v_reg.processtap_id;
   IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM waarde WHERE id=NEW.bestaand_waarde_id AND stapregistratie_id=v_reg.id AND veld_id=NEW.veld_id) THEN
     RAISE EXCEPTION 'Conflict verwijst niet naar oorspronkelijke meetinvoer';
   END IF;
 ELSE
   v_permission:='execution.record';
   IF NOT EXISTS (SELECT 1 FROM grondstof_gebruik WHERE id=NEW.bestaand_gebruik_id AND stapregistratie_id=v_reg.id AND grondstof_id=NEW.grondstof_id) THEN
     RAISE EXCEPTION 'Conflict verwijst niet naar oorspronkelijk grondstofverbruik';
   END IF;
 END IF;
 IF NOT authorization_permits(v_actor,v_permission,NULL,v_reg.product_id,NULL)
 OR (v_reg.lot_id IS NOT NULL AND EXISTS (SELECT 1 FROM lot_scope_products(v_reg.lot_id) b WHERE true
      AND NOT authorization_permits(v_actor,v_permission,NULL,b.product_id,NULL))) THEN
    RAISE EXCEPTION 'Geen actuele conflictinvoerbevoegdheid' USING ERRCODE='42501';
 END IF;
 RETURN NEW;
END $function$;

REVOKE ALL ON FUNCTION execution_conflict_insert_guard(),execution_resolve_conflict(uuid,text,text),los_invoerconflict_op(uuid,text,uuid,text) FROM PUBLIC;

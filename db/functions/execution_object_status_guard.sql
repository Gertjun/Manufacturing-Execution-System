-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Alleen gecontroleerde triggers/functies mogen de productie- of
-- kwaliteitsstatus veranderen. Planning krijgt een afzonderlijke overgang.
CREATE FUNCTION execution_object_status_guard()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,fabriek,pg_temp AS $$
BEGIN
 IF current_user = pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid=TG_RELID)) OR NOT pg_has_role(current_user,'mes_app','MEMBER') THEN RETURN NEW; END IF;
 IF TG_TABLE_NAME='batch' THEN
   IF (NEW.status,NEW.lot_id,NEW.gestart_op,NEW.vervallen_reden)
      IS DISTINCT FROM (OLD.status,OLD.lot_id,OLD.gestart_op,OLD.vervallen_reden) THEN
      RAISE EXCEPTION 'Batchstatus uitsluitend via gecontroleerde overgang' USING ERRCODE='42501';
   END IF;
 ELSE
   IF NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Lotstatus uitsluitend via gecontroleerde overgang' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION execution_object_status_guard(),start_geplande_batch(),werk_lotstatus_bij(),
 execution_batch_hold(uuid,text),execution_cancel_planned_batch(text,text),execution_create_lot(text,uuid[],uuid,uuid,uuid,uuid,text),
 maak_lot(text,uuid[],uuid,uuid,uuid,uuid,text) FROM PUBLIC;

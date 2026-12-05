-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_batch_hold(p_batch uuid,p_reason text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 SELECT * INTO v_batch FROM batch WHERE id=p_batch FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
 IF length(btrim(coalesce(p_reason,'')))=0 THEN RAISE EXCEPTION 'Motivatie vereist'; END IF;
 IF NOT (authorization_permits(v_actor,'execution.hold',NULL,v_batch.product_id,NULL)
         OR authorization_permits(v_actor,'inspection.hold',NULL,v_batch.product_id,NULL)) THEN
    RAISE EXCEPTION 'Geen actuele blokkadebevoegdheid' USING ERRCODE='42501';
 END IF;
 INSERT INTO batch_besluit(batch_id,besluit,reden,besloten_door)
 VALUES(p_batch,'in_beoordeling',btrim(p_reason),v_actor);
END $$;

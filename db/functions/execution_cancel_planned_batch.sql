-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION execution_cancel_planned_batch(p_number text,p_reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid; v_batch batch%ROWTYPE;
BEGIN
 v_actor:=execution_transaction_actor();
 SELECT * INTO v_batch FROM batch WHERE batchnummer=p_number FOR UPDATE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF NOT authorization_permits(v_actor,'planning.manage',NULL,v_batch.product_id,NULL) THEN
   RAISE EXCEPTION 'Geen actuele planningsbevoegdheid' USING ERRCODE='42501';
 END IF;
 IF v_batch.status<>'gepland' OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 3 AND 500 THEN
   RAISE EXCEPTION 'Alleen geplande batch met motivatie kan vervallen';
 END IF;
 UPDATE batch SET status='vervallen',vervallen_reden=btrim(p_reason) WHERE id=v_batch.id;
 RETURN v_batch.id;
END $$;

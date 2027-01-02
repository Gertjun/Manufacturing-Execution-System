-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.execution_step_permission(p_actor uuid, p_batch uuid, p_lot uuid, p_permission text, p_completion boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE v_batch batch%ROWTYPE; v_status text; v_count int:=0;
BEGIN
 IF (p_batch IS NULL)=(p_lot IS NULL) THEN RAISE EXCEPTION 'Kies batch of lot'; END IF;
 IF p_batch IS NOT NULL THEN
   SELECT * INTO v_batch FROM batch WHERE id=p_batch FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende batch'; END IF;
   IF v_batch.status NOT IN ('gepland','in_productie') OR (p_completion AND v_batch.status<>'in_productie') THEN
     RAISE EXCEPTION 'Batchstatus blokkeert proceshandeling';
   END IF;
   IF NOT authorization_permits(p_actor,p_permission,NULL,v_batch.product_id,NULL) THEN
     RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
   END IF;
 ELSE
   SELECT status INTO v_status FROM lot WHERE id=p_lot FOR UPDATE;
   IF NOT FOUND OR v_status IN ('geblokkeerd','vervallen') OR (p_completion AND v_status<>'in_productie') THEN
     RAISE EXCEPTION 'Lotstatus blokkeert proceshandeling';
   END IF;
   FOR v_batch IN SELECT * FROM batch WHERE lot_id=p_lot ORDER BY id FOR SHARE LOOP
     v_count:=v_count+1;
     IF v_batch.status<>'in_lot' OR NOT authorization_permits(p_actor,p_permission,NULL,v_batch.product_id,NULL) THEN
       RAISE EXCEPTION 'Batchlid blokkeert proceshandeling of scope' USING ERRCODE='42501';
     END IF;
   END LOOP;
   IF v_count=0 THEN
     -- D199: een rechtstreeks lot heeft geen batches; zijn eigen product bepaalt de bevoegdheid.
     IF NOT EXISTS (SELECT 1 FROM lot WHERE id=p_lot AND direct_product_id IS NOT NULL) THEN RAISE EXCEPTION 'Lot zonder batchleden'; END IF;
     IF NOT authorization_permits(p_actor,p_permission,NULL,lot_product(p_lot),NULL) THEN
       RAISE EXCEPTION 'Geen actuele procesbevoegdheid' USING ERRCODE='42501';
     END IF;
   END IF;
 END IF;
END $function$;

REVOKE ALL ON FUNCTION execution_step_permission(uuid,uuid,uuid,text,boolean),
 execution_step_start(text,uuid,uuid,uuid,uuid,uuid),execution_step_complete(uuid,uuid,uuid),
 execution_step_rework(uuid,text,text,uuid,uuid,uuid),start_stap(text,uuid,uuid,uuid,uuid,uuid),
 rond_stap_af(uuid,uuid,uuid),start_herbewerking(uuid,text,text,uuid,uuid,uuid) FROM PUBLIC;
ALTER FUNCTION execution_step_permission(uuid,uuid,uuid,text,boolean) SET search_path=pg_catalog,fabriek,pg_temp;

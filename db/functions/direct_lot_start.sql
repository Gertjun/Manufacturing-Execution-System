-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION fabriek.direct_lot_start(p_lot uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE l lot%ROWTYPE; j job_order%ROWTYPE; d job_dispatch%ROWTYPE; actor uuid; n integer;
BEGIN
    SELECT * INTO l FROM lot WHERE id=p_lot;
    IF l.direct_product_id IS NULL THEN RETURN; END IF;
    IF current_setting('transaction_isolation')<>'read committed' THEN RAISE EXCEPTION 'Lotregistratie vereist READ COMMITTED' USING ERRCODE='25001'; END IF;
    SELECT * INTO l FROM lot WHERE id=p_lot FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE lot_id=p_lot FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Lot % heeft geen opdracht',l.lotnummer USING ERRCODE='55000'; END IF;
    IF EXISTS (SELECT 1 FROM lot_execution_hold h WHERE h.lot_id=p_lot AND h.released_at IS NULL) THEN
        RAISE EXCEPTION 'Lot % wordt vastgehouden door de ploegleider; een nieuwe stap kan pas na vrijgeven',l.lotnummer USING ERRCODE='55000';
    END IF;
    IF j.status IN ('in_execution','completed') THEN RETURN; END IF;
    d:=job_order_active_dispatch(j.id);
    IF j.status<>'dispatched' OR d.id IS NULL THEN RAISE EXCEPTION 'Lot % is niet (meer) uitgegeven en kan niet starten',l.lotnummer USING ERRCODE='55000'; END IF;
    IF d.valid_until IS NOT NULL AND d.valid_until<=clock_timestamp() THEN RAISE EXCEPTION 'Werkuitgifte van lot % is verlopen',l.lotnummer USING ERRCODE='55000'; END IF;
    IF (j.planned_start AT TIME ZONE fabriekstijdzone())::date>(clock_timestamp() AT TIME ZONE fabriekstijdzone())::date AND NOT lot_advanced(p_lot)
       AND NOT job_order_advanced_at(j.id,execution_offline_moment()) THEN
        RAISE EXCEPTION 'Lot % staat pas later gepland en kan nog niet starten; de ploegleider kan dit werk naar voren halen',l.lotnummer USING ERRCODE='55000';
    END IF;
    -- Zelfde receptslot als het intrekken van een recept.
    PERFORM 1 FROM master_recipe WHERE id=(SELECT master_recipe_id FROM recipe_release WHERE id=d.recipe_release_id) FOR SHARE;
    IF EXISTS (SELECT 1 FROM recipe_release_withdrawal w WHERE w.release_id=d.recipe_release_id) THEN
        RAISE EXCEPTION 'Recept van lot % is ingetrokken; start geweigerd',l.lotnummer USING ERRCODE='55000';
    END IF;
    IF EXISTS (SELECT 1 FROM job_order_equipment_plan p WHERE p.job_order_id=j.id AND p.removed_at IS NULL
                AND (SELECT h.status FROM equipment_status_history h WHERE h.equipment_id=p.equipment_id ORDER BY h.revision DESC LIMIT 1)='blocked') THEN
        RAISE EXCEPTION 'Een gepland middel van lot % is geblokkeerd; start geweigerd',l.lotnummer USING ERRCODE='55000';
    END IF;
    actor:=execution_transaction_actor();
    UPDATE job_order SET status='in_execution',change_no=change_no+1 WHERE id=j.id RETURNING change_no INTO n;
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by) VALUES (j.id,n,'dispatched','in_execution',actor);
END $function$;

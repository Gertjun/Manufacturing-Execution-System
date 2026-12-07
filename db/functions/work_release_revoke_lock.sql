-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- fabriek.work_release_revoke_lock(uuid,integer)
CREATE OR REPLACE FUNCTION fabriek.work_release_revoke_lock(p_job uuid, p_expected integer)
 RETURNS fabriek.job_order
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'fabriek', 'pg_temp'
AS $function$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; o production_order%ROWTYPE; actor uuid;
BEGIN
    actor:=execution_transaction_actor();
    SELECT w2.* INTO w FROM job_order j2 JOIN work_request w2 ON w2.id=j2.work_request_id WHERE j2.id=p_job;
    IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende job order' USING ERRCODE='23503'; END IF;
    SELECT * INTO o FROM production_order WHERE id=w.production_order_id FOR UPDATE;
    PERFORM 1 FROM work_request WHERE id=w.id FOR UPDATE;
    -- Work request en productieorder beschermen de batchkoppeling bij werkvrijgave.
    PERFORM 1 FROM batch WHERE id=(SELECT batch_id FROM job_order WHERE id=p_job) FOR UPDATE;
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    IF authorization_permits(actor,'dispatch.revoke',planning_area_code(w.hierarchy_id),o.product_id,NULL) IS NOT TRUE THEN
        RAISE EXCEPTION 'Geen actuele intrekkingsbevoegdheid' USING ERRCODE='42501';
    END IF;
    IF j.change_no IS DISTINCT FROM p_expected THEN
        RAISE EXCEPTION 'Job order is intussen gewijzigd' USING ERRCODE='40001';
    END IF;
    IF j.status IN ('in_execution','completed') THEN
        RAISE EXCEPTION 'Gestart werk loopt via de gecontroleerde uitvoeringsprocessen, niet via intrekking' USING ERRCODE='55000';
    END IF;
    RETURN j;
END $function$;

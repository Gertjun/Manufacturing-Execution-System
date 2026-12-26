-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eerste uitgifte: het lot ontstaat met zijn uitgegeven nummer en een bevroren lotcontract. Alles in de transactie van de uitgifte.
CREATE FUNCTION direct_lot_create(p_job uuid,p_actor uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; w work_request%ROWTYPE; r recipe_release%ROWTYPE; product uuid; target uuid:=gen_random_uuid(); number_ text; no integer;
BEGIN
    SELECT * INTO j FROM job_order WHERE id=p_job FOR UPDATE;
    SELECT * INTO w FROM work_request WHERE id=j.work_request_id FOR UPDATE;
    IF w.production_mode IS DISTINCT FROM 'direct_lot' OR w.status<>'planned' OR j.lot_id IS NOT NULL OR p_actor IS NULL THEN
        RAISE EXCEPTION 'Alleen een gepland rechtstreeks lot krijgt bij uitgifte een lot' USING ERRCODE='55000';
    END IF;
    SELECT product_id INTO product FROM production_order WHERE id=w.production_order_id;
    SELECT * INTO r FROM recipe_release WHERE id=j.recipe_release_id;
    number_:=lot_number_for(w.id,NULL);
    IF number_ IS NULL THEN RAISE EXCEPTION 'Dit lot heeft geen lotnummer' USING ERRCODE='55000'; END IF;
    INSERT INTO lot(id,lotnummer,direct_product_id) VALUES (target,number_,product);
    PERFORM set_config('fabriek.lot_number_request','',true);
    PERFORM set_config('fabriek.work_request_lot','on',true);
    UPDATE work_request x SET status='lot_issued',lot_id=target,change_no=x.change_no+1 WHERE x.id=w.id RETURNING x.change_no INTO no;
    PERFORM set_config('fabriek.work_request_lot','',true);
    INSERT INTO work_request_status_history(work_request_id,change_no,from_status,to_status,changed_by) VALUES (w.id,no,'planned','lot_issued',p_actor);
    RETURN target;
END $$;

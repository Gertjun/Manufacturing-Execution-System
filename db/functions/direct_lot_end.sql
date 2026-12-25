-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Einde van de opdracht: gereed na de laatste stap (en keuring), geannuleerd als Kwaliteit het lot afkeurt. Herwerk heropent de opdracht niet.
CREATE FUNCTION direct_lot_end() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; actor uuid; target text; n integer;
BEGIN
    IF NEW.direct_product_id IS NULL OR NEW.status=OLD.status OR NEW.status NOT IN ('gereed','geblokkeerd') THEN RETURN NULL; END IF;
    SELECT * INTO j FROM job_order WHERE lot_id=NEW.id FOR UPDATE;
    IF j.status IS DISTINCT FROM 'in_execution' THEN RETURN NULL; END IF;
    actor:=execution_session_actor(current_setting('fabriek.execution_proof',true));
    -- Na een keuring eindigt de opdracht op naam van wie in deze handeling besliste (met wachtwoord bevestigd).
    IF actor IS NULL THEN
        SELECT k.besloten_door INTO actor FROM keuring k JOIN stapregistratie r ON r.id=k.stapregistratie_id
         WHERE r.lot_id=NEW.id AND k.besloten_op=now() AND k.status=CASE NEW.status WHEN 'gereed' THEN 'vrijgegeven' ELSE 'afgekeurd' END LIMIT 1;
    END IF;
    IF actor IS NULL THEN RETURN NULL; END IF;
    target:=CASE NEW.status WHEN 'gereed' THEN 'completed' ELSE 'cancelled' END;
    PERFORM set_config('fabriek.execution_end','on',true);
    UPDATE job_order SET status=target,change_no=change_no+1 WHERE id=j.id RETURNING change_no INTO n;
    PERFORM set_config('fabriek.execution_end','',true);
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (j.id,n,'in_execution',target,actor,CASE WHEN target='cancelled' THEN 'Lot afgekeurd door Kwaliteit' END);
    RETURN NULL;
END $$;

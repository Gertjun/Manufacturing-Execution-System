-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- U4: einde van de job order. Zonder persoonlijk bewijs blijft de job order staan (de projectie toont de status).
CREATE FUNCTION control_recipe_job_end(p_batch uuid,p_to text,p_actor uuid,p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE j job_order%ROWTYPE; n integer;
BEGIN
    SELECT o.* INTO j FROM control_recipe c JOIN job_order o ON o.id=c.job_order_id WHERE c.batch_id=p_batch FOR UPDATE OF o;
    IF NOT FOUND OR j.status<>'in_execution' OR p_actor IS NULL THEN RETURN; END IF;
    PERFORM set_config('fabriek.execution_end','on',true);
    UPDATE job_order SET status=p_to,change_no=change_no+1 WHERE id=j.id RETURNING change_no INTO n;
    PERFORM set_config('fabriek.execution_end','',true);
    INSERT INTO job_order_status_history(job_order_id,change_no,from_status,to_status,changed_by,reason)
    VALUES (j.id,n,'in_execution',p_to,p_actor,p_reason);
END $$;

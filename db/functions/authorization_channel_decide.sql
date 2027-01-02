-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION authorization_channel_decide(p_actor uuid,p_request uuid,p_approved boolean,p_reason text,p_password text)
RETURNS TABLE(status text,grant_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
    SELECT * FROM authorization_decide_confirmed(p_actor,p_request,p_approved,p_reason,p_password)
$$;

CREATE OR REPLACE FUNCTION authorization_channel_decide(p_request uuid,p_approved boolean,p_reason text,p_password text)
RETURNS TABLE(status text,grant_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    PERFORM security_channel_write_lock();
    actor:=authorization_channel_actor('authorization.approve');
    IF EXISTS (SELECT 1 FROM authorization_request a JOIN custom_role_version v USING(role_code) WHERE a.id=p_request) THEN
        RAISE EXCEPTION 'Configureerbare rol vereist het versiegebonden kanaal' USING ERRCODE='55000';
    END IF;
    RETURN QUERY SELECT * FROM authorization_channel_decide(actor,p_request,p_approved,p_reason,p_password);
END $$;

ALTER FUNCTION authorization_channel_decide(uuid,uuid,boolean,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_decide(uuid,boolean,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;

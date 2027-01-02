-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION authorization_channel_revoke(p_actor uuid,p_grant uuid,p_reason text,p_password text)
RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
    SELECT authorization_revoke_confirmed(p_actor,p_grant,p_reason,p_password)
$$;

CREATE OR REPLACE FUNCTION authorization_channel_revoke(p_grant uuid,p_reason text,p_password text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    PERFORM security_channel_write_lock();
    actor:=authorization_channel_actor('authorization.revoke');
    IF EXISTS (SELECT 1 FROM authorization_grant g JOIN custom_role_version v USING(role_code) WHERE g.id=p_grant) THEN
        RAISE EXCEPTION 'Configureerbare rol vereist het versiegebonden kanaal' USING ERRCODE='55000';
    END IF;
    RETURN authorization_channel_revoke(actor,p_grant,p_reason,p_password);
END $$;

ALTER FUNCTION authorization_channel_revoke(uuid,uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_revoke(uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;

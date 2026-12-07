-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION authorization_channel_decide(p_actor uuid,p_request uuid,p_approved boolean,p_reason text,p_password text)
RETURNS TABLE(status text,grant_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
    SELECT * FROM authorization_decide_confirmed(p_actor,p_request,p_approved,p_reason,p_password)
$$;

CREATE FUNCTION authorization_channel_decide(p_request uuid,p_approved boolean,p_reason text,p_password text)
RETURNS TABLE(status text,grant_id uuid)
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
 SELECT * FROM authorization_channel_decide(authorization_channel_actor('authorization.approve'),
   p_request,p_approved,p_reason,p_password)
$$;

ALTER FUNCTION authorization_channel_decide(uuid,uuid,boolean,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_decide(uuid,boolean,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;

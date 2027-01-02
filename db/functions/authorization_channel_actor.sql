-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE OR REPLACE FUNCTION authorization_channel_actor(p_permission text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_actor uuid;
BEGIN
    SELECT i.user_id INTO v_actor
    FROM authorization_channel_identity i JOIN pg_roles r ON r.oid=i.database_role_oid
    WHERE r.rolname=session_user AND r.rolname=i.database_role_name
      AND r.rolcanlogin AND NOT r.rolsuper AND NOT r.rolcreaterole AND NOT r.rolcreatedb
      AND NOT r.rolreplication AND NOT r.rolbypassrls
      AND pg_has_role(r.oid,'mes_security_channel','MEMBER')
      AND NOT EXISTS (SELECT 1 FROM pg_roles a WHERE a.rolname IN ('mes_app','batchgui_app')
                     AND pg_has_role(r.oid,a.oid,'MEMBER'))
      AND NOT EXISTS (SELECT 1 FROM authorization_channel_identity_revocation v WHERE v.database_role_oid=i.database_role_oid)
      AND authorization_channel_role_safe(r.oid)
      AND authorization_permits(i.user_id,p_permission,NULL,NULL,NULL);
    IF v_actor IS NULL THEN RAISE EXCEPTION 'Geen gebonden bevoegde security-identiteit'; END IF;
    RETURN v_actor;
END $$;

REVOKE ALL ON FUNCTION authorization_channel_actor(text) FROM PUBLIC;
ALTER FUNCTION authorization_channel_actor(text) SET search_path = pg_catalog,fabriek,pg_temp;

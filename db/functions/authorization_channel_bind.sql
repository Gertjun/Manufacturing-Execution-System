-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Eigenaar-only registratie van een reeds apart door IT ingerichte login.
-- Geen CREATE ROLE, wachtwoordbeheer of automatische MES-grants.
CREATE FUNCTION authorization_channel_bind(p_role name,p_user uuid,p_reason text)
RETURNS oid LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_oid oid;
BEGIN
 IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.authorization_channel_identity'::regclass)) THEN
    RAISE EXCEPTION 'Binding vereist database-eigenaar';
 END IF;
 IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Reden en goedkeuringsreferentie vereist'; END IF;
 SELECT oid INTO v_oid FROM pg_roles WHERE rolname=p_role;
 IF v_oid IS NULL OR NOT authorization_channel_role_safe(v_oid) THEN
    RAISE EXCEPTION 'Ongeschikte persoonlijke database-login';
 END IF;
 PERFORM 1 FROM gebruiker WHERE id=p_user FOR UPDATE;
 IF NOT FOUND OR NOT authorization_permits(p_user,'authorization.read',NULL,NULL,NULL) THEN
    RAISE EXCEPTION 'Geen bevoegde persoonlijke security-identiteit';
 END IF;
 IF EXISTS (SELECT 1 FROM authorization_channel_identity i WHERE i.user_id=p_user
     AND NOT EXISTS (SELECT 1 FROM authorization_channel_identity_revocation v WHERE v.database_role_oid=i.database_role_oid)) THEN
    RAISE EXCEPTION 'MES-identiteit heeft al een actieve binding';
 END IF;
 INSERT INTO authorization_channel_identity(database_role_oid,database_role_name,user_id,reason)
 VALUES(v_oid,p_role,p_user,p_reason);
 RETURN v_oid;
END $$;

ALTER FUNCTION authorization_channel_bind(name,uuid,text) SET search_path = pg_catalog,fabriek,pg_temp;

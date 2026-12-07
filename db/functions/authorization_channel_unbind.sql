-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

CREATE FUNCTION authorization_channel_unbind(p_role name,p_reason text)
RETURNS oid LANGUAGE plpgsql SET search_path = pg_catalog,fabriek,pg_temp AS $$
DECLARE v_oid oid; v_user uuid;
BEGIN
 IF current_user <> pg_get_userbyid((SELECT relowner FROM pg_class WHERE oid='fabriek.authorization_channel_identity'::regclass)) THEN
    RAISE EXCEPTION 'Intrekking vereist database-eigenaar';
 END IF;
 IF btrim(coalesce(p_reason,''))='' THEN RAISE EXCEPTION 'Reden vereist'; END IF;
 SELECT database_role_oid,user_id INTO v_oid,v_user FROM authorization_channel_identity WHERE database_role_name=p_role;
 IF NOT FOUND THEN RAISE EXCEPTION 'Onbekende binding'; END IF;
 PERFORM 1 FROM gebruiker WHERE id=v_user FOR UPDATE;
 INSERT INTO authorization_channel_identity_revocation(database_role_oid,reason) VALUES(v_oid,p_reason);
 RETURN v_oid;
END $$;

ALTER FUNCTION authorization_channel_unbind(name,text) SET search_path = pg_catalog,fabriek,pg_temp;

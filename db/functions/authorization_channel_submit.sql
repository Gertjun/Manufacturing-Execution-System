-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Elke handeling verifieert opnieuw de persoonlijke MES-identiteit.
-- Onjuiste wachtwoorden retourneren status zodat de poging gecommit kan worden.
CREATE FUNCTION authorization_channel_submit(p_actor uuid,p_user uuid,p_role text,
    p_area text,p_product uuid,p_equipment text,p_from timestamptz,p_until timestamptz,
    p_reason text,p_password text)
RETURNS TABLE(status text,request_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record; v_id uuid;
BEGIN
    SELECT gebruikersnaam INTO v_name FROM gebruiker
      WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
    IF NOT FOUND THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
    SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN QUERY SELECT 'locked'::text,NULL::uuid; RETURN; END IF;
    IF v_login.id IS DISTINCT FROM p_actor THEN RETURN QUERY SELECT 'denied'::text,NULL::uuid; RETURN; END IF;
    v_id := authorization_submit(p_actor,p_user,p_role,p_area,p_product,p_equipment,p_from,p_until,p_reason);
    RETURN QUERY SELECT 'submitted'::text,v_id;
END $$;

CREATE OR REPLACE FUNCTION authorization_channel_submit(p_user uuid,p_role text,p_area text,p_product uuid,p_equipment text,
 p_from timestamptz,p_until timestamptz,p_reason text,p_password text)
RETURNS TABLE(status text,request_id uuid)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE actor uuid;
BEGIN
    PERFORM security_channel_write_lock();
    actor:=authorization_channel_actor('authorization.request');
    IF EXISTS (SELECT 1 FROM custom_role_version WHERE role_code=p_role) THEN
        RAISE EXCEPTION 'Configureerbare rol vereist het versiegebonden kanaal' USING ERRCODE='55000';
    END IF;
    RETURN QUERY SELECT * FROM authorization_channel_submit(actor,p_user,p_role,p_area,p_product,p_equipment,p_from,p_until,p_reason,p_password);
END $$;

-- Alleen voor de aparte groepsrol; gewone applicatie en PUBLIC nooit.
REVOKE ALL ON FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,uuid,boolean,text,text),
 authorization_channel_revoke(uuid,uuid,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,uuid,boolean,text,text),
 authorization_channel_revoke(uuid,uuid,text,text) TO mes_security_channel;
-- Geen vrije actoridentiteit meer in de publieke interface. Oude signatures
-- blijven eigenaar-only voor compatibiliteit van migratie/diagnose, niet voor kanaalleden.
REVOKE EXECUTE ON FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,uuid,boolean,text,text), authorization_channel_revoke(uuid,uuid,text,text)
 FROM mes_security_channel;
REVOKE ALL ON FUNCTION authorization_channel_submit(uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,boolean,text,text),authorization_channel_revoke(uuid,text,text),
 authorization_channel_requests(),authorization_channel_grants() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION authorization_channel_submit(uuid,text,text,uuid,text,timestamptz,timestamptz,text,text),
 authorization_channel_decide(uuid,boolean,text,text),authorization_channel_revoke(uuid,text,text),
 authorization_channel_requests(),authorization_channel_grants() TO mes_security_channel;
ALTER FUNCTION authorization_channel_submit(uuid,uuid,text,text,uuid,text,timestamptz,timestamptz,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;
ALTER FUNCTION authorization_channel_submit(uuid,text,text,uuid,text,timestamptz,timestamptz,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;

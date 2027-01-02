-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Een persoonlijke herbevestiging en het specifieke besluit in dezelfde aanroep.
-- Nog eigenaar-only. Een fout wachtwoord retourneert een status in plaats van
-- een exception, zodat de inlogpoging bij COMMIT behouden blijft.
CREATE FUNCTION authorization_decide_confirmed(p_actor uuid, p_request uuid,
    p_approved boolean, p_reason text, p_password text)
RETURNS TABLE (status text, grant_id uuid)
LANGUAGE plpgsql SET search_path = fabriek, public AS $$
DECLARE v_name text; v_login record; v_grant uuid;
BEGIN
    SELECT gebruikersnaam INTO v_name FROM gebruiker
      WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen
      FOR UPDATE;
    IF NOT FOUND THEN RETURN QUERY SELECT 'denied'::text, NULL::uuid; RETURN; END IF;
    SELECT * INTO v_login FROM inloggen(v_name,p_password,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN
        RETURN QUERY SELECT 'locked'::text, NULL::uuid; RETURN;
    END IF;
    IF v_login.id IS DISTINCT FROM p_actor THEN
        RETURN QUERY SELECT 'denied'::text, NULL::uuid; RETURN;
    END IF;
    v_grant := authorization_decide(p_actor,p_request,p_approved,p_reason);
    RETURN QUERY SELECT 'decided'::text, v_grant;
END $$;

REVOKE EXECUTE ON FUNCTION authorization_decide_confirmed(uuid,uuid,boolean,text,text) FROM PUBLIC;

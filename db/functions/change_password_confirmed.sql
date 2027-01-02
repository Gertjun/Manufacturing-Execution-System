-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Foutieve authenticatie retourneert status zodat de audit bij commit behouden blijft.
CREATE FUNCTION change_password_confirmed(p_user uuid,p_current text,p_new text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,fabriek,public,pg_temp AS $$
DECLARE v_name text; v_login record;
BEGIN
    IF length(coalesce(p_new,'')) < 8 OR p_new = p_current THEN
      RAISE EXCEPTION 'Kies een ander wachtwoord van minstens 8 tekens';
    END IF;
    SELECT gebruikersnaam INTO v_name FROM gebruiker
      WHERE id=p_user AND actief AND NOT gedeeld FOR UPDATE;
    IF NOT FOUND THEN RETURN 'denied'; END IF;
    SELECT * INTO v_login FROM inloggen(v_name,p_current,NULL);
    IF v_login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF v_login.id IS DISTINCT FROM p_user THEN RETURN 'denied'; END IF;
    UPDATE gebruiker SET wachtwoord_hash=wachtwoord_hash(p_new),wachtwoord_wijzigen=false WHERE id=p_user;
    RETURN 'changed';
END $$;

REVOKE EXECUTE ON FUNCTION change_password_confirmed(uuid,text,text),inloggen(text,text,text),wijzig_eigen_wachtwoord(uuid,text,text),controleer_login(text,text) FROM PUBLIC;
ALTER FUNCTION change_password_confirmed(uuid,text,text) SET search_path = pg_catalog,fabriek,public,pg_temp;

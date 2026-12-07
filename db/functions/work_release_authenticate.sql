-- Derived by tools/function_sources.py from db/schema.sql (D145); DO NOT EDIT.
-- Change a function only with a complete CREATE OR REPLACE FUNCTION in a new migration.

-- Persoonlijke herauthenticatie zoals 0123: denied/locked als retourwaarde, de API commit die.
CREATE FUNCTION work_release_authenticate(p_actor uuid,p_password text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fabriek,pg_temp AS $$
DECLARE name text; login record;
BEGIN
    SELECT gebruikersnaam INTO name FROM gebruiker WHERE id=p_actor AND actief AND NOT gedeeld AND NOT wachtwoord_wijzigen FOR UPDATE;
    IF NOT FOUND OR execution_transaction_actor() IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
    SELECT * INTO login FROM inloggen(name,p_password,NULL);
    IF login.wacht_seconden IS NOT NULL THEN RETURN 'locked'; END IF;
    IF login.id IS DISTINCT FROM p_actor THEN RETURN 'denied'; END IF;
    RETURN 'ok';
END $$;
